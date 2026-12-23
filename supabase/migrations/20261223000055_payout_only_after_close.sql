-- ==============================================================================
-- Payouts only for menus that have really closed
-- ==============================================================================
-- A payout is created once a menu's ordering closes. Two safeguards make sure
-- the money sent always matches the menu's final orders:
--
-- 1. A menu that already has a payout can't have its schedule changed, so a
--    closed and paid-out menu can never be reopened for more orders.
-- 2. Just before a payout is sent, it is checked again: its menu must still
--    be closed, and the order count and amounts are recalculated from the
--    menu's confirmed orders. A payout whose menu is open again waits.
-- ==============================================================================

BEGIN;

-- ------------------------------------------------------------------------------
-- 1. No schedule changes once a payout exists
-- ------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.guard_paid_out_menu_update()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
    IF (NEW.order_opening_at IS DISTINCT FROM OLD.order_opening_at
        OR NEW.order_closing_at IS DISTINCT FROM OLD.order_closing_at
        OR NEW.delivery_start_time IS DISTINCT FROM OLD.delivery_start_time
        OR NEW.delivery_end_time IS DISTINCT FROM OLD.delivery_end_time)
       AND EXISTS (SELECT 1 FROM public.payouts p WHERE p.menu_id = OLD.id) THEN
        RAISE EXCEPTION 'This menu has closed and been paid out, so it can no longer be changed.'
            USING ERRCODE = '22023';
    END IF;
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trigger_guard_paid_out_menu_update ON public.menus;
CREATE TRIGGER trigger_guard_paid_out_menu_update
    BEFORE UPDATE ON public.menus
    FOR EACH ROW
    EXECUTE FUNCTION public.guard_paid_out_menu_update();

-- ------------------------------------------------------------------------------
-- 2. Check again just before sending
-- ------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.claim_payouts_to_send(p_limit INT DEFAULT 20)
RETURNS SETOF public.payouts
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
    -- Payouts created before the vendor added a bank account take it now.
    UPDATE public.payouts p
    SET bank_name = b.bank_name,
        bank_code = b.bank_code,
        account_type = b.account_type,
        account_holder_name = b.account_holder_name,
        account_number = b.account_number
    FROM public.vendor_bank_accounts b
    WHERE b.vendor_id = p.vendor_id
      AND p.status = 'processing'
      AND p.sent_at IS NULL
      AND (p.account_number IS NULL OR p.bank_code IS NULL);

    -- Amounts from the menu's final confirmed orders (closed menus only).
    UPDATE public.payouts p
    SET order_count = t.order_count,
        gross_amount = t.gross,
        net_amount = t.gross - p.platform_fee
    FROM (
        SELECT p2.id,
               count(o.id)::INT AS order_count,
               coalesce(sum(o.total_amount + o.voucher_amount), 0) AS gross
        FROM public.payouts p2
        JOIN public.menus m ON m.id = p2.menu_id
        LEFT JOIN public.orders o ON o.menu_id = m.id AND o.status = 'confirmed'
        WHERE p2.status = 'processing'
          AND p2.sent_at IS NULL
          AND m.order_closing_at <= now()
        GROUP BY p2.id
    ) t
    WHERE p.id = t.id
      AND (p.order_count <> t.order_count OR p.gross_amount <> t.gross)
      AND t.gross >= p.platform_fee;

    -- Below Xendit's minimum: settle by hand.
    UPDATE public.payouts p
    SET status = 'failed',
        failure_reason = 'Below the RM 1.00 minimum payout. Settle this payout manually.'
    FROM public.menus m
    WHERE m.id = p.menu_id
      AND m.order_closing_at <= now()
      AND p.status = 'processing'
      AND p.sent_at IS NULL
      AND p.net_amount < 1.00;

    RETURN QUERY
    WITH due AS (
        SELECT p.id
        FROM public.payouts p
        JOIN public.menus m ON m.id = p.menu_id
        WHERE p.status = 'processing'
          AND p.sent_at IS NULL
          AND p.account_number IS NOT NULL
          AND p.bank_code IS NOT NULL
          AND m.order_closing_at <= now()
        ORDER BY p.created_at
        LIMIT greatest(p_limit, 1)
        FOR UPDATE OF p SKIP LOCKED
    )
    UPDATE public.payouts p
    SET sent_at = now()
    FROM due
    WHERE p.id = due.id
    RETURNING p.*;
END;
$$;

REVOKE ALL ON FUNCTION public.claim_payouts_to_send(INT) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.claim_payouts_to_send(INT) TO service_role;

COMMIT;
