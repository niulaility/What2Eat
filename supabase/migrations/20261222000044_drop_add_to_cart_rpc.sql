-- ==============================================================================
-- What2Eat Migration 44: Remove add_to_cart RPC
-- The app now checks the current menu and writes to carts / cart_items /
-- cart_item_options directly (protected by row-level security and the
-- cart triggers), so the add_to_cart function from migration 43 is unused.
-- ==============================================================================

BEGIN;

DROP FUNCTION IF EXISTS public.add_to_cart(UUID, UUID, UUID[], INT);

COMMIT;
