-- ==============================================================================
-- What2Eat Migration 40: Carts & Orders
-- Supports:
--   - Customer: one cart per menu, item quantities and customizations
--   - Customer: checkout a cart into a 'pending_payment' order
--   - Vendor: view confirmed / cancelled orders (pending payment is hidden)
-- ==============================================================================

BEGIN;

-- ------------------------------------------------------------------------------
-- 1. ENUMS & SEQUENCES
-- ------------------------------------------------------------------------------
DO $$ BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_type WHERE typname = 'order_status') THEN
        CREATE TYPE public.order_status AS ENUM (
            'pending_payment',
            'confirmed',
            'cancelled',
            'expired'
        );
    END IF;
END $$;

CREATE SEQUENCE IF NOT EXISTS public.order_number_seq;

-- ------------------------------------------------------------------------------
-- 2. HELPER: current_customer_id()
-- ------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.current_customer_id()
RETURNS UUID
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
    SELECT id FROM public.customers WHERE user_id = auth.uid();
$$;

-- ------------------------------------------------------------------------------
-- 3. TABLE: carts (One cart per customer per menu)
-- ------------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.carts (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    customer_id UUID NOT NULL REFERENCES public.customers(id) ON DELETE CASCADE,
    menu_id UUID NOT NULL REFERENCES public.menus(id) ON DELETE CASCADE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),

    CONSTRAINT unique_customer_menu_cart UNIQUE (customer_id, menu_id)
);

CREATE INDEX IF NOT EXISTS idx_carts_menu ON public.carts(menu_id);

-- ------------------------------------------------------------------------------
-- 4. TABLE: cart_items (Menu items in a cart)
-- The same food with different customizations is stored as separate rows.
-- ------------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.cart_items (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    cart_id UUID NOT NULL REFERENCES public.carts(id) ON DELETE CASCADE,
    menu_item_id UUID NOT NULL REFERENCES public.menu_items(id) ON DELETE CASCADE,
    quantity INT NOT NULL CHECK (quantity BETWEEN 1 AND 99),
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_cart_items_cart ON public.cart_items(cart_id);
CREATE INDEX IF NOT EXISTS idx_cart_items_menu_item ON public.cart_items(menu_item_id);

-- ------------------------------------------------------------------------------
-- 5. TABLE: cart_item_options (Selected customization options)
-- ------------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.cart_item_options (
    cart_item_id UUID NOT NULL REFERENCES public.cart_items(id) ON DELETE CASCADE,
    option_id UUID NOT NULL REFERENCES public.food_customization_options(id) ON DELETE CASCADE,
    PRIMARY KEY (cart_item_id, option_id)
);

CREATE INDEX IF NOT EXISTS idx_cart_item_options_option ON public.cart_item_options(option_id);

-- ------------------------------------------------------------------------------
-- 6. TABLE: orders
-- ------------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.orders (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    order_number TEXT NOT NULL UNIQUE
        DEFAULT 'W2E-' || lpad(nextval('public.order_number_seq')::text, 6, '0'),
    customer_id UUID NOT NULL REFERENCES public.customers(id) ON DELETE RESTRICT,
    vendor_id UUID NOT NULL REFERENCES public.vendors(id) ON DELETE RESTRICT,
    menu_id UUID NOT NULL REFERENCES public.menus(id) ON DELETE RESTRICT,
    status public.order_status NOT NULL DEFAULT 'pending_payment',
    block_number TEXT NOT NULL,
    delivery_note TEXT,
    total_amount NUMERIC(10, 2) NOT NULL DEFAULT 0 CHECK (total_amount >= 0),
    payment_expires_at TIMESTAMPTZ NOT NULL,
    confirmed_at TIMESTAMPTZ,
    cancelled_at TIMESTAMPTZ,
    cancellation_reason TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),

    CONSTRAINT order_block_number_not_empty CHECK (char_length(trim(block_number)) >= 1),
    CONSTRAINT order_delivery_note_length CHECK (delivery_note IS NULL OR char_length(delivery_note) <= 300),
    CONSTRAINT order_confirmed_has_time CHECK (status <> 'confirmed' OR confirmed_at IS NOT NULL),
    CONSTRAINT order_cancelled_has_time CHECK (status <> 'cancelled' OR cancelled_at IS NOT NULL)
);

CREATE INDEX IF NOT EXISTS idx_orders_customer ON public.orders(customer_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_orders_vendor_status ON public.orders(vendor_id, status, confirmed_at DESC);
CREATE INDEX IF NOT EXISTS idx_orders_menu_status ON public.orders(menu_id, status);
CREATE INDEX IF NOT EXISTS idx_orders_pending_expiry ON public.orders(payment_expires_at)
    WHERE status = 'pending_payment';

-- ------------------------------------------------------------------------------
-- 7. TABLE: order_items (Snapshot of each item at checkout)
-- ------------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.order_items (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    order_id UUID NOT NULL REFERENCES public.orders(id) ON DELETE CASCADE,
    food_item_id UUID REFERENCES public.food_items(id) ON DELETE SET NULL,
    food_name TEXT NOT NULL,
    unit_price NUMERIC(10, 2) NOT NULL CHECK (unit_price >= 0),
    quantity INT NOT NULL CHECK (quantity > 0),
    line_total NUMERIC(10, 2) NOT NULL CHECK (line_total >= 0),
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_order_items_order ON public.order_items(order_id);
CREATE INDEX IF NOT EXISTS idx_order_items_food ON public.order_items(food_item_id);

-- ------------------------------------------------------------------------------
-- 8. TABLE: order_item_options (Snapshot of selected customizations)
-- ------------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.order_item_options (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    order_item_id UUID NOT NULL REFERENCES public.order_items(id) ON DELETE CASCADE,
    option_id UUID REFERENCES public.food_customization_options(id) ON DELETE SET NULL,
    group_name TEXT NOT NULL,
    option_name TEXT NOT NULL,
    additional_price NUMERIC(10, 2) NOT NULL DEFAULT 0.00 CHECK (additional_price >= 0)
);

CREATE INDEX IF NOT EXISTS idx_order_item_options_item ON public.order_item_options(order_item_id);

-- ------------------------------------------------------------------------------
-- 9. TRIGGERS
-- ------------------------------------------------------------------------------
DROP TRIGGER IF EXISTS trigger_carts_updated_at ON public.carts;
CREATE TRIGGER trigger_carts_updated_at
    BEFORE UPDATE ON public.carts
    FOR EACH ROW EXECUTE FUNCTION public.handle_updated_at();

DROP TRIGGER IF EXISTS trigger_cart_items_updated_at ON public.cart_items;
CREATE TRIGGER trigger_cart_items_updated_at
    BEFORE UPDATE ON public.cart_items
    FOR EACH ROW EXECUTE FUNCTION public.handle_updated_at();

DROP TRIGGER IF EXISTS trigger_orders_updated_at ON public.orders;
CREATE TRIGGER trigger_orders_updated_at
    BEFORE UPDATE ON public.orders
    FOR EACH ROW EXECUTE FUNCTION public.handle_updated_at();

-- A cart item must belong to the cart's menu.
CREATE OR REPLACE FUNCTION public.check_cart_item_menu()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = public
AS $$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM public.carts c
        JOIN public.menu_items mi ON mi.menu_id = c.menu_id
        WHERE c.id = NEW.cart_id AND mi.id = NEW.menu_item_id
    ) THEN
        RAISE EXCEPTION 'This item does not belong to the cart''s menu.'
            USING ERRCODE = '23514';
    END IF;
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trigger_check_cart_item_menu ON public.cart_items;
CREATE TRIGGER trigger_check_cart_item_menu
    BEFORE INSERT OR UPDATE OF cart_id, menu_item_id ON public.cart_items
    FOR EACH ROW EXECUTE FUNCTION public.check_cart_item_menu();

-- A selected option must belong to the cart item's food.
CREATE OR REPLACE FUNCTION public.check_cart_item_option()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = public
AS $$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM public.cart_items ci
        JOIN public.menu_items mi ON mi.id = ci.menu_item_id
        JOIN public.food_customization_groups g ON g.food_item_id = mi.food_item_id
        JOIN public.food_customization_options o ON o.group_id = g.id
        WHERE ci.id = NEW.cart_item_id AND o.id = NEW.option_id
    ) THEN
        RAISE EXCEPTION 'This option does not belong to the selected food.'
            USING ERRCODE = '23514';
    END IF;
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trigger_check_cart_item_option ON public.cart_item_options;
CREATE TRIGGER trigger_check_cart_item_option
    BEFORE INSERT OR UPDATE ON public.cart_item_options
    FOR EACH ROW EXECUTE FUNCTION public.check_cart_item_option();

-- ------------------------------------------------------------------------------
-- 10. ROW LEVEL SECURITY (RLS) POLICIES
-- Orders are never written directly by clients: use place_order().
-- ------------------------------------------------------------------------------
ALTER TABLE public.carts ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.cart_items ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.cart_item_options ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.orders ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.order_items ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.order_item_options ENABLE ROW LEVEL SECURITY;

-- Carts: customer manages own carts, only for published menus
DROP POLICY IF EXISTS "Customers view own carts" ON public.carts;
CREATE POLICY "Customers view own carts"
    ON public.carts FOR SELECT TO authenticated
    USING (customer_id = public.current_customer_id());

DROP POLICY IF EXISTS "Customers create own carts" ON public.carts;
CREATE POLICY "Customers create own carts"
    ON public.carts FOR INSERT TO authenticated
    WITH CHECK (
        customer_id = public.current_customer_id()
        AND EXISTS (SELECT 1 FROM public.menus m WHERE m.id = carts.menu_id AND m.is_published)
    );

DROP POLICY IF EXISTS "Customers delete own carts" ON public.carts;
CREATE POLICY "Customers delete own carts"
    ON public.carts FOR DELETE TO authenticated
    USING (customer_id = public.current_customer_id());

-- Cart items: through the owning cart
DROP POLICY IF EXISTS "Customers manage own cart items" ON public.cart_items;
CREATE POLICY "Customers manage own cart items"
    ON public.cart_items FOR ALL TO authenticated
    USING (EXISTS (
        SELECT 1 FROM public.carts c
        WHERE c.id = cart_items.cart_id AND c.customer_id = public.current_customer_id()
    ))
    WITH CHECK (EXISTS (
        SELECT 1 FROM public.carts c
        WHERE c.id = cart_items.cart_id AND c.customer_id = public.current_customer_id()
    ));

-- Cart item options: through the owning cart
DROP POLICY IF EXISTS "Customers manage own cart item options" ON public.cart_item_options;
CREATE POLICY "Customers manage own cart item options"
    ON public.cart_item_options FOR ALL TO authenticated
    USING (EXISTS (
        SELECT 1 FROM public.cart_items ci
        JOIN public.carts c ON c.id = ci.cart_id
        WHERE ci.id = cart_item_options.cart_item_id
          AND c.customer_id = public.current_customer_id()
    ))
    WITH CHECK (EXISTS (
        SELECT 1 FROM public.cart_items ci
        JOIN public.carts c ON c.id = ci.cart_id
        WHERE ci.id = cart_item_options.cart_item_id
          AND c.customer_id = public.current_customer_id()
    ));

-- Orders: customer sees own, vendor sees paid (confirmed / cancelled) only, admin sees all
DROP POLICY IF EXISTS "View orders" ON public.orders;
CREATE POLICY "View orders"
    ON public.orders FOR SELECT TO authenticated
    USING (
        customer_id = public.current_customer_id()
        OR public.is_admin()
        OR (
            status IN ('confirmed', 'cancelled')
            AND EXISTS (SELECT 1 FROM public.vendors v WHERE v.id = orders.vendor_id AND v.user_id = auth.uid())
        )
    );

-- Order items / options: visible when the parent order is visible
DROP POLICY IF EXISTS "View order items" ON public.order_items;
CREATE POLICY "View order items"
    ON public.order_items FOR SELECT TO authenticated
    USING (EXISTS (SELECT 1 FROM public.orders o WHERE o.id = order_items.order_id));

DROP POLICY IF EXISTS "View order item options" ON public.order_item_options;
CREATE POLICY "View order item options"
    ON public.order_item_options FOR SELECT TO authenticated
    USING (EXISTS (SELECT 1 FROM public.order_items oi WHERE oi.id = order_item_options.order_item_id));

-- ------------------------------------------------------------------------------
-- 11. RPC: place_order (Checkout a cart into a pending payment order)
-- Validates the menu window, availability and customization rules,
-- recalculates prices from the database, then deletes the cart.
-- ------------------------------------------------------------------------------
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
               f.price,
               f.is_available AS food_available
        FROM public.cart_items ci
        JOIN public.menu_items mi ON mi.id = ci.menu_item_id
        JOIN public.food_items f ON f.id = mi.food_item_id
        WHERE ci.cart_id = v_cart.id
        ORDER BY ci.created_at
    LOOP
        IF NOT (v_item.menu_item_available AND v_item.food_available) THEN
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

-- ------------------------------------------------------------------------------
-- 12. PERMISSIONS
-- ------------------------------------------------------------------------------
GRANT SELECT, INSERT, DELETE ON public.carts TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.cart_items TO authenticated;
GRANT SELECT, INSERT, DELETE ON public.cart_item_options TO authenticated;
GRANT SELECT ON public.orders TO authenticated;
GRANT SELECT ON public.order_items TO authenticated;
GRANT SELECT ON public.order_item_options TO authenticated;

REVOKE ALL ON FUNCTION public.current_customer_id() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.current_customer_id() TO authenticated;

REVOKE ALL ON FUNCTION public.place_order(UUID, TEXT, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.place_order(UUID, TEXT, TEXT) TO authenticated;

COMMIT;
