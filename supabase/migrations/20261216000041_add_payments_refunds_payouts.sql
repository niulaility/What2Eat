-- ==============================================================================
-- What2Eat Migration 41: Payments, Refunds, Vendor Bank Accounts & Payouts
-- Supports:
--   - Customer: pay for a pending order, cancel a confirmed order while the
--     menu is open (creates a full refund)
--   - Vendor: manage payout bank account, view own payouts
--   - Admin: monitor payments and payouts, mark refunds / payouts as done
--   - Scheduled: expire unpaid orders, create payouts for closed menus
-- ==============================================================================

BEGIN;

-- ------------------------------------------------------------------------------
-- 1. ENUMS
-- ------------------------------------------------------------------------------
DO $$ BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_type WHERE typname = 'payment_method') THEN
        CREATE TYPE public.payment_method AS ENUM ('online_banking', 'card', 'ewallet');
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_type WHERE typname = 'payment_status') THEN
        CREATE TYPE public.payment_status AS ENUM ('pending', 'succeeded', 'failed');
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_type WHERE typname = 'refund_status') THEN
        CREATE TYPE public.refund_status AS ENUM ('processing', 'succeeded', 'failed');
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_type WHERE typname = 'payout_status') THEN
        CREATE TYPE public.payout_status AS ENUM ('processing', 'completed', 'failed');
    END IF;
END $$;

-- ------------------------------------------------------------------------------
-- 2. TABLE: payments (One row per payment attempt)
-- ------------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.payments (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    order_id UUID NOT NULL REFERENCES public.orders(id) ON DELETE RESTRICT,
    amount NUMERIC(10, 2) NOT NULL CHECK (amount >= 0),
    method public.payment_method NOT NULL,
    status public.payment_status NOT NULL DEFAULT 'pending',
    provider TEXT,
    provider_reference TEXT,
    failure_reason TEXT,
    paid_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),

    CONSTRAINT payment_succeeded_has_time CHECK (status <> 'succeeded' OR paid_at IS NOT NULL)
);

CREATE INDEX IF NOT EXISTS idx_payments_order ON public.payments(order_id);
CREATE INDEX IF NOT EXISTS idx_payments_created ON public.payments(created_at DESC);
CREATE UNIQUE INDEX IF NOT EXISTS unique_succeeded_payment_per_order
    ON public.payments(order_id) WHERE status = 'succeeded';

-- ------------------------------------------------------------------------------
-- 3. TABLE: refunds (At most one full refund per order)
-- ------------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.refunds (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    order_id UUID NOT NULL UNIQUE REFERENCES public.orders(id) ON DELETE RESTRICT,
    payment_id UUID NOT NULL REFERENCES public.payments(id) ON DELETE RESTRICT,
    amount NUMERIC(10, 2) NOT NULL CHECK (amount >= 0),
    status public.refund_status NOT NULL DEFAULT 'processing',
    provider_reference TEXT,
    requested_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    completed_at TIMESTAMPTZ,

    CONSTRAINT refund_succeeded_has_time CHECK (status <> 'succeeded' OR completed_at IS NOT NULL)
);

CREATE INDEX IF NOT EXISTS idx_refunds_status ON public.refunds(status, requested_at DESC);

-- ------------------------------------------------------------------------------
-- 4. TABLE: vendor_bank_accounts (One payout account per vendor)
-- ------------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.vendor_bank_accounts (
    vendor_id UUID PRIMARY KEY REFERENCES public.vendors(id) ON DELETE CASCADE,
    bank_name TEXT NOT NULL,
    account_holder_name TEXT NOT NULL,
    account_number TEXT NOT NULL,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),

    CONSTRAINT bank_name_not_empty CHECK (char_length(trim(bank_name)) >= 1),
    CONSTRAINT account_holder_not_empty CHECK (char_length(trim(account_holder_name)) >= 1),
    CONSTRAINT account_number_format CHECK (account_number ~ '^[0-9]{6,20}$')
);

-- ------------------------------------------------------------------------------
-- 5. TABLE: payouts (One payout per closed menu)
-- Bank details are copied at payout time.
-- ------------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.payouts (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    vendor_id UUID NOT NULL REFERENCES public.vendors(id) ON DELETE RESTRICT,
    menu_id UUID NOT NULL UNIQUE REFERENCES public.menus(id) ON DELETE RESTRICT,
    order_count INT NOT NULL CHECK (order_count >= 0),
    gross_amount NUMERIC(10, 2) NOT NULL CHECK (gross_amount >= 0),
    platform_fee NUMERIC(10, 2) NOT NULL DEFAULT 0 CHECK (platform_fee >= 0),
    net_amount NUMERIC(10, 2) NOT NULL CHECK (net_amount >= 0),
    status public.payout_status NOT NULL DEFAULT 'processing',
    bank_name TEXT,
    account_holder_name TEXT,
    account_number TEXT,
    reference TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    completed_at TIMESTAMPTZ,

    CONSTRAINT payout_net_matches CHECK (net_amount = gross_amount - platform_fee),
    CONSTRAINT payout_completed_has_bank CHECK (
        status <> 'completed'
        OR (completed_at IS NOT NULL AND account_number IS NOT NULL)
    )
);

CREATE INDEX IF NOT EXISTS idx_payouts_vendor ON public.payouts(vendor_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_payouts_status ON public.payouts(status, created_at DESC);

-- ------------------------------------------------------------------------------
-- 6. TRIGGERS
-- ------------------------------------------------------------------------------
DROP TRIGGER IF EXISTS trigger_vendor_bank_accounts_updated_at ON public.vendor_bank_accounts;
CREATE TRIGGER trigger_vendor_bank_accounts_updated_at
    BEFORE UPDATE ON public.vendor_bank_accounts
    FOR EACH ROW EXECUTE FUNCTION public.handle_updated_at();

-- ------------------------------------------------------------------------------
-- 7. ROW LEVEL SECURITY (RLS) POLICIES
-- Payments, refunds and payouts are never written directly by clients.
-- ------------------------------------------------------------------------------
ALTER TABLE public.payments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.refunds ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.vendor_bank_accounts ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.payouts ENABLE ROW LEVEL SECURITY;

-- Payments: customer sees own, admin sees all
DROP POLICY IF EXISTS "View payments" ON public.payments;
CREATE POLICY "View payments"
    ON public.payments FOR SELECT TO authenticated
    USING (
        public.is_admin()
        OR EXISTS (
            SELECT 1 FROM public.orders o
            WHERE o.id = payments.order_id AND o.customer_id = public.current_customer_id()
        )
    );

-- Refunds: visible to whoever can see the order (customer, vendor, admin)
DROP POLICY IF EXISTS "View refunds" ON public.refunds;
CREATE POLICY "View refunds"
    ON public.refunds FOR SELECT TO authenticated
    USING (EXISTS (SELECT 1 FROM public.orders o WHERE o.id = refunds.order_id));

-- Bank accounts: vendor manages own, admin can view
DROP POLICY IF EXISTS "View vendor bank accounts" ON public.vendor_bank_accounts;
CREATE POLICY "View vendor bank accounts"
    ON public.vendor_bank_accounts FOR SELECT TO authenticated
    USING (
        public.is_admin()
        OR EXISTS (SELECT 1 FROM public.vendors v WHERE v.id = vendor_bank_accounts.vendor_id AND v.user_id = auth.uid())
    );

DROP POLICY IF EXISTS "Vendors manage own bank account" ON public.vendor_bank_accounts;
CREATE POLICY "Vendors manage own bank account"
    ON public.vendor_bank_accounts FOR ALL TO authenticated
    USING (EXISTS (SELECT 1 FROM public.vendors v WHERE v.id = vendor_bank_accounts.vendor_id AND v.user_id = auth.uid()))
    WITH CHECK (EXISTS (SELECT 1 FROM public.vendors v WHERE v.id = vendor_bank_accounts.vendor_id AND v.user_id = auth.uid()));

-- Payouts: vendor sees own, admin sees all
DROP POLICY IF EXISTS "View payouts" ON public.payouts;
CREATE POLICY "View payouts"
    ON public.payouts FOR SELECT TO authenticated
    USING (
        public.is_admin()
        OR EXISTS (SELECT 1 FROM public.vendors v WHERE v.id = payouts.vendor_id AND v.user_id = auth.uid())
    );

-- ------------------------------------------------------------------------------
-- 8. RPC: start_payment (Customer starts paying a pending order)
-- ------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.start_payment(
    p_order_id UUID,
    p_method public.payment_method
)
RETURNS public.payments
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_order public.orders;
    v_payment public.payments;
BEGIN
    SELECT * INTO v_order FROM public.orders
    WHERE id = p_order_id AND customer_id = public.current_customer_id()
    FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Order not found.' USING ERRCODE = 'P0002';
    END IF;

    IF v_order.status <> 'pending_payment' OR v_order.payment_expires_at <= now() THEN
        RAISE EXCEPTION 'This order can no longer be paid. Please place a new order.'
            USING ERRCODE = '22023';
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM public.menus m
        WHERE m.id = v_order.menu_id AND now() < m.order_closing_at
    ) THEN
        RAISE EXCEPTION 'This menu is closed for orders.' USING ERRCODE = '22023';
    END IF;

    INSERT INTO public.payments (order_id, amount, method)
    VALUES (v_order.id, v_order.total_amount, p_method)
    RETURNING * INTO v_payment;

    RETURN v_payment;
END;
$$;

-- ------------------------------------------------------------------------------
-- 9. RPC: complete_payment (Payment gateway result; server only)
-- Success confirms the order. If the order can no longer be confirmed
-- (menu closed or order cancelled), the money is refunded instead.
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
        INSERT INTO public.refunds (order_id, payment_id, amount)
        VALUES (v_order.id, v_payment.id, v_payment.amount)
        ON CONFLICT (order_id) DO NOTHING;
    END IF;

    RETURN v_order;
END;
$$;

-- ------------------------------------------------------------------------------
-- 10. RPC: cancel_order (Customer cancels while the menu is still open)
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
    v_payment public.payments;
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

    SELECT * INTO v_payment FROM public.payments
    WHERE order_id = v_order.id AND status = 'succeeded';

    UPDATE public.orders
    SET status = 'cancelled',
        cancelled_at = now(),
        cancellation_reason = NULLIF(trim(p_reason), '')
    WHERE id = v_order.id
    RETURNING * INTO v_order;

    INSERT INTO public.refunds (order_id, payment_id, amount)
    VALUES (v_order.id, v_payment.id, v_payment.amount);

    RETURN v_order;
END;
$$;

-- ------------------------------------------------------------------------------
-- 11. RPC: admin_update_refund / admin_update_payout
-- processing -> succeeded|completed or failed; failed -> processing (retry)
-- ------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.admin_update_refund(
    p_refund_id UUID,
    p_status public.refund_status,
    p_provider_reference TEXT DEFAULT NULL
)
RETURNS public.refunds
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_refund public.refunds;
BEGIN
    IF NOT public.is_admin() THEN
        RAISE EXCEPTION 'Only admins can update refunds.' USING ERRCODE = '42501';
    END IF;

    SELECT * INTO v_refund FROM public.refunds WHERE id = p_refund_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Refund not found.' USING ERRCODE = 'P0002';
    END IF;

    IF NOT (
        (v_refund.status = 'processing' AND p_status IN ('succeeded', 'failed'))
        OR (v_refund.status = 'failed' AND p_status = 'processing')
    ) THEN
        RAISE EXCEPTION 'Refund cannot change from % to %.', v_refund.status, p_status
            USING ERRCODE = '22023';
    END IF;

    UPDATE public.refunds
    SET status = p_status,
        provider_reference = COALESCE(NULLIF(trim(p_provider_reference), ''), provider_reference),
        completed_at = CASE WHEN p_status = 'succeeded' THEN now() ELSE NULL END
    WHERE id = v_refund.id
    RETURNING * INTO v_refund;

    RETURN v_refund;
END;
$$;

CREATE OR REPLACE FUNCTION public.admin_update_payout(
    p_payout_id UUID,
    p_status public.payout_status,
    p_reference TEXT DEFAULT NULL
)
RETURNS public.payouts
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_payout public.payouts;
    v_bank public.vendor_bank_accounts;
BEGIN
    IF NOT public.is_admin() THEN
        RAISE EXCEPTION 'Only admins can update payouts.' USING ERRCODE = '42501';
    END IF;

    SELECT * INTO v_payout FROM public.payouts WHERE id = p_payout_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Payout not found.' USING ERRCODE = 'P0002';
    END IF;

    IF NOT (
        (v_payout.status = 'processing' AND p_status IN ('completed', 'failed'))
        OR (v_payout.status = 'failed' AND p_status = 'processing')
    ) THEN
        RAISE EXCEPTION 'Payout cannot change from % to %.', v_payout.status, p_status
            USING ERRCODE = '22023';
    END IF;

    -- Vendor had no bank account when the payout was created: copy it now.
    IF p_status = 'completed' AND v_payout.account_number IS NULL THEN
        SELECT * INTO v_bank FROM public.vendor_bank_accounts WHERE vendor_id = v_payout.vendor_id;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'This vendor has not added a payout bank account.' USING ERRCODE = '22023';
        END IF;
        v_payout.bank_name := v_bank.bank_name;
        v_payout.account_holder_name := v_bank.account_holder_name;
        v_payout.account_number := v_bank.account_number;
    END IF;

    UPDATE public.payouts
    SET status = p_status,
        bank_name = v_payout.bank_name,
        account_holder_name = v_payout.account_holder_name,
        account_number = v_payout.account_number,
        reference = COALESCE(NULLIF(trim(p_reference), ''), reference),
        completed_at = CASE WHEN p_status = 'completed' THEN now() ELSE NULL END
    WHERE id = v_payout.id
    RETURNING * INTO v_payout;

    RETURN v_payout;
END;
$$;

-- ------------------------------------------------------------------------------
-- 12. SCHEDULED: expire_unpaid_orders / create_payouts_for_closed_menus
-- ------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.expire_unpaid_orders()
RETURNS INT
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_count INT;
BEGIN
    UPDATE public.orders
    SET status = 'expired'
    WHERE status = 'pending_payment' AND payment_expires_at <= now();
    GET DIAGNOSTICS v_count = ROW_COUNT;
    RETURN v_count;
END;
$$;

-- Creates a 'processing' payout for every closed menu that has confirmed orders.
CREATE OR REPLACE FUNCTION public.create_payouts_for_closed_menus()
RETURNS INT
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_count INT;
BEGIN
    INSERT INTO public.payouts (
        vendor_id, menu_id, order_count, gross_amount, net_amount,
        bank_name, account_holder_name, account_number
    )
    SELECT m.vendor_id,
           m.id,
           count(o.id),
           sum(o.total_amount),
           sum(o.total_amount),
           b.bank_name,
           b.account_holder_name,
           b.account_number
    FROM public.menus m
    JOIN public.orders o ON o.menu_id = m.id AND o.status = 'confirmed'
    LEFT JOIN public.vendor_bank_accounts b ON b.vendor_id = m.vendor_id
    WHERE m.order_closing_at <= now()
      AND NOT EXISTS (SELECT 1 FROM public.payouts p WHERE p.menu_id = m.id)
    GROUP BY m.vendor_id, m.id, b.bank_name, b.account_holder_name, b.account_number
    ON CONFLICT (menu_id) DO NOTHING;
    GET DIAGNOSTICS v_count = ROW_COUNT;
    RETURN v_count;
END;
$$;

CREATE EXTENSION IF NOT EXISTS pg_cron;

SELECT cron.schedule(
    'expire-unpaid-orders',
    '* * * * *',
    $$SELECT public.expire_unpaid_orders();$$
);

SELECT cron.schedule(
    'create-payouts-for-closed-menus',
    '* * * * *',
    $$SELECT public.create_payouts_for_closed_menus();$$
);

-- ------------------------------------------------------------------------------
-- 13. PERMISSIONS
-- ------------------------------------------------------------------------------
GRANT SELECT ON public.payments TO authenticated;
GRANT SELECT ON public.refunds TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.vendor_bank_accounts TO authenticated;
GRANT SELECT ON public.payouts TO authenticated;

-- Customer / admin RPCs
REVOKE ALL ON FUNCTION public.start_payment(UUID, public.payment_method) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.start_payment(UUID, public.payment_method) TO authenticated;

REVOKE ALL ON FUNCTION public.cancel_order(UUID, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.cancel_order(UUID, TEXT) TO authenticated;

REVOKE ALL ON FUNCTION public.admin_update_refund(UUID, public.refund_status, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_update_refund(UUID, public.refund_status, TEXT) TO authenticated;

REVOKE ALL ON FUNCTION public.admin_update_payout(UUID, public.payout_status, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_update_payout(UUID, public.payout_status, TEXT) TO authenticated;

-- Server-only: payment gateway callback and scheduled jobs
REVOKE ALL ON FUNCTION public.complete_payment(UUID, BOOLEAN, TEXT, TEXT, TEXT) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.complete_payment(UUID, BOOLEAN, TEXT, TEXT, TEXT) TO service_role;

REVOKE ALL ON FUNCTION public.expire_unpaid_orders() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.create_payouts_for_closed_menus() FROM PUBLIC, anon, authenticated;

COMMIT;
