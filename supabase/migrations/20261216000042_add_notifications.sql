-- ==============================================================================
-- What2Eat Migration 42: Notifications
-- A general in-app notification table for every role, filled by triggers:
--   - Customer: order confirmed, order cancelled (refund processing),
--     refund successful
--   - Vendor: new order, order cancelled, payout processing, payout completed
--   - Admin: new (or resubmitted) vendor application
-- ==============================================================================

BEGIN;

-- ------------------------------------------------------------------------------
-- 1. TABLE: notifications
-- reference_type + reference_id point to the related row (no FK, so any
-- table can be referenced and notifications survive deletes).
-- ------------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.notifications (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    recipient_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    type TEXT NOT NULL,
    title TEXT NOT NULL,
    body TEXT NOT NULL,
    reference_type TEXT,
    reference_id UUID,
    data JSONB,
    read_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),

    CONSTRAINT notification_type_not_empty CHECK (char_length(trim(type)) >= 1),
    CONSTRAINT notification_title_not_empty CHECK (char_length(trim(title)) >= 1),
    CONSTRAINT notification_reference_pair CHECK ((reference_type IS NULL) = (reference_id IS NULL))
);

CREATE INDEX IF NOT EXISTS idx_notifications_recipient
    ON public.notifications(recipient_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_notifications_unread
    ON public.notifications(recipient_id) WHERE read_at IS NULL;

-- ------------------------------------------------------------------------------
-- 2. HELPERS
-- ------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.create_notification(
    p_recipient_id UUID,
    p_type TEXT,
    p_title TEXT,
    p_body TEXT,
    p_reference_type TEXT DEFAULT NULL,
    p_reference_id UUID DEFAULT NULL,
    p_data JSONB DEFAULT NULL
)
RETURNS VOID
LANGUAGE sql
SECURITY DEFINER
SET search_path = public
AS $$
    INSERT INTO public.notifications (
        recipient_id, type, title, body, reference_type, reference_id, data
    )
    SELECT p_recipient_id, p_type, p_title, p_body, p_reference_type, p_reference_id, p_data
    WHERE p_recipient_id IS NOT NULL;
$$;

CREATE OR REPLACE FUNCTION public.format_rm(p_amount NUMERIC)
RETURNS TEXT
LANGUAGE sql
IMMUTABLE
AS $$
    SELECT 'RM ' || to_char(p_amount, 'FM999,999,990.00');
$$;

-- e.g. "16 Dec 2026 Lunch"
CREATE OR REPLACE FUNCTION public.menu_label(p_menu_id UUID)
RETURNS TEXT
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
    SELECT to_char(menu_date, 'FMDD Mon YYYY') || ' ' || initcap(meal_session::text)
    FROM public.menus WHERE id = p_menu_id;
$$;

-- ------------------------------------------------------------------------------
-- 3. TRIGGER: order status changes
--   confirmed -> customer "order_confirmed", vendor "new_order"
--   cancelled -> customer "order_cancelled", vendor "order_cancelled"
-- ------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.notify_order_status_change()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_customer_user UUID;
    v_vendor_user UUID;
    v_vendor_name TEXT;
    v_menu TEXT := public.menu_label(NEW.menu_id);
    v_data JSONB := jsonb_build_object(
        'order_number', NEW.order_number,
        'amount', NEW.total_amount,
        'menu_id', NEW.menu_id
    );
BEGIN
    SELECT user_id INTO v_customer_user FROM public.customers WHERE id = NEW.customer_id;
    SELECT user_id, business_name INTO v_vendor_user, v_vendor_name
    FROM public.vendors WHERE id = NEW.vendor_id;

    IF NEW.status = 'confirmed' THEN
        PERFORM public.create_notification(
            v_customer_user, 'order_confirmed', 'Order confirmed',
            format('Your order %s from %s (%s) is confirmed. Total paid: %s.',
                   NEW.order_number, v_vendor_name, v_menu, public.format_rm(NEW.total_amount)),
            'order', NEW.id, v_data
        );
        PERFORM public.create_notification(
            v_vendor_user, 'new_order', 'New order received',
            format('Order %s for %s: %s.',
                   NEW.order_number, v_menu, public.format_rm(NEW.total_amount)),
            'order', NEW.id, v_data
        );
    ELSIF NEW.status = 'cancelled' THEN
        PERFORM public.create_notification(
            v_customer_user, 'order_cancelled', 'Order cancelled',
            format('Your order %s has been cancelled. Your refund of %s is being processed.',
                   NEW.order_number, public.format_rm(NEW.total_amount)),
            'order', NEW.id, v_data
        );
        PERFORM public.create_notification(
            v_vendor_user, 'order_cancelled', 'Order cancelled',
            format('Order %s for %s was cancelled by the customer.',
                   NEW.order_number, v_menu),
            'order', NEW.id, v_data
        );
    END IF;

    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trigger_notify_order_status_change ON public.orders;
CREATE TRIGGER trigger_notify_order_status_change
    AFTER UPDATE OF status ON public.orders
    FOR EACH ROW
    WHEN (OLD.status IS DISTINCT FROM NEW.status AND NEW.status IN ('confirmed', 'cancelled'))
    EXECUTE FUNCTION public.notify_order_status_change();

-- ------------------------------------------------------------------------------
-- 4. TRIGGER: refund succeeded -> customer "refund_succeeded"
-- ------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.notify_refund_succeeded()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_customer_user UUID;
    v_order_number TEXT;
BEGIN
    SELECT c.user_id, o.order_number INTO v_customer_user, v_order_number
    FROM public.orders o
    JOIN public.customers c ON c.id = o.customer_id
    WHERE o.id = NEW.order_id;

    PERFORM public.create_notification(
        v_customer_user, 'refund_succeeded', 'Refund successful',
        format('Your refund of %s for order %s has been completed.',
               public.format_rm(NEW.amount), v_order_number),
        'order', NEW.order_id,
        jsonb_build_object('order_number', v_order_number, 'amount', NEW.amount, 'refund_id', NEW.id)
    );

    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trigger_notify_refund_succeeded ON public.refunds;
CREATE TRIGGER trigger_notify_refund_succeeded
    AFTER UPDATE OF status ON public.refunds
    FOR EACH ROW
    WHEN (OLD.status IS DISTINCT FROM NEW.status AND NEW.status = 'succeeded')
    EXECUTE FUNCTION public.notify_refund_succeeded();

-- ------------------------------------------------------------------------------
-- 5. TRIGGER: payouts
--   created as processing -> vendor "payout_processing"
--   completed             -> vendor "payout_completed"
-- ------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.notify_payout_status()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_vendor_user UUID;
    v_menu TEXT := public.menu_label(NEW.menu_id);
    v_data JSONB := jsonb_build_object(
        'amount', NEW.net_amount,
        'order_count', NEW.order_count,
        'menu_id', NEW.menu_id
    );
BEGIN
    SELECT user_id INTO v_vendor_user FROM public.vendors WHERE id = NEW.vendor_id;

    IF NEW.status = 'processing' THEN
        PERFORM public.create_notification(
            v_vendor_user, 'payout_processing', 'Payout processing',
            format('%s has closed. Your payout of %s for %s order(s) is being processed.',
                   v_menu, public.format_rm(NEW.net_amount), NEW.order_count),
            'payout', NEW.id, v_data
        );
    ELSIF NEW.status = 'completed' THEN
        PERFORM public.create_notification(
            v_vendor_user, 'payout_completed', 'Payout completed',
            format('Your payout of %s for %s has been transferred to your bank account.',
                   public.format_rm(NEW.net_amount), v_menu),
            'payout', NEW.id, v_data
        );
    END IF;

    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trigger_notify_payout_created ON public.payouts;
CREATE TRIGGER trigger_notify_payout_created
    AFTER INSERT ON public.payouts
    FOR EACH ROW
    EXECUTE FUNCTION public.notify_payout_status();

DROP TRIGGER IF EXISTS trigger_notify_payout_completed ON public.payouts;
CREATE TRIGGER trigger_notify_payout_completed
    AFTER UPDATE OF status ON public.payouts
    FOR EACH ROW
    WHEN (OLD.status IS DISTINCT FROM NEW.status AND NEW.status = 'completed')
    EXECUTE FUNCTION public.notify_payout_status();

-- ------------------------------------------------------------------------------
-- 6. TRIGGER: vendor application submitted / resubmitted -> every admin
-- ------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.notify_new_vendor_application()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_resubmitted BOOLEAN := TG_OP = 'UPDATE';
BEGIN
    INSERT INTO public.notifications (
        recipient_id, type, title, body, reference_type, reference_id, data
    )
    SELECT p.id,
           'new_vendor_application',
           CASE WHEN v_resubmitted THEN 'Vendor application resubmitted' ELSE 'New vendor application' END,
           format('%s has %s a vendor application for review.',
                  NEW.business_name,
                  CASE WHEN v_resubmitted THEN 'resubmitted' ELSE 'submitted' END),
           'vendor',
           NEW.id,
           jsonb_build_object('business_name', NEW.business_name, 'resubmitted', v_resubmitted)
    FROM public.profiles p
    WHERE p.role = 'admin';

    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trigger_notify_vendor_application_insert ON public.vendors;
CREATE TRIGGER trigger_notify_vendor_application_insert
    AFTER INSERT ON public.vendors
    FOR EACH ROW
    WHEN (NEW.status = 'pending')
    EXECUTE FUNCTION public.notify_new_vendor_application();

DROP TRIGGER IF EXISTS trigger_notify_vendor_application_resubmit ON public.vendors;
CREATE TRIGGER trigger_notify_vendor_application_resubmit
    AFTER UPDATE OF status ON public.vendors
    FOR EACH ROW
    WHEN (OLD.status IS DISTINCT FROM NEW.status AND NEW.status = 'pending')
    EXECUTE FUNCTION public.notify_new_vendor_application();

-- ------------------------------------------------------------------------------
-- 7. ROW LEVEL SECURITY (RLS) POLICIES
-- Users read, mark as read and delete only their own notifications.
-- Notifications are only created by the triggers above.
-- ------------------------------------------------------------------------------
ALTER TABLE public.notifications ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Users view own notifications" ON public.notifications;
CREATE POLICY "Users view own notifications"
    ON public.notifications FOR SELECT TO authenticated
    USING (recipient_id = auth.uid());

DROP POLICY IF EXISTS "Users mark own notifications read" ON public.notifications;
CREATE POLICY "Users mark own notifications read"
    ON public.notifications FOR UPDATE TO authenticated
    USING (recipient_id = auth.uid())
    WITH CHECK (recipient_id = auth.uid());

DROP POLICY IF EXISTS "Users delete own notifications" ON public.notifications;
CREATE POLICY "Users delete own notifications"
    ON public.notifications FOR DELETE TO authenticated
    USING (recipient_id = auth.uid());

-- ------------------------------------------------------------------------------
-- 8. REALTIME
-- ------------------------------------------------------------------------------
DO $$ BEGIN
    IF EXISTS (SELECT 1 FROM pg_publication WHERE pubname = 'supabase_realtime')
       AND NOT EXISTS (
           SELECT 1 FROM pg_publication_tables
           WHERE pubname = 'supabase_realtime'
             AND schemaname = 'public' AND tablename = 'notifications'
       ) THEN
        ALTER PUBLICATION supabase_realtime ADD TABLE public.notifications;
    END IF;
END $$;

-- ------------------------------------------------------------------------------
-- 9. PERMISSIONS
-- Only read_at can be updated by clients.
-- ------------------------------------------------------------------------------
GRANT SELECT, DELETE ON public.notifications TO authenticated;
GRANT UPDATE (read_at) ON public.notifications TO authenticated;

REVOKE ALL ON FUNCTION public.create_notification(UUID, TEXT, TEXT, TEXT, TEXT, UUID, JSONB)
    FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.menu_label(UUID) FROM PUBLIC, anon, authenticated;

COMMIT;
