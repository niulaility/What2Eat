-- ==============================================================================
-- Use a voucher at checkout.
--
-- The customer can choose one of their vouchers for the same vendor. It pays
-- up to the order total (orders.voucher_amount); total_amount is what is left
-- to pay online. An order fully paid by a voucher is confirmed straight away.
-- Online payments are at least RM 1.00 (the gateway's minimum), so a voucher
-- never leaves less than that to pay: it pays a little less instead.
--
-- - An unpaid order that expires gives its voucher amount back.
-- - Cancelling gives a voucher for the whole order (online + voucher part).
-- - Vendors are paid out the full order value (total_amount + voucher_amount):
--   the voucher part comes from the money the platform kept.
-- ==============================================================================
BEGIN;

-- ------------------------------------------------------------------------------
-- 1. orders: the voucher used and how much it paid
-- ------------------------------------------------------------------------------
ALTER TABLE public.orders
    ADD COLUMN IF NOT EXISTS voucher_id UUID REFERENCES public.vouchers(id) ON DELETE RESTRICT,
    ADD COLUMN IF NOT EXISTS voucher_amount NUMERIC(10, 2) NOT NULL DEFAULT 0;

ALTER TABLE public.orders DROP CONSTRAINT IF EXISTS order_voucher_amount_check;
ALTER TABLE public.orders
    ADD CONSTRAINT order_voucher_amount_check
    CHECK (voucher_amount >= 0 AND (voucher_amount = 0 OR voucher_id IS NOT NULL));

CREATE INDEX IF NOT EXISTS idx_orders_voucher ON public.orders(voucher_id)
    WHERE voucher_id IS NOT NULL;

-- ------------------------------------------------------------------------------
-- 2. RPC: place_order (now takes an optional voucher)
-- The old 3-argument version is replaced, so calls are never ambiguous.
-- ------------------------------------------------------------------------------
DROP FUNCTION IF EXISTS public.place_order(UUID, TEXT, TEXT);

CREATE OR REPLACE FUNCTION public.place_order(
    p_cart_id UUID,
    p_block_number TEXT,
    p_delivery_note TEXT DEFAULT NULL,
    p_voucher_id UUID DEFAULT NULL
)
RETURNS public.orders
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_customer_id UUID := public.current_customer_id();
    v_cart public.carts;
    v_menu public.menus;
    v_order public.orders;
    v_item RECORD;
    v_group RECORD;
    v_order_item_id UUID;
    v_unit_price NUMERIC(10, 2);
    v_total NUMERIC(10, 2) := 0;
    v_min INT;
    v_voucher public.vouchers;
    v_voucher_amount NUMERIC(10, 2) := 0;
BEGIN
    IF v_customer_id IS NULL THEN
        RAISE EXCEPTION 'Only customers can place orders.' USING ERRCODE = '42501';
    END IF;

    IF p_block_number IS NULL OR char_length(trim(p_block_number)) = 0 THEN
        RAISE EXCEPTION 'Block number is required.' USING ERRCODE = '22023';
    END IF;

    SELECT * INTO v_cart FROM public.carts
    WHERE id = p_cart_id AND customer_id = v_customer_id
    FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Cart not found.' USING ERRCODE = 'P0002';
    END IF;

    SELECT * INTO v_menu FROM public.menus WHERE id = v_cart.menu_id;
    IF NOT v_menu.is_published
       OR now() < v_menu.order_opening_at
       OR now() >= v_menu.order_closing_at THEN
        RAISE EXCEPTION 'This menu is not open for orders.' USING ERRCODE = '22023';
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM public.vendors
        WHERE id = v_menu.vendor_id AND status = 'approved' AND is_active
    ) THEN
        RAISE EXCEPTION 'This vendor is not accepting orders.' USING ERRCODE = '22023';
    END IF;

    IF NOT EXISTS (SELECT 1 FROM public.cart_items WHERE cart_id = v_cart.id) THEN
        RAISE EXCEPTION 'Your cart is empty.' USING ERRCODE = '22023';
    END IF;

    INSERT INTO public.orders (
        customer_id, vendor_id, menu_id, block_number, delivery_note, payment_expires_at
    )
    VALUES (
        v_customer_id,
        v_menu.vendor_id,
        v_menu.id,
        trim(p_block_number),
        NULLIF(trim(p_delivery_note), ''),
        now() + interval '15 minutes'
    )
    RETURNING * INTO v_order;

    FOR v_item IN
        SELECT ci.id AS cart_item_id,
               ci.quantity,
               mi.is_available AS menu_item_available,
               f.id AS food_item_id,
               f.name AS food_name,
               f.price
        FROM public.cart_items ci
        JOIN public.menu_items mi ON mi.id = ci.menu_item_id
        JOIN public.food_items f ON f.id = mi.food_item_id
        WHERE ci.cart_id = v_cart.id
        ORDER BY ci.created_at
    LOOP
        IF NOT v_item.menu_item_available THEN
            RAISE EXCEPTION '% is no longer available.', v_item.food_name USING ERRCODE = '22023';
        END IF;

        IF EXISTS (
            SELECT 1 FROM public.cart_item_options cio
            JOIN public.food_customization_options o ON o.id = cio.option_id
            WHERE cio.cart_item_id = v_item.cart_item_id AND NOT o.is_available
        ) THEN
            RAISE EXCEPTION 'A selected option for % is no longer available.', v_item.food_name
                USING ERRCODE = '22023';
        END IF;

        FOR v_group IN
            SELECT g.name, g.min_selectable, g.max_selectable, g.is_required,
                   (SELECT count(*) FROM public.cart_item_options cio
                    JOIN public.food_customization_options o ON o.id = cio.option_id
                    WHERE cio.cart_item_id = v_item.cart_item_id AND o.group_id = g.id) AS selected
            FROM public.food_customization_groups g
            WHERE g.food_item_id = v_item.food_item_id
        LOOP
            v_min := CASE
                WHEN v_group.is_required THEN greatest(v_group.min_selectable, 1)
                WHEN v_group.selected = 0 THEN 0
                ELSE v_group.min_selectable
            END;
            IF v_group.selected < v_min OR v_group.selected > v_group.max_selectable THEN
                RAISE EXCEPTION 'Please check your "%" choices for %.', v_group.name, v_item.food_name
                    USING ERRCODE = '22023';
            END IF;
        END LOOP;

        SELECT v_item.price + COALESCE(sum(o.additional_price), 0)
        INTO v_unit_price
        FROM public.cart_item_options cio
        JOIN public.food_customization_options o ON o.id = cio.option_id
        WHERE cio.cart_item_id = v_item.cart_item_id;

        INSERT INTO public.order_items (
            order_id, food_item_id, food_name, unit_price, quantity, line_total
        )
        VALUES (
            v_order.id,
            v_item.food_item_id,
            v_item.food_name,
            v_unit_price,
            v_item.quantity,
            v_unit_price * v_item.quantity
        )
        RETURNING id INTO v_order_item_id;

        INSERT INTO public.order_item_options (
            order_item_id, option_id, group_name, option_name, additional_price
        )
        SELECT v_order_item_id, o.id, g.name, o.name, o.additional_price
        FROM public.cart_item_options cio
        JOIN public.food_customization_options o ON o.id = cio.option_id
        JOIN public.food_customization_groups g ON g.id = o.group_id
        WHERE cio.cart_item_id = v_item.cart_item_id;

        v_total := v_total + v_unit_price * v_item.quantity;
    END LOOP;

    -- Voucher: only the customer's own, for this vendor, with a balance left.
    -- It pays up to the order total; the rest is paid online.
    IF p_voucher_id IS NOT NULL THEN
        SELECT * INTO v_voucher FROM public.vouchers
        WHERE id = p_voucher_id
          AND customer_id = v_customer_id
          AND vendor_id = v_menu.vendor_id
          AND balance > 0
        FOR UPDATE;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'This voucher can no longer be used.' USING ERRCODE = '22023';
        END IF;

        v_voucher_amount := least(v_voucher.balance, v_total);
        -- Never leave less than RM 1.00 to pay online.
        IF v_total - v_voucher_amount > 0
           AND v_total - v_voucher_amount < 1.00
           AND v_total >= 1.00 THEN
            v_voucher_amount := v_total - 1.00;
        END IF;

        UPDATE public.vouchers
        SET balance = balance - v_voucher_amount
        WHERE id = v_voucher.id;
    END IF;

    UPDATE public.orders
    SET total_amount = v_total - v_voucher_amount,
        voucher_id = CASE WHEN v_voucher_amount > 0 THEN p_voucher_id END,
        voucher_amount = v_voucher_amount
    WHERE id = v_order.id
    RETURNING * INTO v_order;

    -- Fully paid by the voucher: nothing to pay online, so it is confirmed.
    IF v_order.total_amount = 0 THEN
        UPDATE public.orders
        SET status = 'confirmed', confirmed_at = now()
        WHERE id = v_order.id
        RETURNING * INTO v_order;
    END IF;

    DELETE FROM public.carts WHERE id = v_cart.id;

    RETURN v_order;
END;
$$;

REVOKE ALL ON FUNCTION public.place_order(UUID, TEXT, TEXT, UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.place_order(UUID, TEXT, TEXT, UUID) TO authenticated;

-- ------------------------------------------------------------------------------
-- 3. SCHEDULED: expire_unpaid_orders (gives voucher amounts back)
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
    -- Expired orders give back what their voucher paid.
    WITH expired AS (
        UPDATE public.orders
        SET status = 'expired'
        WHERE status = 'pending_payment' AND payment_expires_at <= now()
        RETURNING voucher_id, voucher_amount
    ),
    returned AS (
        UPDATE public.vouchers v
        SET balance = v.balance + e.amount
        FROM (
            SELECT voucher_id, sum(voucher_amount) AS amount
            FROM expired
            WHERE voucher_id IS NOT NULL AND voucher_amount > 0
            GROUP BY voucher_id
        ) e
        WHERE v.id = e.voucher_id
        RETURNING v.id
    )
    SELECT count(*) INTO v_count FROM expired;
    RETURN v_count;
END;
$$;

-- ------------------------------------------------------------------------------
-- 4. RPC: cancel_order (voucher for the whole order value)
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

    -- The new voucher covers the whole order: what was paid online plus
    -- what a voucher paid.
    PERFORM public.give_order_voucher(v_order, v_order.total_amount + v_order.voucher_amount);

    RETURN v_order;
END;
$$;

REVOKE ALL ON FUNCTION public.cancel_order(UUID, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.cancel_order(UUID, TEXT) TO authenticated;

-- ------------------------------------------------------------------------------
-- 5. RPC: complete_payment (an expired order takes its voucher amount again
-- before it is confirmed)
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

    -- An expired order gave its voucher amount back: take it again, or the
    -- order can't be confirmed.
    IF v_order.status = 'expired' AND now() < v_closing_at AND v_order.voucher_amount > 0 THEN
        UPDATE public.vouchers
        SET balance = balance - v_order.voucher_amount
        WHERE id = v_order.voucher_id AND balance >= v_order.voucher_amount;
        IF NOT FOUND THEN
            PERFORM public.give_order_voucher(v_order, v_payment.amount);
            RETURN v_order;
        END IF;
    END IF;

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
-- 6. SCHEDULED: create_payouts_for_closed_menus (full order value)
-- ------------------------------------------------------------------------------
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
           sum(o.total_amount + o.voucher_amount),
           sum(o.total_amount + o.voucher_amount),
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

COMMIT;
