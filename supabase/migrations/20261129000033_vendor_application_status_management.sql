-- ==============================================================================
-- W2E-38: Vendor application status management.
--
--  1. Pending and rejected vendors may sign in to see their application
--     status and resubmit; suspended vendors are blocked with the reason.
--  2. Vendor menu and food management is limited to approved, active vendors.
--  3. Every status change is recorded in vendor_status_events.
--  4. Rejected vendors replace rejected documents and resubmit.
--  5. Administrators suspend and reactivate approved vendors.
--
-- Safe to re-run.
-- ==============================================================================

-- ------------------------------------------------------------------------------
-- Suspension reason (an approved vendor with is_active = false is suspended)
-- ------------------------------------------------------------------------------
ALTER TABLE public.vendors
    ADD COLUMN IF NOT EXISTS suspension_reason text;

-- ------------------------------------------------------------------------------
-- 1. Sign-in: only suspended vendors are refused a session.
-- ------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.enforce_vendor_approval_for_auth(input_event jsonb)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
    v_user_id uuid := NULLIF(input_event->'claims'->>'sub', '')::uuid;
    v_role text;
    v_status public.vendor_status;
    v_is_active boolean;
    v_reason text;
BEGIN
    SELECT p.role::text INTO v_role
    FROM public.profiles p
    WHERE p.id = v_user_id;

    IF v_role = 'vendor' THEN
        SELECT v.status, v.is_active, v.suspension_reason
        INTO v_status, v_is_active, v_reason
        FROM public.vendors v
        WHERE v.user_id = v_user_id;

        -- Pending and rejected vendors sign in to a status screen; the app
        -- and the policies below keep them out of vendor features.
        IF FOUND AND v_status = 'approved'::public.vendor_status
                 AND NOT v_is_active THEN
            RETURN pg_catalog.jsonb_build_object(
                'error', pg_catalog.jsonb_build_object(
                    'http_code', 403,
                    'message', 'Your vendor account is suspended'
                        || COALESCE(': ' || v_reason, '')
                        || '. Please contact What2Eat for assistance.'
                )
            );
        END IF;
    END IF;

    RETURN input_event;
END;
$$;

REVOKE ALL ON FUNCTION public.enforce_vendor_approval_for_auth(jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.enforce_vendor_approval_for_auth(jsonb) TO supabase_auth_admin;

-- ------------------------------------------------------------------------------
-- 2. Menu and food management requires an approved, active vendor.
-- ------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.is_active_vendor_owner(p_vendor_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
    SELECT EXISTS (
        SELECT 1 FROM public.vendors v
        WHERE v.id = p_vendor_id
          AND v.user_id = auth.uid()
          AND v.status = 'approved'::public.vendor_status
          AND v.is_active
    );
$$;

REVOKE ALL ON FUNCTION public.is_active_vendor_owner(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.is_active_vendor_owner(uuid) TO authenticated;

DROP POLICY IF EXISTS "Vendors manage own food categories" ON public.food_categories;
CREATE POLICY "Vendors manage own food categories"
    ON public.food_categories FOR ALL TO authenticated
    USING (public.is_active_vendor_owner(vendor_id))
    WITH CHECK (public.is_active_vendor_owner(vendor_id));

DROP POLICY IF EXISTS "Vendors manage own food items" ON public.food_items;
CREATE POLICY "Vendors manage own food items"
    ON public.food_items FOR ALL TO authenticated
    USING (public.is_active_vendor_owner(vendor_id))
    WITH CHECK (public.is_active_vendor_owner(vendor_id));

DROP POLICY IF EXISTS "Vendors manage own customization groups" ON public.food_customization_groups;
CREATE POLICY "Vendors manage own customization groups"
    ON public.food_customization_groups FOR ALL TO authenticated
    USING (EXISTS (
        SELECT 1 FROM public.food_items fi
        WHERE fi.id = food_customization_groups.food_item_id
          AND public.is_active_vendor_owner(fi.vendor_id)
    ))
    WITH CHECK (EXISTS (
        SELECT 1 FROM public.food_items fi
        WHERE fi.id = food_customization_groups.food_item_id
          AND public.is_active_vendor_owner(fi.vendor_id)
    ));

DROP POLICY IF EXISTS "Vendors manage own customization options" ON public.food_customization_options;
CREATE POLICY "Vendors manage own customization options"
    ON public.food_customization_options FOR ALL TO authenticated
    USING (EXISTS (
        SELECT 1 FROM public.food_customization_groups g
        JOIN public.food_items fi ON fi.id = g.food_item_id
        WHERE g.id = food_customization_options.group_id
          AND public.is_active_vendor_owner(fi.vendor_id)
    ))
    WITH CHECK (EXISTS (
        SELECT 1 FROM public.food_customization_groups g
        JOIN public.food_items fi ON fi.id = g.food_item_id
        WHERE g.id = food_customization_options.group_id
          AND public.is_active_vendor_owner(fi.vendor_id)
    ));

DROP POLICY IF EXISTS "Vendors manage own menus" ON public.menus;
CREATE POLICY "Vendors manage own menus"
    ON public.menus FOR ALL TO authenticated
    USING (public.is_active_vendor_owner(vendor_id))
    WITH CHECK (public.is_active_vendor_owner(vendor_id));

DROP POLICY IF EXISTS "Vendors manage own menu items" ON public.menu_items;
CREATE POLICY "Vendors manage own menu items"
    ON public.menu_items FOR ALL TO authenticated
    USING (EXISTS (
        SELECT 1 FROM public.menus m
        WHERE m.id = menu_items.menu_id
          AND public.is_active_vendor_owner(m.vendor_id)
    ))
    WITH CHECK (EXISTS (
        SELECT 1 FROM public.menus m
        WHERE m.id = menu_items.menu_id
          AND public.is_active_vendor_owner(m.vendor_id)
    ));

-- ------------------------------------------------------------------------------
-- 3. Status history, written by a trigger on every status change.
-- ------------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.vendor_status_events (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    vendor_id uuid NOT NULL REFERENCES public.vendors(id) ON DELETE CASCADE,
    event text NOT NULL CHECK (event IN (
        'submitted', 'approved', 'rejected', 'resubmitted',
        'suspended', 'reactivated'
    )),
    note text,
    actor_id uuid REFERENCES public.profiles(id) ON DELETE SET NULL,
    created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_vendor_status_events_vendor
    ON public.vendor_status_events(vendor_id, created_at);

ALTER TABLE public.vendor_status_events ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Vendors and admins can view status history" ON public.vendor_status_events;
CREATE POLICY "Vendors and admins can view status history"
    ON public.vendor_status_events FOR SELECT TO authenticated
    USING (
        public.is_admin()
        OR EXISTS (
            SELECT 1 FROM public.vendors v
            WHERE v.id = vendor_status_events.vendor_id
              AND v.user_id = auth.uid()
        )
    );

-- Rows are only written by the trigger below; clients can read, not write.
REVOKE ALL ON public.vendor_status_events FROM anon, authenticated;
GRANT SELECT ON public.vendor_status_events TO authenticated;

CREATE OR REPLACE FUNCTION public.log_vendor_status_event()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
    v_event text;
    v_note text;
BEGIN
    IF TG_OP = 'INSERT' THEN
        v_event := 'submitted';
    ELSIF NEW.status IS DISTINCT FROM OLD.status THEN
        v_event := CASE NEW.status
            WHEN 'pending'::public.vendor_status THEN 'resubmitted'
            WHEN 'approved'::public.vendor_status THEN 'approved'
            ELSE 'rejected'
        END;
        IF NEW.status = 'rejected'::public.vendor_status THEN
            v_note := NEW.rejection_reason;
        END IF;
    ELSIF NEW.status = 'approved'::public.vendor_status
          AND NEW.is_active IS DISTINCT FROM OLD.is_active THEN
        v_event := CASE WHEN NEW.is_active THEN 'reactivated' ELSE 'suspended' END;
        IF NOT NEW.is_active THEN
            v_note := NEW.suspension_reason;
        END IF;
    ELSE
        RETURN NEW;
    END IF;

    INSERT INTO public.vendor_status_events (vendor_id, event, note, actor_id)
    VALUES (NEW.id, v_event, v_note, auth.uid());
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trigger_log_vendor_status ON public.vendors;
CREATE TRIGGER trigger_log_vendor_status
    AFTER INSERT OR UPDATE OF status, is_active ON public.vendors
    FOR EACH ROW EXECUTE FUNCTION public.log_vendor_status_event();

-- Backfill history for applications that existed before this migration.
INSERT INTO public.vendor_status_events (vendor_id, event, created_at)
SELECT v.id, 'submitted', v.submitted_at
FROM public.vendors v
WHERE NOT EXISTS (
    SELECT 1 FROM public.vendor_status_events e WHERE e.vendor_id = v.id
);

INSERT INTO public.vendor_status_events (vendor_id, event, note, created_at)
SELECT v.id, v.status::text,
       CASE WHEN v.status = 'rejected'::public.vendor_status
            THEN v.rejection_reason END,
       COALESCE(v.reviewed_at, v.submitted_at)
FROM public.vendors v
WHERE v.status <> 'pending'::public.vendor_status
  AND NOT EXISTS (
      SELECT 1 FROM public.vendor_status_events e
      WHERE e.vendor_id = v.id AND e.event <> 'submitted'
  );

-- ------------------------------------------------------------------------------
-- 4. Rejected vendors replace rejected documents, then resubmit.
-- ------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.replace_vendor_document(
    p_document_id uuid,
    p_file_path text
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
    IF p_file_path IS NULL
       OR pg_catalog.split_part(p_file_path, '/', 1) <> auth.uid()::text
       OR NOT EXISTS (
           SELECT 1 FROM storage.objects o
           WHERE o.bucket_id = 'vendor-documents' AND o.name = p_file_path
       ) THEN
        RAISE EXCEPTION 'Upload the replacement file before submitting it'
            USING ERRCODE = '22023';
    END IF;

    UPDATE public.vendor_documents d
    SET file_url = p_file_path,
        verification_status = 'pending'::public.verification_status,
        review_note = NULL,
        reviewed_at = NULL,
        uploaded_at = pg_catalog.now()
    FROM public.vendors v
    WHERE d.id = p_document_id
      AND v.id = d.vendor_id
      AND v.user_id = auth.uid()
      AND v.status = 'rejected'::public.vendor_status
      AND d.verification_status = 'rejected'::public.verification_status;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Only rejected documents of a rejected application can be replaced'
            USING ERRCODE = 'P0002';
    END IF;
END;
$$;

REVOKE ALL ON FUNCTION public.replace_vendor_document(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.replace_vendor_document(uuid, text) TO authenticated;

CREATE OR REPLACE FUNCTION public.resubmit_vendor_application(
    p_business_name text,
    p_business_description text,
    p_business_contact_number text,
    p_business_address text
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
    v_vendor_id uuid;
BEGIN
    SELECT v.id INTO v_vendor_id
    FROM public.vendors v
    WHERE v.user_id = auth.uid()
      AND v.status = 'rejected'::public.vendor_status;

    IF v_vendor_id IS NULL THEN
        RAISE EXCEPTION 'There is no rejected application to resubmit'
            USING ERRCODE = 'P0002';
    END IF;

    IF EXISTS (
        SELECT 1 FROM public.vendor_documents d
        WHERE d.vendor_id = v_vendor_id
          AND d.verification_status = 'rejected'::public.verification_status
    ) THEN
        RAISE EXCEPTION 'Replace every rejected document before resubmitting'
            USING ERRCODE = '22023';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM pg_catalog.unnest(ARRAY['ic_front', 'ic_back', 'selfie', 'typhoid', 'kitchen']) AS t(doc_type)
        WHERE NOT EXISTS (
            SELECT 1 FROM public.vendor_documents d
            WHERE d.vendor_id = v_vendor_id
              AND d.document_type::text = t.doc_type
        )
    ) THEN
        RAISE EXCEPTION 'A required document is missing from this application'
            USING ERRCODE = '22023';
    END IF;

    IF pg_catalog.btrim(COALESCE(p_business_contact_number, '')) = '' THEN
        RAISE EXCEPTION 'Enter a business contact number'
            USING ERRCODE = '22023';
    END IF;

    -- The table's CHECK constraints validate the remaining fields.
    UPDATE public.vendors
    SET business_name = pg_catalog.btrim(p_business_name),
        business_description = pg_catalog.btrim(p_business_description),
        business_contact_number = pg_catalog.btrim(p_business_contact_number),
        business_address = pg_catalog.btrim(p_business_address),
        status = 'pending'::public.vendor_status,
        rejection_reason = NULL,
        reviewed_at = NULL,
        submitted_at = pg_catalog.now()
    WHERE id = v_vendor_id;
END;
$$;

REVOKE ALL ON FUNCTION public.resubmit_vendor_application(text, text, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.resubmit_vendor_application(text, text, text, text) TO authenticated;

-- ------------------------------------------------------------------------------
-- 5. Administrators suspend and reactivate approved vendors.
-- ------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.set_vendor_suspension(
    p_vendor_id uuid,
    p_suspend boolean,
    p_reason text DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
    v_reason text := NULLIF(pg_catalog.btrim(p_reason), '');
BEGIN
    IF NOT public.is_admin() THEN
        RAISE EXCEPTION 'Only administrators can suspend vendors'
            USING ERRCODE = '42501';
    END IF;

    IF p_suspend AND v_reason IS NULL THEN
        RAISE EXCEPTION 'A reason is required when suspending a vendor'
            USING ERRCODE = '22023';
    END IF;

    IF pg_catalog.char_length(v_reason) > 300 THEN
        RAISE EXCEPTION 'The reason must be 300 characters or fewer'
            USING ERRCODE = '22023';
    END IF;

    UPDATE public.vendors
    SET is_active = NOT p_suspend,
        suspension_reason = CASE WHEN p_suspend THEN v_reason ELSE NULL END
    WHERE id = p_vendor_id
      AND status = 'approved'::public.vendor_status
      AND is_active = p_suspend;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Vendor is not an approved vendor in that state'
            USING ERRCODE = 'P0002';
    END IF;
END;
$$;

REVOKE ALL ON FUNCTION public.set_vendor_suspension(uuid, boolean, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.set_vendor_suspension(uuid, boolean, text) TO authenticated;
