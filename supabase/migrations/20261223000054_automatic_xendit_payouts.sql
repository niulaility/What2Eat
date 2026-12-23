-- ==============================================================================
-- Automatic vendor payouts through Xendit (Payouts v2)
-- ==============================================================================
-- When a menu closes, create_payouts_for_closed_menus() creates a payout
-- ('processing'). Every 5 minutes a scheduled job calls the Edge Function
-- xendit-send-payouts, which claims the payouts not yet sent, asks Xendit to
-- transfer the money to the vendor's bank, and saves Xendit's payout id in
-- payouts.reference. Xendit then calls xendit-payout-callback, which marks
-- the payout completed (the vendor is notified) or failed.
--
-- - bank_code is now Xendit's payout channel code (e.g. MY_MAYBANK) instead
--   of the SWIFT code, since that is what Xendit routes by.
-- - payouts gain sent_at (when it was handed to Xendit), provider_status
--   (Xendit's own status) and failure_reason.
-- - When an admin moves a failed payout back to processing, it is sent again.
-- - Xendit's minimum payout is RM 1.00; smaller payouts are marked failed so
--   an admin can settle them by hand.
-- ==============================================================================

BEGIN;

CREATE EXTENSION IF NOT EXISTS pg_net WITH SCHEMA extensions;

-- ------------------------------------------------------------------------------
-- 1. Xendit channel codes for banks
-- ------------------------------------------------------------------------------
ALTER TABLE public.vendor_bank_accounts DROP CONSTRAINT IF EXISTS bank_code_format;

UPDATE public.vendor_bank_accounts
SET bank_code = 'MY_MAYBANK'
WHERE bank_code = 'MBBEMYKL';

ALTER TABLE public.vendor_bank_accounts
    ADD CONSTRAINT bank_code_format CHECK (bank_code ~ '^MY_[A-Z0-9_]+$');

-- ------------------------------------------------------------------------------
-- 2. Payout tracking
-- ------------------------------------------------------------------------------
ALTER TABLE public.payouts
    ADD COLUMN IF NOT EXISTS sent_at TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS provider_status TEXT,
    ADD COLUMN IF NOT EXISTS failure_reason TEXT;

-- Unsent payouts pick up the current bank code.
UPDATE public.payouts p
SET bank_code = b.bank_code
FROM public.vendor_bank_accounts b
WHERE b.vendor_id = p.vendor_id
  AND p.status = 'processing'
  AND p.sent_at IS NULL
  AND p.account_number = b.account_number;

-- A failed payout put back to processing (admin_update_payout) is sent again.
CREATE OR REPLACE FUNCTION public.reset_payout_for_resend()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    IF OLD.status = 'failed' AND NEW.status = 'processing' THEN
        NEW.sent_at := NULL;
        NEW.provider_status := NULL;
        NEW.failure_reason := NULL;
        NEW.reference := NULL;
    END IF;
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trigger_reset_payout_for_resend ON public.payouts;
CREATE TRIGGER trigger_reset_payout_for_resend
    BEFORE UPDATE OF status ON public.payouts
    FOR EACH ROW
    EXECUTE FUNCTION public.reset_payout_for_resend();

-- ------------------------------------------------------------------------------
-- 3. SERVER RPC: claim_payouts_to_send
--   Returns up to p_limit unsent payouts and marks them sent, so two runs
--   never send the same payout. A payout created before the vendor added a
--   bank account takes the current account; payouts with no account wait.
-- ------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.claim_payouts_to_send(p_limit INT DEFAULT 20)
RETURNS SETOF public.payouts
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
    UPDATE public.payouts p
    SET bank_name = b.bank_name,
        bank_code = b.bank_code,
        account_type = b.account_type,
        account_holder_name = b.account_holder_name,
        account_number = b.account_number
    FROM public.vendor_bank_accounts b
    WHERE b.vendor_id = p.vendor_id
      AND p.status = 'processing'
      AND p.sent_at IS NULL
      AND (p.account_number IS NULL OR p.bank_code IS NULL);

    -- Below Xendit's minimum: settle by hand.
    UPDATE public.payouts
    SET status = 'failed',
        failure_reason = 'Below the RM 1.00 minimum payout. Settle this payout manually.'
    WHERE status = 'processing'
      AND sent_at IS NULL
      AND net_amount < 1.00;

    RETURN QUERY
    WITH due AS (
        SELECT id FROM public.payouts
        WHERE status = 'processing'
          AND sent_at IS NULL
          AND account_number IS NOT NULL
          AND bank_code IS NOT NULL
        ORDER BY created_at
        LIMIT greatest(p_limit, 1)
        FOR UPDATE SKIP LOCKED
    )
    UPDATE public.payouts p
    SET sent_at = now()
    FROM due
    WHERE p.id = due.id
    RETURNING p.*;
END;
$$;

-- ------------------------------------------------------------------------------
-- 4. SERVER RPC: release_payout
--   Xendit could not be reached: try again on the next run.
-- ------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.release_payout(p_payout_id UUID)
RETURNS VOID
LANGUAGE sql
SECURITY DEFINER
SET search_path = public
AS $$
    UPDATE public.payouts
    SET sent_at = NULL
    WHERE id = p_payout_id
      AND status = 'processing'
      AND reference IS NULL;
$$;

-- ------------------------------------------------------------------------------
-- 5. SERVER RPC: record_payout_result
--   Saves Xendit's payout id and status. SUCCEEDED completes the payout;
--   FAILED, CANCELLED and REVERSED fail it. Other statuses (ACCEPTED,
--   REQUESTED) only update provider_status.
-- ------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.record_payout_result(
    p_payout_id UUID,
    p_reference TEXT,
    p_provider_status TEXT,
    p_failure TEXT DEFAULT NULL
)
RETURNS public.payouts
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_payout public.payouts;
    v_status TEXT := upper(coalesce(p_provider_status, ''));
BEGIN
    SELECT * INTO v_payout FROM public.payouts WHERE id = p_payout_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Payout not found.' USING ERRCODE = 'P0002';
    END IF;

    IF v_payout.reference IS NOT NULL
       AND p_reference IS NOT NULL
       AND v_payout.reference <> p_reference THEN
        RAISE EXCEPTION 'Payout reference does not match.' USING ERRCODE = '22023';
    END IF;

    UPDATE public.payouts
    SET reference = coalesce(reference, p_reference),
        provider_status = v_status,
        status = CASE
            WHEN v_status = 'SUCCEEDED' AND status = 'processing' THEN 'completed'::public.payout_status
            WHEN v_status IN ('FAILED', 'CANCELLED', 'REVERSED') THEN 'failed'::public.payout_status
            ELSE status
        END,
        completed_at = CASE
            WHEN v_status = 'SUCCEEDED' AND status = 'processing' THEN now()
            WHEN v_status IN ('FAILED', 'CANCELLED', 'REVERSED') THEN NULL
            ELSE completed_at
        END,
        failure_reason = CASE
            WHEN v_status IN ('FAILED', 'CANCELLED', 'REVERSED')
                THEN coalesce(nullif(btrim(p_failure), ''), v_status)
            ELSE failure_reason
        END
    WHERE id = p_payout_id
    RETURNING * INTO v_payout;

    RETURN v_payout;
END;
$$;

REVOKE ALL ON FUNCTION public.claim_payouts_to_send(INT) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.release_payout(UUID) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.record_payout_result(UUID, TEXT, TEXT, TEXT) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.claim_payouts_to_send(INT) TO service_role;
GRANT EXECUTE ON FUNCTION public.release_payout(UUID) TO service_role;
GRANT EXECUTE ON FUNCTION public.record_payout_result(UUID, TEXT, TEXT, TEXT) TO service_role;

-- ------------------------------------------------------------------------------
-- 6. SCHEDULED: send due payouts every 5 minutes
--   The function takes no input and only sends payouts that are already due,
--   so it needs no token (deployed with --no-verify-jwt).
-- ------------------------------------------------------------------------------
DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'send-vendor-payouts') THEN
        PERFORM cron.unschedule('send-vendor-payouts');
    END IF;
END $$;

SELECT cron.schedule(
    'send-vendor-payouts',
    '*/5 * * * *',
    $$
    SELECT net.http_post(
        url := 'https://kkrmdpwwruhttzxeghty.supabase.co/functions/v1/xendit-send-payouts',
        headers := '{"Content-Type": "application/json"}'::jsonb,
        body := '{}'::jsonb
    );
    $$
);

COMMIT;
