-- ==============================================================================
-- W2E-38 follow-up: vendors must not be able to add documents that are
-- already marked verified or rejected.
--
-- The INSERT policy only checked ownership, so a vendor calling the API
-- directly could insert a document with verification_status = 'verified'
-- and skip the administrator's check that approval depends on (W2E-37).
-- New documents must start unchecked with no review note, and can only be
-- added while the application is pending (registration) or rejected
-- (adding a missing document before resubmitting). Safe to re-run.
-- ==============================================================================

DROP POLICY IF EXISTS "Vendors can insert their own documents" ON public.vendor_documents;

CREATE POLICY "Vendors can insert their own documents"
    ON public.vendor_documents
    FOR INSERT
    TO authenticated
    WITH CHECK (
        verification_status = 'pending'::public.verification_status
        AND review_note IS NULL
        AND reviewed_at IS NULL
        AND EXISTS (
            SELECT 1 FROM public.vendors v
            WHERE v.id = vendor_documents.vendor_id
              AND v.user_id = auth.uid()
              AND v.status IN (
                  'pending'::public.vendor_status,
                  'rejected'::public.vendor_status
              )
        )
    );
