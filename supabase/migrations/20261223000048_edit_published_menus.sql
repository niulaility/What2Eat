-- ==============================================================================
-- Editing published menus.
--
-- A published menu never changes its date or meal session, and can't go back
-- to being a draft. Otherwise:
--   - Not open yet (before ordering opens): everything else can change,
--     including adding and removing food items.
--   - Active (ordering open): only item availability (sold out / available),
--     extending the closing time, or ending ordering now.
--   - Closed: nothing can change.
-- Drafts can still change anything.
-- ==============================================================================
BEGIN;

-- ------------------------------------------------------------------------------
-- 1. TRIGGER: what may change on a published menu
-- ------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.guard_published_menu_update()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = public
AS $$
DECLARE
    v_schedule_changed BOOLEAN;
    v_delivery_starts TIMESTAMPTZ;
BEGIN
    IF NOT OLD.is_published THEN
        RETURN NEW;
    END IF;

    IF NOT NEW.is_published THEN
        RAISE EXCEPTION 'A published menu can''t be turned back into a draft.'
            USING ERRCODE = '22023';
    END IF;

    IF NEW.vendor_id IS DISTINCT FROM OLD.vendor_id
       OR NEW.menu_date IS DISTINCT FROM OLD.menu_date
       OR NEW.meal_session IS DISTINCT FROM OLD.meal_session THEN
        RAISE EXCEPTION 'The date and meal session of a published menu can''t be changed.'
            USING ERRCODE = '22023';
    END IF;

    v_schedule_changed :=
        NEW.order_opening_at IS DISTINCT FROM OLD.order_opening_at
        OR NEW.order_closing_at IS DISTINCT FROM OLD.order_closing_at
        OR NEW.delivery_start_time IS DISTINCT FROM OLD.delivery_start_time
        OR NEW.delivery_end_time IS DISTINCT FROM OLD.delivery_end_time;
    IF NOT v_schedule_changed THEN
        RETURN NEW;
    END IF;

    IF now() >= OLD.order_closing_at THEN
        RAISE EXCEPTION 'Ordering for this menu has closed, so it can no longer be changed.'
            USING ERRCODE = '22023';
    END IF;

    IF now() >= OLD.order_opening_at THEN
        -- Active: only the closing time.
        IF NEW.order_opening_at IS DISTINCT FROM OLD.order_opening_at
           OR NEW.delivery_start_time IS DISTINCT FROM OLD.delivery_start_time
           OR NEW.delivery_end_time IS DISTINCT FROM OLD.delivery_end_time THEN
            RAISE EXCEPTION 'While ordering is open, only the closing time can be changed.'
                USING ERRCODE = '22023';
        END IF;

        IF NEW.order_closing_at < OLD.order_closing_at THEN
            -- Closing earlier means ending ordering now.
            IF NEW.order_closing_at > now() THEN
                RAISE EXCEPTION 'The closing time can only be extended. To close early, end ordering now.'
                    USING ERRCODE = '22023';
            END IF;
            NEW.order_closing_at := now();
            RETURN NEW;
        END IF;
    END IF;

    -- Ordering must still close before delivery starts (Malaysia time).
    v_delivery_starts :=
        (NEW.menu_date + NEW.delivery_start_time) AT TIME ZONE 'Asia/Kuala_Lumpur';
    IF NEW.order_closing_at > v_delivery_starts THEN
        RAISE EXCEPTION 'Close ordering before the delivery window starts.'
            USING ERRCODE = '22023';
    END IF;

    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trigger_guard_published_menu_update ON public.menus;
CREATE TRIGGER trigger_guard_published_menu_update
    BEFORE UPDATE ON public.menus
    FOR EACH ROW EXECUTE FUNCTION public.guard_published_menu_update();

-- ------------------------------------------------------------------------------
-- 2. RLS on menu_items (replaces the draft-only rules)
-- Add / remove items: drafts, or published menus not open yet.
-- Change availability: drafts, or published menus until ordering closes.
-- ------------------------------------------------------------------------------
DROP POLICY IF EXISTS "Menu item inserts require matching vendor and draft" ON public.menu_items;
DROP POLICY IF EXISTS "Menu item updates require matching vendor and draft" ON public.menu_items;
DROP POLICY IF EXISTS "Menu item deletes require draft" ON public.menu_items;

CREATE POLICY "Menu item inserts require matching vendor and editable menu"
    ON public.menu_items AS RESTRICTIVE FOR INSERT TO authenticated
    WITH CHECK (EXISTS (
        SELECT 1 FROM public.menus m
        JOIN public.food_items f ON f.vendor_id = m.vendor_id
        WHERE m.id = menu_items.menu_id
          AND f.id = menu_items.food_item_id
          AND (NOT m.is_published OR now() < m.order_opening_at)
    ));

CREATE POLICY "Menu item updates require matching vendor and open menu"
    ON public.menu_items AS RESTRICTIVE FOR UPDATE TO authenticated
    USING (EXISTS (
        SELECT 1 FROM public.menus m
        WHERE m.id = menu_items.menu_id
          AND (NOT m.is_published OR now() < m.order_closing_at)
    ))
    WITH CHECK (EXISTS (
        SELECT 1 FROM public.menus m
        JOIN public.food_items f ON f.vendor_id = m.vendor_id
        WHERE m.id = menu_items.menu_id
          AND f.id = menu_items.food_item_id
          AND (NOT m.is_published OR now() < m.order_closing_at)
    ));

CREATE POLICY "Menu item deletes require editable menu"
    ON public.menu_items AS RESTRICTIVE FOR DELETE TO authenticated
    USING (EXISTS (
        SELECT 1 FROM public.menus m
        WHERE m.id = menu_items.menu_id
          AND (NOT m.is_published OR now() < m.order_opening_at)
    ));

-- ------------------------------------------------------------------------------
-- 3. TRIGGER: a published menu's item can only change its availability
-- (not which menu or food it belongs to)
-- ------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.guard_published_menu_item_update()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = public
AS $$
BEGIN
    IF (NEW.menu_id IS DISTINCT FROM OLD.menu_id
        OR NEW.food_item_id IS DISTINCT FROM OLD.food_item_id)
       AND EXISTS (
           SELECT 1 FROM public.menus m
           WHERE m.id IN (OLD.menu_id, NEW.menu_id) AND m.is_published
       ) THEN
        RAISE EXCEPTION 'Only the availability of a published menu''s items can be changed.'
            USING ERRCODE = '22023';
    END IF;
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trigger_guard_published_menu_item_update ON public.menu_items;
CREATE TRIGGER trigger_guard_published_menu_item_update
    BEFORE UPDATE ON public.menu_items
    FOR EACH ROW EXECUTE FUNCTION public.guard_published_menu_item_update();

COMMIT;
