-- ==============================================================================
-- W2E-38 follow-up: the suspended sign-in message doubled the full stop when
-- the administrator's reason already ended with one ("...re-inspection..").
-- Strip trailing full stops from the reason before adding our own. Safe to
-- re-run.
-- ==============================================================================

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
    v_status public.vendor_status;
    v_is_active boolean;
    v_reason text;
BEGIN
    SELECT p.role::text INTO v_role
    FROM public.profiles p
    WHERE p.id = v_user_id;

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
