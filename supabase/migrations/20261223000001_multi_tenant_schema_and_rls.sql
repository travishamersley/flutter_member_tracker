-- Dojo & Club Membership Tracker — Multi-Club Supabase Schema, Strict RLS, Storage, and RPCs
-- Supersedes legacy MySQL schema (ADR-0001 / ADR-0002) per ADR-0003.

-- =============================================================================
-- 1. Core Club, User Account, and Role Tables
-- =============================================================================

CREATE TABLE IF NOT EXISTS public.clubs (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    name text NOT NULL,
    slug text NOT NULL UNIQUE,
    join_code text NOT NULL UNIQUE,
    created_by uuid REFERENCES auth.users (id) ON DELETE SET NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT chk_clubs_name_nonempty CHECK (length(trim(name)) > 0),
    CONSTRAINT chk_clubs_slug_format CHECK (slug ~ '^[a-z0-9]+(?:-[a-z0-9]+)*$')
);

CREATE TABLE IF NOT EXISTS public.user_accounts (
    id uuid PRIMARY KEY REFERENCES auth.users (id) ON DELETE CASCADE,
    username text NOT NULL UNIQUE,
    email text,
    display_name text NOT NULL DEFAULT '',
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_user_accounts_email_lower
    ON public.user_accounts (lower(email));

CREATE TABLE IF NOT EXISTS public.roles (
    id text PRIMARY KEY,
    name text NOT NULL UNIQUE,
    description text
);

INSERT INTO public.roles (id, name, description) VALUES
    ('role_admin', 'Admin', 'Full club administration, attendance, grading, and financial access'),
    ('role_member', 'Member', 'Member portal access scoped to linked club members')
ON CONFLICT (id) DO UPDATE SET
    name = EXCLUDED.name,
    description = EXCLUDED.description;

CREATE TABLE IF NOT EXISTS public.club_user_roles (
    club_id uuid NOT NULL REFERENCES public.clubs (id) ON DELETE CASCADE,
    user_id uuid NOT NULL REFERENCES public.user_accounts (id) ON DELETE CASCADE,
    role_id text NOT NULL REFERENCES public.roles (id) ON DELETE CASCADE,
    created_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (club_id, user_id, role_id)
);

CREATE INDEX IF NOT EXISTS idx_club_user_roles_user
    ON public.club_user_roles (user_id, club_id);

-- =============================================================================
-- 2. Club-Scoped Domain Tables (Club Snapshot Entities)
--    Composite PRIMARY KEY (club_id, id) guarantees strict Club isolation
--    even when different Clubs import legacy Excel IDs.
-- =============================================================================

CREATE TABLE IF NOT EXISTS public.members (
    club_id uuid NOT NULL REFERENCES public.clubs (id) ON DELETE CASCADE,
    id text NOT NULL,
    first_name text NOT NULL DEFAULT '',
    last_name text NOT NULL DEFAULT '',
    address text NOT NULL DEFAULT '',
    email text NOT NULL DEFAULT '',
    dob timestamptz NOT NULL,
    mobile text NOT NULL DEFAULT '',
    home_phone text NOT NULL DEFAULT '',
    emergency_contact text NOT NULL DEFAULT '',
    medical_history jsonb NOT NULL DEFAULT '{}'::jsonb,
    has_been_suspended boolean NOT NULL DEFAULT false,
    suspended_details text,
    heard_about text NOT NULL DEFAULT '',
    legal_guardian text,
    consent_signed boolean NOT NULL DEFAULT false,
    family_group_id text,
    consent_signature_path text,
    consent_photo_path text,
    consent_date timestamptz,
    consent_doc_text text,
    updated_at timestamptz NOT NULL DEFAULT now(),
    deleted_at timestamptz,
    PRIMARY KEY (club_id, id)
);

CREATE INDEX IF NOT EXISTS idx_members_club_email
    ON public.members (club_id, lower(trim(email)));
CREATE INDEX IF NOT EXISTS idx_members_club_family_group
    ON public.members (club_id, family_group_id);
CREATE INDEX IF NOT EXISTS idx_members_club_updated
    ON public.members (club_id, updated_at);
CREATE INDEX IF NOT EXISTS idx_members_club_deleted
    ON public.members (club_id, deleted_at);

CREATE TABLE IF NOT EXISTS public.user_member_access (
    club_id uuid NOT NULL REFERENCES public.clubs (id) ON DELETE CASCADE,
    user_id uuid NOT NULL REFERENCES public.user_accounts (id) ON DELETE CASCADE,
    member_id text NOT NULL,
    granted_by text,
    created_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (club_id, user_id, member_id),
    CONSTRAINT fk_uma_club_member
        FOREIGN KEY (club_id, member_id) REFERENCES public.members (club_id, id) ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS idx_uma_user_club
    ON public.user_member_access (user_id, club_id);

CREATE TABLE IF NOT EXISTS public.class_sessions (
    club_id uuid NOT NULL REFERENCES public.clubs (id) ON DELETE CASCADE,
    id text NOT NULL,
    name text NOT NULL DEFAULT '',
    date_time timestamptz NOT NULL,
    is_completed boolean NOT NULL DEFAULT false,
    is_grading boolean NOT NULL DEFAULT false,
    updated_at timestamptz NOT NULL DEFAULT now(),
    deleted_at timestamptz,
    PRIMARY KEY (club_id, id)
);

CREATE INDEX IF NOT EXISTS idx_class_sessions_club_datetime
    ON public.class_sessions (club_id, date_time);
CREATE INDEX IF NOT EXISTS idx_class_sessions_club_updated
    ON public.class_sessions (club_id, updated_at);

CREATE TABLE IF NOT EXISTS public.transactions (
    club_id uuid NOT NULL REFERENCES public.clubs (id) ON DELETE CASCADE,
    id text NOT NULL,
    member_id text NOT NULL,
    amount numeric(10, 2) NOT NULL DEFAULT 0.00,
    date timestamptz NOT NULL,
    description text NOT NULL DEFAULT '',
    class_session_id text,
    type text NOT NULL DEFAULT 'unknown',
    updated_at timestamptz NOT NULL DEFAULT now(),
    deleted_at timestamptz,
    PRIMARY KEY (club_id, id),
    CONSTRAINT fk_transactions_club_member
        FOREIGN KEY (club_id, member_id) REFERENCES public.members (club_id, id) ON DELETE CASCADE,
    CONSTRAINT fk_transactions_club_session
        FOREIGN KEY (club_id, class_session_id)
        REFERENCES public.class_sessions (club_id, id)
        ON DELETE SET NULL (class_session_id)
);

CREATE INDEX IF NOT EXISTS idx_transactions_club_member
    ON public.transactions (club_id, member_id);
CREATE INDEX IF NOT EXISTS idx_transactions_club_updated
    ON public.transactions (club_id, updated_at);

CREATE TABLE IF NOT EXISTS public.class_attendance (
    club_id uuid NOT NULL REFERENCES public.clubs (id) ON DELETE CASCADE,
    id text NOT NULL,
    member_id text NOT NULL,
    date timestamptz NOT NULL,
    class_type text,
    class_session_id text,
    is_grading boolean NOT NULL DEFAULT false,
    updated_at timestamptz NOT NULL DEFAULT now(),
    deleted_at timestamptz,
    PRIMARY KEY (club_id, id),
    CONSTRAINT fk_attendance_club_member
        FOREIGN KEY (club_id, member_id) REFERENCES public.members (club_id, id) ON DELETE CASCADE,
    CONSTRAINT fk_attendance_club_session
        FOREIGN KEY (club_id, class_session_id)
        REFERENCES public.class_sessions (club_id, id)
        ON DELETE SET NULL (class_session_id)
);

CREATE INDEX IF NOT EXISTS idx_attendance_club_member
    ON public.class_attendance (club_id, member_id);
CREATE INDEX IF NOT EXISTS idx_attendance_club_updated
    ON public.class_attendance (club_id, updated_at);

CREATE TABLE IF NOT EXISTS public.grade_levels (
    club_id uuid NOT NULL REFERENCES public.clubs (id) ON DELETE CASCADE,
    id text NOT NULL,
    name text NOT NULL DEFAULT '',
    techniques jsonb NOT NULL DEFAULT '[]'::jsonb,
    sort_order integer NOT NULL DEFAULT 0,
    updated_at timestamptz NOT NULL DEFAULT now(),
    deleted_at timestamptz,
    PRIMARY KEY (club_id, id)
);

CREATE INDEX IF NOT EXISTS idx_grade_levels_club_sort
    ON public.grade_levels (club_id, sort_order);

CREATE TABLE IF NOT EXISTS public.student_grades (
    club_id uuid NOT NULL REFERENCES public.clubs (id) ON DELETE CASCADE,
    id text NOT NULL,
    member_id text NOT NULL,
    grade_id text NOT NULL,
    date timestamptz NOT NULL,
    notes text NOT NULL DEFAULT '',
    areas_of_improvement text NOT NULL DEFAULT '',
    technique_ratings jsonb NOT NULL DEFAULT '{}'::jsonb,
    updated_at timestamptz NOT NULL DEFAULT now(),
    deleted_at timestamptz,
    PRIMARY KEY (club_id, id),
    CONSTRAINT fk_student_grades_club_member
        FOREIGN KEY (club_id, member_id) REFERENCES public.members (club_id, id) ON DELETE CASCADE,
    CONSTRAINT fk_student_grades_club_grade
        FOREIGN KEY (club_id, grade_id) REFERENCES public.grade_levels (club_id, id) ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS idx_student_grades_club_member
    ON public.student_grades (club_id, member_id);

CREATE TABLE IF NOT EXISTS public.price_rules (
    club_id uuid NOT NULL REFERENCES public.clubs (id) ON DELETE CASCADE,
    id text NOT NULL,
    price numeric(10, 2) NOT NULL DEFAULT 6.00,
    effective_date timestamptz NOT NULL,
    updated_at timestamptz NOT NULL DEFAULT now(),
    deleted_at timestamptz,
    PRIMARY KEY (club_id, id)
);

CREATE INDEX IF NOT EXISTS idx_price_rules_club_effective
    ON public.price_rules (club_id, effective_date);

CREATE TABLE IF NOT EXISTS public.club_settings (
    club_id uuid NOT NULL REFERENCES public.clubs (id) ON DELETE CASCADE,
    setting_key text NOT NULL,
    setting_value text NOT NULL DEFAULT '',
    updated_at timestamptz NOT NULL DEFAULT now(),
    deleted_at timestamptz,
    PRIMARY KEY (club_id, setting_key)
);

-- =============================================================================
-- 3. Auth User Account Sync Trigger
-- =============================================================================

CREATE OR REPLACE FUNCTION public.handle_auth_user_sync()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
    v_email text;
    v_display_name text;
    v_username text;
BEGIN
    v_email := NULLIF(lower(trim(COALESCE(NEW.email, ''))), '');
    v_display_name := trim(COALESCE(
        NEW.raw_user_meta_data ->> 'full_name',
        NEW.raw_user_meta_data ->> 'name',
        v_email,
        ''
    ));
    v_username := COALESCE(v_email, 'user_' || replace(NEW.id::text, '-', ''));

    -- Disambiguate username if another User Account already claimed it
    IF EXISTS (
        SELECT 1 FROM public.user_accounts
        WHERE username = v_username AND id <> NEW.id
    ) THEN
        v_username := v_username || '_' || substr(replace(NEW.id::text, '-', ''), 1, 8);
    END IF;

    INSERT INTO public.user_accounts (id, username, email, display_name, updated_at)
    VALUES (NEW.id, v_username, v_email, v_display_name, now())
    ON CONFLICT (id) DO UPDATE SET
        email = COALESCE(EXCLUDED.email, public.user_accounts.email),
        display_name = CASE
            WHEN EXCLUDED.display_name <> '' THEN EXCLUDED.display_name
            ELSE public.user_accounts.display_name
        END,
        updated_at = now();

    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS on_auth_user_created_or_updated ON auth.users;
CREATE TRIGGER on_auth_user_created_or_updated
    AFTER INSERT OR UPDATE OF email, raw_user_meta_data ON auth.users
    FOR EACH ROW EXECUTE FUNCTION public.handle_auth_user_sync();

-- =============================================================================
-- 4. Security Helper Functions (MFA aal2 + Per-Club Authorization)
-- =============================================================================

CREATE OR REPLACE FUNCTION public.auth_satisfies_mfa()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
    SELECT
        auth.uid() IS NOT NULL
        AND (
            COALESCE(auth.jwt() ->> 'aal', '') = 'aal2'
            OR (
                CASE
                    WHEN jsonb_typeof(COALESCE(auth.jwt() -> 'amr', '[]'::jsonb)) = 'array'
                         AND jsonb_array_length(COALESCE(auth.jwt() -> 'amr', '[]'::jsonb)) > 0
                    THEN
                        EXISTS (
                            SELECT 1
                            FROM jsonb_array_elements(auth.jwt() -> 'amr') AS elem
                            WHERE elem ->> 'method' IN ('oauth', 'sso/saml')
                        )
                        AND NOT EXISTS (
                            SELECT 1
                            FROM jsonb_array_elements(auth.jwt() -> 'amr') AS elem
                            WHERE elem ->> 'method' IN ('password', 'otp', 'magiclink')
                        )
                    ELSE
                        COALESCE(auth.jwt() -> 'app_metadata' ->> 'provider', 'email') <> 'email'
                END
            )
        );
$$;

CREATE OR REPLACE FUNCTION public.is_club_admin(target_club_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
    SELECT
        public.auth_satisfies_mfa()
        AND EXISTS (
            SELECT 1
            FROM public.club_user_roles cur
            WHERE cur.club_id = target_club_id
              AND cur.user_id = auth.uid()
              AND cur.role_id = 'role_admin'
        );
$$;

CREATE OR REPLACE FUNCTION public.has_club_role(target_club_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
    SELECT
        public.auth_satisfies_mfa()
        AND EXISTS (
            SELECT 1
            FROM public.club_user_roles cur
            WHERE cur.club_id = target_club_id
              AND cur.user_id = auth.uid()
        );
$$;

CREATE OR REPLACE FUNCTION public.has_member_access(target_club_id uuid, target_member_id text)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
    SELECT
        public.auth_satisfies_mfa()
        AND EXISTS (
            SELECT 1
            FROM public.user_member_access uma
            WHERE uma.club_id = target_club_id
              AND uma.user_id = auth.uid()
              AND uma.member_id = target_member_id
        );
$$;

CREATE OR REPLACE FUNCTION public._parse_club_media_club_id(object_name text)
RETURNS uuid
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
    v_parts text[];
BEGIN
    v_parts := storage.foldername(object_name);
    IF COALESCE(array_length(v_parts, 1), 0) < 1 THEN
        RETURN NULL;
    END IF;
    IF v_parts[1] !~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$' THEN
        RETURN NULL;
    END IF;
    RETURN v_parts[1]::uuid;
END;
$$;

CREATE OR REPLACE FUNCTION public.can_access_club_media(object_name text)
RETURNS boolean
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
    v_parts text[];
    v_club_id uuid;
    v_member_id text;
BEGIN
    v_club_id := public._parse_club_media_club_id(object_name);
    IF v_club_id IS NULL THEN
        RETURN false;
    END IF;
    v_parts := storage.foldername(object_name);
    IF COALESCE(array_length(v_parts, 1), 0) < 2 THEN
        RETURN false;
    END IF;
    v_member_id := v_parts[2];
    RETURN public.is_club_admin(v_club_id) OR public.has_member_access(v_club_id, v_member_id);
END;
$$;

CREATE OR REPLACE FUNCTION public.can_admin_club_media(object_name text)
RETURNS boolean
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
    v_club_id uuid;
BEGIN
    v_club_id := public._parse_club_media_club_id(object_name);
    IF v_club_id IS NULL THEN
        RETURN false;
    END IF;
    RETURN public.is_club_admin(v_club_id);
END;
$$;

-- =============================================================================
-- 5. Domain Integrity Triggers (Last Admin Guard & Member Self-Service Bounds)
-- =============================================================================

CREATE OR REPLACE FUNCTION public.prevent_removing_last_club_admin()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
    v_remaining_admins integer;
BEGIN
    IF OLD.role_id <> 'role_admin' THEN
        RETURN COALESCE(NEW, OLD);
    END IF;

    IF TG_OP = 'UPDATE'
       AND NEW.role_id = 'role_admin'
       AND NEW.club_id = OLD.club_id
       AND NEW.user_id = OLD.user_id THEN
        RETURN NEW;
    END IF;

    -- Allow cascading deletion when the entire Club is being removed
    IF NOT EXISTS (SELECT 1 FROM public.clubs WHERE id = OLD.club_id) THEN
        RETURN COALESCE(NEW, OLD);
    END IF;

    PERFORM 1 FROM public.clubs WHERE id = OLD.club_id FOR UPDATE;

    SELECT count(*) INTO v_remaining_admins
    FROM public.club_user_roles
    WHERE club_id = OLD.club_id
      AND role_id = 'role_admin'
      AND user_id <> OLD.user_id;

    IF v_remaining_admins = 0 THEN
        RAISE EXCEPTION 'Cannot remove the last remaining Admin from this Club.';
    END IF;

    RETURN COALESCE(NEW, OLD);
END;
$$;

DROP TRIGGER IF EXISTS trg_prevent_removing_last_club_admin ON public.club_user_roles;
CREATE TRIGGER trg_prevent_removing_last_club_admin
    BEFORE DELETE OR UPDATE ON public.club_user_roles
    FOR EACH ROW EXECUTE FUNCTION public.prevent_removing_last_club_admin();

CREATE OR REPLACE FUNCTION public.enforce_member_self_edit_columns()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.is_club_admin(OLD.club_id) THEN
        IF NEW.club_id IS DISTINCT FROM OLD.club_id
           OR NEW.id IS DISTINCT FROM OLD.id
           OR NEW.first_name IS DISTINCT FROM OLD.first_name
           OR NEW.last_name IS DISTINCT FROM OLD.last_name
           OR NEW.dob IS DISTINCT FROM OLD.dob
           OR NEW.heard_about IS DISTINCT FROM OLD.heard_about
           OR NEW.has_been_suspended IS DISTINCT FROM OLD.has_been_suspended
           OR NEW.suspended_details IS DISTINCT FROM OLD.suspended_details
           OR NEW.family_group_id IS DISTINCT FROM OLD.family_group_id
           OR NEW.deleted_at IS DISTINCT FROM OLD.deleted_at THEN
            RAISE EXCEPTION 'Only a Club Admin may modify protected Member identity, disciplinary, or Family Group fields.';
        END IF;
    END IF;
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_enforce_member_self_edit_columns ON public.members;
CREATE TRIGGER trg_enforce_member_self_edit_columns
    BEFORE UPDATE ON public.members
    FOR EACH ROW EXECUTE FUNCTION public.enforce_member_self_edit_columns();

CREATE OR REPLACE FUNCTION public.auto_grant_self_registered_member_access()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.is_club_admin(NEW.club_id) THEN
        INSERT INTO public.user_member_access (club_id, user_id, member_id, granted_by)
        VALUES (NEW.club_id, auth.uid(), NEW.id, 'self_registration')
        ON CONFLICT (club_id, user_id, member_id) DO NOTHING;
    END IF;
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_auto_grant_self_registered_member_access ON public.members;
CREATE TRIGGER trg_auto_grant_self_registered_member_access
    AFTER INSERT ON public.members
    FOR EACH ROW EXECUTE FUNCTION public.auto_grant_self_registered_member_access();

-- =============================================================================
-- 6. Strict Row Level Security on EVERY Domain Table
-- =============================================================================

ALTER TABLE public.clubs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.user_accounts ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.roles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.club_user_roles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.user_member_access ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.members ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.class_sessions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.transactions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.class_attendance ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.grade_levels ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.student_grades ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.price_rules ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.club_settings ENABLE ROW LEVEL SECURITY;

-- Restrict direct SELECT/UPDATE columns on clubs so non-Admins cannot read or mutate join_code/created_by
REVOKE SELECT, UPDATE ON public.clubs FROM anon, authenticated;
GRANT SELECT (id, name, slug, created_by, created_at, updated_at) ON public.clubs TO authenticated;
GRANT UPDATE (name, slug, updated_at) ON public.clubs TO authenticated;

-- Restrict direct UPDATE columns on user_accounts so users cannot spoof email/username
REVOKE UPDATE ON public.user_accounts FROM anon, authenticated;
GRANT UPDATE (display_name, updated_at) ON public.user_accounts TO authenticated;

-- clubs
DROP POLICY IF EXISTS clubs_select_member ON public.clubs;
CREATE POLICY clubs_select_member ON public.clubs
    FOR SELECT TO authenticated
    USING (public.has_club_role(id));

DROP POLICY IF EXISTS clubs_update_admin ON public.clubs;
CREATE POLICY clubs_update_admin ON public.clubs
    FOR UPDATE TO authenticated
    USING (public.is_club_admin(id))
    WITH CHECK (public.is_club_admin(id));

DROP POLICY IF EXISTS clubs_delete_admin ON public.clubs;
CREATE POLICY clubs_delete_admin ON public.clubs
    FOR DELETE TO authenticated
    USING (public.is_club_admin(id));

-- user_accounts (own account readable for onboarding/MFA; club Admins can read accounts in their Club only)
DROP POLICY IF EXISTS user_accounts_select_self_or_club_admin ON public.user_accounts;
CREATE POLICY user_accounts_select_self_or_club_admin ON public.user_accounts
    FOR SELECT TO authenticated
    USING (
        id = auth.uid()
        OR EXISTS (
            SELECT 1
            FROM public.club_user_roles cur
            WHERE cur.user_id = public.user_accounts.id
              AND public.is_club_admin(cur.club_id)
        )
    );

DROP POLICY IF EXISTS user_accounts_update_self ON public.user_accounts;
CREATE POLICY user_accounts_update_self ON public.user_accounts
    FOR UPDATE TO authenticated
    USING (id = auth.uid() AND public.auth_satisfies_mfa())
    WITH CHECK (id = auth.uid());

-- roles (read-only reference table)
DROP POLICY IF EXISTS roles_select_authenticated ON public.roles;
CREATE POLICY roles_select_authenticated ON public.roles
    FOR SELECT TO authenticated
    USING (public.auth_satisfies_mfa());

-- club_user_roles
DROP POLICY IF EXISTS club_user_roles_select ON public.club_user_roles;
CREATE POLICY club_user_roles_select ON public.club_user_roles
    FOR SELECT TO authenticated
    USING (
        (user_id = auth.uid() AND public.auth_satisfies_mfa())
        OR public.is_club_admin(club_id)
    );

DROP POLICY IF EXISTS club_user_roles_admin_insert ON public.club_user_roles;
CREATE POLICY club_user_roles_admin_insert ON public.club_user_roles
    FOR INSERT TO authenticated
    WITH CHECK (public.is_club_admin(club_id));

DROP POLICY IF EXISTS club_user_roles_admin_update ON public.club_user_roles;
CREATE POLICY club_user_roles_admin_update ON public.club_user_roles
    FOR UPDATE TO authenticated
    USING (public.is_club_admin(club_id))
    WITH CHECK (public.is_club_admin(club_id));

DROP POLICY IF EXISTS club_user_roles_admin_delete ON public.club_user_roles;
CREATE POLICY club_user_roles_admin_delete ON public.club_user_roles
    FOR DELETE TO authenticated
    USING (public.is_club_admin(club_id));

-- user_member_access
DROP POLICY IF EXISTS user_member_access_select ON public.user_member_access;
CREATE POLICY user_member_access_select ON public.user_member_access
    FOR SELECT TO authenticated
    USING (
        (user_id = auth.uid() AND public.auth_satisfies_mfa())
        OR public.is_club_admin(club_id)
    );

DROP POLICY IF EXISTS user_member_access_admin_write ON public.user_member_access;
CREATE POLICY user_member_access_admin_write ON public.user_member_access
    FOR ALL TO authenticated
    USING (public.is_club_admin(club_id))
    WITH CHECK (public.is_club_admin(club_id));

-- members
DROP POLICY IF EXISTS members_select ON public.members;
CREATE POLICY members_select ON public.members
    FOR SELECT TO authenticated
    USING (
        public.is_club_admin(club_id)
        OR public.has_member_access(club_id, id)
    );

DROP POLICY IF EXISTS members_insert_admin_or_self_register ON public.members;
CREATE POLICY members_insert_admin_or_self_register ON public.members
    FOR INSERT TO authenticated
    WITH CHECK (
        public.is_club_admin(club_id)
        OR (
            public.has_club_role(club_id)
            AND deleted_at IS NULL
            AND has_been_suspended = false
            AND suspended_details IS NULL
            AND (
                family_group_id IS NULL
                OR EXISTS (
                    SELECT 1
                    FROM public.user_member_access uma
                    JOIN public.members existing
                      ON existing.club_id = uma.club_id
                     AND existing.id = uma.member_id
                    WHERE uma.club_id = public.members.club_id
                      AND uma.user_id = auth.uid()
                      AND existing.deleted_at IS NULL
                      AND existing.family_group_id = public.members.family_group_id
                )
            )
        )
    );

DROP POLICY IF EXISTS members_update_admin_or_linked ON public.members;
CREATE POLICY members_update_admin_or_linked ON public.members
    FOR UPDATE TO authenticated
    USING (
        public.is_club_admin(club_id)
        OR public.has_member_access(club_id, id)
    )
    WITH CHECK (
        public.is_club_admin(club_id)
        OR public.has_member_access(club_id, id)
    );

DROP POLICY IF EXISTS members_delete_admin ON public.members;
CREATE POLICY members_delete_admin ON public.members
    FOR DELETE TO authenticated
    USING (public.is_club_admin(club_id));

-- class_sessions (Admin only)
DROP POLICY IF EXISTS class_sessions_admin_all ON public.class_sessions;
CREATE POLICY class_sessions_admin_all ON public.class_sessions
    FOR ALL TO authenticated
    USING (public.is_club_admin(club_id))
    WITH CHECK (public.is_club_admin(club_id));

-- transactions
DROP POLICY IF EXISTS transactions_select ON public.transactions;
CREATE POLICY transactions_select ON public.transactions
    FOR SELECT TO authenticated
    USING (
        public.is_club_admin(club_id)
        OR public.has_member_access(club_id, member_id)
    );

DROP POLICY IF EXISTS transactions_admin_write ON public.transactions;
CREATE POLICY transactions_admin_write ON public.transactions
    FOR ALL TO authenticated
    USING (public.is_club_admin(club_id))
    WITH CHECK (public.is_club_admin(club_id));

-- class_attendance
DROP POLICY IF EXISTS class_attendance_select ON public.class_attendance;
CREATE POLICY class_attendance_select ON public.class_attendance
    FOR SELECT TO authenticated
    USING (
        public.is_club_admin(club_id)
        OR public.has_member_access(club_id, member_id)
    );

DROP POLICY IF EXISTS class_attendance_admin_write ON public.class_attendance;
CREATE POLICY class_attendance_admin_write ON public.class_attendance
    FOR ALL TO authenticated
    USING (public.is_club_admin(club_id))
    WITH CHECK (public.is_club_admin(club_id));

-- grade_levels (readable by any User Account with a Role in the Club; writable by Admin)
DROP POLICY IF EXISTS grade_levels_select ON public.grade_levels;
CREATE POLICY grade_levels_select ON public.grade_levels
    FOR SELECT TO authenticated
    USING (public.has_club_role(club_id));

DROP POLICY IF EXISTS grade_levels_admin_write ON public.grade_levels;
CREATE POLICY grade_levels_admin_write ON public.grade_levels
    FOR ALL TO authenticated
    USING (public.is_club_admin(club_id))
    WITH CHECK (public.is_club_admin(club_id));

-- student_grades
DROP POLICY IF EXISTS student_grades_select ON public.student_grades;
CREATE POLICY student_grades_select ON public.student_grades
    FOR SELECT TO authenticated
    USING (
        public.is_club_admin(club_id)
        OR public.has_member_access(club_id, member_id)
    );

DROP POLICY IF EXISTS student_grades_admin_write ON public.student_grades;
CREATE POLICY student_grades_admin_write ON public.student_grades
    FOR ALL TO authenticated
    USING (public.is_club_admin(club_id))
    WITH CHECK (public.is_club_admin(club_id));

-- price_rules (Admin only)
DROP POLICY IF EXISTS price_rules_admin_all ON public.price_rules;
CREATE POLICY price_rules_admin_all ON public.price_rules
    FOR ALL TO authenticated
    USING (public.is_club_admin(club_id))
    WITH CHECK (public.is_club_admin(club_id));

-- club_settings (Members may read consent_document template; Admins manage all)
DROP POLICY IF EXISTS club_settings_select ON public.club_settings;
CREATE POLICY club_settings_select ON public.club_settings
    FOR SELECT TO authenticated
    USING (
        public.is_club_admin(club_id)
        OR (
            public.has_club_role(club_id)
            AND setting_key = 'consent_document'
        )
    );

DROP POLICY IF EXISTS club_settings_admin_write ON public.club_settings;
CREATE POLICY club_settings_admin_write ON public.club_settings
    FOR ALL TO authenticated
    USING (public.is_club_admin(club_id))
    WITH CHECK (public.is_club_admin(club_id));

-- =============================================================================
-- 7. Private Supabase Storage Bucket & Storage RLS (Consent Waiver Media)
--    Object path format: <club_id>/<member_id>/<kind>.(png|jpg)
-- =============================================================================

INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES (
    'club-media',
    'club-media',
    false,
    16777216,
    ARRAY['image/png', 'image/jpeg']
)
ON CONFLICT (id) DO UPDATE SET
    public = false,
    file_size_limit = EXCLUDED.file_size_limit,
    allowed_mime_types = EXCLUDED.allowed_mime_types;

DROP POLICY IF EXISTS club_media_select ON storage.objects;
CREATE POLICY club_media_select ON storage.objects
    FOR SELECT TO authenticated
    USING (
        bucket_id = 'club-media'
        AND public.can_access_club_media(name)
    );

DROP POLICY IF EXISTS club_media_insert ON storage.objects;
CREATE POLICY club_media_insert ON storage.objects
    FOR INSERT TO authenticated
    WITH CHECK (
        bucket_id = 'club-media'
        AND public.can_access_club_media(name)
    );

DROP POLICY IF EXISTS club_media_update ON storage.objects;
CREATE POLICY club_media_update ON storage.objects
    FOR UPDATE TO authenticated
    USING (
        bucket_id = 'club-media'
        AND public.can_access_club_media(name)
    )
    WITH CHECK (
        bucket_id = 'club-media'
        AND public.can_access_club_media(name)
    );

DROP POLICY IF EXISTS club_media_delete ON storage.objects;
CREATE POLICY club_media_delete ON storage.objects
    FOR DELETE TO authenticated
    USING (
        bucket_id = 'club-media'
        AND public.can_admin_club_media(name)
    );

-- =============================================================================
-- 8. Private Internal Helpers & SECURITY DEFINER RPCs
--    (Club Onboarding, Email Linking, and Admin User Account Management)
-- =============================================================================

CREATE OR REPLACE FUNCTION public._generate_unique_club_join_code()
RETURNS text
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
    v_code text;
BEGIN
    LOOP
        v_code := upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 8));
        EXIT WHEN NOT EXISTS (SELECT 1 FROM public.clubs WHERE join_code = v_code);
    END LOOP;
    RETURN v_code;
END;
$$;

CREATE OR REPLACE FUNCTION public._auto_link_club_members_for_email(
    p_club_id uuid,
    p_user_id uuid,
    p_email text,
    p_granted_by text
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
    IF p_email IS NULL OR p_email = '' THEN
        RETURN;
    END IF;

    INSERT INTO public.user_member_access (club_id, user_id, member_id, granted_by)
    SELECT DISTINCT m.club_id, p_user_id, m.id, p_granted_by
    FROM public.members m
    WHERE m.club_id = p_club_id
      AND m.deleted_at IS NULL
      AND (
          lower(trim(m.email)) = p_email
          OR (
              m.family_group_id IS NOT NULL
              AND m.family_group_id <> ''
              AND m.family_group_id IN (
                  SELECT m2.family_group_id
                  FROM public.members m2
                  WHERE m2.club_id = p_club_id
                    AND m2.deleted_at IS NULL
                    AND lower(trim(m2.email)) = p_email
                    AND m2.family_group_id IS NOT NULL
                    AND m2.family_group_id <> ''
              )
          )
      )
    ON CONFLICT (club_id, user_id, member_id) DO NOTHING;
END;
$$;

CREATE OR REPLACE FUNCTION public._build_club_user_json(p_club_id uuid, p_user_id uuid)
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
    SELECT jsonb_build_object(
        'id', ua.id,
        'username', ua.username,
        'email', ua.email,
        'displayName', ua.display_name,
        'roles', (
            SELECT COALESCE(jsonb_agg(r.name ORDER BY r.name), '[]'::jsonb)
            FROM public.club_user_roles cur
            JOIN public.roles r ON r.id = cur.role_id
            WHERE cur.club_id = p_club_id AND cur.user_id = ua.id
        ),
        'linkedMemberIds', (
            SELECT COALESCE(jsonb_agg(uma.member_id ORDER BY uma.member_id), '[]'::jsonb)
            FROM public.user_member_access uma
            WHERE uma.club_id = p_club_id AND uma.user_id = ua.id
        )
    )
    FROM public.user_accounts ua
    WHERE ua.id = p_user_id;
$$;

CREATE OR REPLACE FUNCTION public.create_club(p_name text, p_slug text DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
    v_clean_name text;
    v_base_slug text;
    v_slug text;
    v_join_code text;
    v_club public.clubs;
BEGIN
    IF NOT public.auth_satisfies_mfa() THEN
        RAISE EXCEPTION 'Multi-factor authentication (TOTP) is required.';
    END IF;

    v_clean_name := trim(COALESCE(p_name, ''));
    IF v_clean_name = '' THEN
        RAISE EXCEPTION 'Club name is required.';
    END IF;

    v_base_slug := lower(regexp_replace(trim(COALESCE(NULLIF(p_slug, ''), v_clean_name)), '[^a-z0-9]+', '-', 'g'));
    v_base_slug := trim(BOTH '-' FROM v_base_slug);
    IF v_base_slug = '' THEN
        v_base_slug := 'club';
    END IF;

    v_slug := v_base_slug;
    IF EXISTS (SELECT 1 FROM public.clubs WHERE slug = v_slug) THEN
        v_slug := v_base_slug || '-' || substr(replace(gen_random_uuid()::text, '-', ''), 1, 6);
    END IF;

    v_join_code := public._generate_unique_club_join_code();

    INSERT INTO public.clubs (name, slug, join_code, created_by)
    VALUES (v_clean_name, v_slug, v_join_code, auth.uid())
    RETURNING * INTO v_club;

    INSERT INTO public.club_user_roles (club_id, user_id, role_id)
    VALUES (v_club.id, auth.uid(), 'role_admin')
    ON CONFLICT (club_id, user_id, role_id) DO NOTHING;

    RETURN jsonb_build_object(
        'id', v_club.id,
        'name', v_club.name,
        'slug', v_club.slug,
        'joinCode', v_club.join_code,
        'roles', jsonb_build_array('Admin'),
        'linkedMemberIds', '[]'::jsonb
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.join_club_by_code(p_join_code text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
    v_code text;
    v_club public.clubs;
    v_email text;
    v_already_in_club boolean;
BEGIN
    IF NOT public.auth_satisfies_mfa() THEN
        RAISE EXCEPTION 'Multi-factor authentication (TOTP) is required.';
    END IF;

    v_code := upper(trim(COALESCE(p_join_code, '')));
    IF v_code = '' THEN
        RAISE EXCEPTION 'Club join code is required.';
    END IF;

    SELECT * INTO v_club
    FROM public.clubs
    WHERE upper(join_code) = v_code
    LIMIT 1;

    IF v_club.id IS NULL THEN
        RAISE EXCEPTION 'Invalid club join code.';
    END IF;

    SELECT EXISTS (
        SELECT 1
        FROM public.club_user_roles cur
        WHERE cur.club_id = v_club.id AND cur.user_id = auth.uid()
    ) INTO v_already_in_club;

    INSERT INTO public.club_user_roles (club_id, user_id, role_id)
    VALUES (v_club.id, auth.uid(), 'role_member')
    ON CONFLICT (club_id, user_id, role_id) DO NOTHING;

    -- Only auto-link matching verified-email Members on first entry into this Club
    -- so Admin revocations are not overwritten on repeat joins.
    IF NOT v_already_in_club THEN
        SELECT NULLIF(lower(trim(COALESCE(email, ''))), '')
          INTO v_email
          FROM auth.users
         WHERE id = auth.uid()
           AND email_confirmed_at IS NOT NULL;

        PERFORM public._auto_link_club_members_for_email(
            v_club.id,
            auth.uid(),
            v_email,
            'join_code_email_link'
        );
    END IF;

    RETURN jsonb_build_object(
        'id', v_club.id,
        'name', v_club.name,
        'slug', v_club.slug,
        'roles', (
            SELECT COALESCE(jsonb_agg(r.name ORDER BY r.name), '[]'::jsonb)
            FROM public.club_user_roles cur
            JOIN public.roles r ON r.id = cur.role_id
            WHERE cur.club_id = v_club.id AND cur.user_id = auth.uid()
        ),
        'linkedMemberIds', (
            SELECT COALESCE(jsonb_agg(uma.member_id ORDER BY uma.member_id), '[]'::jsonb)
            FROM public.user_member_access uma
            WHERE uma.club_id = v_club.id AND uma.user_id = auth.uid()
        )
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.link_my_members_by_email()
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
    v_email text;
    v_club_rec record;
    v_linked_clubs uuid[] := ARRAY[]::uuid[];
BEGIN
    IF NOT public.auth_satisfies_mfa() THEN
        RAISE EXCEPTION 'Multi-factor authentication (TOTP) is required.';
    END IF;

    SELECT NULLIF(lower(trim(COALESCE(email, ''))), '')
      INTO v_email
      FROM auth.users
     WHERE id = auth.uid()
       AND email_confirmed_at IS NOT NULL;

    IF v_email IS NULL THEN
        RETURN jsonb_build_object('linkedClubs', '[]'::jsonb);
    END IF;

    -- Only auto-link into Clubs where the User Account does not yet hold any Role,
    -- preserving subsequent Admin-curated access decisions inside that Club.
    FOR v_club_rec IN
        SELECT DISTINCT m.club_id
        FROM public.members m
        WHERE m.deleted_at IS NULL
          AND lower(trim(m.email)) = v_email
          AND NOT EXISTS (
              SELECT 1
              FROM public.club_user_roles cur
              WHERE cur.club_id = m.club_id
                AND cur.user_id = auth.uid()
          )
    LOOP
        INSERT INTO public.club_user_roles (club_id, user_id, role_id)
        VALUES (v_club_rec.club_id, auth.uid(), 'role_member')
        ON CONFLICT (club_id, user_id, role_id) DO NOTHING;

        PERFORM public._auto_link_club_members_for_email(
            v_club_rec.club_id,
            auth.uid(),
            v_email,
            'email_auto_link'
        );

        v_linked_clubs := array_append(v_linked_clubs, v_club_rec.club_id);
    END LOOP;

    RETURN jsonb_build_object('linkedClubs', to_jsonb(v_linked_clubs));
END;
$$;

CREATE OR REPLACE FUNCTION public.get_my_club_memberships()
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
    v_account public.user_accounts;
    v_clubs jsonb;
BEGIN
    IF NOT public.auth_satisfies_mfa() THEN
        RAISE EXCEPTION 'Multi-factor authentication (TOTP) is required.';
    END IF;

    SELECT * INTO v_account
    FROM public.user_accounts
    WHERE id = auth.uid();

    SELECT COALESCE(
        jsonb_agg(
            jsonb_build_object(
                'id', c.id,
                'name', c.name,
                'slug', c.slug,
                'joinCode', CASE WHEN public.is_club_admin(c.id) THEN c.join_code ELSE NULL END,
                'roles', (
                    SELECT COALESCE(jsonb_agg(r.name ORDER BY r.name), '[]'::jsonb)
                    FROM public.club_user_roles cur2
                    JOIN public.roles r ON r.id = cur2.role_id
                    WHERE cur2.club_id = c.id AND cur2.user_id = auth.uid()
                ),
                'linkedMemberIds', (
                    SELECT COALESCE(jsonb_agg(uma.member_id ORDER BY uma.member_id), '[]'::jsonb)
                    FROM public.user_member_access uma
                    WHERE uma.club_id = c.id AND uma.user_id = auth.uid()
                )
            )
            ORDER BY c.name
        ),
        '[]'::jsonb
    )
    INTO v_clubs
    FROM public.clubs c
    WHERE EXISTS (
        SELECT 1
        FROM public.club_user_roles cur
        WHERE cur.club_id = c.id AND cur.user_id = auth.uid()
    );

    RETURN jsonb_build_object(
        'user', jsonb_build_object(
            'id', v_account.id,
            'username', COALESCE(v_account.username, ''),
            'email', v_account.email,
            'displayName', COALESCE(v_account.display_name, '')
        ),
        'clubs', v_clubs
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.add_user_to_club_by_identifier(
    p_club_id uuid,
    p_identifier text,
    p_roles text[] DEFAULT ARRAY['Member'],
    p_member_ids text[] DEFAULT ARRAY[]::text[]
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
    v_ident text;
    v_target public.user_accounts;
    v_role_ids text[];
    v_valid_member_ids text[];
BEGIN
    IF NOT public.is_club_admin(p_club_id) THEN
        RAISE EXCEPTION 'Club Admin authority is required.';
    END IF;

    v_ident := lower(trim(COALESCE(p_identifier, '')));
    IF v_ident = '' THEN
        RAISE EXCEPTION 'Username or email is required.';
    END IF;

    SELECT ua.* INTO v_target
    FROM public.user_accounts ua
    JOIN auth.users au ON au.id = ua.id
    WHERE lower(trim(ua.username)) = v_ident
       OR (
           au.email_confirmed_at IS NOT NULL
           AND lower(trim(COALESCE(ua.email, ''))) = v_ident
       )
    ORDER BY (lower(trim(ua.username)) = v_ident) DESC, ua.id
    LIMIT 1;

    IF v_target.id IS NULL THEN
        RAISE EXCEPTION 'No User Account found for that username or email.';
    END IF;

    SELECT COALESCE(array_agg(r.id), ARRAY[]::text[])
      INTO v_role_ids
      FROM public.roles r
     WHERE r.name = ANY(COALESCE(p_roles, ARRAY['Member']));

    IF array_length(v_role_ids, 1) IS NULL THEN
        RAISE EXCEPTION 'At least one valid Role is required.';
    END IF;

    INSERT INTO public.club_user_roles (club_id, user_id, role_id)
    SELECT p_club_id, v_target.id, rid
    FROM unnest(v_role_ids) AS rid
    ON CONFLICT (club_id, user_id, role_id) DO NOTHING;

    SELECT COALESCE(array_agg(m.id), ARRAY[]::text[])
      INTO v_valid_member_ids
      FROM public.members m
     WHERE m.club_id = p_club_id
       AND m.deleted_at IS NULL
       AND m.id = ANY(COALESCE(p_member_ids, ARRAY[]::text[]));

    IF array_length(v_valid_member_ids, 1) IS NOT NULL THEN
        INSERT INTO public.user_member_access (club_id, user_id, member_id, granted_by)
        SELECT p_club_id, v_target.id, mid, auth.uid()::text
        FROM unnest(v_valid_member_ids) AS mid
        ON CONFLICT (club_id, user_id, member_id) DO NOTHING;
    END IF;

    RETURN public._build_club_user_json(p_club_id, v_target.id);
END;
$$;

CREATE OR REPLACE FUNCTION public.list_club_users(p_club_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
    v_users jsonb;
    v_roles jsonb;
BEGIN
    IF NOT public.is_club_admin(p_club_id) THEN
        RAISE EXCEPTION 'Club Admin authority is required.';
    END IF;

    SELECT COALESCE(jsonb_agg(r.name ORDER BY r.name), '[]'::jsonb)
      INTO v_roles
      FROM public.roles r;

    SELECT COALESCE(
        jsonb_agg(
            public._build_club_user_json(p_club_id, ua.id)
            ORDER BY lower(COALESCE(NULLIF(ua.display_name, ''), ua.username))
        ),
        '[]'::jsonb
    )
    INTO v_users
    FROM public.user_accounts ua
    WHERE EXISTS (
        SELECT 1
        FROM public.club_user_roles cur
        WHERE cur.club_id = p_club_id AND cur.user_id = ua.id
    );

    RETURN jsonb_build_object('users', v_users, 'roles', v_roles);
END;
$$;

CREATE OR REPLACE FUNCTION public.update_club_user_access(
    p_club_id uuid,
    p_user_id uuid,
    p_roles text[],
    p_member_ids text[]
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
    v_role_ids text[];
    v_valid_member_ids text[];
BEGIN
    IF NOT public.is_club_admin(p_club_id) THEN
        RAISE EXCEPTION 'Club Admin authority is required.';
    END IF;

    -- Prevent attaching arbitrary User Account UUIDs that do not already belong to this Club
    IF NOT EXISTS (
        SELECT 1
        FROM public.club_user_roles cur
        WHERE cur.club_id = p_club_id AND cur.user_id = p_user_id
    ) THEN
        RAISE EXCEPTION 'User Account does not belong to this Club.';
    END IF;

    SELECT COALESCE(array_agg(r.id), ARRAY[]::text[])
      INTO v_role_ids
      FROM public.roles r
     WHERE r.name = ANY(COALESCE(p_roles, ARRAY[]::text[]));

    IF array_length(v_role_ids, 1) IS NULL THEN
        RAISE EXCEPTION 'At least one valid Role is required.';
    END IF;

    -- Insert new Roles before deleting removed ones so trg_prevent_removing_last_club_admin
    -- enforces the last-Admin invariant cleanly in a single place.
    INSERT INTO public.club_user_roles (club_id, user_id, role_id)
    SELECT p_club_id, p_user_id, rid
    FROM unnest(v_role_ids) AS rid
    ON CONFLICT (club_id, user_id, role_id) DO NOTHING;

    DELETE FROM public.club_user_roles
    WHERE club_id = p_club_id
      AND user_id = p_user_id
      AND NOT (role_id = ANY(v_role_ids));

    SELECT COALESCE(array_agg(m.id), ARRAY[]::text[])
      INTO v_valid_member_ids
      FROM public.members m
     WHERE m.club_id = p_club_id
       AND m.deleted_at IS NULL
       AND m.id = ANY(COALESCE(p_member_ids, ARRAY[]::text[]));

    DELETE FROM public.user_member_access
    WHERE club_id = p_club_id
      AND user_id = p_user_id;

    IF array_length(v_valid_member_ids, 1) IS NOT NULL THEN
        INSERT INTO public.user_member_access (club_id, user_id, member_id, granted_by)
        SELECT p_club_id, p_user_id, mid, auth.uid()::text
        FROM unnest(v_valid_member_ids) AS mid
        ON CONFLICT (club_id, user_id, member_id) DO NOTHING;
    END IF;

    RETURN public._build_club_user_json(p_club_id, p_user_id);
END;
$$;

CREATE OR REPLACE FUNCTION public.rotate_club_join_code(p_club_id uuid)
RETURNS text
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
    v_new_code text;
BEGIN
    IF NOT public.is_club_admin(p_club_id) THEN
        RAISE EXCEPTION 'Club Admin authority is required.';
    END IF;

    v_new_code := public._generate_unique_club_join_code();

    UPDATE public.clubs
       SET join_code = v_new_code,
           updated_at = now()
     WHERE id = p_club_id;

    RETURN v_new_code;
END;
$$;

-- Lock down internal helpers from all client roles and RPCs strictly to authenticated users
REVOKE ALL ON FUNCTION public._parse_club_media_club_id(text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public._generate_unique_club_join_code() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public._auto_link_club_members_for_email(uuid, uuid, text, text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public._build_club_user_json(uuid, uuid) FROM PUBLIC, anon, authenticated;

REVOKE ALL ON FUNCTION public.create_club(text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.create_club(text, text) TO authenticated;

REVOKE ALL ON FUNCTION public.join_club_by_code(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.join_club_by_code(text) TO authenticated;

REVOKE ALL ON FUNCTION public.link_my_members_by_email() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.link_my_members_by_email() TO authenticated;

REVOKE ALL ON FUNCTION public.get_my_club_memberships() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_my_club_memberships() TO authenticated;

REVOKE ALL ON FUNCTION public.add_user_to_club_by_identifier(uuid, text, text[], text[]) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.add_user_to_club_by_identifier(uuid, text, text[], text[]) TO authenticated;

REVOKE ALL ON FUNCTION public.list_club_users(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.list_club_users(uuid) TO authenticated;

REVOKE ALL ON FUNCTION public.update_club_user_access(uuid, uuid, text[], text[]) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.update_club_user_access(uuid, uuid, text[], text[]) TO authenticated;

REVOKE ALL ON FUNCTION public.rotate_club_join_code(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.rotate_club_join_code(uuid) TO authenticated;
