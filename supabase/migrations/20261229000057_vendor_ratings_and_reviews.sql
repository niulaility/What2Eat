-- ==============================================================================
-- Vendor ratings and reviews, and admin warnings
-- ==============================================================================
-- 1. Customers review a vendor (not an order): an optional 1-5 rating, an
--    optional comment and up to 3 photos, at least one of the three. Only a
--    customer with a confirmed order from the vendor can review them, and
--    they can write as many reviews as they like.
-- 2. Reviews can't be edited by anyone. The customer who wrote one can
--    delete it, and it is gone for good (admins can't see it either).
-- 3. Everyone signed in can read reviews: customers on the vendor's profile,
--    the vendor on their own page, admins for every vendor.
-- 4. Admins can warn a vendor with a reason. The send-vendor-warning
--    function saves the warning and emails it to the vendor.
-- ==============================================================================

BEGIN;

-- ------------------------------------------------------------------------------
-- 1. Reviews
-- ------------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.vendor_reviews (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    vendor_id UUID NOT NULL REFERENCES public.vendors(id) ON DELETE CASCADE,
    customer_id UUID NOT NULL REFERENCES public.customers(id) ON DELETE CASCADE,
    -- The reviewer's name when the review was written (profiles are private).
    customer_name TEXT NOT NULL DEFAULT 'Customer',
    rating SMALLINT,
    comment TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),

    CONSTRAINT review_rating_range CHECK (rating IS NULL OR rating BETWEEN 1 AND 5),
    CONSTRAINT review_comment_length CHECK (
        comment IS NULL OR char_length(comment) BETWEEN 1 AND 1000
    )
);

CREATE INDEX IF NOT EXISTS vendor_reviews_vendor_idx
    ON public.vendor_reviews (vendor_id, created_at DESC);
CREATE INDEX IF NOT EXISTS vendor_reviews_customer_idx
    ON public.vendor_reviews (customer_id, created_at DESC);

CREATE TABLE IF NOT EXISTS public.vendor_review_photos (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    review_id UUID NOT NULL REFERENCES public.vendor_reviews(id) ON DELETE CASCADE,
    storage_path TEXT NOT NULL UNIQUE,
    position SMALLINT NOT NULL,

    CONSTRAINT review_photo_position_range CHECK (position BETWEEN 0 AND 2),
    CONSTRAINT review_photo_position_unique UNIQUE (review_id, position)
);

-- Average rating and number of reviews per vendor. Reviews without a rating
-- count as reviews but not towards the average.
CREATE OR REPLACE VIEW public.vendor_rating_summary
WITH (security_invoker = true) AS
SELECT vendor_id,
       count(*)::INT AS review_count,
       count(rating)::INT AS rating_count,
       round(avg(rating), 1) AS average_rating
FROM public.vendor_reviews
GROUP BY vendor_id;

ALTER TABLE public.vendor_reviews ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.vendor_review_photos ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Reviews are visible to signed-in users" ON public.vendor_reviews;
CREATE POLICY "Reviews are visible to signed-in users"
    ON public.vendor_reviews FOR SELECT
    TO authenticated
    USING (true);

DROP POLICY IF EXISTS "Customers delete their own reviews" ON public.vendor_reviews;
CREATE POLICY "Customers delete their own reviews"
    ON public.vendor_reviews FOR DELETE
    TO authenticated
    USING (customer_id = public.current_customer_id());

DROP POLICY IF EXISTS "Review photos are visible to signed-in users" ON public.vendor_review_photos;
CREATE POLICY "Review photos are visible to signed-in users"
    ON public.vendor_review_photos FOR SELECT
    TO authenticated
    USING (true);

-- Reviews are written only through submit_vendor_review() and never updated.
REVOKE ALL ON public.vendor_reviews, public.vendor_review_photos FROM anon, authenticated;
GRANT SELECT, DELETE ON public.vendor_reviews TO authenticated;
GRANT SELECT ON public.vendor_review_photos TO authenticated;
REVOKE ALL ON public.vendor_rating_summary FROM anon, authenticated;
GRANT SELECT ON public.vendor_rating_summary TO authenticated;

-- ------------------------------------------------------------------------------
-- 2. Writing a review
-- ------------------------------------------------------------------------------
-- p_photo_paths: files already uploaded to the review-photos bucket under
-- "<user id>/", in display order.
CREATE OR REPLACE FUNCTION public.submit_vendor_review(
    p_vendor_id UUID,
    p_rating SMALLINT DEFAULT NULL,
    p_comment TEXT DEFAULT NULL,
    p_photo_paths TEXT[] DEFAULT '{}'
)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_customer_id UUID := public.current_customer_id();
    v_comment TEXT := nullif(btrim(p_comment), '');
    v_photos TEXT[] := coalesce(p_photo_paths, '{}');
    v_review_id UUID;
BEGIN
    IF v_customer_id IS NULL OR NOT public.is_account_active(auth.uid()) THEN
        RAISE EXCEPTION 'Only customers can write reviews.' USING ERRCODE = '42501';
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM public.vendors
        WHERE id = p_vendor_id AND status = 'approved'
    ) THEN
        RAISE EXCEPTION 'Vendor not found.' USING ERRCODE = 'P0002';
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM public.orders
        WHERE vendor_id = p_vendor_id
          AND customer_id = v_customer_id
          AND status = 'confirmed'
    ) THEN
        RAISE EXCEPTION 'You can only review vendors you''ve ordered from.'
            USING ERRCODE = '22023';
    END IF;

    IF p_rating IS NOT NULL AND p_rating NOT BETWEEN 1 AND 5 THEN
        RAISE EXCEPTION 'Choose a rating from 1 to 5 stars.' USING ERRCODE = '22023';
    END IF;
    IF char_length(v_comment) > 1000 THEN
        RAISE EXCEPTION 'Your review can be at most 1000 characters.' USING ERRCODE = '22023';
    END IF;

    IF cardinality(v_photos) > 3 THEN
        RAISE EXCEPTION 'You can add at most 3 photos.' USING ERRCODE = '22023';
    END IF;
    IF (SELECT count(DISTINCT path) FROM unnest(v_photos) AS path) <> cardinality(v_photos)
       OR EXISTS (
           SELECT 1 FROM unnest(v_photos) AS path
           WHERE split_part(path, '/', 1) <> auth.uid()::TEXT
              OR NOT EXISTS (
                  SELECT 1 FROM storage.objects o
                  WHERE o.bucket_id = 'review-photos' AND o.name = path
              )
              OR EXISTS (
                  SELECT 1 FROM public.vendor_review_photos p
                  WHERE p.storage_path = path
              )
       ) THEN
        RAISE EXCEPTION 'A photo could not be found. Please add it again.'
            USING ERRCODE = '22023';
    END IF;

    IF p_rating IS NULL AND v_comment IS NULL AND cardinality(v_photos) = 0 THEN
        RAISE EXCEPTION 'Add a rating, a comment or a photo.' USING ERRCODE = '22023';
    END IF;

    INSERT INTO public.vendor_reviews (vendor_id, customer_id, customer_name, rating, comment)
    VALUES (
        p_vendor_id,
        v_customer_id,
        coalesce(public.customer_display_name(v_customer_id), 'Customer'),
        p_rating,
        v_comment
    )
    RETURNING id INTO v_review_id;

    INSERT INTO public.vendor_review_photos (review_id, storage_path, position)
    SELECT v_review_id, photo.path, (photo.ordinality - 1)::SMALLINT
    FROM unnest(v_photos) WITH ORDINALITY AS photo(path, ordinality);

    RETURN v_review_id;
END;
$$;

REVOKE ALL ON FUNCTION public.submit_vendor_review(UUID, SMALLINT, TEXT, TEXT[]) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.submit_vendor_review(UUID, SMALLINT, TEXT, TEXT[]) TO authenticated;

-- ------------------------------------------------------------------------------
-- 3. Storage bucket: review-photos (public, like the reviews)
-- ------------------------------------------------------------------------------
-- Files are stored as "<user id>/<file name>". The customer deletes their
-- files when they delete the review.
INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES (
    'review-photos',
    'review-photos',
    true,
    5242880, -- 5 MB
    ARRAY['image/jpeg', 'image/png', 'image/webp']
)
ON CONFLICT (id) DO UPDATE SET
    public = true,
    file_size_limit = EXCLUDED.file_size_limit,
    allowed_mime_types = EXCLUDED.allowed_mime_types;

DROP POLICY IF EXISTS "Review photos are publicly accessible" ON storage.objects;
CREATE POLICY "Review photos are publicly accessible"
    ON storage.objects FOR SELECT
    USING (bucket_id = 'review-photos');

DROP POLICY IF EXISTS "Customers upload their own review photos" ON storage.objects;
CREATE POLICY "Customers upload their own review photos"
    ON storage.objects FOR INSERT
    TO authenticated
    WITH CHECK (
        bucket_id = 'review-photos'
        AND auth.uid()::TEXT = (storage.foldername(name))[1]
        AND public.current_customer_id() IS NOT NULL
    );

DROP POLICY IF EXISTS "Customers delete their own review photos" ON storage.objects;
CREATE POLICY "Customers delete their own review photos"
    ON storage.objects FOR DELETE
    TO authenticated
    USING (
        bucket_id = 'review-photos'
        AND auth.uid()::TEXT = (storage.foldername(name))[1]
    );

-- ------------------------------------------------------------------------------
-- 4. Admin warnings
-- ------------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.vendor_warnings (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    vendor_id UUID NOT NULL REFERENCES public.vendors(id) ON DELETE CASCADE,
    admin_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE RESTRICT,
    reason TEXT NOT NULL,
    email_sent_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),

    CONSTRAINT warning_reason_length CHECK (char_length(btrim(reason)) BETWEEN 10 AND 1000)
);

CREATE INDEX IF NOT EXISTS vendor_warnings_vendor_idx
    ON public.vendor_warnings (vendor_id, created_at DESC);

ALTER TABLE public.vendor_warnings ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Admins see every warning" ON public.vendor_warnings;
CREATE POLICY "Admins see every warning"
    ON public.vendor_warnings FOR SELECT
    TO authenticated
    USING (public.is_admin());

DROP POLICY IF EXISTS "Vendors see their own warnings" ON public.vendor_warnings;
CREATE POLICY "Vendors see their own warnings"
    ON public.vendor_warnings FOR SELECT
    TO authenticated
    USING (
        EXISTS (
            SELECT 1 FROM public.vendors v
            WHERE v.id = vendor_id AND v.user_id = auth.uid()
        )
    );

-- Written only through issue_vendor_warning(); email_sent_at is set by the
-- send-vendor-warning function with the service role.
REVOKE ALL ON public.vendor_warnings FROM anon, authenticated;
GRANT SELECT ON public.vendor_warnings TO authenticated;

CREATE OR REPLACE FUNCTION public.issue_vendor_warning(
    p_vendor_id UUID,
    p_reason TEXT
)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_reason TEXT := btrim(coalesce(p_reason, ''));
    v_warning_id UUID;
BEGIN
    IF NOT public.is_admin() THEN
        RAISE EXCEPTION 'Only administrators can warn vendors.' USING ERRCODE = '42501';
    END IF;
    IF char_length(v_reason) < 10 OR char_length(v_reason) > 1000 THEN
        RAISE EXCEPTION 'The reason must be 10 to 1000 characters.' USING ERRCODE = '22023';
    END IF;
    IF NOT EXISTS (
        SELECT 1 FROM public.vendors
        WHERE id = p_vendor_id AND status = 'approved'
    ) THEN
        RAISE EXCEPTION 'Vendor not found.' USING ERRCODE = 'P0002';
    END IF;

    INSERT INTO public.vendor_warnings (vendor_id, admin_id, reason)
    VALUES (p_vendor_id, auth.uid(), v_reason)
    RETURNING id INTO v_warning_id;

    RETURN v_warning_id;
END;
$$;

REVOKE ALL ON FUNCTION public.issue_vendor_warning(UUID, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.issue_vendor_warning(UUID, TEXT) TO authenticated;

COMMIT;
