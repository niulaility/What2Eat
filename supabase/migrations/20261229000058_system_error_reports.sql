-- ==============================================================================
-- System error reports
-- ==============================================================================
-- 1. Customers and vendors report a problem with the app: a description and
--    an optional screenshot (submit_error_report).
-- 2. Every admin is notified of each new report.
-- 3. Admins review the report, move it from open to in review to resolved,
--    and can note what they found or did (update_error_report).
--
-- Reporters see only their own reports; admins see all of them.
-- ==============================================================================

BEGIN;

-- ------------------------------------------------------------------------------
-- 1. Table
-- ------------------------------------------------------------------------------
DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_type WHERE typname = 'error_report_status') THEN
        CREATE TYPE public.error_report_status AS ENUM ('open', 'in_review', 'resolved');
    END IF;
END $$;

CREATE TABLE IF NOT EXISTS public.error_reports (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    reporter_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    -- The reporter's role when the report was sent, for filtering.
    reporter_role public.user_role NOT NULL,
    description TEXT NOT NULL,
    screenshot_path TEXT,
    status public.error_report_status NOT NULL DEFAULT 'open',
    admin_note TEXT,
    resolved_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    resolved_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),

    CONSTRAINT error_report_description_length CHECK (
        char_length(btrim(description)) BETWEEN 10 AND 2000
    ),
    CONSTRAINT error_report_note_length CHECK (
        admin_note IS NULL OR char_length(admin_note) <= 1000
    ),
    CONSTRAINT error_report_resolved_when_done CHECK (
        (status = 'resolved') = (resolved_at IS NOT NULL)
    )
);

CREATE INDEX IF NOT EXISTS error_reports_status_idx
    ON public.error_reports (status, created_at DESC);
CREATE INDEX IF NOT EXISTS error_reports_reporter_idx
    ON public.error_reports (reporter_id, created_at DESC);

DROP TRIGGER IF EXISTS error_reports_updated_at ON public.error_reports;
CREATE TRIGGER error_reports_updated_at
    BEFORE UPDATE ON public.error_reports
    FOR EACH ROW EXECUTE FUNCTION public.handle_updated_at();

ALTER TABLE public.error_reports ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Reporters see their own reports and admins see all" ON public.error_reports;
CREATE POLICY "Reporters see their own reports and admins see all"
    ON public.error_reports FOR SELECT
    TO authenticated
    USING (reporter_id = auth.uid() OR public.is_admin());

-- Written only through the functions below.
REVOKE ALL ON public.error_reports FROM anon, authenticated;
GRANT SELECT ON public.error_reports TO authenticated;

-- ------------------------------------------------------------------------------
-- 2. Sending a report
-- ------------------------------------------------------------------------------
-- p_screenshot_path: a file already uploaded to the error-screenshots bucket
-- under "<user id>/", or NULL.
CREATE OR REPLACE FUNCTION public.submit_error_report(
    p_description TEXT,
    p_screenshot_path TEXT DEFAULT NULL
)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_role public.user_role;
    v_description TEXT := btrim(coalesce(p_description, ''));
    v_screenshot TEXT := nullif(btrim(p_screenshot_path), '');
    v_report_id UUID;
BEGIN
    SELECT role INTO v_role FROM public.profiles WHERE id = auth.uid();
    IF v_role IS NULL OR v_role = 'admin' THEN
        RAISE EXCEPTION 'Only customers and vendors can send error reports.'
            USING ERRCODE = '42501';
    END IF;

    IF char_length(v_description) < 10 THEN
        RAISE EXCEPTION 'Please describe the problem in at least 10 characters.'
            USING ERRCODE = '22023';
    END IF;
    IF char_length(v_description) > 2000 THEN
        RAISE EXCEPTION 'The description can be at most 2000 characters.'
            USING ERRCODE = '22023';
    END IF;

    IF v_screenshot IS NOT NULL AND (
        split_part(v_screenshot, '/', 1) <> auth.uid()::TEXT
        OR NOT EXISTS (
            SELECT 1 FROM storage.objects
            WHERE bucket_id = 'error-screenshots' AND name = v_screenshot
        )
    ) THEN
        RAISE EXCEPTION 'The screenshot could not be found. Please add it again.'
            USING ERRCODE = '22023';
    END IF;

    INSERT INTO public.error_reports (reporter_id, reporter_role, description, screenshot_path)
    VALUES (auth.uid(), v_role, v_description, v_screenshot)
    RETURNING id INTO v_report_id;

    RETURN v_report_id;
END;
$$;

-- ------------------------------------------------------------------------------
-- 3. Admins are notified of every new report
-- ------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.notify_new_error_report()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_summary TEXT := left(regexp_replace(NEW.description, '\s+', ' ', 'g'), 100);
BEGIN
    IF char_length(NEW.description) > 100 THEN
        v_summary := v_summary || '…';
    END IF;

    PERFORM public.create_notification(
        p.id, 'error_report_submitted', 'New error report',
        format('A %s reported a problem: %s',
               CASE WHEN NEW.reporter_role = 'vendor' THEN 'vendor' ELSE 'customer' END,
               v_summary),
        'error_report', NEW.id,
        jsonb_build_object('reporter_role', NEW.reporter_role)
    )
    FROM public.profiles p
    WHERE p.role = 'admin' AND p.is_active;

    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS error_reports_notify_admins ON public.error_reports;
CREATE TRIGGER error_reports_notify_admins
    AFTER INSERT ON public.error_reports
    FOR EACH ROW EXECUTE FUNCTION public.notify_new_error_report();

-- ------------------------------------------------------------------------------
-- 4. Admins handle a report
-- ------------------------------------------------------------------------------
-- p_note: NULL keeps the current note; an empty string clears it.
CREATE OR REPLACE FUNCTION public.update_error_report(
    p_report_id UUID,
    p_status public.error_report_status,
    p_note TEXT DEFAULT NULL
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_note TEXT := btrim(p_note);
BEGIN
    IF NOT public.is_admin() THEN
        RAISE EXCEPTION 'Only administrators can update error reports.'
            USING ERRCODE = '42501';
    END IF;
    IF p_status IS NULL THEN
        RAISE EXCEPTION 'Choose a status.' USING ERRCODE = '22023';
    END IF;
    IF char_length(v_note) > 1000 THEN
        RAISE EXCEPTION 'The note can be at most 1000 characters.' USING ERRCODE = '22023';
    END IF;

    UPDATE public.error_reports
    SET status = p_status,
        admin_note = CASE
            WHEN p_note IS NULL THEN admin_note
            ELSE nullif(v_note, '')
        END,
        resolved_by = CASE WHEN p_status = 'resolved' THEN auth.uid() END,
        resolved_at = CASE
            WHEN p_status = 'resolved' THEN coalesce(
                CASE WHEN status = 'resolved' THEN resolved_at END, now()
            )
        END
    WHERE id = p_report_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Error report not found.' USING ERRCODE = 'P0002';
    END IF;
END;
$$;

REVOKE ALL ON FUNCTION public.notify_new_error_report() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.submit_error_report(TEXT, TEXT) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.update_error_report(UUID, public.error_report_status, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.submit_error_report(TEXT, TEXT) TO authenticated;
GRANT EXECUTE ON FUNCTION public.update_error_report(UUID, public.error_report_status, TEXT) TO authenticated;

-- ------------------------------------------------------------------------------
-- 5. Storage bucket: error-screenshots (private)
-- ------------------------------------------------------------------------------
-- Files are stored as "<user id>/<file name>".
INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES (
    'error-screenshots',
    'error-screenshots',
    false,
    5242880, -- 5 MB
    ARRAY['image/jpeg', 'image/png', 'image/webp']
)
ON CONFLICT (id) DO UPDATE SET
    public = false,
    file_size_limit = EXCLUDED.file_size_limit,
    allowed_mime_types = EXCLUDED.allowed_mime_types;

DROP POLICY IF EXISTS "Error screenshots are visible to the reporter and admins" ON storage.objects;
CREATE POLICY "Error screenshots are visible to the reporter and admins"
    ON storage.objects FOR SELECT
    TO authenticated
    USING (
        bucket_id = 'error-screenshots'
        AND (auth.uid()::TEXT = (storage.foldername(name))[1] OR public.is_admin())
    );

DROP POLICY IF EXISTS "Users upload their own error screenshots" ON storage.objects;
CREATE POLICY "Users upload their own error screenshots"
    ON storage.objects FOR INSERT
    TO authenticated
    WITH CHECK (
        bucket_id = 'error-screenshots'
        AND auth.uid()::TEXT = (storage.foldername(name))[1]
    );

COMMIT;
