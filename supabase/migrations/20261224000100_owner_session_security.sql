-- StaffBook Task 22.6.3. PREPARATION ONLY. See supabase/OWNER_SECURITY.md.
-- Requires approved live claim evidence and an explicitly selected existing account.
-- No implicit owner selection. Supply both transaction-local settings after BEGIN
-- ONLY in an approved administrative deployment session. Never commit their values.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL search_path = pg_catalog, public, pg_temp;

DO $preflight$
BEGIN
  IF current_setting('staffbook.claims_verified', true) IS DISTINCT FROM 'yes'
     OR nullif(current_setting('staffbook.provision_user', true), '') IS NULL THEN
    RAISE EXCEPTION 'Owner authorization deployment prerequisites missing';
  END IF;
  -- CREATE OR REPLACE retains ownership. Do not provision through a filtered
  -- ownership scan or leave definers unable to reach the guarded tables.
  IF NOT EXISTS (SELECT FROM pg_catalog.pg_roles
      WHERE rolname = current_user AND (rolsuper OR rolbypassrls))
     OR has_schema_privilege('anon','public','CREATE')
     OR has_schema_privilege('authenticated','public','CREATE') THEN
    RAISE EXCEPTION 'Trusted migration owner and protected search path required';
  END IF;
  IF NOT has_table_privilege(current_user,'auth.users','SELECT')
     OR NOT has_table_privilege(current_user,'auth.sessions','SELECT')
     OR NOT has_schema_privilege(current_user,'auth','USAGE') THEN
    RAISE EXCEPTION 'Auth catalog prerequisites missing';
  END IF;
  PERFORM 1 FROM auth.sessions s WHERE false AND s.not_after > statement_timestamp();
  IF (SELECT count(*) FROM pg_catalog.pg_proc p
      JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
      WHERE n.nspname = 'public' AND p.proowner = current_user::regrole::oid
        AND (left(p.proname,4) = 'rpc_' OR p.proname IN
          ('trg_attendance_audit','trg_attendance_validate_and_enrich'))) <> 14 THEN
    RAISE EXCEPTION 'Review existing function owners and overloads before replacement';
  END IF;
END;
$preflight$;

-- A dedicated non-exposed schema avoids changing grants on any shared private schema.
CREATE SCHEMA staffbook_private;
REVOKE ALL ON SCHEMA staffbook_private FROM PUBLIC, anon, authenticated, service_role;
GRANT USAGE ON SCHEMA staffbook_private TO authenticated;

CREATE TABLE staffbook_private.staffbook_owner (
  singleton boolean PRIMARY KEY DEFAULT true CHECK (singleton),
  authorized_user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
  business_owner_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
  enabled boolean NOT NULL DEFAULT false,
  updated_at timestamptz NOT NULL DEFAULT statement_timestamp()
);
REVOKE ALL ON staffbook_private.staffbook_owner FROM PUBLIC, anon, authenticated, service_role;
ALTER TABLE staffbook_private.staffbook_owner ENABLE ROW LEVEL SECURITY;
-- No client policy. The trusted migration owner owns the resolver and registry.

LOCK TABLE public.owner_settings, public.branches, public.employees,
  public.employee_branch_history, public.employee_wage_history, public.attendance,
  public.salary_payments, public.attendance_audit_log IN ACCESS EXCLUSIVE MODE;

DO $provision$
DECLARE
  selected_id uuid;
  relation_name text;
  conflict_found boolean;
BEGIN
  BEGIN
    selected_id := current_setting('staffbook.provision_user')::uuid;
  EXCEPTION WHEN invalid_text_representation THEN
    RAISE EXCEPTION 'Invalid owner selection';
  END;
  IF NOT EXISTS (
    SELECT 1 FROM auth.users u WHERE u.id = selected_id
      AND u.email_confirmed_at IS NOT NULL AND u.is_anonymous IS FALSE
      AND u.deleted_at IS NULL AND (u.banned_until IS NULL OR u.banned_until <= now())
  ) THEN
    RAISE EXCEPTION 'Owner selection failed eligibility check';
  END IF;
  FOREACH relation_name IN ARRAY ARRAY['owner_settings','branches','employees',
      'employee_branch_history','employee_wage_history','attendance',
      'salary_payments','attendance_audit_log'] LOOP
    EXECUTE format('SELECT EXISTS (SELECT FROM public.%I WHERE owner_id IS DISTINCT FROM $1)', relation_name)
      INTO conflict_found USING selected_id;
    IF conflict_found THEN
      RAISE EXCEPTION 'Existing ownership conflict, aborting';
    END IF;
  END LOOP;
  INSERT INTO staffbook_private.staffbook_owner (authorized_user_id, business_owner_id, enabled)
  VALUES (selected_id, selected_id, true);
END;
$provision$;

-- Accept only uniform, nonempty password-only arrays. Never treat a refresh
-- event as evidence of a password login. Validate optional timestamp shape.
CREATE FUNCTION staffbook_private.password_only(methods jsonb)
RETURNS boolean LANGUAGE plpgsql IMMUTABLE SECURITY INVOKER
SET search_path = pg_catalog, pg_temp
AS $methods$
DECLARE
  item jsonb;
  kind text;
BEGIN
  IF jsonb_typeof(methods) IS DISTINCT FROM 'array' THEN RETURN false; END IF;
  IF jsonb_array_length(methods) = 0 THEN RETURN false; END IF;
  kind := jsonb_typeof(methods -> 0);
  FOR item IN SELECT value FROM jsonb_array_elements(methods) LOOP
    IF jsonb_typeof(item) IS DISTINCT FROM kind THEN RETURN false; END IF;
    IF kind = 'string' THEN
      IF item IS DISTINCT FROM '"password"'::jsonb THEN RETURN false; END IF;
    ELSIF kind = 'object' THEN
      IF item -> 'method' IS DISTINCT FROM '"password"'::jsonb THEN RETURN false; END IF;
      IF item ? 'timestamp' THEN
        IF jsonb_typeof(item -> 'timestamp') IS DISTINCT FROM 'number' THEN RETURN false; END IF;
        IF (item ->> 'timestamp') !~ '^[1-9][0-9]{0,15}$'
           OR (item ->> 'timestamp')::numeric > 9007199254740991 THEN RETURN false; END IF;
      END IF;
    ELSE
      RETURN false;
    END IF;
  END LOOP;
  RETURN true;
END;
$methods$;

-- Only the trusted Auth gateway supplies request claims. Never accept a user ID
-- or claims parameter from a business caller. No cross-request caching.
CREATE FUNCTION staffbook_private.session_business_key()
RETURNS uuid LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $resolve$
DECLARE
  claims jsonb;
  caller uuid;
  sid uuid;
  business_id uuid;
  uuid_pattern CONSTANT text := '^[0-9A-Fa-f]{8}(-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}$';
BEGIN
  claims := auth.jwt();
  IF jsonb_typeof(claims) IS DISTINCT FROM 'object'
     OR claims ->> 'role' IS DISTINCT FROM 'authenticated'
     OR claims -> 'is_anonymous' IS DISTINCT FROM 'false'::jsonb
     OR jsonb_typeof(claims -> 'sub') IS DISTINCT FROM 'string'
     OR jsonb_typeof(claims -> 'session_id') IS DISTINCT FROM 'string'
     OR (claims ->> 'sub') !~ uuid_pattern
     OR (claims ->> 'session_id') !~ uuid_pattern
     OR jsonb_typeof(claims -> 'exp') IS DISTINCT FROM 'number'
     OR (claims ->> 'exp') !~ '^[1-9][0-9]{0,11}$' THEN
    RETURN NULL;
  END IF;
  IF (claims ->> 'exp')::bigint <= extract(epoch FROM statement_timestamp()) THEN
    RETURN NULL;
  END IF;
  caller := (claims ->> 'sub')::uuid;
  sid := (claims ->> 'session_id')::uuid;
  IF caller IS DISTINCT FROM auth.uid() THEN RETURN NULL; END IF;

  SELECT o.business_owner_id INTO business_id
  FROM staffbook_private.staffbook_owner o
  JOIN auth.sessions s ON s.user_id = o.authorized_user_id AND s.id = sid
  JOIN auth.users u ON u.id = o.authorized_user_id
  WHERE o.singleton AND o.enabled AND o.authorized_user_id = caller
    AND (s.not_after IS NULL OR s.not_after > statement_timestamp())
    AND u.deleted_at IS NULL AND u.is_anonymous IS FALSE
    AND u.email_confirmed_at IS NOT NULL
    AND (u.banned_until IS NULL OR u.banned_until <= statement_timestamp());
  RETURN business_id;
EXCEPTION WHEN invalid_text_representation OR numeric_value_out_of_range THEN
  RETURN NULL;
END;
$resolve$;

-- This helper remains private even to authenticated clients. It may return
-- a stable business key for a recovery session, so only the two definers below
-- may consume it. Never use it as a policy or grant it to application roles.
CREATE FUNCTION staffbook_private.owner_identity_matches()
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $identity$
  SELECT staffbook_private.session_business_key() IS NOT NULL
$identity$;

-- The sole business resolver. An identity match alone never satisfies it.
CREATE FUNCTION staffbook_private.business_owner_id()
RETURNS uuid LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $business$
BEGIN
  IF staffbook_private.password_only(auth.jwt() -> 'amr') IS NOT TRUE THEN
    RETURN NULL;
  END IF;
  RETURN staffbook_private.session_business_key();
EXCEPTION WHEN invalid_text_representation OR numeric_value_out_of_range THEN
  RETURN NULL;
END;
$business$;

CREATE FUNCTION staffbook_private.require_business_owner_id()
RETURNS uuid LANGUAGE plpgsql STABLE SECURITY INVOKER
SET search_path = pg_catalog, pg_temp
AS $require$
DECLARE
  result uuid := staffbook_private.business_owner_id();
BEGIN
  IF result IS NULL THEN
    RAISE EXCEPTION 'Business access denied' USING ERRCODE = '42501';
  END IF;
  RETURN result;
END;
$require$;

REVOKE ALL ON ALL FUNCTIONS IN SCHEMA staffbook_private FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION staffbook_private.owner_identity_matches(),
  staffbook_private.business_owner_id(),
  staffbook_private.require_business_owner_id() TO authenticated;

-- Recovery identity only. The application must separately validate the
-- recovery exchange, user identity and recovery method before any update.
CREATE FUNCTION public.staffbook_is_owner_identity()
RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER
SET search_path = pg_catalog, pg_temp
AS $identity_api$
  SELECT staffbook_private.owner_identity_matches()
$identity_api$;
REVOKE ALL ON FUNCTION public.staffbook_is_owner_identity() FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.staffbook_is_owner_identity() TO authenticated;

-- A boolean only. No owner or session data crosses this boundary.
CREATE FUNCTION public.staffbook_can_access_business()
RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER
SET search_path = pg_catalog, pg_temp
AS $access$
  SELECT staffbook_private.business_owner_id() IS NOT NULL
$access$;
REVOKE ALL ON FUNCTION public.staffbook_can_access_business() FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.staffbook_can_access_business() TO authenticated;

-- Resolve the stable business key for direct inserts after account replacement.
-- Explicitly supplied keys remain subject to WITH CHECK and trigger validation.

ALTER TABLE public.owner_settings ALTER COLUMN owner_id SET DEFAULT staffbook_private.require_business_owner_id();
ALTER TABLE public.branches ALTER COLUMN owner_id SET DEFAULT staffbook_private.require_business_owner_id();
ALTER TABLE public.attendance ALTER COLUMN owner_id SET DEFAULT staffbook_private.require_business_owner_id();

-- Preserve the original per-command policies and use uncorrelated statement init plans.

ALTER TABLE public.owner_settings ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.owner_settings FORCE ROW LEVEL SECURITY;
ALTER POLICY owner_settings_select_own ON public.owner_settings TO authenticated
  USING (owner_id = (SELECT staffbook_private.business_owner_id()));
ALTER POLICY owner_settings_insert_own ON public.owner_settings TO authenticated
  WITH CHECK (owner_id = (SELECT staffbook_private.business_owner_id()));
ALTER POLICY owner_settings_update_own ON public.owner_settings TO authenticated
  USING (owner_id = (SELECT staffbook_private.business_owner_id()))
  WITH CHECK (owner_id = (SELECT staffbook_private.business_owner_id()));

ALTER TABLE public.branches ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.branches FORCE ROW LEVEL SECURITY;
ALTER POLICY branches_select_own ON public.branches TO authenticated
  USING (owner_id = (SELECT staffbook_private.business_owner_id()));
ALTER POLICY branches_insert_own ON public.branches TO authenticated
  WITH CHECK (owner_id = (SELECT staffbook_private.business_owner_id()));
ALTER POLICY branches_update_own ON public.branches TO authenticated
  USING (owner_id = (SELECT staffbook_private.business_owner_id()))
  WITH CHECK (owner_id = (SELECT staffbook_private.business_owner_id()));

ALTER TABLE public.employees ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.employees FORCE ROW LEVEL SECURITY;
ALTER POLICY employees_select_own ON public.employees TO authenticated
  USING (owner_id = (SELECT staffbook_private.business_owner_id()));

ALTER TABLE public.employee_branch_history ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.employee_branch_history FORCE ROW LEVEL SECURITY;
ALTER POLICY employee_branch_history_select_own ON public.employee_branch_history TO authenticated
  USING (owner_id = (SELECT staffbook_private.business_owner_id()));

ALTER TABLE public.employee_wage_history ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.employee_wage_history FORCE ROW LEVEL SECURITY;
ALTER POLICY employee_wage_history_select_own ON public.employee_wage_history TO authenticated
  USING (owner_id = (SELECT staffbook_private.business_owner_id()));

ALTER TABLE public.attendance ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.attendance FORCE ROW LEVEL SECURITY;
ALTER POLICY attendance_select_own ON public.attendance TO authenticated
  USING (owner_id = (SELECT staffbook_private.business_owner_id()));
ALTER POLICY attendance_insert_own ON public.attendance TO authenticated
  WITH CHECK (owner_id = (SELECT staffbook_private.business_owner_id()));
ALTER POLICY attendance_update_own ON public.attendance TO authenticated
  USING (owner_id = (SELECT staffbook_private.business_owner_id()))
  WITH CHECK (owner_id = (SELECT staffbook_private.business_owner_id()));
ALTER POLICY attendance_delete_own ON public.attendance TO authenticated
  USING (owner_id = (SELECT staffbook_private.business_owner_id()));

ALTER TABLE public.salary_payments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.salary_payments FORCE ROW LEVEL SECURITY;
ALTER POLICY salary_payments_select_own ON public.salary_payments TO authenticated
  USING (owner_id = (SELECT staffbook_private.business_owner_id()));

ALTER TABLE public.attendance_audit_log ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.attendance_audit_log FORCE ROW LEVEL SECURITY;
ALTER POLICY attendance_audit_log_select_own ON public.attendance_audit_log TO authenticated
  USING (owner_id = (SELECT staffbook_private.business_owner_id()));

-- Abort on unexpected policies instead of allowing permissive OR combinations.
DO $policies$
BEGIN
  IF (SELECT count(*) FROM pg_catalog.pg_policies
      WHERE schemaname = 'public' AND tablename IN ('owner_settings', 'branches', 'employees', 'employee_branch_history', 'employee_wage_history', 'attendance', 'salary_payments', 'attendance_audit_log')) <> 15 THEN
    RAISE EXCEPTION 'Unexpected StaffBook policy inventory';
  END IF;
END;
$policies$;

-- Keep reporting queries, grants and column restrictions intact.
ALTER VIEW public.v_employees_current SET (security_invoker = true);
ALTER VIEW public.v_attendance_with_wages SET (security_invoker = true);
ALTER VIEW public.v_monthly_salary_summary SET (security_invoker = true);
ALTER VIEW public.v_pending_salary_reminders SET (security_invoker = true);

-- Static copies from the deployed baseline. Only the authorization preambles change.

CREATE OR REPLACE FUNCTION public.trg_attendance_validate_and_enrich()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_caller_id UUID;
  v_today DATE;
  v_emp RECORD;
  v_branch_id UUID;
BEGIN
  v_caller_id := staffbook_private.require_business_owner_id();
  IF NEW.owner_id IS DISTINCT FROM v_caller_id THEN
    RAISE EXCEPTION 'Unauthorized cross-owner attendance operation';
  END IF;

  IF TG_OP = 'UPDATE' AND (
       NEW.id IS DISTINCT FROM OLD.id
    OR NEW.owner_id IS DISTINCT FROM OLD.owner_id
    OR NEW.employee_id IS DISTINCT FROM OLD.employee_id
    OR NEW.attendance_date IS DISTINCT FROM OLD.attendance_date
  ) THEN
    RAISE EXCEPTION 'Attendance identity and date cannot be reassigned on update';
  END IF;

  v_today := public.staffbook_today_kolkata();

  IF NEW.attendance_date IS NULL THEN
    RAISE EXCEPTION 'Attendance date is required';
  END IF;

  IF NEW.attendance_date > v_today THEN
    RAISE EXCEPTION 'Cannot mark or edit attendance for future date % (business today is %)',
      NEW.attendance_date, v_today;
  END IF;

  -- Lock employee in SHARE mode so concurrent archive/transfer (FOR UPDATE) serializes cleanly.
  SELECT e.owner_id, e.joining_date
  INTO v_emp
  FROM public.employees e
  WHERE e.id = NEW.employee_id
  FOR SHARE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Employee not found';
  END IF;

  IF v_emp.owner_id IS DISTINCT FROM NEW.owner_id THEN
    RAISE EXCEPTION 'Cross-owner attendance operation rejected';
  END IF;

  IF NEW.attendance_date < v_emp.joining_date THEN
    RAISE EXCEPTION 'Cannot mark attendance before employee joining date (%)', v_emp.joining_date;
  END IF;

  SELECT bh.branch_id
  INTO v_branch_id
  FROM public.employee_branch_history bh
  WHERE bh.owner_id = NEW.owner_id
    AND bh.employee_id = NEW.employee_id
    AND bh.effective_from <= NEW.attendance_date
    AND (bh.effective_to IS NULL OR NEW.attendance_date <= bh.effective_to)
  LIMIT 1;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Employee has no active branch assignment covering % (archived gap or ineligible date)',
      NEW.attendance_date;
  END IF;

  -- Always derive historical branch_id from effective-dated branch history.
  NEW.branch_id := v_branch_id;

  IF NOT EXISTS (
    SELECT 1
    FROM public.employee_wage_history wh
    WHERE wh.owner_id = NEW.owner_id
      AND wh.employee_id = NEW.employee_id
      AND wh.effective_from <= NEW.attendance_date
      AND (wh.effective_to IS NULL OR NEW.attendance_date <= wh.effective_to)
  ) THEN
    RAISE EXCEPTION 'Employee has no wage rate covering %', NEW.attendance_date;
  END IF;

  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.trg_attendance_audit()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_actor UUID;
BEGIN
  IF (CASE WHEN TG_OP = 'DELETE' THEN OLD.owner_id ELSE NEW.owner_id END)
     IS DISTINCT FROM staffbook_private.require_business_owner_id() THEN
    RAISE EXCEPTION 'Business access denied' USING ERRCODE = '42501';
  END IF;
  -- Record the actual actor even if the business key predates this login.
  v_actor := auth.uid();

  IF TG_OP = 'INSERT' THEN
    INSERT INTO public.attendance_audit_log (
      owner_id,
      attendance_id,
      employee_id,
      branch_id,
      previous_branch_id,
      new_branch_id,
      attendance_date,
      previous_attendance_date,
      action,
      previous_status,
      new_status,
      changed_by
    ) VALUES (
      NEW.owner_id,
      NEW.id,
      NEW.employee_id,
      NEW.branch_id,
      NULL,
      NEW.branch_id,
      NEW.attendance_date,
      NULL,
      'insert',
      NULL,
      NEW.status,
      v_actor
    );
    RETURN NULL;
  END IF;

  IF TG_OP = 'UPDATE' THEN
    IF OLD.status IS DISTINCT FROM NEW.status
       OR OLD.branch_id IS DISTINCT FROM NEW.branch_id
       OR OLD.attendance_date IS DISTINCT FROM NEW.attendance_date THEN
      INSERT INTO public.attendance_audit_log (
        owner_id,
        attendance_id,
        employee_id,
        branch_id,
        previous_branch_id,
        new_branch_id,
        attendance_date,
        previous_attendance_date,
        action,
        previous_status,
        new_status,
        changed_by
      ) VALUES (
        NEW.owner_id,
        NEW.id,
        NEW.employee_id,
        NEW.branch_id,
        OLD.branch_id,
        NEW.branch_id,
        NEW.attendance_date,
        OLD.attendance_date,
        'update',
        OLD.status,
        NEW.status,
        v_actor
      );
    END IF;
    RETURN NULL;
  END IF;

  IF TG_OP = 'DELETE' THEN
    INSERT INTO public.attendance_audit_log (
      owner_id,
      attendance_id,
      employee_id,
      branch_id,
      previous_branch_id,
      new_branch_id,
      attendance_date,
      previous_attendance_date,
      action,
      previous_status,
      new_status,
      changed_by
    ) VALUES (
      OLD.owner_id,
      OLD.id,
      OLD.employee_id,
      OLD.branch_id,
      OLD.branch_id,
      NULL,
      OLD.attendance_date,
      NULL,
      'clear',
      OLD.status,
      NULL,
      v_actor
    );
    RETURN NULL;
  END IF;

  RETURN NULL;
END;
$$;

CREATE OR REPLACE FUNCTION public.rpc_create_employee(
  p_full_name TEXT,
  p_branch_id UUID,
  p_joining_date DATE,
  p_full_day_wage NUMERIC(10, 2),
  p_half_day_wage NUMERIC(10, 2) DEFAULT NULL,
  p_phone TEXT DEFAULT NULL
)
RETURNS public.employees
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_owner_id UUID;
  v_full_name TEXT;
  v_phone TEXT;
  v_half_day_wage NUMERIC(10, 2);
  v_branch_active BOOLEAN;
  v_employee public.employees;
BEGIN
  v_owner_id := staffbook_private.require_business_owner_id();

  v_full_name := NULLIF(pg_catalog.btrim(p_full_name), '');
  IF v_full_name IS NULL THEN
    RAISE EXCEPTION 'Employee full name is required';
  END IF;

  v_phone := NULLIF(pg_catalog.btrim(p_phone), '');

  IF p_joining_date IS NULL THEN
    RAISE EXCEPTION 'Joining date is required';
  END IF;

  IF p_full_day_wage IS NULL
     OR p_full_day_wage IN ('NaN'::numeric, 'Infinity'::numeric, '-Infinity'::numeric)
     OR p_full_day_wage <= 0 THEN
    RAISE EXCEPTION 'Full-day wage must be a finite number greater than zero';
  END IF;

  IF p_half_day_wage IS NOT NULL
     AND p_half_day_wage IN ('NaN'::numeric, 'Infinity'::numeric, '-Infinity'::numeric) THEN
    RAISE EXCEPTION 'Half-day wage must be a finite number';
  END IF;

  v_half_day_wage := COALESCE(p_half_day_wage, pg_catalog.round(p_full_day_wage * 0.5, 2));
  IF v_half_day_wage IN ('NaN'::numeric, 'Infinity'::numeric, '-Infinity'::numeric)
     OR v_half_day_wage < 0
     OR v_half_day_wage > p_full_day_wage THEN
    RAISE EXCEPTION 'Half-day wage must be a finite number between 0 and full-day wage';
  END IF;

  -- Lock branch in SHARE mode to serialize against concurrent branch deactivation.
  SELECT b.is_active
  INTO v_branch_active
  FROM public.branches b
  WHERE b.id = p_branch_id
    AND b.owner_id = v_owner_id
  FOR SHARE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Selected branch was not found';
  END IF;

  IF v_branch_active IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'Cannot assign a new employee to an inactive branch';
  END IF;

  INSERT INTO public.employees (
    owner_id,
    branch_id,
    full_name,
    phone,
    joining_date,
    status
  ) VALUES (
    v_owner_id,
    p_branch_id,
    v_full_name,
    v_phone,
    p_joining_date,
    'active'
  )
  RETURNING * INTO v_employee;

  INSERT INTO public.employee_branch_history (
    owner_id,
    employee_id,
    branch_id,
    effective_from,
    effective_to,
    assignment_type
  ) VALUES (
    v_owner_id,
    v_employee.id,
    p_branch_id,
    p_joining_date,
    NULL,
    'initial'
  );

  INSERT INTO public.employee_wage_history (
    owner_id,
    employee_id,
    full_day_wage,
    half_day_wage,
    effective_from,
    effective_to
  ) VALUES (
    v_owner_id,
    v_employee.id,
    p_full_day_wage,
    v_half_day_wage,
    p_joining_date,
    NULL
  );

  RETURN v_employee;
END;
$$;

CREATE OR REPLACE FUNCTION public.rpc_update_employee(
  p_employee_id UUID,
  p_full_name TEXT,
  p_phone TEXT DEFAULT NULL,
  p_joining_date DATE DEFAULT NULL
)
RETURNS public.employees
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_owner_id UUID;
  v_full_name TEXT;
  v_phone TEXT;
  v_emp public.employees;
  v_new_joining_date DATE;
  v_branch_hist_count INTEGER;
  v_first_wage public.employee_wage_history;
BEGIN
  v_owner_id := staffbook_private.require_business_owner_id();

  v_full_name := NULLIF(pg_catalog.btrim(p_full_name), '');
  IF v_full_name IS NULL THEN
    RAISE EXCEPTION 'Employee full name is required';
  END IF;

  v_phone := NULLIF(pg_catalog.btrim(p_phone), '');

  SELECT *
  INTO v_emp
  FROM public.employees e
  WHERE e.id = p_employee_id
    AND e.owner_id = v_owner_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Employee not found';
  END IF;

  v_new_joining_date := COALESCE(p_joining_date, v_emp.joining_date);

  IF v_new_joining_date IS DISTINCT FROM v_emp.joining_date THEN
    IF v_emp.status = 'archived' THEN
      RAISE EXCEPTION 'Cannot change joining date after employee has been archived';
    END IF;

    SELECT pg_catalog.count(*)::integer
    INTO v_branch_hist_count
    FROM public.employee_branch_history bh
    WHERE bh.owner_id = v_owner_id
      AND bh.employee_id = p_employee_id;

    IF v_branch_hist_count > 1 THEN
      RAISE EXCEPTION 'Cannot change joining date after transfers or reactivations have split branch history';
    END IF;

    IF EXISTS (
      SELECT 1
      FROM public.attendance a
      WHERE a.owner_id = v_owner_id
        AND a.employee_id = p_employee_id
        AND a.attendance_date < v_new_joining_date
    ) THEN
      RAISE EXCEPTION 'Cannot move joining date to % because attendance records exist before that date',
        v_new_joining_date;
    END IF;

    SELECT *
    INTO v_first_wage
    FROM public.employee_wage_history wh
    WHERE wh.owner_id = v_owner_id
      AND wh.employee_id = p_employee_id
    ORDER BY wh.effective_from ASC
    LIMIT 1
    FOR UPDATE;

    IF NOT FOUND THEN
      RAISE EXCEPTION 'Initial wage history record not found for employee';
    END IF;

    IF v_first_wage.effective_to IS NOT NULL AND v_new_joining_date > v_first_wage.effective_to THEN
      RAISE EXCEPTION 'Cannot move joining date past initial wage period end date (%)',
        v_first_wage.effective_to;
    END IF;

    UPDATE public.employee_branch_history
    SET effective_from = v_new_joining_date
    WHERE owner_id = v_owner_id
      AND employee_id = p_employee_id
      AND effective_from = v_emp.joining_date;

    UPDATE public.employee_wage_history
    SET effective_from = v_new_joining_date
    WHERE id = v_first_wage.id;
  END IF;

  UPDATE public.employees
  SET full_name = v_full_name,
      phone = v_phone,
      joining_date = v_new_joining_date
  WHERE id = p_employee_id
    AND owner_id = v_owner_id
  RETURNING * INTO v_emp;

  RETURN v_emp;
END;
$$;

CREATE OR REPLACE FUNCTION public.rpc_archive_employee(
  p_employee_id UUID,
  p_archive_date DATE
)
RETURNS public.employees
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_owner_id UUID;
  v_today DATE;
  v_emp public.employees;
  v_curr_bh public.employee_branch_history;
BEGIN
  v_owner_id := staffbook_private.require_business_owner_id();

  IF p_archive_date IS NULL THEN
    RAISE EXCEPTION 'Archive date is required';
  END IF;

  v_today := public.staffbook_today_kolkata();
  IF p_archive_date > v_today THEN
    RAISE EXCEPTION 'Archive date (%) cannot be in the future (business today is %)',
      p_archive_date, v_today;
  END IF;

  SELECT *
  INTO v_emp
  FROM public.employees e
  WHERE e.id = p_employee_id
    AND e.owner_id = v_owner_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Employee not found';
  END IF;

  IF v_emp.status <> 'active' THEN
    RAISE EXCEPTION 'Employee is already archived';
  END IF;

  SELECT *
  INTO v_curr_bh
  FROM public.employee_branch_history bh
  WHERE bh.owner_id = v_owner_id
    AND bh.employee_id = p_employee_id
    AND bh.effective_to IS NULL
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Active branch assignment history not found for employee';
  END IF;

  IF p_archive_date < v_curr_bh.effective_from THEN
    RAISE EXCEPTION 'Archive date (%) cannot be earlier than current assignment start date (%)',
      p_archive_date, v_curr_bh.effective_from;
  END IF;

  IF EXISTS (
    SELECT 1
    FROM public.attendance a
    WHERE a.owner_id = v_owner_id
      AND a.employee_id = p_employee_id
      AND a.attendance_date > p_archive_date
  ) THEN
    RAISE EXCEPTION 'Cannot archive on % because attendance records exist after that date',
      p_archive_date;
  END IF;

  UPDATE public.employee_branch_history
  SET effective_to = p_archive_date
  WHERE id = v_curr_bh.id;

  UPDATE public.employees
  SET status = 'archived',
      archived_at = p_archive_date
  WHERE id = p_employee_id
    AND owner_id = v_owner_id
  RETURNING * INTO v_emp;

  RETURN v_emp;
END;
$$;

CREATE OR REPLACE FUNCTION public.rpc_reactivate_employee(
  p_employee_id UUID,
  p_reactivation_date DATE,
  p_branch_id UUID DEFAULT NULL,
  p_note TEXT DEFAULT NULL
)
RETURNS public.employees
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_owner_id UUID;
  v_today DATE;
  v_emp public.employees;
  v_target_branch_id UUID;
  v_branch_active BOOLEAN;
  v_note TEXT;
BEGIN
  v_owner_id := staffbook_private.require_business_owner_id();

  IF p_reactivation_date IS NULL THEN
    RAISE EXCEPTION 'Reactivation date is required';
  END IF;

  v_today := public.staffbook_today_kolkata();
  IF p_reactivation_date > v_today THEN
    RAISE EXCEPTION 'Reactivation date (%) cannot be in the future (business today is %)',
      p_reactivation_date, v_today;
  END IF;

  v_note := NULLIF(pg_catalog.btrim(p_note), '');

  SELECT *
  INTO v_emp
  FROM public.employees e
  WHERE e.id = p_employee_id
    AND e.owner_id = v_owner_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Employee not found';
  END IF;

  IF v_emp.status <> 'archived' OR v_emp.archived_at IS NULL THEN
    RAISE EXCEPTION 'Only archived employees can be reactivated';
  END IF;

  IF p_reactivation_date <= v_emp.archived_at THEN
    RAISE EXCEPTION 'Reactivation date (%) must be strictly after archive date (%) to prevent overlapping periods',
      p_reactivation_date, v_emp.archived_at;
  END IF;

  v_target_branch_id := COALESCE(p_branch_id, v_emp.branch_id);

  -- Lock target branch in SHARE mode against concurrent branch deactivation.
  SELECT b.is_active
  INTO v_branch_active
  FROM public.branches b
  WHERE b.id = v_target_branch_id
    AND b.owner_id = v_owner_id
  FOR SHARE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Target branch was not found';
  END IF;

  IF v_branch_active IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'Cannot reactivate employee into an inactive branch';
  END IF;

  INSERT INTO public.employee_branch_history (
    owner_id,
    employee_id,
    branch_id,
    effective_from,
    effective_to,
    assignment_type,
    note
  ) VALUES (
    v_owner_id,
    p_employee_id,
    v_target_branch_id,
    p_reactivation_date,
    NULL,
    'reactivation',
    v_note
  );

  UPDATE public.employees
  SET status = 'active',
      archived_at = NULL,
      branch_id = v_target_branch_id
  WHERE id = p_employee_id
    AND owner_id = v_owner_id
  RETURNING * INTO v_emp;

  RETURN v_emp;
END;
$$;

CREATE OR REPLACE FUNCTION public.rpc_transfer_employee(
  p_employee_id UUID,
  p_new_branch_id UUID,
  p_note TEXT DEFAULT NULL
)
RETURNS public.employees
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_owner_id UUID;
  v_today DATE;
  v_emp public.employees;
  v_branch_active BOOLEAN;
  v_curr_bh public.employee_branch_history;
  v_note TEXT;
BEGIN
  v_owner_id := staffbook_private.require_business_owner_id();

  v_today := public.staffbook_today_kolkata();
  v_note := NULLIF(pg_catalog.btrim(p_note), '');

  SELECT *
  INTO v_emp
  FROM public.employees e
  WHERE e.id = p_employee_id
    AND e.owner_id = v_owner_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Employee not found';
  END IF;

  IF v_emp.status <> 'active' THEN
    RAISE EXCEPTION 'Only active employees can be transferred';
  END IF;

  IF v_emp.joining_date > v_today THEN
    RAISE EXCEPTION 'Cannot transfer employee before joining date (%)', v_emp.joining_date;
  END IF;

  IF p_new_branch_id IS NULL OR p_new_branch_id = v_emp.branch_id THEN
    RAISE EXCEPTION 'New branch must differ from employee''s current branch';
  END IF;

  SELECT b.is_active
  INTO v_branch_active
  FROM public.branches b
  WHERE b.id = p_new_branch_id
    AND b.owner_id = v_owner_id
  FOR SHARE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Destination branch was not found';
  END IF;

  IF v_branch_active IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'Cannot transfer employee to an inactive branch';
  END IF;

  SELECT *
  INTO v_curr_bh
  FROM public.employee_branch_history bh
  WHERE bh.owner_id = v_owner_id
    AND bh.employee_id = p_employee_id
    AND bh.effective_to IS NULL
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Active branch assignment history not found for employee';
  END IF;

  IF v_curr_bh.effective_from > v_today THEN
    RAISE EXCEPTION 'Cannot transfer before current employment interval starts (%)',
      v_curr_bh.effective_from;
  END IF;

  IF EXISTS (
    SELECT 1
    FROM public.attendance a
    WHERE a.owner_id = v_owner_id
      AND a.employee_id = p_employee_id
      AND a.attendance_date = v_today
  ) THEN
    RAISE EXCEPTION 'Attendance already exists for today (%) under the previous branch. Clear today''s attendance before transferring.',
      v_today;
  END IF;

  IF v_curr_bh.effective_from = v_today THEN
    -- Same-day branch correction before any attendance is marked today.
    UPDATE public.employee_branch_history
    SET branch_id = p_new_branch_id,
        note = COALESCE(v_note, note)
    WHERE id = v_curr_bh.id;
  ELSE
    UPDATE public.employee_branch_history
    SET effective_to = (v_today - 1)
    WHERE id = v_curr_bh.id;

    INSERT INTO public.employee_branch_history (
      owner_id,
      employee_id,
      branch_id,
      effective_from,
      effective_to,
      assignment_type,
      note
    ) VALUES (
      v_owner_id,
      p_employee_id,
      p_new_branch_id,
      v_today,
      NULL,
      'transfer',
      v_note
    );
  END IF;

  UPDATE public.employees
  SET branch_id = p_new_branch_id
  WHERE id = p_employee_id
    AND owner_id = v_owner_id
  RETURNING * INTO v_emp;

  RETURN v_emp;
END;
$$;

CREATE OR REPLACE FUNCTION public.rpc_change_wage(
  p_employee_id UUID,
  p_full_day_wage NUMERIC(10, 2),
  p_half_day_wage NUMERIC(10, 2) DEFAULT NULL,
  p_effective_date DATE DEFAULT NULL,
  p_note TEXT DEFAULT NULL
)
RETURNS public.employee_wage_history
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_owner_id UUID;
  v_today DATE;
  v_effective_date DATE;
  v_half_day_wage NUMERIC(10, 2);
  v_note TEXT;
  v_emp public.employees;
  v_target_row public.employee_wage_history;
  v_future_start DATE;
  v_covering_row public.employee_wage_history;
  v_reference_row public.employee_wage_history;
BEGIN
  v_owner_id := staffbook_private.require_business_owner_id();

  v_today := public.staffbook_today_kolkata();
  v_effective_date := COALESCE(p_effective_date, v_today);
  v_note := NULLIF(pg_catalog.btrim(p_note), '');

  IF v_effective_date < v_today THEN
    RAISE EXCEPTION 'Retroactive wage revisions are not allowed (effective date % is before business today %)',
      v_effective_date, v_today;
  END IF;

  IF p_full_day_wage IS NULL
     OR p_full_day_wage IN ('NaN'::numeric, 'Infinity'::numeric, '-Infinity'::numeric)
     OR p_full_day_wage <= 0 THEN
    RAISE EXCEPTION 'Full-day wage must be a finite number greater than zero';
  END IF;

  IF p_half_day_wage IS NOT NULL
     AND p_half_day_wage IN ('NaN'::numeric, 'Infinity'::numeric, '-Infinity'::numeric) THEN
    RAISE EXCEPTION 'Half-day wage must be a finite number';
  END IF;

  SELECT *
  INTO v_emp
  FROM public.employees e
  WHERE e.id = p_employee_id
    AND e.owner_id = v_owner_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Employee not found';
  END IF;

  IF v_effective_date < v_emp.joining_date THEN
    RAISE EXCEPTION 'Wage effective date (%) cannot be before employee joining date (%)',
      v_effective_date, v_emp.joining_date;
  END IF;

  -- Lock all wage history rows for this employee in deterministic order to serialize schedule updates.
  PERFORM 1
  FROM public.employee_wage_history wh
  WHERE wh.owner_id = v_owner_id
    AND wh.employee_id = p_employee_id
  ORDER BY wh.effective_from ASC
  FOR UPDATE;

  -- Check Case A / Case C target row first so we can resolve custom half-day preservation accurately.
  SELECT *
  INTO v_target_row
  FROM public.employee_wage_history wh
  WHERE wh.owner_id = v_owner_id
    AND wh.employee_id = p_employee_id
    AND wh.effective_from = v_effective_date
  LIMIT 1;

  IF v_target_row.id IS NOT NULL THEN
    v_reference_row := v_target_row;
  ELSE
    SELECT *
    INTO v_reference_row
    FROM public.employee_wage_history wh
    WHERE wh.owner_id = v_owner_id
      AND wh.employee_id = p_employee_id
      AND wh.effective_from < v_effective_date
      AND (wh.effective_to IS NULL OR v_effective_date <= wh.effective_to)
    LIMIT 1;
  END IF;

  IF p_half_day_wage IS NOT NULL THEN
    v_half_day_wage := p_half_day_wage;
  ELSIF v_reference_row.id IS NOT NULL
        AND v_reference_row.half_day_wage IS DISTINCT FROM pg_catalog.round(v_reference_row.full_day_wage * 0.5, 2) THEN
    -- Preserve customized half-day wage unless explicitly changed (BR-03).
    IF v_reference_row.half_day_wage > p_full_day_wage THEN
      RAISE EXCEPTION 'Preserved custom half-day wage (%) exceeds new full-day wage (%); provide half_day_wage explicitly',
        v_reference_row.half_day_wage, p_full_day_wage;
    END IF;
    v_half_day_wage := v_reference_row.half_day_wage;
  ELSE
    v_half_day_wage := pg_catalog.round(p_full_day_wage * 0.5, 2);
  END IF;

  IF v_half_day_wage IN ('NaN'::numeric, 'Infinity'::numeric, '-Infinity'::numeric)
     OR v_half_day_wage < 0
     OR v_half_day_wage > p_full_day_wage THEN
    RAISE EXCEPTION 'Half-day wage must be a finite number between 0 and full-day wage';
  END IF;

  -- Case A & Case C: Same-day correction or updating an existing scheduled row at exact effective_from.
  IF v_target_row.id IS NOT NULL THEN
    UPDATE public.employee_wage_history
    SET full_day_wage = p_full_day_wage,
        half_day_wage = v_half_day_wage,
        note = COALESCE(v_note, note)
    WHERE id = v_target_row.id
    RETURNING * INTO v_target_row;

    RETURN v_target_row;
  END IF;

  -- Case D: Reject scheduling an intermediate change before an existing later future change.
  SELECT pg_catalog.min(wh.effective_from)
  INTO v_future_start
  FROM public.employee_wage_history wh
  WHERE wh.owner_id = v_owner_id
    AND wh.employee_id = p_employee_id
    AND wh.effective_from > v_effective_date;

  IF v_future_start IS NOT NULL THEN
    RAISE EXCEPTION 'A future wage change starting on % already exists. Schedule on or after %.',
      v_future_start, v_future_start;
  END IF;

  -- Case B: Close the covering row and insert the new open-ended wage period.
  v_covering_row := v_reference_row;
  IF v_covering_row.id IS NULL THEN
    RAISE EXCEPTION 'Could not resolve prior wage history segment for effective date %',
      v_effective_date;
  END IF;

  UPDATE public.employee_wage_history
  SET effective_to = (v_effective_date - 1)
  WHERE id = v_covering_row.id;

  INSERT INTO public.employee_wage_history (
    owner_id,
    employee_id,
    full_day_wage,
    half_day_wage,
    effective_from,
    effective_to,
    note
  ) VALUES (
    v_owner_id,
    p_employee_id,
    p_full_day_wage,
    v_half_day_wage,
    v_effective_date,
    NULL,
    v_note
  )
  RETURNING * INTO v_target_row;

  RETURN v_target_row;
END;
$$;

CREATE OR REPLACE FUNCTION public.rpc_deactivate_branch(
  p_branch_id UUID
)
RETURNS public.branches
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_owner_id UUID;
  v_branch public.branches;
BEGIN
  v_owner_id := staffbook_private.require_business_owner_id();

  SELECT *
  INTO v_branch
  FROM public.branches b
  WHERE b.id = p_branch_id
    AND b.owner_id = v_owner_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Branch not found';
  END IF;

  IF EXISTS (
    SELECT 1
    FROM public.employees e
    WHERE e.owner_id = v_owner_id
      AND e.branch_id = p_branch_id
      AND e.status = 'active'
  ) THEN
    RAISE EXCEPTION 'Cannot deactivate branch while active employees remain assigned';
  END IF;

  UPDATE public.branches
  SET is_active = false
  WHERE id = p_branch_id
    AND owner_id = v_owner_id
  RETURNING * INTO v_branch;

  RETURN v_branch;
END;
$$;

CREATE OR REPLACE FUNCTION public.rpc_mark_all_full(
  p_date DATE,
  p_branch_id UUID DEFAULT NULL
)
RETURNS INTEGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_owner_id UUID;
  v_today DATE;
  v_inserted_count INTEGER;
BEGIN
  v_owner_id := staffbook_private.require_business_owner_id();

  IF p_date IS NULL THEN
    RAISE EXCEPTION 'Attendance date is required';
  END IF;

  v_today := public.staffbook_today_kolkata();
  IF p_date > v_today THEN
    RAISE EXCEPTION 'Cannot mark attendance for future date % (business today is %)',
      p_date, v_today;
  END IF;

  IF p_branch_id IS NOT NULL THEN
    IF NOT EXISTS (
      SELECT 1
      FROM public.branches b
      WHERE b.id = p_branch_id
        AND b.owner_id = v_owner_id
    ) THEN
      RAISE EXCEPTION 'Selected branch was not found';
    END IF;
  END IF;

  -- Lock owner's employees deterministically in SHARE mode before resolving
  -- branch history so concurrent transfers, archiving, or joining_date edits serialize cleanly.
  PERFORM 1
  FROM public.employees e
  WHERE e.owner_id = v_owner_id
  ORDER BY e.id ASC
  FOR SHARE;

  INSERT INTO public.attendance (
    owner_id,
    employee_id,
    attendance_date,
    status
  )
  SELECT
    v_owner_id,
    bh.employee_id,
    p_date,
    'full'
  FROM public.employee_branch_history bh
  JOIN public.employees e
    ON e.owner_id = bh.owner_id
   AND e.id = bh.employee_id
  WHERE bh.owner_id = v_owner_id
    AND e.joining_date <= p_date
    AND bh.effective_from <= p_date
    AND (bh.effective_to IS NULL OR p_date <= bh.effective_to)
    AND (p_branch_id IS NULL OR bh.branch_id = p_branch_id)
  ORDER BY bh.employee_id ASC
  ON CONFLICT (employee_id, attendance_date) DO NOTHING;

  GET DIAGNOSTICS v_inserted_count = ROW_COUNT;
  RETURN v_inserted_count;
END;
$$;

CREATE OR REPLACE FUNCTION public.rpc_upsert_attendance(
  p_employee_id UUID,
  p_attendance_date DATE,
  p_status TEXT
)
RETURNS public.attendance
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_owner_id UUID;
  v_row public.attendance;
BEGIN
  v_owner_id := staffbook_private.require_business_owner_id();

  IF p_employee_id IS NULL THEN
    RAISE EXCEPTION 'Employee ID is required';
  END IF;

  IF p_attendance_date IS NULL THEN
    RAISE EXCEPTION 'Attendance date is required';
  END IF;

  IF p_status IS NULL OR p_status NOT IN ('full', 'half', 'absent') THEN
    RAISE EXCEPTION 'Attendance status must be full, half, or absent';
  END IF;

  INSERT INTO public.attendance (
    owner_id,
    employee_id,
    attendance_date,
    status
  ) VALUES (
    v_owner_id,
    p_employee_id,
    p_attendance_date,
    p_status
  )
  ON CONFLICT (employee_id, attendance_date)
  DO UPDATE SET status = EXCLUDED.status
  RETURNING * INTO v_row;

  RETURN v_row;
END;
$$;

CREATE OR REPLACE FUNCTION public.rpc_record_salary_payment(
  p_employee_id UUID,
  p_salary_month DATE,
  p_amount NUMERIC(10, 2),
  p_payment_date DATE,
  p_idempotency_key UUID,
  p_reference TEXT DEFAULT NULL,
  p_note TEXT DEFAULT NULL
)
RETURNS public.salary_payments
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_owner_id UUID;
  v_reference TEXT;
  v_note TEXT;
  v_existing public.salary_payments;
  v_inserted public.salary_payments;
BEGIN
  v_owner_id := staffbook_private.require_business_owner_id();

  IF p_salary_month IS NULL
     OR p_salary_month <> (pg_catalog.date_trunc('month', p_salary_month::timestamp))::date THEN
    RAISE EXCEPTION 'salary_month must be the first day of the calendar month';
  END IF;

  IF p_amount IS NULL
     OR p_amount IN ('NaN'::numeric, 'Infinity'::numeric, '-Infinity'::numeric)
     OR p_amount <= 0 THEN
    RAISE EXCEPTION 'Payment amount must be a finite number greater than zero';
  END IF;

  IF p_payment_date IS NULL THEN
    RAISE EXCEPTION 'Payment date is required';
  END IF;

  IF p_idempotency_key IS NULL THEN
    RAISE EXCEPTION 'Idempotency key is required';
  END IF;

  v_reference := NULLIF(pg_catalog.btrim(p_reference), '');
  v_note := NULLIF(pg_catalog.btrim(p_note), '');

  -- Lock employee to validate ownership and serialize payment ledger writes per employee.
  PERFORM 1
  FROM public.employees e
  WHERE e.id = p_employee_id
    AND e.owner_id = v_owner_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Employee not found';
  END IF;

  INSERT INTO public.salary_payments (
    owner_id,
    employee_id,
    salary_month,
    amount,
    payment_date,
    reference,
    note,
    idempotency_key
  ) VALUES (
    v_owner_id,
    p_employee_id,
    p_salary_month,
    p_amount,
    p_payment_date,
    v_reference,
    v_note,
    p_idempotency_key
  )
  ON CONFLICT (owner_id, idempotency_key) DO NOTHING
  RETURNING * INTO v_inserted;

  IF v_inserted.id IS NOT NULL THEN
    RETURN v_inserted;
  END IF;

  -- Idempotency conflict occurred: verify exact payload match before returning existing row.
  SELECT *
  INTO v_existing
  FROM public.salary_payments sp
  WHERE sp.owner_id = v_owner_id
    AND sp.idempotency_key = p_idempotency_key;

  IF v_existing.employee_id IS DISTINCT FROM p_employee_id
     OR v_existing.salary_month IS DISTINCT FROM p_salary_month
     OR v_existing.amount IS DISTINCT FROM p_amount
     OR v_existing.payment_date IS DISTINCT FROM p_payment_date
     OR v_existing.reference IS DISTINCT FROM v_reference
     OR v_existing.note IS DISTINCT FROM v_note THEN
    RAISE EXCEPTION 'Idempotency key has already been used with a different payment payload';
  END IF;

  RETURN v_existing;
END;
$$;

CREATE OR REPLACE FUNCTION public.rpc_void_salary_payment(
  p_payment_id UUID,
  p_void_reason TEXT
)
RETURNS public.salary_payments
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_owner_id UUID;
  v_reason TEXT;
  v_payment public.salary_payments;
BEGIN
  v_owner_id := staffbook_private.require_business_owner_id();

  v_reason := NULLIF(pg_catalog.btrim(p_void_reason), '');
  IF v_reason IS NULL THEN
    RAISE EXCEPTION 'Void reason is required';
  END IF;

  SELECT *
  INTO v_payment
  FROM public.salary_payments sp
  WHERE sp.id = p_payment_id
    AND sp.owner_id = v_owner_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Salary payment not found';
  END IF;

  IF v_payment.is_voided THEN
    RAISE EXCEPTION 'Salary payment has already been voided';
  END IF;

  UPDATE public.salary_payments
  SET is_voided = true,
      voided_at = pg_catalog.now(),
      void_reason = v_reason
  WHERE id = p_payment_id
    AND owner_id = v_owner_id
  RETURNING * INTO v_payment;

  RETURN v_payment;
END;
$$;

CREATE OR REPLACE FUNCTION public.rpc_get_monthly_salary_summary(
  p_salary_month DATE,
  p_branch_id UUID DEFAULT NULL
)
RETURNS TABLE (
  employee_id UUID,
  full_name TEXT,
  employee_status TEXT,
  current_branch_id UUID,
  salary_month DATE,
  full_days INTEGER,
  half_days INTEGER,
  absent_days INTEGER,
  unmarked_days INTEGER,
  eligible_days INTEGER,
  branch_earned_wages NUMERIC(12, 2),
  total_earned_wages NUMERIC(12, 2),
  total_paid NUMERIC(12, 2),
  net_balance NUMERIC(12, 2),
  remaining_payable NUMERIC(12, 2),
  advance_overpaid NUMERIC(12, 2),
  payment_status TEXT,
  is_transferred_in_month BOOLEAN
)
LANGUAGE plpgsql
STABLE
SECURITY INVOKER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_owner_id UUID;
  v_month_start DATE;
  v_month_end DATE;
  v_cutoff DATE;
BEGIN
  v_owner_id := staffbook_private.require_business_owner_id();

  IF p_salary_month IS NULL
     OR p_salary_month <> (pg_catalog.date_trunc('month', p_salary_month::timestamp))::date THEN
    RAISE EXCEPTION 'p_salary_month must be the first day of the calendar month';
  END IF;

  v_month_start := p_salary_month;
  v_month_end := ((v_month_start + INTERVAL '1 month')::date - 1);
  v_cutoff := LEAST(v_month_end, public.staffbook_today_kolkata());

  RETURN QUERY
  WITH month_employees AS (
    -- Employees with eligible employment in the selected month (matching p_branch_id if given)
    SELECT DISTINCT bh.employee_id
    FROM public.employee_branch_history bh
    WHERE bh.owner_id = v_owner_id
      AND bh.effective_from <= v_month_end
      AND (bh.effective_to IS NULL OR bh.effective_to >= v_month_start)
      AND (p_branch_id IS NULL OR bh.branch_id = p_branch_id)
    UNION
    -- Employees with attendance in the selected month (matching p_branch_id if given)
    SELECT DISTINCT a.employee_id
    FROM public.attendance a
    WHERE a.owner_id = v_owner_id
      AND a.attendance_date BETWEEN v_month_start AND v_month_end
      AND (p_branch_id IS NULL OR a.branch_id = p_branch_id)
    UNION
    -- When All Branches is selected, include employees who received payments for the month
    SELECT DISTINCT sp.employee_id
    FROM public.salary_payments sp
    WHERE p_branch_id IS NULL
      AND sp.owner_id = v_owner_id
      AND sp.salary_month = v_month_start
      AND sp.is_voided = false
  ),
  branch_count_in_month AS (
    SELECT
      bh.employee_id,
      pg_catalog.count(DISTINCT bh.branch_id)::integer AS branch_cnt
    FROM public.employee_branch_history bh
    WHERE bh.owner_id = v_owner_id
      AND bh.effective_from <= v_month_end
      AND (bh.effective_to IS NULL OR bh.effective_to >= v_month_start)
    GROUP BY bh.employee_id
  ),
  eligible_scope AS (
    SELECT
      me.employee_id,
      COALESCE(
        pg_catalog.sum(
          CASE
            WHEN v_cutoff >= v_month_start
             AND LEAST(COALESCE(bh.effective_to, v_cutoff), v_cutoff) >= GREATEST(bh.effective_from, v_month_start)
            THEN (
              LEAST(COALESCE(bh.effective_to, v_cutoff), v_cutoff)
              - GREATEST(bh.effective_from, v_month_start)
              + 1
            )
            ELSE 0
          END
        ),
        0
      )::integer AS eligible_days
    FROM month_employees me
    LEFT JOIN public.employee_branch_history bh
      ON bh.owner_id = v_owner_id
     AND bh.employee_id = me.employee_id
     AND bh.effective_from <= v_month_end
     AND (bh.effective_to IS NULL OR bh.effective_to >= v_month_start)
     AND (p_branch_id IS NULL OR bh.branch_id = p_branch_id)
    GROUP BY me.employee_id
  ),
  attendance_scope AS (
    SELECT
      aw.employee_id,
      pg_catalog.count(*) FILTER (
        WHERE aw.status = 'full' AND (p_branch_id IS NULL OR aw.branch_id = p_branch_id)
      )::integer AS full_days,
      pg_catalog.count(*) FILTER (
        WHERE aw.status = 'half' AND (p_branch_id IS NULL OR aw.branch_id = p_branch_id)
      )::integer AS half_days,
      pg_catalog.count(*) FILTER (
        WHERE aw.status = 'absent' AND (p_branch_id IS NULL OR aw.branch_id = p_branch_id)
      )::integer AS absent_days,
      pg_catalog.count(*) FILTER (
        WHERE p_branch_id IS NULL OR aw.branch_id = p_branch_id
      )::integer AS marked_days,
      COALESCE(
        pg_catalog.sum(aw.earned_wage) FILTER (
          WHERE p_branch_id IS NULL OR aw.branch_id = p_branch_id
        ),
        0.00
      )::numeric(12, 2) AS branch_earned_wages,
      COALESCE(pg_catalog.sum(aw.earned_wage), 0.00)::numeric(12, 2) AS total_earned_wages
    FROM public.v_attendance_with_wages aw
    WHERE aw.owner_id = v_owner_id
      AND aw.salary_month = v_month_start
    GROUP BY aw.employee_id
  ),
  payment_scope AS (
    SELECT
      sp.employee_id,
      COALESCE(pg_catalog.sum(sp.amount), 0.00)::numeric(12, 2) AS total_paid
    FROM public.salary_payments sp
    WHERE sp.owner_id = v_owner_id
      AND sp.salary_month = v_month_start
      AND sp.is_voided = false
    GROUP BY sp.employee_id
  ),
  assembled AS (
    SELECT
      e.id AS employee_id,
      e.full_name,
      e.status AS employee_status,
      e.branch_id AS current_branch_id,
      v_month_start AS salary_month,
      COALESCE(ascope.full_days, 0) AS full_days,
      COALESCE(ascope.half_days, 0) AS half_days,
      COALESCE(ascope.absent_days, 0) AS absent_days,
      GREATEST(escope.eligible_days - COALESCE(ascope.marked_days, 0), 0)::integer AS unmarked_days,
      escope.eligible_days,
      COALESCE(ascope.branch_earned_wages, 0.00::numeric(12, 2)) AS branch_earned_wages,
      COALESCE(ascope.total_earned_wages, 0.00::numeric(12, 2)) AS total_earned_wages,
      COALESCE(pscope.total_paid, 0.00::numeric(12, 2)) AS total_paid,
      (COALESCE(bc.branch_cnt, 0) > 1) AS is_transferred_in_month
    FROM month_employees me
    JOIN public.employees e
      ON e.owner_id = v_owner_id
     AND e.id = me.employee_id
    JOIN eligible_scope escope
      ON escope.employee_id = me.employee_id
    LEFT JOIN branch_count_in_month bc
      ON bc.employee_id = me.employee_id
    LEFT JOIN attendance_scope ascope
      ON ascope.employee_id = me.employee_id
    LEFT JOIN payment_scope pscope
      ON pscope.employee_id = me.employee_id
  )
  SELECT
    a.employee_id,
    a.full_name,
    a.employee_status,
    a.current_branch_id,
    a.salary_month,
    a.full_days,
    a.half_days,
    a.absent_days,
    a.unmarked_days,
    a.eligible_days,
    a.branch_earned_wages,
    a.total_earned_wages,
    a.total_paid,
    (a.total_earned_wages - a.total_paid)::numeric(12, 2) AS net_balance,
    GREATEST(a.total_earned_wages - a.total_paid, 0.00)::numeric(12, 2) AS remaining_payable,
    GREATEST(a.total_paid - a.total_earned_wages, 0.00)::numeric(12, 2) AS advance_overpaid,
    CASE
      WHEN a.total_earned_wages = 0 AND a.total_paid = 0 THEN 'No Wages'
      WHEN a.total_paid > a.total_earned_wages THEN 'Advance / Overpaid'
      WHEN a.total_earned_wages > 0 AND a.total_paid = 0 THEN 'Unpaid'
      WHEN a.total_earned_wages > 0 AND a.total_paid < a.total_earned_wages THEN 'Partial'
      ELSE 'Paid'
    END AS payment_status,
    a.is_transferred_in_month
  FROM assembled a
  ORDER BY a.full_name ASC, a.employee_id ASC;
END;
$$;

-- Preserve the deployed least-privilege ACLs. The calendar utility contains no business data.
REVOKE ALL ON TABLE public.owner_settings FROM PUBLIC, anon, authenticated;
REVOKE ALL ON TABLE public.branches FROM PUBLIC, anon, authenticated;
REVOKE ALL ON TABLE public.employees FROM PUBLIC, anon, authenticated;
REVOKE ALL ON TABLE public.employee_branch_history FROM PUBLIC, anon, authenticated;
REVOKE ALL ON TABLE public.employee_wage_history FROM PUBLIC, anon, authenticated;
REVOKE ALL ON TABLE public.attendance FROM PUBLIC, anon, authenticated;
REVOKE ALL ON TABLE public.salary_payments FROM PUBLIC, anon, authenticated;
REVOKE ALL ON TABLE public.attendance_audit_log FROM PUBLIC, anon, authenticated;

GRANT SELECT ON TABLE public.owner_settings TO authenticated;
GRANT INSERT (owner_id, business_name, theme) ON TABLE public.owner_settings TO authenticated;
GRANT UPDATE (business_name, theme) ON TABLE public.owner_settings TO authenticated;

GRANT SELECT ON TABLE public.branches TO authenticated;
GRANT INSERT (owner_id, name) ON TABLE public.branches TO authenticated;
GRANT UPDATE (name) ON TABLE public.branches TO authenticated;

GRANT SELECT ON TABLE public.employees TO authenticated;
GRANT SELECT ON TABLE public.employee_branch_history TO authenticated;
GRANT SELECT ON TABLE public.employee_wage_history TO authenticated;

GRANT SELECT, DELETE ON TABLE public.attendance TO authenticated;
GRANT INSERT (owner_id, employee_id, attendance_date, status) ON TABLE public.attendance TO authenticated;
GRANT UPDATE (status) ON TABLE public.attendance TO authenticated;

GRANT SELECT ON TABLE public.salary_payments TO authenticated;
GRANT SELECT ON TABLE public.attendance_audit_log TO authenticated;

-- 7.10 Explicit View Grants
REVOKE ALL ON TABLE public.v_employees_current FROM PUBLIC, anon, authenticated;
REVOKE ALL ON TABLE public.v_attendance_with_wages FROM PUBLIC, anon, authenticated;
REVOKE ALL ON TABLE public.v_monthly_salary_summary FROM PUBLIC, anon, authenticated;
REVOKE ALL ON TABLE public.v_pending_salary_reminders FROM PUBLIC, anon, authenticated;

GRANT SELECT ON TABLE public.v_employees_current TO authenticated;
GRANT SELECT ON TABLE public.v_attendance_with_wages TO authenticated;
GRANT SELECT ON TABLE public.v_monthly_salary_summary TO authenticated;
GRANT SELECT ON TABLE public.v_pending_salary_reminders TO authenticated;

-- 7.11 Explicit Function & RPC Grants
REVOKE ALL ON FUNCTION public.staffbook_today_kolkata() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.staffbook_set_updated_at() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.trg_branches_guard_deactivation() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.trg_attendance_validate_and_enrich() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.trg_attendance_audit() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.trg_salary_payments_guard_immutable() FROM PUBLIC, anon, authenticated;

REVOKE ALL ON FUNCTION public.rpc_create_employee(TEXT, UUID, DATE, NUMERIC, NUMERIC, TEXT) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.rpc_update_employee(UUID, TEXT, TEXT, DATE) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.rpc_archive_employee(UUID, DATE) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.rpc_reactivate_employee(UUID, DATE, UUID, TEXT) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.rpc_transfer_employee(UUID, UUID, TEXT) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.rpc_change_wage(UUID, NUMERIC, NUMERIC, DATE, TEXT) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.rpc_deactivate_branch(UUID) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.rpc_mark_all_full(DATE, UUID) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.rpc_upsert_attendance(UUID, DATE, TEXT) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.rpc_record_salary_payment(UUID, DATE, NUMERIC, DATE, UUID, TEXT, TEXT) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.rpc_void_salary_payment(UUID, TEXT) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.rpc_get_monthly_salary_summary(DATE, UUID) FROM PUBLIC, anon;

GRANT EXECUTE ON FUNCTION public.staffbook_today_kolkata() TO authenticated;
GRANT EXECUTE ON FUNCTION public.rpc_create_employee(TEXT, UUID, DATE, NUMERIC, NUMERIC, TEXT) TO authenticated;
GRANT EXECUTE ON FUNCTION public.rpc_update_employee(UUID, TEXT, TEXT, DATE) TO authenticated;
GRANT EXECUTE ON FUNCTION public.rpc_archive_employee(UUID, DATE) TO authenticated;
GRANT EXECUTE ON FUNCTION public.rpc_reactivate_employee(UUID, DATE, UUID, TEXT) TO authenticated;
GRANT EXECUTE ON FUNCTION public.rpc_transfer_employee(UUID, UUID, TEXT) TO authenticated;
GRANT EXECUTE ON FUNCTION public.rpc_change_wage(UUID, NUMERIC, NUMERIC, DATE, TEXT) TO authenticated;
GRANT EXECUTE ON FUNCTION public.rpc_deactivate_branch(UUID) TO authenticated;
GRANT EXECUTE ON FUNCTION public.rpc_mark_all_full(DATE, UUID) TO authenticated;
GRANT EXECUTE ON FUNCTION public.rpc_upsert_attendance(UUID, DATE, TEXT) TO authenticated;
GRANT EXECUTE ON FUNCTION public.rpc_record_salary_payment(UUID, DATE, NUMERIC, DATE, UUID, TEXT, TEXT) TO authenticated;
GRANT EXECUTE ON FUNCTION public.rpc_void_salary_payment(UUID, TEXT) TO authenticated;
GRANT EXECUTE ON FUNCTION public.rpc_get_monthly_salary_summary(DATE, UUID) TO authenticated;

-- New or obsolete overloads would bypass review. Recheck before committing.
DO $inventory$
BEGIN
  IF (SELECT count(*) FROM pg_catalog.pg_proc p
      JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
      WHERE n.nspname = 'public' AND left(p.proname, 4) = 'rpc_') <> 12 THEN
    RAISE EXCEPTION 'Unexpected RPC inventory';
  END IF;
  IF (SELECT count(*) FROM pg_catalog.pg_proc p
      JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
      WHERE n.nspname = 'public' AND p.proname IN
        ('staffbook_is_owner_identity','staffbook_can_access_business')) <> 2 THEN
    RAISE EXCEPTION 'Unexpected authorization overloads';
  END IF;
  IF has_function_privilege('authenticated','staffbook_private.session_business_key()','EXECUTE')
     OR has_function_privilege('anon','staffbook_private.session_business_key()','EXECUTE')
     OR has_function_privilege('anon','public.staffbook_is_owner_identity()','EXECUTE')
     OR NOT has_function_privilege('authenticated','public.staffbook_is_owner_identity()','EXECUTE')
     OR NOT has_function_privilege('authenticated','staffbook_private.owner_identity_matches()','EXECUTE')
     OR has_schema_privilege('anon','staffbook_private','USAGE')
     OR has_schema_privilege('authenticated','staffbook_private','CREATE')
     OR NOT has_schema_privilege('authenticated','staffbook_private','USAGE')
     OR has_any_column_privilege('authenticated','staffbook_private.staffbook_owner','SELECT,INSERT,UPDATE,REFERENCES')
     OR has_table_privilege('authenticated','staffbook_private.staffbook_owner','DELETE,TRUNCATE,TRIGGER')
     OR has_function_privilege('authenticated','staffbook_private.password_only(jsonb)','EXECUTE')
     OR has_function_privilege('anon','public.staffbook_can_access_business()','EXECUTE')
     OR NOT has_function_privilege('authenticated','public.staffbook_can_access_business()','EXECUTE')
     OR NOT has_function_privilege('authenticated','staffbook_private.business_owner_id()','EXECUTE')
     OR NOT has_function_privilege('authenticated','staffbook_private.require_business_owner_id()','EXECUTE') THEN
    RAISE EXCEPTION 'Unexpected owner security object privileges';
  END IF;
END;
$inventory$;

COMMIT;
