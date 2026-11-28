-- ==============================================================================
-- W2E-37: Administrators verify or reject each submitted vendor document.
--
-- Documents have no UPDATE policy, so status changes go through this
-- administrator-only function. Documents can only change while their
-- application is still pending. Safe to re-run.
-- ==============================================================================

ALTER TABLE public.vendor_documents
    ADD COLUMN IF NOT EXISTS review_note text,
    ADD COLUMN IF NOT EXISTS reviewed_at timestamptz;

CREATE OR REPLACE FUNCTION public.set_vendor_document_verification(
    p_document_id uuid,
    p_status text,
    p_note text DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
    v_status public.verification_status;
    v_note text := NULLIF(pg_catalog.btrim(p_note), '');
BEGIN
    IF NOT public.is_admin() THEN
        RAISE EXCEPTION 'Only administrators can verify vendor documents'
            USING ERRCODE = '42501';
    END IF;

    IF p_status NOT IN ('pending', 'verified', 'rejected') THEN
        RAISE EXCEPTION 'Status must be pending, verified or rejected'
            USING ERRCODE = '22023';
    END IF;

    IF p_status = 'rejected' AND v_note IS NULL THEN
        RAISE EXCEPTION 'A note is required when rejecting a document'
            USING ERRCODE = '22023';
    END IF;

    IF pg_catalog.char_length(v_note) > 300 THEN
        RAISE EXCEPTION 'The note must be 300 characters or fewer'
            USING ERRCODE = '22023';
    END IF;

    v_status := p_status::public.verification_status;

    UPDATE public.vendor_documents d
    SET verification_status = v_status,
        review_note = CASE WHEN v_status = 'rejected'::public.verification_status
                           THEN v_note ELSE NULL END,
        reviewed_at = CASE WHEN v_status = 'pending'::public.verification_status
                           THEN NULL ELSE pg_catalog.now() END
    FROM public.vendors v
    WHERE d.id = p_document_id
      AND v.id = d.vendor_id
      AND v.status = 'pending'::public.vendor_status;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Document does not exist or its application was already reviewed'
            USING ERRCODE = 'P0002';
    END IF;
END;
$$;

REVOKE ALL ON FUNCTION public.set_vendor_document_verification(uuid, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.set_vendor_document_verification(uuid, text, text) TO authenticated;
