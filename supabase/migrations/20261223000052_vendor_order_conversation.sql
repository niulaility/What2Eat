-- ==============================================================================
-- Vendors can message the customer of an order
-- ==============================================================================
-- Only customers may start a conversation (RLS on conversations). From an
-- order's details page a vendor may also need to reach the customer, so this
-- function returns the conversation between the calling vendor and the
-- customer of one of the vendor's own orders, creating it when needed.
-- Vendors still cannot start a chat with a customer who never ordered from
-- them.
-- ==============================================================================

BEGIN;

CREATE OR REPLACE FUNCTION public.open_order_conversation(p_order_id UUID)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_vendor_id UUID;
    v_customer_user UUID;
    v_conversation_id UUID;
BEGIN
    SELECT o.vendor_id, c.user_id
    INTO v_vendor_id, v_customer_user
    FROM public.orders o
    JOIN public.vendors v ON v.id = o.vendor_id
    JOIN public.customers c ON c.id = o.customer_id
    WHERE o.id = p_order_id
      AND v.user_id = auth.uid()
      AND v.status = 'approved'
      AND v.is_active;

    IF v_vendor_id IS NULL THEN
        RAISE EXCEPTION 'This order is not available for messages.'
            USING ERRCODE = 'P0001';
    END IF;

    IF NOT public.is_account_active(auth.uid()) THEN
        RAISE EXCEPTION 'Your account cannot send messages right now.'
            USING ERRCODE = 'P0001';
    END IF;

    INSERT INTO public.conversations (customer_id, vendor_id)
    VALUES (v_customer_user, v_vendor_id)
    ON CONFLICT (customer_id, vendor_id) DO NOTHING
    RETURNING id INTO v_conversation_id;

    IF v_conversation_id IS NULL THEN
        SELECT id INTO v_conversation_id
        FROM public.conversations
        WHERE customer_id = v_customer_user
          AND vendor_id = v_vendor_id;
    END IF;

    RETURN v_conversation_id;
END;
$$;

REVOKE ALL ON FUNCTION public.open_order_conversation(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.open_order_conversation(UUID) TO authenticated;

COMMIT;
