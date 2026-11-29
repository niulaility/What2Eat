-- ==============================================================================
-- W2E-38 follow-up: a rejected vendor can change everything before
-- resubmitting — any document (not only rejected ones), the optional
-- documents, the business logo, the business details and the universities
-- served. Replaced documents go back to "pending" for the administrator.
-- Safe to re-run.
-- ==============================================================================

-- Replaced by replace_vendor_documents below.
DROP FUNCTION IF EXISTS public.replace_vendor_document(uuid, text);

-- ------------------------------------------------------------------------------
-- Replace every file of one document type with newly uploaded files.
-- ------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.replace_vendor_documents(
    p_document_type text,
    p_file_paths text[]
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
    v_vendor_id uuid;
    v_type public.vendor_doc_type;
    v_count integer := COALESCE(pg_catalog.cardinality(p_file_paths), 0);
    v_max integer := 1;
    v_path text;
BEGIN
    SELECT v.id INTO v_vendor_id
    FROM public.vendors v
    WHERE v.user_id = auth.uid()
      AND v.status = 'rejected'::public.vendor_status;

    IF v_vendor_id IS NULL THEN
        RAISE EXCEPTION 'Documents can only be changed on a rejected application'
            USING ERRCODE = 'P0002';
    END IF;

    IF p_document_type IS NULL OR p_document_type NOT IN (
        'ic_front', 'ic_back', 'selfie', 'ssm', 'kkm', 'typhoid', 'kitchen'
    ) THEN
        RAISE EXCEPTION 'Unknown document type'
            USING ERRCODE = '22023';
    END IF;
    v_type := p_document_type::public.vendor_doc_type;

    -- Up to 6 kitchen photos; every other type has exactly one file.
    IF v_type = 'kitchen'::public.vendor_doc_type THEN
        v_max := 6;
    END IF;

    IF v_count < 1 OR v_count > v_max THEN
        RAISE EXCEPTION 'Choose one photo for this document (up to 6 kitchen photos)'
            USING ERRCODE = '22023';
    END IF;

    -- Every file must be the vendor's own, already uploaded.
    FOREACH v_path IN ARRAY p_file_paths LOOP
        IF v_path IS NULL
           OR pg_catalog.split_part(v_path, '/', 1) <> auth.uid()::text
           OR NOT EXISTS (
               SELECT 1 FROM storage.objects o
               WHERE o.bucket_id = 'vendor-documents' AND o.name = v_path
           ) THEN
            RAISE EXCEPTION 'Upload the replacement file before submitting it'
                USING ERRCODE = '22023';
        END IF;
    END LOOP;

    DELETE FROM public.vendor_documents
    WHERE vendor_id = v_vendor_id AND document_type = v_type;

    INSERT INTO public.vendor_documents (vendor_id, document_type, file_url)
    SELECT v_vendor_id, v_type, path
    FROM pg_catalog.unnest(p_file_paths) AS t(path);
END;
$$;

REVOKE ALL ON FUNCTION public.replace_vendor_documents(text, text[]) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.replace_vendor_documents(text, text[]) TO authenticated;

-- ------------------------------------------------------------------------------
-- Resubmit with updated details, optionally a new logo and universities.
-- ------------------------------------------------------------------------------
DROP FUNCTION IF EXISTS public.resubmit_vendor_application(text, text, text, text);

CREATE OR REPLACE FUNCTION public.resubmit_vendor_application(
    p_business_name text,
    p_business_description text,
    p_business_contact_number text,
    p_business_address text,
    p_logo_url text DEFAULT NULL,
    p_university_ids uuid[] DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
    v_vendor_id uuid;
BEGIN
    SELECT v.id INTO v_vendor_id
    FROM public.vendors v
    WHERE v.user_id = auth.uid()
      AND v.status = 'rejected'::public.vendor_status;

    IF v_vendor_id IS NULL THEN
        RAISE EXCEPTION 'There is no rejected application to resubmit'
            USING ERRCODE = 'P0002';
    END IF;

    IF EXISTS (
        SELECT 1 FROM public.vendor_documents d
        WHERE d.vendor_id = v_vendor_id
          AND d.verification_status = 'rejected'::public.verification_status
    ) THEN
        RAISE EXCEPTION 'Replace every rejected document before resubmitting'
            USING ERRCODE = '22023';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM pg_catalog.unnest(ARRAY['ic_front', 'ic_back', 'selfie', 'typhoid', 'kitchen']) AS t(doc_type)
        WHERE NOT EXISTS (
            SELECT 1 FROM public.vendor_documents d
            WHERE d.vendor_id = v_vendor_id
              AND d.document_type::text = t.doc_type
        )
    ) THEN
        RAISE EXCEPTION 'A required document is missing from this application'
            USING ERRCODE = '22023';
    END IF;

    IF pg_catalog.btrim(COALESCE(p_business_contact_number, '')) = '' THEN
        RAISE EXCEPTION 'Enter a business contact number'
            USING ERRCODE = '22023';
    END IF;

    -- A new logo must be the vendor's own upload in the public logo bucket.
    IF p_logo_url IS NOT NULL AND pg_catalog.strpos(
        p_logo_url,
        '/storage/v1/object/public/vendor-logos/' || auth.uid()::text || '/'
    ) = 0 THEN
        RAISE EXCEPTION 'Upload the new logo before submitting it'
            USING ERRCODE = '22023';
    END IF;

    IF p_university_ids IS NOT NULL THEN
        IF pg_catalog.cardinality(p_university_ids) = 0 THEN
            RAISE EXCEPTION 'Select at least one university'
                USING ERRCODE = '22023';
        END IF;
        IF EXISTS (
            SELECT 1 FROM pg_catalog.unnest(p_university_ids) AS t(id)
            WHERE NOT EXISTS (
                SELECT 1 FROM public.universities u
                WHERE u.id = t.id AND u.is_active
            )
        ) THEN
            RAISE EXCEPTION 'Select only universities that are currently offered'
                USING ERRCODE = '22023';
        END IF;
        DELETE FROM public.vendor_universities WHERE vendor_id = v_vendor_id;
        INSERT INTO public.vendor_universities (vendor_id, university_id)
        SELECT DISTINCT v_vendor_id, t.id
        FROM pg_catalog.unnest(p_university_ids) AS t(id);
    END IF;

    -- The table's CHECK constraints validate the remaining fields.
    UPDATE public.vendors
    SET business_name = pg_catalog.btrim(p_business_name),
        business_description = pg_catalog.btrim(p_business_description),
        business_contact_number = pg_catalog.btrim(p_business_contact_number),
        business_address = pg_catalog.btrim(p_business_address),
        logo_url = COALESCE(p_logo_url, logo_url),
        status = 'pending'::public.vendor_status,
        rejection_reason = NULL,
        reviewed_at = NULL,
        submitted_at = pg_catalog.now()
    WHERE id = v_vendor_id;
END;
$$;

REVOKE ALL ON FUNCTION public.resubmit_vendor_application(text, text, text, text, text, uuid[]) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.resubmit_vendor_application(text, text, text, text, text, uuid[]) TO authenticated;
