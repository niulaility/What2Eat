-- ==============================================================================
-- Fix place_order(): food_items has no is_available column. Availability is
-- set per menu on menu_items.is_available, so only that is checked.
-- ==============================================================================
BEGIN;

CREATE OR REPLACE FUNCTION public.place_order(
    p_cart_id UUID,
    p_block_number TEXT,
    p_delivery_note TEXT DEFAULT NULL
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

    UPDATE public.orders SET total_amount = v_total
    WHERE id = v_order.id
    RETURNING * INTO v_order;

    DELETE FROM public.carts WHERE id = v_cart.id;

    RETURN v_order;
END;
$$;

REVOKE ALL ON FUNCTION public.place_order(UUID, TEXT, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.place_order(UUID, TEXT, TEXT) TO authenticated;

COMMIT;
