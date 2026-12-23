-- ==============================================================================
-- Keep orders forever
-- ==============================================================================
-- Vendors (and customers) must always be able to look back at every order of
-- every menu, so order records are never deleted. Orders, their items and
-- their chosen options already have no DELETE policy for app users, and the
-- foreign keys to customers, vendors and menus are ON DELETE RESTRICT. This
-- trigger also stops deletes made with the service role or from the dashboard.
-- Orders are ended by changing their status (cancelled, expired), never by
-- deleting them.
-- ==============================================================================

BEGIN;

CREATE OR REPLACE FUNCTION public.prevent_order_record_delete()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    RAISE EXCEPTION 'Order records are kept permanently and cannot be deleted.'
        USING ERRCODE = 'P0001';
END;
$$;

DROP TRIGGER IF EXISTS trigger_keep_orders ON public.orders;
CREATE TRIGGER trigger_keep_orders
    BEFORE DELETE ON public.orders
    FOR EACH ROW
    EXECUTE FUNCTION public.prevent_order_record_delete();

DROP TRIGGER IF EXISTS trigger_keep_order_items ON public.order_items;
CREATE TRIGGER trigger_keep_order_items
    BEFORE DELETE ON public.order_items
    FOR EACH ROW
    EXECUTE FUNCTION public.prevent_order_record_delete();

DROP TRIGGER IF EXISTS trigger_keep_order_item_options ON public.order_item_options;
CREATE TRIGGER trigger_keep_order_item_options
    BEFORE DELETE ON public.order_item_options
    FOR EACH ROW
    EXECUTE FUNCTION public.prevent_order_record_delete();

COMMIT;
