-- ==============================================================================
-- W2E-113: Administrators manage supported universities.
--
-- Admin-only insert/update/delete policies already exist. This adds the
-- rules the app relies on:
--  - A university that students or vendors use cannot be deleted (deleting
--    would silently remove vendor coverage and clear students' campus);
--    it can be turned off instead, which hides it from registration and
--    campus pickers while existing links stay.
--  - The built-in "Other university" row (code 'other') cannot be turned
--    off, renamed to another code or deleted.
--  - Codes are stored lower-case; names and codes are unique ignoring case.
--  - university_usage() gives administrators per-university counts.
--
-- Safe to re-run.
-- ==============================================================================

CREATE UNIQUE INDEX IF NOT EXISTS universities_name_lower_key
    ON public.universities (pg_catalog.lower(name));
CREATE UNIQUE INDEX IF NOT EXISTS universities_code_lower_key
    ON public.universities (pg_catalog.lower(code));

CREATE OR REPLACE FUNCTION public.guard_university_changes()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
    IF TG_OP = 'DELETE' THEN
        IF OLD.code = 'other' THEN
            RAISE EXCEPTION 'The "Other university" option cannot be deleted'
                USING ERRCODE = '22023';
        END IF;
        IF EXISTS (SELECT 1 FROM public.customers c WHERE c.university_id = OLD.id)
           OR EXISTS (SELECT 1 FROM public.vendor_universities v WHERE v.university_id = OLD.id) THEN
            RAISE EXCEPTION 'This university is used by students or vendors; turn it off instead'
                USING ERRCODE = '23503';
        END IF;
        RETURN OLD;
    END IF;

    NEW.name := pg_catalog.regexp_replace(pg_catalog.btrim(NEW.name), '\s+', ' ', 'g');
    NEW.code := pg_catalog.lower(pg_catalog.btrim(NEW.code));
    NEW.state := NULLIF(pg_catalog.btrim(NEW.state), '');

    IF pg_catalog.char_length(NEW.name) < 3 OR pg_catalog.char_length(NEW.name) > 120 THEN
        RAISE EXCEPTION 'The name must be 3 to 120 characters'
            USING ERRCODE = '22023';
    END IF;
    IF NEW.code !~ '^[a-z0-9][a-z0-9-]{1,19}$' THEN
        RAISE EXCEPTION 'The short code must be 2 to 20 letters, numbers or dashes'
            USING ERRCODE = '22023';
    END IF;

    IF TG_OP = 'UPDATE' AND OLD.code = 'other' THEN
        IF NEW.code <> 'other' OR NOT NEW.is_active THEN
            RAISE EXCEPTION 'The "Other university" option must stay available'
                USING ERRCODE = '22023';
        END IF;
    END IF;
    IF TG_OP = 'INSERT' AND NEW.code = 'other' THEN
        RAISE EXCEPTION 'The code "other" is reserved'
            USING ERRCODE = '22023';
    END IF;

    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trigger_guard_university_changes ON public.universities;
CREATE TRIGGER trigger_guard_university_changes
    BEFORE INSERT OR UPDATE OR DELETE ON public.universities
    FOR EACH ROW EXECUTE FUNCTION public.guard_university_changes();

-- Students and vendors per university, for administrators.
CREATE OR REPLACE FUNCTION public.university_usage()
RETURNS TABLE (university_id uuid, students bigint, vendors bigint)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
    IF NOT public.is_admin() THEN
        RAISE EXCEPTION 'Only administrators can view university usage'
            USING ERRCODE = '42501';
    END IF;
    RETURN QUERY
    SELECT u.id,
           (SELECT pg_catalog.count(*) FROM public.customers c WHERE c.university_id = u.id),
           (SELECT pg_catalog.count(*) FROM public.vendor_universities v WHERE v.university_id = u.id)
    FROM public.universities u;
END;
$$;

REVOKE ALL ON FUNCTION public.university_usage() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.university_usage() TO authenticated;
