-- ==============================================================================
-- Delivery management and tracking
-- ==============================================================================
-- When a menu's ordering closes, a delivery is prepared for it (one per menu):
-- one checkpoint for each delivery location its confirmed orders go to.
-- Locations are matched ignoring letter case and spaces, so "n24" and "N 24"
-- are the same stop as "N24".
--
-- 1. The vendor is told the menu has closed and arranges the route
--    (save_delivery_route). The route is a guide: it need not be followed.
-- 2. Start Delivery (start_delivery) notifies every customer with a confirmed
--    order. From then on the vendor shares their location
--    (update_driver_location) and customers can see it and the route.
-- 3. At each stop the vendor uploads an evidence photo, with an optional
--    description, to complete the checkpoint (complete_checkpoint). Only the
--    customers at that stop are notified. When every checkpoint is done the
--    delivery is completed and the shared location is removed.
--
-- Before a delivery starts, customers see only the estimated delivery time
-- (menus.delivery_start_time / delivery_end_time), not the route.
-- All changes go through the functions below; clients can only read.
-- ==============================================================================

BEGIN;

-- ------------------------------------------------------------------------------
-- 1. Delivery location on each order
-- ------------------------------------------------------------------------------
ALTER TABLE public.orders
    ADD COLUMN IF NOT EXISTS location_key TEXT
    GENERATED ALWAYS AS (upper(regexp_replace(block_number, '\s', '', 'g'))) STORED;

CREATE INDEX IF NOT EXISTS orders_menu_location_idx
    ON public.orders (menu_id, location_key)
    WHERE status = 'confirmed';

-- ------------------------------------------------------------------------------
-- 2. Tables
-- ------------------------------------------------------------------------------
DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_type WHERE typname = 'delivery_status') THEN
        CREATE TYPE public.delivery_status AS ENUM ('planning', 'in_progress', 'completed');
    END IF;
END $$;

CREATE TABLE IF NOT EXISTS public.deliveries (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    menu_id UUID NOT NULL UNIQUE REFERENCES public.menus(id) ON DELETE RESTRICT,
    vendor_id UUID NOT NULL REFERENCES public.vendors(id) ON DELETE RESTRICT,
    status public.delivery_status NOT NULL DEFAULT 'planning',
    started_at TIMESTAMPTZ,
    completed_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),

    CONSTRAINT delivery_started_when_running CHECK (
        status = 'planning' OR started_at IS NOT NULL
    ),
    CONSTRAINT delivery_completed_when_done CHECK (
        (status = 'completed') = (completed_at IS NOT NULL)
    )
);

CREATE INDEX IF NOT EXISTS deliveries_vendor_idx ON public.deliveries (vendor_id, created_at DESC);

CREATE TABLE IF NOT EXISTS public.delivery_checkpoints (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    delivery_id UUID NOT NULL REFERENCES public.deliveries(id) ON DELETE RESTRICT,
    location_key TEXT NOT NULL,
    sequence INT NOT NULL,
    completed_at TIMESTAMPTZ,
    evidence_photo_path TEXT,
    description TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),

    CONSTRAINT checkpoint_location_unique UNIQUE (delivery_id, location_key),
    -- Deferred so save_delivery_route can reorder every stop in one statement.
    CONSTRAINT checkpoint_sequence_unique UNIQUE (delivery_id, sequence)
        DEFERRABLE INITIALLY DEFERRED,
    CONSTRAINT checkpoint_sequence_positive CHECK (sequence >= 1),
    CONSTRAINT checkpoint_location_not_empty CHECK (char_length(location_key) >= 1),
    CONSTRAINT checkpoint_photo_when_completed CHECK (
        (completed_at IS NULL) = (evidence_photo_path IS NULL)
    ),
    CONSTRAINT checkpoint_description_length CHECK (
        description IS NULL OR char_length(description) <= 500
    )
);

CREATE TABLE IF NOT EXISTS public.delivery_driver_locations (
    delivery_id UUID PRIMARY KEY REFERENCES public.deliveries(id) ON DELETE CASCADE,
    latitude DOUBLE PRECISION NOT NULL,
    longitude DOUBLE PRECISION NOT NULL,
    accuracy_m REAL,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),

    CONSTRAINT driver_latitude_range CHECK (latitude BETWEEN -90 AND 90),
    CONSTRAINT driver_longitude_range CHECK (longitude BETWEEN -180 AND 180),
    CONSTRAINT driver_accuracy_positive CHECK (accuracy_m IS NULL OR accuracy_m >= 0)
);

DROP TRIGGER IF EXISTS deliveries_updated_at ON public.deliveries;
CREATE TRIGGER deliveries_updated_at
    BEFORE UPDATE ON public.deliveries
    FOR EACH ROW EXECUTE FUNCTION public.handle_updated_at();

DROP TRIGGER IF EXISTS delivery_checkpoints_updated_at ON public.delivery_checkpoints;
CREATE TRIGGER delivery_checkpoints_updated_at
    BEFORE UPDATE ON public.delivery_checkpoints
    FOR EACH ROW EXECUTE FUNCTION public.handle_updated_at();

-- ------------------------------------------------------------------------------
-- 3. Who can see a delivery
-- ------------------------------------------------------------------------------
-- The vendor who owns it (also while suspended, read only).
CREATE OR REPLACE FUNCTION public.is_delivery_vendor(p_delivery_id UUID)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
    SELECT EXISTS (
        SELECT 1 FROM public.deliveries d
        JOIN public.vendors v ON v.id = d.vendor_id
        WHERE d.id = p_delivery_id AND v.user_id = auth.uid()
    );
$$;

-- A customer with a confirmed order on the delivery's menu.
CREATE OR REPLACE FUNCTION public.is_delivery_customer(p_delivery_id UUID)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
    SELECT EXISTS (
        SELECT 1 FROM public.deliveries d
        JOIN public.orders o ON o.menu_id = d.menu_id AND o.status = 'confirmed'
        WHERE d.id = p_delivery_id
          AND o.customer_id = public.current_customer_id()
    );
$$;

CREATE OR REPLACE FUNCTION public.delivery_status_of(p_delivery_id UUID)
RETURNS public.delivery_status
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
    SELECT status FROM public.deliveries WHERE id = p_delivery_id;
$$;

-- ------------------------------------------------------------------------------
-- 4. Row-level security: read only for clients
-- ------------------------------------------------------------------------------
ALTER TABLE public.deliveries ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.delivery_checkpoints ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.delivery_driver_locations ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Delivery is visible to its vendor, customers and admins" ON public.deliveries;
CREATE POLICY "Delivery is visible to its vendor, customers and admins"
    ON public.deliveries FOR SELECT
    TO authenticated
    USING (
        public.is_admin()
        OR public.is_delivery_vendor(id)
        OR public.is_delivery_customer(id)
    );

-- Customers see the route only once the delivery has started.
DROP POLICY IF EXISTS "Checkpoints are visible to the vendor, and to customers once started" ON public.delivery_checkpoints;
CREATE POLICY "Checkpoints are visible to the vendor, and to customers once started"
    ON public.delivery_checkpoints FOR SELECT
    TO authenticated
    USING (
        public.is_admin()
        OR public.is_delivery_vendor(delivery_id)
        OR (
            public.is_delivery_customer(delivery_id)
            AND public.delivery_status_of(delivery_id) <> 'planning'
        )
    );

DROP POLICY IF EXISTS "Driver location is visible during the delivery" ON public.delivery_driver_locations;
CREATE POLICY "Driver location is visible during the delivery"
    ON public.delivery_driver_locations FOR SELECT
    TO authenticated
    USING (
        public.is_admin()
        OR public.is_delivery_vendor(delivery_id)
        OR (
            public.is_delivery_customer(delivery_id)
            AND public.delivery_status_of(delivery_id) = 'in_progress'
        )
    );

REVOKE ALL ON public.deliveries, public.delivery_checkpoints, public.delivery_driver_locations
    FROM anon, authenticated;
GRANT SELECT ON public.deliveries, public.delivery_checkpoints, public.delivery_driver_locations
    TO authenticated;

-- ------------------------------------------------------------------------------
-- 5. Preparing deliveries when menus close (cron, every minute)
-- ------------------------------------------------------------------------------
-- Only menus for today or later: menus that closed before this feature
-- existed don't get a delivery or a notification.
CREATE OR REPLACE FUNCTION public.prepare_deliveries_for_closed_menus()
RETURNS INTEGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_menu RECORD;
    v_delivery_id UUID;
    v_stops INT;
    v_count INT := 0;
BEGIN
    FOR v_menu IN
        SELECT m.id, m.vendor_id, v.user_id AS vendor_user
        FROM public.menus m
        JOIN public.vendors v ON v.id = m.vendor_id
        WHERE m.is_published
          AND m.order_closing_at <= now()
          AND m.menu_date >= (now() AT TIME ZONE 'Asia/Kuala_Lumpur')::date
          AND NOT EXISTS (SELECT 1 FROM public.deliveries d WHERE d.menu_id = m.id)
          AND EXISTS (
              SELECT 1 FROM public.orders o
              WHERE o.menu_id = m.id AND o.status = 'confirmed'
          )
    LOOP
        v_delivery_id := NULL;
        INSERT INTO public.deliveries (menu_id, vendor_id)
        VALUES (v_menu.id, v_menu.vendor_id)
        ON CONFLICT (menu_id) DO NOTHING
        RETURNING id INTO v_delivery_id;
        CONTINUE WHEN v_delivery_id IS NULL;

        -- Default route: locations in alphabetical order.
        INSERT INTO public.delivery_checkpoints (delivery_id, location_key, sequence)
        SELECT v_delivery_id, k.location_key,
               row_number() OVER (ORDER BY k.location_key)::INT
        FROM (
            SELECT DISTINCT o.location_key
            FROM public.orders o
            WHERE o.menu_id = v_menu.id AND o.status = 'confirmed'
        ) k;
        GET DIAGNOSTICS v_stops = ROW_COUNT;

        PERFORM public.create_notification(
            v_menu.vendor_user, 'menu_closed', 'Menu closed',
            format('%s has closed. Arrange your delivery route for %s location(s).',
                   public.menu_label(v_menu.id), v_stops),
            'delivery', v_delivery_id,
            jsonb_build_object('menu_id', v_menu.id, 'location_count', v_stops)
        );
        v_count := v_count + 1;
    END LOOP;

    RETURN v_count;
END;
$$;

-- ------------------------------------------------------------------------------
-- 6. Vendor actions
-- ------------------------------------------------------------------------------

-- Locks the vendor's delivery, or raises if it isn't theirs.
CREATE OR REPLACE FUNCTION public.lock_vendor_delivery(p_delivery_id UUID)
RETURNS public.deliveries
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_delivery public.deliveries;
BEGIN
    SELECT * INTO v_delivery FROM public.deliveries WHERE id = p_delivery_id FOR UPDATE;
    IF NOT FOUND OR NOT public.is_active_vendor_owner(v_delivery.vendor_id) THEN
        RAISE EXCEPTION 'Delivery not found.' USING ERRCODE = 'P0002';
    END IF;
    RETURN v_delivery;
END;
$$;

-- Sets the route: every checkpoint of the delivery, once, in the new order.
CREATE OR REPLACE FUNCTION public.save_delivery_route(
    p_delivery_id UUID,
    p_checkpoint_ids UUID[]
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_delivery public.deliveries := public.lock_vendor_delivery(p_delivery_id);
    v_total INT;
    v_matched INT;
BEGIN
    IF v_delivery.status <> 'planning' THEN
        RAISE EXCEPTION 'The route can''t be changed after the delivery has started.'
            USING ERRCODE = '22023';
    END IF;

    SELECT count(*) INTO v_total
    FROM public.delivery_checkpoints WHERE delivery_id = p_delivery_id;

    SELECT count(DISTINCT c.id) INTO v_matched
    FROM public.delivery_checkpoints c
    WHERE c.delivery_id = p_delivery_id AND c.id = ANY (p_checkpoint_ids);

    IF p_checkpoint_ids IS NULL
       OR cardinality(p_checkpoint_ids) <> v_total
       OR v_matched <> v_total THEN
        RAISE EXCEPTION 'The route must include every delivery location once.'
            USING ERRCODE = '22023';
    END IF;

    UPDATE public.delivery_checkpoints c
    SET sequence = r.position::INT
    FROM unnest(p_checkpoint_ids) WITH ORDINALITY AS r(id, position)
    WHERE c.id = r.id AND c.delivery_id = p_delivery_id;
END;
$$;

-- Starts the delivery and tells every customer with a confirmed order.
CREATE OR REPLACE FUNCTION public.start_delivery(p_delivery_id UUID)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_delivery public.deliveries := public.lock_vendor_delivery(p_delivery_id);
    v_vendor_name TEXT;
    v_menu TEXT := public.menu_label(v_delivery.menu_id);
BEGIN
    IF v_delivery.status <> 'planning' THEN
        RAISE EXCEPTION 'This delivery has already started.' USING ERRCODE = '22023';
    END IF;

    UPDATE public.deliveries
    SET status = 'in_progress', started_at = now()
    WHERE id = p_delivery_id;

    SELECT business_name INTO v_vendor_name
    FROM public.vendors WHERE id = v_delivery.vendor_id;

    PERFORM public.create_notification(
        cu.user_id, 'delivery_started', 'Your order is on the way',
        format('%s has started delivering your %s order to %s. Track it live in the app.',
               v_vendor_name, v_menu, o.location_key),
        'delivery', p_delivery_id,
        jsonb_build_object('order_id', o.id, 'menu_id', v_delivery.menu_id)
    )
    FROM public.orders o
    JOIN public.customers cu ON cu.id = o.customer_id
    WHERE o.menu_id = v_delivery.menu_id AND o.status = 'confirmed';
END;
$$;

-- Shares the vendor's current location while the delivery is running.
CREATE OR REPLACE FUNCTION public.update_driver_location(
    p_delivery_id UUID,
    p_latitude DOUBLE PRECISION,
    p_longitude DOUBLE PRECISION,
    p_accuracy_m REAL DEFAULT NULL
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_delivery public.deliveries;
BEGIN
    SELECT * INTO v_delivery FROM public.deliveries WHERE id = p_delivery_id;
    IF NOT FOUND OR NOT public.is_active_vendor_owner(v_delivery.vendor_id) THEN
        RAISE EXCEPTION 'Delivery not found.' USING ERRCODE = 'P0002';
    END IF;
    IF v_delivery.status <> 'in_progress' THEN
        RAISE EXCEPTION 'Location is only shared while the delivery is in progress.'
            USING ERRCODE = '22023';
    END IF;
    IF p_latitude IS NULL OR p_longitude IS NULL
       OR p_latitude NOT BETWEEN -90 AND 90
       OR p_longitude NOT BETWEEN -180 AND 180 THEN
        RAISE EXCEPTION 'Invalid location.' USING ERRCODE = '22023';
    END IF;

    INSERT INTO public.delivery_driver_locations (
        delivery_id, latitude, longitude, accuracy_m, updated_at
    )
    VALUES (p_delivery_id, p_latitude, p_longitude, p_accuracy_m, now())
    ON CONFLICT (delivery_id) DO UPDATE SET
        latitude = EXCLUDED.latitude,
        longitude = EXCLUDED.longitude,
        accuracy_m = EXCLUDED.accuracy_m,
        updated_at = EXCLUDED.updated_at;
END;
$$;

-- Completes a stop with its evidence photo (already uploaded to the
-- delivery-evidence bucket under "<delivery id>/") and optional description.
CREATE OR REPLACE FUNCTION public.complete_checkpoint(
    p_checkpoint_id UUID,
    p_photo_path TEXT,
    p_description TEXT DEFAULT NULL
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_checkpoint public.delivery_checkpoints;
    v_delivery public.deliveries;
    v_description TEXT := nullif(btrim(p_description), '');
    v_vendor_name TEXT;
BEGIN
    SELECT * INTO v_checkpoint
    FROM public.delivery_checkpoints WHERE id = p_checkpoint_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Checkpoint not found.' USING ERRCODE = 'P0002';
    END IF;
    v_delivery := public.lock_vendor_delivery(v_checkpoint.delivery_id);

    IF v_delivery.status <> 'in_progress' THEN
        RAISE EXCEPTION 'Start the delivery before completing a checkpoint.'
            USING ERRCODE = '22023';
    END IF;
    IF v_checkpoint.completed_at IS NOT NULL THEN
        RAISE EXCEPTION 'This checkpoint is already completed.' USING ERRCODE = '22023';
    END IF;
    IF p_photo_path IS NULL
       OR split_part(p_photo_path, '/', 1) <> v_delivery.id::TEXT
       OR NOT EXISTS (
           SELECT 1 FROM storage.objects
           WHERE bucket_id = 'delivery-evidence' AND name = p_photo_path
       ) THEN
        RAISE EXCEPTION 'Upload a delivery photo to complete this checkpoint.'
            USING ERRCODE = '22023';
    END IF;
    IF char_length(v_description) > 500 THEN
        RAISE EXCEPTION 'The description can be at most 500 characters.'
            USING ERRCODE = '22023';
    END IF;

    UPDATE public.delivery_checkpoints
    SET completed_at = now(),
        evidence_photo_path = p_photo_path,
        description = v_description
    WHERE id = p_checkpoint_id;

    -- Only the customers at this stop are told.
    SELECT business_name INTO v_vendor_name
    FROM public.vendors WHERE id = v_delivery.vendor_id;

    PERFORM public.create_notification(
        cu.user_id, 'checkpoint_completed', 'Your order has arrived',
        format('%s has delivered your order to %s.', v_vendor_name, v_checkpoint.location_key),
        'delivery', v_delivery.id,
        jsonb_build_object(
            'order_id', o.id,
            'menu_id', v_delivery.menu_id,
            'checkpoint_id', p_checkpoint_id
        )
    )
    FROM public.orders o
    JOIN public.customers cu ON cu.id = o.customer_id
    WHERE o.menu_id = v_delivery.menu_id
      AND o.status = 'confirmed'
      AND o.location_key = v_checkpoint.location_key;

    -- Last stop: the delivery is done and the location is no longer shared.
    IF NOT EXISTS (
        SELECT 1 FROM public.delivery_checkpoints
        WHERE delivery_id = v_delivery.id AND completed_at IS NULL
    ) THEN
        UPDATE public.deliveries
        SET status = 'completed', completed_at = now()
        WHERE id = v_delivery.id;
        DELETE FROM public.delivery_driver_locations WHERE delivery_id = v_delivery.id;
    END IF;
END;
$$;

-- ------------------------------------------------------------------------------
-- 7. Function permissions
-- ------------------------------------------------------------------------------
REVOKE ALL ON FUNCTION public.prepare_deliveries_for_closed_menus() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.lock_vendor_delivery(UUID) FROM PUBLIC, anon, authenticated;

REVOKE ALL ON FUNCTION public.is_delivery_vendor(UUID) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.is_delivery_customer(UUID) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.delivery_status_of(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.is_delivery_vendor(UUID) TO authenticated;
GRANT EXECUTE ON FUNCTION public.is_delivery_customer(UUID) TO authenticated;
GRANT EXECUTE ON FUNCTION public.delivery_status_of(UUID) TO authenticated;

REVOKE ALL ON FUNCTION public.save_delivery_route(UUID, UUID[]) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.start_delivery(UUID) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.update_driver_location(UUID, DOUBLE PRECISION, DOUBLE PRECISION, REAL) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.complete_checkpoint(UUID, TEXT, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.save_delivery_route(UUID, UUID[]) TO authenticated;
GRANT EXECUTE ON FUNCTION public.start_delivery(UUID) TO authenticated;
GRANT EXECUTE ON FUNCTION public.update_driver_location(UUID, DOUBLE PRECISION, DOUBLE PRECISION, REAL) TO authenticated;
GRANT EXECUTE ON FUNCTION public.complete_checkpoint(UUID, TEXT, TEXT) TO authenticated;

-- ------------------------------------------------------------------------------
-- 8. Storage bucket: delivery-evidence (private)
-- ------------------------------------------------------------------------------
-- Files are stored as "<delivery id>/<checkpoint id>/<file name>".
INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES (
    'delivery-evidence',
    'delivery-evidence',
    false,
    5242880, -- 5 MB
    ARRAY['image/jpeg', 'image/png', 'image/webp']
)
ON CONFLICT (id) DO UPDATE SET
    public = false,
    file_size_limit = EXCLUDED.file_size_limit,
    allowed_mime_types = EXCLUDED.allowed_mime_types;

DROP POLICY IF EXISTS "Delivery evidence is visible to the delivery's vendor and customers" ON storage.objects;
CREATE POLICY "Delivery evidence is visible to the delivery's vendor and customers"
    ON storage.objects FOR SELECT
    TO authenticated
    USING (
        bucket_id = 'delivery-evidence'
        AND (
            public.is_admin()
            OR EXISTS (
                SELECT 1 FROM public.deliveries d
                WHERE d.id::TEXT = (storage.foldername(name))[1]
                  AND (public.is_delivery_vendor(d.id) OR public.is_delivery_customer(d.id))
            )
        )
    );

-- Uploads only while the vendor's delivery is in progress. Evidence can't be
-- replaced or deleted afterwards (no UPDATE or DELETE policy).
DROP POLICY IF EXISTS "Vendors upload evidence during their delivery" ON storage.objects;
CREATE POLICY "Vendors upload evidence during their delivery"
    ON storage.objects FOR INSERT
    TO authenticated
    WITH CHECK (
        bucket_id = 'delivery-evidence'
        AND EXISTS (
            SELECT 1 FROM public.deliveries d
            WHERE d.id::TEXT = (storage.foldername(name))[1]
              AND d.status = 'in_progress'
              AND public.is_active_vendor_owner(d.vendor_id)
        )
    );

-- ------------------------------------------------------------------------------
-- 9. Realtime: customers follow the driver and the checkpoints live
-- ------------------------------------------------------------------------------
DO $$
DECLARE
    v_table TEXT;
BEGIN
    IF EXISTS (SELECT 1 FROM pg_publication WHERE pubname = 'supabase_realtime') THEN
        FOREACH v_table IN ARRAY ARRAY['deliveries', 'delivery_checkpoints', 'delivery_driver_locations']
        LOOP
            IF NOT EXISTS (
                SELECT 1 FROM pg_publication_tables
                WHERE pubname = 'supabase_realtime'
                  AND schemaname = 'public'
                  AND tablename = v_table
            ) THEN
                EXECUTE format('ALTER PUBLICATION supabase_realtime ADD TABLE public.%I', v_table);
            END IF;
        END LOOP;
    END IF;
END $$;

-- ------------------------------------------------------------------------------
-- 10. Schedule
-- ------------------------------------------------------------------------------
DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'prepare-deliveries-for-closed-menus') THEN
        PERFORM cron.unschedule('prepare-deliveries-for-closed-menus');
    END IF;
END $$;

SELECT cron.schedule(
    'prepare-deliveries-for-closed-menus',
    '* * * * *',
    'SELECT public.prepare_deliveries_for_closed_menus();'
);

COMMIT;
