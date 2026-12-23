-- ==============================================================================
-- Vendor payout details
-- ==============================================================================
-- Vendors are paid automatically after each menu closes, so every vendor
-- must save a complete payout bank account before creating a menu.
--
-- - vendor_bank_accounts gains bank_code (the bank's SWIFT/BIC code, which
--   the payout gateway uses to route the transfer) and account_type
--   (individual or business account holder). The table had no rows when
--   this was written, so the new columns are required straight away.
-- - payouts copy bank_code and account_type too, like the other bank fields.
-- - A vendor cannot create a menu without a saved payout account.
-- - Vendors can add and change their payout account but not delete it, so a
--   payout is never left without a destination.
-- ==============================================================================

BEGIN;

-- ------------------------------------------------------------------------------
-- 1. Payout account fields
-- ------------------------------------------------------------------------------
ALTER TABLE public.vendor_bank_accounts
    ADD COLUMN IF NOT EXISTS bank_code TEXT NOT NULL,
    ADD COLUMN IF NOT EXISTS account_type TEXT NOT NULL;

ALTER TABLE public.vendor_bank_accounts
    DROP CONSTRAINT IF EXISTS bank_code_format,
    ADD CONSTRAINT bank_code_format
        CHECK (bank_code ~ '^[A-Z0-9]{8}([A-Z0-9]{3})?$'),
    DROP CONSTRAINT IF EXISTS account_type_valid,
    ADD CONSTRAINT account_type_valid
        CHECK (account_type IN ('individual', 'business')),
    DROP CONSTRAINT IF EXISTS account_holder_length,
    ADD CONSTRAINT account_holder_length
        CHECK (char_length(account_holder_name) <= 255);

ALTER TABLE public.payouts
    ADD COLUMN IF NOT EXISTS bank_code TEXT,
    ADD COLUMN IF NOT EXISTS account_type TEXT;

-- ------------------------------------------------------------------------------
-- 2. Vendors add and edit their own account, but never delete it
-- ------------------------------------------------------------------------------
DROP POLICY IF EXISTS "Vendors manage own bank account" ON public.vendor_bank_accounts;

DROP POLICY IF EXISTS "Vendors add own bank account" ON public.vendor_bank_accounts;
CREATE POLICY "Vendors add own bank account"
    ON public.vendor_bank_accounts FOR INSERT TO authenticated
    WITH CHECK (EXISTS (
        SELECT 1 FROM public.vendors v
        WHERE v.id = vendor_bank_accounts.vendor_id AND v.user_id = auth.uid()
    ));

DROP POLICY IF EXISTS "Vendors update own bank account" ON public.vendor_bank_accounts;
CREATE POLICY "Vendors update own bank account"
    ON public.vendor_bank_accounts FOR UPDATE TO authenticated
    USING (EXISTS (
        SELECT 1 FROM public.vendors v
        WHERE v.id = vendor_bank_accounts.vendor_id AND v.user_id = auth.uid()
    ))
    WITH CHECK (EXISTS (
        SELECT 1 FROM public.vendors v
        WHERE v.id = vendor_bank_accounts.vendor_id AND v.user_id = auth.uid()
    ));

REVOKE DELETE ON public.vendor_bank_accounts FROM authenticated;
GRANT SELECT, INSERT, UPDATE ON public.vendor_bank_accounts TO authenticated;

-- ------------------------------------------------------------------------------
-- 3. No menu without a payout account
-- ------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.require_vendor_payout_account()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM public.vendor_bank_accounts b
        WHERE b.vendor_id = NEW.vendor_id
    ) THEN
        RAISE EXCEPTION 'Add your payout bank account in your profile before creating a menu.'
            USING ERRCODE = 'P0001';
    END IF;
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trigger_require_vendor_payout_account ON public.menus;
CREATE TRIGGER trigger_require_vendor_payout_account
    BEFORE INSERT ON public.menus
    FOR EACH ROW
    EXECUTE FUNCTION public.require_vendor_payout_account();

-- ------------------------------------------------------------------------------
-- 4. Payouts copy the full payout account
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
        bank_name, bank_code, account_type, account_holder_name, account_number
    )
    SELECT m.vendor_id,
           m.id,
           count(o.id),
           sum(o.total_amount + o.voucher_amount),
           sum(o.total_amount + o.voucher_amount),
           b.bank_name,
           b.bank_code,
           b.account_type,
           b.account_holder_name,
           b.account_number
    FROM public.menus m
    JOIN public.orders o ON o.menu_id = m.id AND o.status = 'confirmed'
    LEFT JOIN public.vendor_bank_accounts b ON b.vendor_id = m.vendor_id
    WHERE m.order_closing_at <= now()
      AND NOT EXISTS (SELECT 1 FROM public.payouts p WHERE p.menu_id = m.id)
    GROUP BY m.vendor_id, m.id, b.bank_name, b.bank_code, b.account_type,
             b.account_holder_name, b.account_number
    ON CONFLICT (menu_id) DO NOTHING;
    GET DIAGNOSTICS v_count = ROW_COUNT;
    RETURN v_count;
END;
$$;

COMMIT;
