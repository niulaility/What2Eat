-- ==============================================================================
-- W2E-109: Suspend or reactivate user accounts, and profile privacy.
--
--  1. Profiles: a user can read only their own profile; administrators can
--     read all. Chat gets other participants' names through
--     chat_participant_profiles(), never email or phone.
--  2. The anonymous username -> email lookup is removed. Registration checks
--     usernames with is_username_available(); username sign-in goes through
--     the sign-in-with-username Edge Function, which never returns the email.
--  3. Administrators suspend (with a reason) or reactivate student and
--     vendor accounts. Suspended accounts cannot sign in, send messages or
--     start conversations, and a suspended vendor's business is hidden.
--
-- Safe to re-run.
-- ==============================================================================

-- ------------------------------------------------------------------------------
-- Helper: is an account active? (SECURITY DEFINER so policies can use it
-- without exposing profile rows.)
-- ------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.is_account_active(p_user_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
    SELECT COALESCE(
        (SELECT p.is_active FROM public.profiles p WHERE p.id = p_user_id),
        false
    );
$$;

REVOKE ALL ON FUNCTION public.is_account_active(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.is_account_active(uuid) TO authenticated;

-- ------------------------------------------------------------------------------
-- 1. Profile privacy
-- ------------------------------------------------------------------------------
DROP POLICY IF EXISTS "Profiles are viewable by authenticated users" ON public.profiles;
DROP POLICY IF EXISTS "Own profile or administrator read" ON public.profiles;

CREATE POLICY "Own profile or administrator read"
    ON public.profiles
    FOR SELECT
    TO authenticated
    USING (id = auth.uid() OR public.is_admin());

-- Names of the other participants in the caller's own conversations.
CREATE OR REPLACE FUNCTION public.chat_participant_profiles(p_ids uuid[])
RETURNS TABLE (id uuid, full_name text, username text, is_active boolean)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
    SELECT p.id, p.full_name, p.username, p.is_active
    FROM public.profiles p
    WHERE p.id = ANY (p_ids)
      AND (
          p.id = auth.uid()
          OR EXISTS (
              SELECT 1
              FROM public.conversations c
              JOIN public.vendors v ON v.id = c.vendor_id
              WHERE c.customer_id = p.id
                AND v.user_id = auth.uid()
          )
          OR EXISTS (
              SELECT 1
              FROM public.conversations c
              JOIN public.vendors v ON v.id = c.vendor_id
              WHERE v.user_id = p.id
                AND c.customer_id = auth.uid()
          )
      );
$$;

REVOKE ALL ON FUNCTION public.chat_participant_profiles(uuid[]) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.chat_participant_profiles(uuid[]) TO authenticated;

-- ------------------------------------------------------------------------------
-- 2. Username checks without revealing email addresses
-- ------------------------------------------------------------------------------
DROP FUNCTION IF EXISTS public.get_email_by_username(text);

-- True when nobody uses the username, or when it already belongs to the
-- account with p_email (a vendor resuming an unfinished registration).
CREATE OR REPLACE FUNCTION public.is_username_available(
    p_username text,
    p_email text DEFAULT NULL
)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
    SELECT NOT EXISTS (
        SELECT 1 FROM public.profiles p
        WHERE pg_catalog.lower(p.username) = pg_catalog.lower(pg_catalog.btrim(p_username))
          AND (
              p_email IS NULL
              OR pg_catalog.lower(p.email) <> pg_catalog.lower(pg_catalog.btrim(p_email))
          )
    );
$$;

REVOKE ALL ON FUNCTION public.is_username_available(text, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.is_username_available(text, text) TO anon, authenticated;

-- ------------------------------------------------------------------------------
-- 3. Account suspension
-- ------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.set_account_suspension(
    p_user_id uuid,
    p_suspend boolean,
    p_reason text DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
    v_reason text := NULLIF(pg_catalog.btrim(p_reason), '');
BEGIN
    IF NOT public.is_admin() THEN
        RAISE EXCEPTION 'Only administrators can suspend accounts'
            USING ERRCODE = '42501';
    END IF;

    IF p_suspend AND v_reason IS NULL THEN
        RAISE EXCEPTION 'A reason is required when suspending an account'
            USING ERRCODE = '22023';
    END IF;

    IF pg_catalog.char_length(v_reason) > 300 THEN
        RAISE EXCEPTION 'The reason must be 300 characters or fewer'
            USING ERRCODE = '22023';
    END IF;

    UPDATE public.profiles
    SET is_active = NOT p_suspend,
        suspended_at = CASE WHEN p_suspend THEN pg_catalog.now() ELSE NULL END,
        suspension_reason = CASE WHEN p_suspend THEN v_reason ELSE NULL END
    WHERE id = p_user_id
      AND role IN ('student'::public.user_role, 'vendor'::public.user_role)
      AND is_active = p_suspend;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Account is not a student or vendor account in that state'
            USING ERRCODE = 'P0002';
    END IF;
END;
$$;

REVOKE ALL ON FUNCTION public.set_account_suspension(uuid, boolean, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.set_account_suspension(uuid, boolean, text) TO authenticated;

-- Sign-in: suspended accounts (any role) and suspended vendors are refused.
CREATE OR REPLACE FUNCTION public.enforce_vendor_approval_for_auth(input_event jsonb)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
    v_user_id uuid := NULLIF(input_event->'claims'->>'sub', '')::uuid;
    v_role text;
    v_account_active boolean;
    v_account_reason text;
    v_status public.vendor_status;
    v_is_active boolean;
    v_reason text;
BEGIN
    SELECT p.role::text, p.is_active,
           NULLIF(pg_catalog.rtrim(pg_catalog.btrim(p.suspension_reason), '.'), '')
    INTO v_role, v_account_active, v_account_reason
    FROM public.profiles p
    WHERE p.id = v_user_id;

    IF FOUND AND v_account_active IS FALSE THEN
        RETURN pg_catalog.jsonb_build_object(
            'error', pg_catalog.jsonb_build_object(
                'http_code', 403,
                'message', 'Your account is suspended'
                    || COALESCE(': ' || v_account_reason, '')
                    || '. Please contact What2Eat for assistance.'
            )
        );
    END IF;

    IF v_role = 'vendor' THEN
        SELECT v.status, v.is_active,
               NULLIF(pg_catalog.rtrim(pg_catalog.btrim(v.suspension_reason), '.'), '')
        INTO v_status, v_is_active, v_reason
        FROM public.vendors v
        WHERE v.user_id = v_user_id;

        -- Pending and rejected vendors sign in to a status screen; the app
        -- and the row-level policies keep them out of vendor features.
        IF FOUND AND v_status = 'approved'::public.vendor_status
                 AND NOT v_is_active THEN
            RETURN pg_catalog.jsonb_build_object(
                'error', pg_catalog.jsonb_build_object(
                    'http_code', 403,
                    'message', 'Your vendor account is suspended'
                        || COALESCE(': ' || v_reason, '')
                        || '. Please contact What2Eat for assistance.'
                )
            );
        END IF;
    END IF;

    RETURN input_event;
END;
$$;

REVOKE ALL ON FUNCTION public.enforce_vendor_approval_for_auth(jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.enforce_vendor_approval_for_auth(jsonb) TO supabase_auth_admin;

-- Suspended accounts lose vendor features even with an unexpired token.
CREATE OR REPLACE FUNCTION public.is_active_vendor_owner(p_vendor_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
    SELECT EXISTS (
        SELECT 1 FROM public.vendors v
        JOIN public.profiles p ON p.id = v.user_id
        WHERE v.id = p_vendor_id
          AND v.user_id = auth.uid()
          AND v.status = 'approved'::public.vendor_status
          AND v.is_active
          AND p.is_active
    );
$$;

-- A suspended vendor's business is hidden from everyone but its owner and
-- administrators.
DROP POLICY IF EXISTS "Vendors and admins can view vendor applications" ON public.vendors;
CREATE POLICY "Vendors and admins can view vendor applications"
    ON public.vendors
    FOR SELECT
    TO authenticated
    USING (
        auth.uid() = user_id
        OR public.is_admin()
        OR (
            status = 'approved'::public.vendor_status
            AND public.is_account_active(user_id)
        )
    );

-- Suspended accounts cannot start conversations or send messages.
DROP POLICY IF EXISTS "Customers can initiate conversation with approved vendor" ON public.conversations;
CREATE POLICY "Customers can initiate conversation with approved vendor"
    ON public.conversations
    FOR INSERT
    TO authenticated
    WITH CHECK (
        customer_id = auth.uid()
        AND public.is_account_active(auth.uid())
        AND EXISTS (
            SELECT 1 FROM public.vendors v
            WHERE v.id = conversations.vendor_id
              AND v.status = 'approved'::public.vendor_status
              AND v.is_active
              AND public.is_account_active(v.user_id)
        )
    );

DROP POLICY IF EXISTS "Participants can send messages" ON public.messages;
CREATE POLICY "Participants can send messages"
    ON public.messages
    FOR INSERT
    TO authenticated
    WITH CHECK (
        sender_id = auth.uid()
        AND public.is_account_active(auth.uid())
        AND EXISTS (
            SELECT 1 FROM public.conversations c
            WHERE c.id = messages.conversation_id
              AND (
                  c.customer_id = auth.uid()
                  OR EXISTS (
                      SELECT 1 FROM public.vendors v
                      WHERE v.id = c.vendor_id
                        AND v.user_id = auth.uid()
                  )
              )
        )
    );
