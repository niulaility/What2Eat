-- ==============================================================================
-- What2Eat Migration 43: add_to_cart RPC
-- Supports:
--   - Customer: add a menu item with its customizations and quantity to the
--     cart for that menu (one cart per customer per menu)
-- Creates the cart if needed and merges identical lines (same food + same
-- options) by adding to the quantity, in one atomic call.
-- ==============================================================================

BEGIN;

CREATE OR REPLACE FUNCTION public.add_to_cart(
    p_menu_id UUID,
    p_food_item_id UUID,
    p_option_ids UUID[] DEFAULT '{}',
    p_quantity INT DEFAULT 1
)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_customer_id UUID := public.current_customer_id();
    v_menu public.menus;
    v_menu_item_id UUID;
    v_food_name TEXT;
    v_available BOOLEAN;
    v_options UUID[];
    v_group RECORD;
    v_min INT;
    v_cart_id UUID;
    v_line_id UUID;
BEGIN
    IF v_customer_id IS NULL THEN
        RAISE EXCEPTION 'Only customers can add items to a cart.' USING ERRCODE = '42501';
    END IF;

    IF p_quantity IS NULL OR p_quantity < 1 OR p_quantity > 99 THEN
        RAISE EXCEPTION 'Quantity must be between 1 and 99.' USING ERRCODE = '22023';
    END IF;

    -- Menu must be published, open for ordering, and from an active vendor.
    SELECT * INTO v_menu FROM public.menus WHERE id = p_menu_id;
    IF NOT FOUND OR NOT v_menu.is_published THEN
        RAISE EXCEPTION 'This menu is no longer available.' USING ERRCODE = 'P0002';
    END IF;
    IF now() < v_menu.order_opening_at OR now() >= v_menu.order_closing_at THEN
        RAISE EXCEPTION 'This menu is not open for orders.' USING ERRCODE = '22023';
    END IF;
    IF NOT EXISTS (
        SELECT 1 FROM public.vendors
        WHERE id = v_menu.vendor_id AND status = 'approved' AND is_active
    ) THEN
        RAISE EXCEPTION 'This vendor is not accepting orders.' USING ERRCODE = '22023';
    END IF;

    -- The food must be on this menu and available.
    SELECT mi.id, f.name, mi.is_available AND f.is_available
    INTO v_menu_item_id, v_food_name, v_available
    FROM public.menu_items mi
    JOIN public.food_items f ON f.id = mi.food_item_id
    WHERE mi.menu_id = p_menu_id AND mi.food_item_id = p_food_item_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'This food item is no longer on this menu.' USING ERRCODE = 'P0002';
    END IF;
    IF NOT v_available THEN
        RAISE EXCEPTION '% is sold out.', v_food_name USING ERRCODE = '22023';
    END IF;

    -- Options: unique, sorted, belonging to this food and available.
    v_options := ARRAY(
        SELECT DISTINCT option_id
        FROM unnest(COALESCE(p_option_ids, '{}')) AS option_id
        ORDER BY 1
    );

    IF EXISTS (
        SELECT 1
        FROM unnest(v_options) AS chosen(option_id)
        LEFT JOIN public.food_customization_options o ON o.id = chosen.option_id
        LEFT JOIN public.food_customization_groups g ON g.id = o.group_id
        WHERE o.id IS NULL OR g.food_item_id <> p_food_item_id
    ) THEN
        RAISE EXCEPTION 'A selected option does not belong to %.', v_food_name
            USING ERRCODE = '22023';
    END IF;

    IF EXISTS (
        SELECT 1 FROM public.food_customization_options o
        WHERE o.id = ANY (v_options) AND NOT o.is_available
    ) THEN
        RAISE EXCEPTION 'A selected option for % is no longer available.', v_food_name
            USING ERRCODE = '22023';
    END IF;

    -- Customization rules (same rules as place_order).
    FOR v_group IN
        SELECT g.name, g.min_selectable, g.max_selectable, g.is_required,
               (SELECT count(*) FROM public.food_customization_options o
                WHERE o.group_id = g.id AND o.id = ANY (v_options)) AS selected
        FROM public.food_customization_groups g
        WHERE g.food_item_id = p_food_item_id
    LOOP
        v_min := CASE
            WHEN v_group.is_required THEN greatest(v_group.min_selectable, 1)
            WHEN v_group.selected = 0 THEN 0
            ELSE v_group.min_selectable
        END;
        IF v_group.selected < v_min OR v_group.selected > v_group.max_selectable THEN
            RAISE EXCEPTION 'Please check your "%" choices for %.', v_group.name, v_food_name
                USING ERRCODE = '22023';
        END IF;
    END LOOP;

    -- One cart per customer per menu.
    INSERT INTO public.carts (customer_id, menu_id)
    VALUES (v_customer_id, p_menu_id)
    ON CONFLICT ON CONSTRAINT unique_customer_menu_cart
        DO UPDATE SET updated_at = now()
    RETURNING id INTO v_cart_id;

    -- Same food with the same options: add to the existing line.
    SELECT ci.id INTO v_line_id
    FROM public.cart_items ci
    WHERE ci.cart_id = v_cart_id
      AND ci.menu_item_id = v_menu_item_id
      AND COALESCE(
            (SELECT array_agg(cio.option_id ORDER BY cio.option_id)
             FROM public.cart_item_options cio
             WHERE cio.cart_item_id = ci.id),
            '{}'
          ) = v_options
    LIMIT 1
    FOR UPDATE;

    IF FOUND THEN
        UPDATE public.cart_items
        SET quantity = least(quantity + p_quantity, 99)
        WHERE id = v_line_id;
    ELSE
        INSERT INTO public.cart_items (cart_id, menu_item_id, quantity)
        VALUES (v_cart_id, v_menu_item_id, p_quantity)
        RETURNING id INTO v_line_id;

        INSERT INTO public.cart_item_options (cart_item_id, option_id)
        SELECT v_line_id, option_id FROM unnest(v_options) AS option_id;
    END IF;

    RETURN v_line_id;
END;
$$;

REVOKE ALL ON FUNCTION public.add_to_cart(UUID, UUID, UUID[], INT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.add_to_cart(UUID, UUID, UUID[], INT) TO authenticated;

COMMIT;
