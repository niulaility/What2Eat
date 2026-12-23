-- ==============================================================================
-- Customer name on orders
-- ==============================================================================
-- Vendors need to see who placed each order. Profiles are private, so the
-- customer's name is saved onto the order when it is placed, like the food
-- names in order_items. Vendors read it through the existing order policies,
-- and it stays with the order even if the customer later changes their name.
-- The name is the profile's full name, or the username when that is empty.
-- Email and phone number are never copied.
-- ==============================================================================

BEGIN;

ALTER TABLE public.orders
    ADD COLUMN IF NOT EXISTS customer_name TEXT;

CREATE OR REPLACE FUNCTION public.customer_display_name(p_customer_id UUID)
RETURNS TEXT
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
    SELECT coalesce(nullif(btrim(p.full_name), ''), p.username)
    FROM public.customers c
    JOIN public.profiles p ON p.id = c.user_id
    WHERE c.id = p_customer_id;
$$;

REVOKE ALL ON FUNCTION public.customer_display_name(UUID) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.set_order_customer_name()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
    NEW.customer_name := public.customer_display_name(NEW.customer_id);
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trigger_set_order_customer_name ON public.orders;
CREATE TRIGGER trigger_set_order_customer_name
    BEFORE INSERT ON public.orders
    FOR EACH ROW
    EXECUTE FUNCTION public.set_order_customer_name();

-- Existing orders get the customer's current name.
UPDATE public.orders
SET customer_name = public.customer_display_name(customer_id)
WHERE customer_name IS NULL;

COMMIT;
