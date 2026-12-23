-- ==============================================================================
-- Vouchers replace refunds.
--
-- Cancelling a confirmed order, or a payment that arrives too late to confirm
-- its order, gives the customer a voucher for the amount, usable only for
-- future orders from the same vendor. The money stays with the platform:
-- cancelled orders are not paid out to the vendor, and a later order paid
-- with the voucher is paid out in full as usual.
--
-- Refunds are no longer used, so the refunds table, its status type,
-- admin_update_refund() and the refund notification trigger are removed.
-- ==============================================================================
BEGIN;

-- ------------------------------------------------------------------------------
-- 1. TABLE: vouchers (one per cancelled order)
-- balance is what is left to spend; it starts at amount.
-- ------------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.vouchers (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    customer_id UUID NOT NULL REFERENCES public.customers(id) ON DELETE RESTRICT,
    vendor_id UUID NOT NULL REFERENCES public.vendors(id) ON DELETE RESTRICT,
    source_order_id UUID NOT NULL UNIQUE REFERENCES public.orders(id) ON DELETE RESTRICT,
    amount NUMERIC(10, 2) NOT NULL CHECK (amount > 0),
    balance NUMERIC(10, 2) NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),

    CONSTRAINT voucher_balance_range CHECK (balance >= 0 AND balance <= amount)
);

CREATE INDEX IF NOT EXISTS idx_vouchers_customer_vendor
    ON public.vouchers(customer_id, vendor_id)
    WHERE balance > 0;
CREATE INDEX IF NOT EXISTS idx_vouchers_vendor ON public.vouchers(vendor_id);

DROP TRIGGER IF EXISTS trigger_vouchers_updated_at ON public.vouchers;
CREATE TRIGGER trigger_vouchers_updated_at
    BEFORE UPDATE ON public.vouchers
    FOR EACH ROW EXECUTE FUNCTION public.handle_updated_at();

-- ------------------------------------------------------------------------------
-- 2. RLS: customers see their own vouchers, vendors see vouchers for their
-- shop, admins see all. Vouchers are only written by cancel_order().
-- ------------------------------------------------------------------------------
ALTER TABLE public.vouchers ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "View vouchers" ON public.vouchers;
CREATE POLICY "View vouchers"
    ON public.vouchers FOR SELECT TO authenticated
    USING (
        customer_id = public.current_customer_id()
        OR public.is_admin()
        OR EXISTS (
            SELECT 1 FROM public.vendors v
            WHERE v.id = vouchers.vendor_id AND v.user_id = auth.uid()
        )
    );

GRANT SELECT ON public.vouchers TO authenticated;

-- ------------------------------------------------------------------------------
-- 3. HELPER: give_order_voucher (one voucher per order; a second amount for
-- the same order is added to it)
-- ------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.give_order_voucher(
    p_order public.orders,
    p_amount NUMERIC
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
    IF p_amount IS NULL OR p_amount <= 0 THEN
        RETURN;
    END IF;

    INSERT INTO public.vouchers (customer_id, vendor_id, source_order_id, amount, balance)
    VALUES (p_order.customer_id, p_order.vendor_id, p_order.id, p_amount, p_amount)
    ON CONFLICT (source_order_id) DO UPDATE
    SET amount = public.vouchers.amount + EXCLUDED.amount,
        balance = public.vouchers.balance + EXCLUDED.balance;
END;
$$;

REVOKE ALL ON FUNCTION public.give_order_voucher(public.orders, NUMERIC) FROM PUBLIC, anon, authenticated;

-- ------------------------------------------------------------------------------
-- 4. RPC: cancel_order (customer cancels while the menu is still open)
-- Same checks as before; a voucher replaces the refund.
-- ------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.cancel_order(
    p_order_id UUID,
    p_reason TEXT DEFAULT NULL
)
RETURNS public.orders
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_order public.orders;
BEGIN
    SELECT * INTO v_order FROM public.orders
    WHERE id = p_order_id AND customer_id = public.current_customer_id()
    FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Order not found.' USING ERRCODE = 'P0002';
    END IF;

    IF v_order.status <> 'confirmed' THEN
        RAISE EXCEPTION 'Only confirmed orders can be cancelled.' USING ERRCODE = '22023';
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM public.menus m
        WHERE m.id = v_order.menu_id AND now() < m.order_closing_at
    ) THEN
        RAISE EXCEPTION 'This menu has closed, so the order can no longer be cancelled.'
            USING ERRCODE = '22023';
    END IF;

    UPDATE public.orders
    SET status = 'cancelled',
        cancelled_at = now(),
        cancellation_reason = NULLIF(trim(p_reason), '')
    WHERE id = v_order.id
    RETURNING * INTO v_order;

    PERFORM public.give_order_voucher(v_order, v_order.total_amount);

    RETURN v_order;
END;
$$;

REVOKE ALL ON FUNCTION public.cancel_order(UUID, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.cancel_order(UUID, TEXT) TO authenticated;

-- ------------------------------------------------------------------------------
-- 5. RPC: complete_payment (Xendit result; server only)
-- Same as before, except a payment that can't confirm its order gives a
-- voucher instead of a refund.
-- ------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.complete_payment(
    p_payment_id UUID,
    p_succeeded BOOLEAN,
    p_provider TEXT DEFAULT NULL,
    p_provider_reference TEXT DEFAULT NULL,
    p_failure_reason TEXT DEFAULT NULL
)
RETURNS public.orders
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_payment public.payments;
    v_order public.orders;
    v_closing_at TIMESTAMPTZ;
BEGIN
    SELECT * INTO v_payment FROM public.payments WHERE id = p_payment_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Payment not found.' USING ERRCODE = 'P0002';
    END IF;

    SELECT * INTO v_order FROM public.orders WHERE id = v_payment.order_id FOR UPDATE;

    -- Already processed (e.g. repeated gateway callback): nothing to do.
    IF v_payment.status <> 'pending' THEN
        RETURN v_order;
    END IF;

    IF NOT p_succeeded THEN
        UPDATE public.payments
        SET status = 'failed',
            provider = p_provider,
            provider_reference = p_provider_reference,
            failure_reason = p_failure_reason
        WHERE id = v_payment.id;
        RETURN v_order;
    END IF;

    UPDATE public.payments
    SET status = 'succeeded',
        provider = p_provider,
        provider_reference = p_provider_reference,
        paid_at = now()
    WHERE id = v_payment.id
    RETURNING * INTO v_payment;

    SELECT order_closing_at INTO v_closing_at FROM public.menus WHERE id = v_order.menu_id;

    IF v_order.status IN ('pending_payment', 'expired') AND now() < v_closing_at THEN
        UPDATE public.orders
        SET status = 'confirmed', confirmed_at = now()
        WHERE id = v_order.id
        RETURNING * INTO v_order;
    ELSE
        -- Too late to confirm (menu closed, order cancelled) or a second
        -- payment for the same order: a voucher instead of a refund.
        PERFORM public.give_order_voucher(v_order, v_payment.amount);
    END IF;

    RETURN v_order;
END;
$$;

REVOKE ALL ON FUNCTION public.complete_payment(UUID, BOOLEAN, TEXT, TEXT, TEXT) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.complete_payment(UUID, BOOLEAN, TEXT, TEXT, TEXT) TO service_role;

-- ------------------------------------------------------------------------------
-- 6. Remove refunds (no rows exist; nothing else uses them)
-- ------------------------------------------------------------------------------
DROP TRIGGER IF EXISTS trigger_notify_refund_succeeded ON public.refunds;
DROP FUNCTION IF EXISTS public.notify_refund_succeeded();
DROP FUNCTION IF EXISTS public.admin_update_refund(UUID, public.refund_status, TEXT);
DROP TABLE IF EXISTS public.refunds;
DROP TYPE IF EXISTS public.refund_status;

COMMIT;
