-- ==============================================================================
-- Active menus: more can change while ordering is open.
--
-- While ordering is open, a vendor can now change the closing time (later,
-- earlier, or now) and the delivery times, as well as item availability.
-- The opening time, date, meal session and the menu's food items stay fixed.
-- Ordering must still close before delivery starts, and nothing changes once
-- ordering has closed (see 20261223000048).
-- ==============================================================================
BEGIN;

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
        -- Active: the opening time is fixed (it has passed).
        IF NEW.order_opening_at IS DISTINCT FROM OLD.order_opening_at THEN
            RAISE EXCEPTION 'Ordering has already opened, so the opening time can''t be changed.'
                USING ERRCODE = '22023';
        END IF;

        -- A closing time in the past means ending ordering now.
        IF NEW.order_closing_at < now() THEN
            NEW.order_closing_at := now();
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

COMMIT;
