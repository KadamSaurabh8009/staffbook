-- =============================================================================
-- StaffBook – Initial PostgreSQL Schema, Security, Triggers, RPCs & Views
-- Migration: 20261209000100_initial_schema.sql
-- Target: Supabase PostgreSQL 15+ (Asia/Kolkata business timezone, INR currency)
-- Reference: PROJECT_SPEC.md & DATABASE_DESIGN.md
--
-- Owner-Only Auth & Provisioning Requirement (BR-13, BR-14):
--   All RLS policies isolate data by owner_id = auth.uid(). To enforce
--   single-owner access in production, public sign-ups MUST be disabled
--   (ENABLE_SIGNUP = false in Supabase Auth) and the owner account MUST be
--   provisioned administratively prior to launch.
-- =============================================================================

BEGIN;

-- =============================================================================
-- 1. Extensions
-- =============================================================================

-- btree_gist provides GiST equality operator classes for UUID exclusion constraints.
-- On Supabase, extensions may reside in the extensions schema (in default search_path).
CREATE EXTENSION IF NOT EXISTS btree_gist;

-- =============================================================================
-- 2. Core Utility & Trigger Helper Functions
-- =============================================================================

-- Returns the current calendar date in the Asia/Kolkata business timezone.
CREATE OR REPLACE FUNCTION public.staffbook_today_kolkata()
RETURNS DATE
LANGUAGE sql
STABLE
SET search_path = pg_catalog, public
AS $$
  SELECT (pg_catalog.timezone('Asia/Kolkata', pg_catalog.now()))::date;
$$;

-- Automatically updates updated_at on mutable rows.
CREATE OR REPLACE FUNCTION public.staffbook_set_updated_at()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = pg_catalog, public
AS $$
BEGIN
  NEW.updated_at := pg_catalog.now();
  RETURN NEW;
END;
$$;

-- =============================================================================
-- 3. Domain Tables (8 Approved Tables)
-- =============================================================================

-- 3.1 owner_settings (1:1 with auth.users)
CREATE TABLE public.owner_settings (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  owner_id UUID NOT NULL,
  business_name TEXT NOT NULL DEFAULT 'Market N Basket Mart',
  theme TEXT NOT NULL DEFAULT 'light',
  currency TEXT NOT NULL DEFAULT 'INR',
  timezone TEXT NOT NULL DEFAULT 'Asia/Kolkata',
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  CONSTRAINT uq_owner_settings_owner UNIQUE (owner_id),
  CONSTRAINT fk_owner_settings_owner FOREIGN KEY (owner_id)
    REFERENCES auth.users(id) ON DELETE RESTRICT,
  CONSTRAINT chk_owner_settings_business_name CHECK (length(btrim(business_name)) > 0),
  CONSTRAINT chk_owner_settings_theme CHECK (theme IN ('light', 'dark')),
  CONSTRAINT chk_owner_settings_currency CHECK (currency = 'INR'),
  CONSTRAINT chk_owner_settings_timezone CHECK (timezone = 'Asia/Kolkata')
);

-- 3.2 branches
CREATE TABLE public.branches (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  owner_id UUID NOT NULL,
  name TEXT NOT NULL,
  is_active BOOLEAN NOT NULL DEFAULT true,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  CONSTRAINT uq_branches_owner_id_id UNIQUE (owner_id, id),
  CONSTRAINT fk_branches_owner FOREIGN KEY (owner_id)
    REFERENCES auth.users(id) ON DELETE RESTRICT,
  CONSTRAINT chk_branches_name CHECK (length(btrim(name)) > 0)
);

-- Case-insensitive trimmed unique branch name per owner.
CREATE UNIQUE INDEX uq_branches_owner_name
  ON public.branches (owner_id, lower(btrim(name)));

-- 3.3 employees
CREATE TABLE public.employees (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  owner_id UUID NOT NULL,
  branch_id UUID NOT NULL,
  full_name TEXT NOT NULL,
  phone TEXT NULL,
  joining_date DATE NOT NULL,
  status TEXT NOT NULL DEFAULT 'active',
  archived_at DATE NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  CONSTRAINT uq_employees_owner_id_id UNIQUE (owner_id, id),
  CONSTRAINT fk_employees_owner FOREIGN KEY (owner_id)
    REFERENCES auth.users(id) ON DELETE RESTRICT,
  CONSTRAINT fk_employees_owner_branch FOREIGN KEY (owner_id, branch_id)
    REFERENCES public.branches(owner_id, id) ON DELETE RESTRICT,
  CONSTRAINT chk_employees_full_name CHECK (length(btrim(full_name)) > 0),
  CONSTRAINT chk_employees_status CHECK (status IN ('active', 'archived')),
  CONSTRAINT chk_employees_archive_consistency CHECK (
    (status = 'active' AND archived_at IS NULL)
    OR (status = 'archived' AND archived_at IS NOT NULL)
  ),
  CONSTRAINT chk_employees_archived_after_joining CHECK (
    archived_at IS NULL OR archived_at >= joining_date
  )
);

CREATE INDEX idx_employees_owner_status_branch_name
  ON public.employees (owner_id, status, branch_id, full_name);

-- 3.4 employee_branch_history
CREATE TABLE public.employee_branch_history (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  owner_id UUID NOT NULL,
  employee_id UUID NOT NULL,
  branch_id UUID NOT NULL,
  effective_from DATE NOT NULL,
  effective_to DATE NULL,
  assignment_type TEXT NOT NULL DEFAULT 'initial',
  note TEXT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  CONSTRAINT fk_branch_history_employee FOREIGN KEY (owner_id, employee_id)
    REFERENCES public.employees(owner_id, id) ON DELETE RESTRICT,
  CONSTRAINT fk_branch_history_branch FOREIGN KEY (owner_id, branch_id)
    REFERENCES public.branches(owner_id, id) ON DELETE RESTRICT,
  CONSTRAINT chk_branch_history_dates CHECK (
    effective_to IS NULL OR effective_to >= effective_from
  ),
  CONSTRAINT chk_branch_history_assignment_type CHECK (
    assignment_type IN ('initial', 'transfer', 'reactivation')
  ),
  CONSTRAINT excl_branch_history_no_overlap EXCLUDE USING gist (
    employee_id WITH =,
    daterange(effective_from, effective_to, '[]') WITH &&
  )
);

CREATE UNIQUE INDEX uq_branch_history_open
  ON public.employee_branch_history (employee_id)
  WHERE (effective_to IS NULL);

CREATE INDEX idx_branch_history_emp_from
  ON public.employee_branch_history (owner_id, employee_id, effective_from DESC);

CREATE INDEX idx_branch_history_branch_dates
  ON public.employee_branch_history (owner_id, branch_id, effective_from, effective_to);

-- 3.5 employee_wage_history
CREATE TABLE public.employee_wage_history (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  owner_id UUID NOT NULL,
  employee_id UUID NOT NULL,
  full_day_wage NUMERIC(10, 2) NOT NULL,
  half_day_wage NUMERIC(10, 2) NOT NULL,
  effective_from DATE NOT NULL,
  effective_to DATE NULL,
  note TEXT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  CONSTRAINT fk_wage_history_employee FOREIGN KEY (owner_id, employee_id)
    REFERENCES public.employees(owner_id, id) ON DELETE RESTRICT,
  CONSTRAINT chk_wage_history_full_positive CHECK (
    full_day_wage NOT IN ('NaN'::numeric, 'Infinity'::numeric, '-Infinity'::numeric)
    AND full_day_wage > 0
  ),
  CONSTRAINT chk_wage_history_half_range CHECK (
    half_day_wage NOT IN ('NaN'::numeric, 'Infinity'::numeric, '-Infinity'::numeric)
    AND half_day_wage >= 0
    AND half_day_wage <= full_day_wage
  ),
  CONSTRAINT chk_wage_history_dates CHECK (
    effective_to IS NULL OR effective_to >= effective_from
  ),
  CONSTRAINT excl_wage_history_no_overlap EXCLUDE USING gist (
    employee_id WITH =,
    daterange(effective_from, effective_to, '[]') WITH &&
  )
);

CREATE UNIQUE INDEX uq_wage_history_open
  ON public.employee_wage_history (employee_id)
  WHERE (effective_to IS NULL);

CREATE INDEX idx_wage_history_emp_from
  ON public.employee_wage_history (owner_id, employee_id, effective_from DESC);

-- 3.6 attendance
CREATE TABLE public.attendance (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  owner_id UUID NOT NULL,
  employee_id UUID NOT NULL,
  branch_id UUID NOT NULL,
  attendance_date DATE NOT NULL,
  status TEXT NOT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  CONSTRAINT uq_attendance_employee_date UNIQUE (employee_id, attendance_date),
  CONSTRAINT fk_attendance_employee FOREIGN KEY (owner_id, employee_id)
    REFERENCES public.employees(owner_id, id) ON DELETE RESTRICT,
  CONSTRAINT fk_attendance_branch FOREIGN KEY (owner_id, branch_id)
    REFERENCES public.branches(owner_id, id) ON DELETE RESTRICT,
  CONSTRAINT chk_attendance_status CHECK (status IN ('full', 'half', 'absent'))
);

CREATE INDEX idx_attendance_owner_date_branch
  ON public.attendance (owner_id, attendance_date, branch_id);

CREATE INDEX idx_attendance_owner_emp_date
  ON public.attendance (owner_id, employee_id, attendance_date);

CREATE INDEX idx_attendance_owner_branch_date
  ON public.attendance (owner_id, branch_id, attendance_date);

-- 3.7 salary_payments
CREATE TABLE public.salary_payments (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  owner_id UUID NOT NULL,
  employee_id UUID NOT NULL,
  salary_month DATE NOT NULL,
  amount NUMERIC(10, 2) NOT NULL,
  payment_date DATE NOT NULL,
  reference TEXT NULL,
  note TEXT NULL,
  idempotency_key UUID NOT NULL,
  is_voided BOOLEAN NOT NULL DEFAULT false,
  voided_at TIMESTAMPTZ NULL,
  void_reason TEXT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  CONSTRAINT uq_salary_payments_owner_idempotency UNIQUE (owner_id, idempotency_key),
  CONSTRAINT fk_salary_payments_employee FOREIGN KEY (owner_id, employee_id)
    REFERENCES public.employees(owner_id, id) ON DELETE RESTRICT,
  CONSTRAINT chk_salary_payments_month CHECK (
    salary_month = (date_trunc('month', salary_month::timestamp))::date
  ),
  CONSTRAINT chk_salary_payments_amount CHECK (
    amount NOT IN ('NaN'::numeric, 'Infinity'::numeric, '-Infinity'::numeric)
    AND amount > 0
  ),
  CONSTRAINT chk_salary_payments_void_consistency CHECK (
    (is_voided = false AND voided_at IS NULL AND void_reason IS NULL)
    OR (
      is_voided = true
      AND voided_at IS NOT NULL
      AND void_reason IS NOT NULL
      AND length(btrim(void_reason)) > 0
    )
  )
);

CREATE INDEX idx_salary_payments_active_month_emp
  ON public.salary_payments (owner_id, salary_month, employee_id)
  WHERE (is_voided = false);

CREATE INDEX idx_salary_payments_emp_history
  ON public.salary_payments (owner_id, employee_id, payment_date DESC, created_at DESC);

-- 3.8 attendance_audit_log
CREATE TABLE public.attendance_audit_log (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  owner_id UUID NOT NULL,
  attendance_id UUID NOT NULL,
  employee_id UUID NOT NULL,
  branch_id UUID NOT NULL,
  previous_branch_id UUID NULL,
  new_branch_id UUID NULL,
  attendance_date DATE NOT NULL,
  previous_attendance_date DATE NULL,
  action TEXT NOT NULL,
  previous_status TEXT NULL,
  new_status TEXT NULL,
  changed_by UUID NULL DEFAULT auth.uid(),
  changed_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  CONSTRAINT fk_audit_employee FOREIGN KEY (owner_id, employee_id)
    REFERENCES public.employees(owner_id, id) ON DELETE RESTRICT,
  CONSTRAINT fk_audit_branch FOREIGN KEY (owner_id, branch_id)
    REFERENCES public.branches(owner_id, id) ON DELETE RESTRICT,
  CONSTRAINT chk_audit_action CHECK (action IN ('insert', 'update', 'clear')),
  CONSTRAINT chk_audit_prev_status CHECK (
    previous_status IS NULL OR previous_status IN ('full', 'half', 'absent')
  ),
  CONSTRAINT chk_audit_new_status CHECK (
    new_status IS NULL OR new_status IN ('full', 'half', 'absent')
  )
);

CREATE INDEX idx_attendance_audit_emp_date
  ON public.attendance_audit_log (owner_id, employee_id, attendance_date, changed_at DESC);

-- =============================================================================
-- 4. Validation & Audit Trigger Functions and Triggers
-- =============================================================================

-- Updated_at triggers for all 7 mutable tables
CREATE TRIGGER trg_owner_settings_set_updated_at
  BEFORE UPDATE ON public.owner_settings
  FOR EACH ROW EXECUTE FUNCTION public.staffbook_set_updated_at();

CREATE TRIGGER trg_branches_set_updated_at
  BEFORE UPDATE ON public.branches
  FOR EACH ROW EXECUTE FUNCTION public.staffbook_set_updated_at();

CREATE TRIGGER trg_employees_set_updated_at
  BEFORE UPDATE ON public.employees
  FOR EACH ROW EXECUTE FUNCTION public.staffbook_set_updated_at();

CREATE TRIGGER trg_employee_branch_history_set_updated_at
  BEFORE UPDATE ON public.employee_branch_history
  FOR EACH ROW EXECUTE FUNCTION public.staffbook_set_updated_at();

CREATE TRIGGER trg_employee_wage_history_set_updated_at
  BEFORE UPDATE ON public.employee_wage_history
  FOR EACH ROW EXECUTE FUNCTION public.staffbook_set_updated_at();

CREATE TRIGGER trg_attendance_set_updated_at
  BEFORE UPDATE ON public.attendance
  FOR EACH ROW EXECUTE FUNCTION public.staffbook_set_updated_at();

CREATE TRIGGER trg_salary_payments_set_updated_at
  BEFORE UPDATE ON public.salary_payments
  FOR EACH ROW EXECUTE FUNCTION public.staffbook_set_updated_at();

-- Guard against deactivating a branch while active employees remain assigned.
CREATE OR REPLACE FUNCTION public.trg_branches_guard_deactivation()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = pg_catalog, public, pg_temp
AS $$
BEGIN
  IF OLD.is_active = true AND NEW.is_active = false THEN
    IF EXISTS (
      SELECT 1
      FROM public.employees e
      WHERE e.owner_id = NEW.owner_id
        AND e.branch_id = NEW.id
        AND e.status = 'active'
    ) THEN
      RAISE EXCEPTION 'Cannot deactivate branch while active employees remain assigned';
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

CREATE TRIGGER trg_branches_guard_deactivation
  BEFORE UPDATE ON public.branches
  FOR EACH ROW EXECUTE FUNCTION public.trg_branches_guard_deactivation();

-- Validate attendance eligibility and enrich branch_id from employee_branch_history.
-- SECURITY DEFINER is required so this trigger can acquire SELECT ... FOR SHARE on
-- public.employees while keeping authenticated users restricted to SELECT-only on employees.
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
  v_caller_id := auth.uid();
  IF v_caller_id IS NOT NULL AND NEW.owner_id IS DISTINCT FROM v_caller_id THEN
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

CREATE TRIGGER trg_attendance_validate_and_enrich
  BEFORE INSERT OR UPDATE ON public.attendance
  FOR EACH ROW EXECUTE FUNCTION public.trg_attendance_validate_and_enrich();

-- Immutable attendance audit log trigger (SECURITY DEFINER; cannot be bypassed).
CREATE OR REPLACE FUNCTION public.trg_attendance_audit()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_actor UUID;
BEGIN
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

CREATE TRIGGER trg_attendance_audit
  AFTER INSERT OR UPDATE OR DELETE ON public.attendance
  FOR EACH ROW EXECUTE FUNCTION public.trg_attendance_audit();

-- Guard salary_payments immutability even against direct SQL mutations.
CREATE OR REPLACE FUNCTION public.trg_salary_payments_guard_immutable()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = pg_catalog, public, pg_temp
AS $$
BEGIN
  IF TG_OP = 'DELETE' THEN
    RAISE EXCEPTION 'Salary payments are immutable and cannot be deleted; use void workflow';
  END IF;

  IF TG_OP = 'UPDATE' THEN
    IF NEW.id IS DISTINCT FROM OLD.id
       OR NEW.owner_id IS DISTINCT FROM OLD.owner_id
       OR NEW.employee_id IS DISTINCT FROM OLD.employee_id
       OR NEW.salary_month IS DISTINCT FROM OLD.salary_month
       OR NEW.amount IS DISTINCT FROM OLD.amount
       OR NEW.payment_date IS DISTINCT FROM OLD.payment_date
       OR NEW.reference IS DISTINCT FROM OLD.reference
       OR NEW.note IS DISTINCT FROM OLD.note
       OR NEW.idempotency_key IS DISTINCT FROM OLD.idempotency_key
       OR NEW.created_at IS DISTINCT FROM OLD.created_at THEN
      RAISE EXCEPTION 'Salary payment ledger attributes are immutable; void and re-record instead';
    END IF;

    IF OLD.is_voided = true AND (
         NEW.is_voided IS DISTINCT FROM OLD.is_voided
      OR NEW.voided_at IS DISTINCT FROM OLD.voided_at
      OR NEW.void_reason IS DISTINCT FROM OLD.void_reason
    ) THEN
      RAISE EXCEPTION 'Voided salary payments cannot be un-voided or altered';
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

CREATE TRIGGER trg_salary_payments_guard_immutable
  BEFORE UPDATE OR DELETE ON public.salary_payments
  FOR EACH ROW EXECUTE FUNCTION public.trg_salary_payments_guard_immutable();

-- =============================================================================
-- 5. Controlled Business Workflow RPC Functions
-- =============================================================================

-- 5.1 Create Employee (transactional: employee + initial branch history + initial wage history)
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
  v_owner_id := auth.uid();
  IF v_owner_id IS NULL THEN
    RAISE EXCEPTION 'Unauthorized';
  END IF;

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

-- 5.2 Update Employee Profile (validates joining_date edits against attendance & history splits)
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
  v_owner_id := auth.uid();
  IF v_owner_id IS NULL THEN
    RAISE EXCEPTION 'Unauthorized';
  END IF;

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

-- 5.3 Archive Employee (sets archive_date as last eligible working date)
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
  v_owner_id := auth.uid();
  IF v_owner_id IS NULL THEN
    RAISE EXCEPTION 'Unauthorized';
  END IF;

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

-- 5.4 Reactivate Archived Employee (starts a new non-overlapping employment interval)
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
  v_owner_id := auth.uid();
  IF v_owner_id IS NULL THEN
    RAISE EXCEPTION 'Unauthorized';
  END IF;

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

-- 5.5 Transfer Employee Between Branches (V1: effective on today_kolkata)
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
  v_owner_id := auth.uid();
  IF v_owner_id IS NULL THEN
    RAISE EXCEPTION 'Unauthorized';
  END IF;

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

-- 5.6 Change Employee Daily Wage (effective today or future date only; no retroactive revisions)
-- Preserves customized half-day wages when p_half_day_wage is omitted (NULL), per BR-03.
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
  v_owner_id := auth.uid();
  IF v_owner_id IS NULL THEN
    RAISE EXCEPTION 'Unauthorized';
  END IF;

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

-- 5.7 Deactivate Branch (soft deactivation blocked while active employees remain assigned)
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
  v_owner_id := auth.uid();
  IF v_owner_id IS NULL THEN
    RAISE EXCEPTION 'Unauthorized';
  END IF;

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

-- 5.8 Mark All Full (SECURITY DEFINER for deterministic FOR SHARE employee locking
-- against concurrent transfers/archiving while keeping employees SELECT-only for clients)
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
  v_owner_id := auth.uid();
  IF v_owner_id IS NULL THEN
    RAISE EXCEPTION 'Unauthorized';
  END IF;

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

-- 5.9 Upsert Single Attendance Cell (SECURITY INVOKER; compatible with column-level UPDATE(status))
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
  v_owner_id := auth.uid();
  IF v_owner_id IS NULL THEN
    RAISE EXCEPTION 'Unauthorized';
  END IF;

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

-- 5.9 Record Salary Payment (idempotent; rejects reused idempotency_key with different payload)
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
  v_owner_id := auth.uid();
  IF v_owner_id IS NULL THEN
    RAISE EXCEPTION 'Unauthorized';
  END IF;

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

-- 5.10 Void Salary Payment (controlled immutable soft-void with required reason)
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
  v_owner_id := auth.uid();
  IF v_owner_id IS NULL THEN
    RAISE EXCEPTION 'Unauthorized';
  END IF;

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

-- =============================================================================
-- 6. Reporting Views (security_invoker = true) & Parameterized Reporting Function
-- =============================================================================

-- 6.1 Current employees with current branch and wage active on today_kolkata
CREATE VIEW public.v_employees_current
WITH (security_invoker = true) AS
SELECT
  e.id,
  e.owner_id,
  e.branch_id,
  b.name AS branch_name,
  b.is_active AS branch_is_active,
  e.full_name,
  e.phone,
  e.joining_date,
  e.status,
  e.archived_at,
  w.full_day_wage AS current_full_day_wage,
  w.half_day_wage AS current_half_day_wage,
  w.effective_from AS current_wage_effective_from,
  w.effective_to AS current_wage_effective_to,
  e.created_at,
  e.updated_at
FROM public.employees e
JOIN public.branches b
  ON b.owner_id = e.owner_id
 AND b.id = e.branch_id
LEFT JOIN public.employee_wage_history w
  ON w.owner_id = e.owner_id
 AND w.employee_id = e.id
 AND w.effective_from <= public.staffbook_today_kolkata()
 AND (w.effective_to IS NULL OR public.staffbook_today_kolkata() <= w.effective_to);

-- 6.2 Attendance rows enriched with historical branch name and date-applicable earned wage
CREATE VIEW public.v_attendance_with_wages
WITH (security_invoker = true) AS
SELECT
  a.id,
  a.owner_id,
  a.employee_id,
  a.branch_id,
  b.name AS branch_name,
  a.attendance_date,
  (pg_catalog.date_trunc('month', a.attendance_date::timestamp))::date AS salary_month,
  a.status,
  w.full_day_wage,
  w.half_day_wage,
  CASE a.status
    WHEN 'full' THEN w.full_day_wage
    WHEN 'half' THEN w.half_day_wage
    ELSE 0.00::numeric(10, 2)
  END AS earned_wage,
  a.created_at,
  a.updated_at
FROM public.attendance a
JOIN public.branches b
  ON b.owner_id = a.owner_id
 AND b.id = a.branch_id
JOIN public.employee_wage_history w
  ON w.owner_id = a.owner_id
 AND w.employee_id = a.employee_id
 AND w.effective_from <= a.attendance_date
 AND (w.effective_to IS NULL OR a.attendance_date <= w.effective_to);

-- 6.3 Employee-wide monthly salary summary (All Branches view; one row per employee & eligible/active month)
CREATE VIEW public.v_monthly_salary_summary
WITH (security_invoker = true) AS
WITH today_cte AS (
  SELECT public.staffbook_today_kolkata() AS today_date
),
active_months AS (
  -- Months up to business today where employee had eligible employment (even if attendance is 100% unmarked)
  SELECT DISTINCT
    bh.owner_id,
    bh.employee_id,
    gs.month_start::date AS salary_month
  FROM public.employee_branch_history bh
  CROSS JOIN today_cte t
  CROSS JOIN LATERAL pg_catalog.generate_series(
    (pg_catalog.date_trunc('month', bh.effective_from::timestamp))::date,
    (pg_catalog.date_trunc('month', LEAST(COALESCE(bh.effective_to, t.today_date), t.today_date)::timestamp))::date,
    INTERVAL '1 month'
  ) AS gs(month_start)
  WHERE bh.effective_from <= t.today_date
  UNION
  -- Months with explicit attendance rows
  SELECT
    a.owner_id,
    a.employee_id,
    (pg_catalog.date_trunc('month', a.attendance_date::timestamp))::date AS salary_month
  FROM public.attendance a
  UNION
  -- Months with non-voided salary payments
  SELECT
    sp.owner_id,
    sp.employee_id,
    sp.salary_month
  FROM public.salary_payments sp
  WHERE sp.is_voided = false
),
attendance_agg AS (
  SELECT
    aw.owner_id,
    aw.employee_id,
    aw.salary_month,
    pg_catalog.count(*) FILTER (WHERE aw.status = 'full')::integer AS full_days,
    pg_catalog.count(*) FILTER (WHERE aw.status = 'half')::integer AS half_days,
    pg_catalog.count(*) FILTER (WHERE aw.status = 'absent')::integer AS absent_days,
    pg_catalog.count(*)::integer AS marked_days,
    COALESCE(pg_catalog.sum(aw.earned_wage), 0.00)::numeric(12, 2) AS earned_wages
  FROM public.v_attendance_with_wages aw
  GROUP BY aw.owner_id, aw.employee_id, aw.salary_month
),
payment_agg AS (
  SELECT
    sp.owner_id,
    sp.employee_id,
    sp.salary_month,
    COALESCE(pg_catalog.sum(sp.amount), 0.00)::numeric(12, 2) AS total_paid
  FROM public.salary_payments sp
  WHERE sp.is_voided = false
  GROUP BY sp.owner_id, sp.employee_id, sp.salary_month
),
eligible_agg AS (
  SELECT
    am.owner_id,
    am.employee_id,
    am.salary_month,
    COALESCE(
      pg_catalog.sum(
        CASE
          WHEN LEAST(((am.salary_month + INTERVAL '1 month')::date - 1), public.staffbook_today_kolkata()) >= am.salary_month
           AND LEAST(COALESCE(bh.effective_to, LEAST(((am.salary_month + INTERVAL '1 month')::date - 1), public.staffbook_today_kolkata())), LEAST(((am.salary_month + INTERVAL '1 month')::date - 1), public.staffbook_today_kolkata()))
               >= GREATEST(bh.effective_from, am.salary_month)
          THEN (
            LEAST(COALESCE(bh.effective_to, LEAST(((am.salary_month + INTERVAL '1 month')::date - 1), public.staffbook_today_kolkata())), LEAST(((am.salary_month + INTERVAL '1 month')::date - 1), public.staffbook_today_kolkata()))
            - GREATEST(bh.effective_from, am.salary_month)
            + 1
          )
          ELSE 0
        END
      ),
      0
    )::integer AS eligible_days
  FROM active_months am
  LEFT JOIN public.employee_branch_history bh
    ON bh.owner_id = am.owner_id
   AND bh.employee_id = am.employee_id
   AND bh.effective_from <= LEAST(((am.salary_month + INTERVAL '1 month')::date - 1), public.staffbook_today_kolkata())
   AND (bh.effective_to IS NULL OR bh.effective_to >= am.salary_month)
  GROUP BY am.owner_id, am.employee_id, am.salary_month
),
combined AS (
  SELECT
    am.owner_id,
    am.employee_id,
    e.full_name,
    e.branch_id AS current_branch_id,
    e.status AS employee_status,
    am.salary_month,
    COALESCE(aa.full_days, 0) AS full_days,
    COALESCE(aa.half_days, 0) AS half_days,
    COALESCE(aa.absent_days, 0) AS absent_days,
    GREATEST(ea.eligible_days - COALESCE(aa.marked_days, 0), 0)::integer AS unmarked_days,
    ea.eligible_days,
    COALESCE(aa.earned_wages, 0.00::numeric(12, 2)) AS earned_wages,
    COALESCE(pa.total_paid, 0.00::numeric(12, 2)) AS total_paid
  FROM active_months am
  JOIN public.employees e
    ON e.owner_id = am.owner_id
   AND e.id = am.employee_id
  JOIN eligible_agg ea
    ON ea.owner_id = am.owner_id
   AND ea.employee_id = am.employee_id
   AND ea.salary_month = am.salary_month
  LEFT JOIN attendance_agg aa
    ON aa.owner_id = am.owner_id
   AND aa.employee_id = am.employee_id
   AND aa.salary_month = am.salary_month
  LEFT JOIN payment_agg pa
    ON pa.owner_id = am.owner_id
   AND pa.employee_id = am.employee_id
   AND pa.salary_month = am.salary_month
)
SELECT
  c.owner_id,
  c.employee_id,
  c.full_name,
  c.current_branch_id,
  c.employee_status,
  c.salary_month,
  c.full_days,
  c.half_days,
  c.absent_days,
  c.unmarked_days,
  c.eligible_days,
  c.earned_wages,
  c.total_paid,
  (c.earned_wages - c.total_paid)::numeric(12, 2) AS balance,
  GREATEST(c.earned_wages - c.total_paid, 0.00)::numeric(12, 2) AS remaining_payable,
  GREATEST(c.total_paid - c.earned_wages, 0.00)::numeric(12, 2) AS advance_overpaid,
  CASE
    WHEN c.earned_wages = 0 AND c.total_paid = 0 THEN 'No Wages'
    WHEN c.total_paid > c.earned_wages THEN 'Advance / Overpaid'
    WHEN c.earned_wages > 0 AND c.total_paid = 0 THEN 'Unpaid'
    WHEN c.earned_wages > 0 AND c.total_paid < c.earned_wages THEN 'Partial'
    ELSE 'Paid'
  END AS payment_status
FROM combined c;

-- 6.4 Pending salary reminders (BR-11: previous completed calendar months with remaining_payable > 0)
CREATE VIEW public.v_pending_salary_reminders
WITH (security_invoker = true) AS
SELECT
  s.owner_id,
  s.employee_id,
  s.full_name,
  s.current_branch_id,
  s.employee_status,
  s.salary_month,
  s.earned_wages,
  s.total_paid,
  s.remaining_payable,
  s.payment_status
FROM public.v_monthly_salary_summary s
WHERE s.salary_month < (pg_catalog.date_trunc('month', public.staffbook_today_kolkata()::timestamp))::date
  AND s.remaining_payable > 0;

-- 6.5 Parameterized Monthly Salary Report (supports All Branches & Single-Branch mid-month transfer rules)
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
  v_owner_id := auth.uid();
  IF v_owner_id IS NULL THEN
    RAISE EXCEPTION 'Unauthorized';
  END IF;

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

-- =============================================================================
-- 7. Row Level Security (RLS) & Explicit Principle-of-Least-Privilege Grants
-- =============================================================================

-- Enable and force RLS on all 8 tables (zero policies for anon).
ALTER TABLE public.owner_settings ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.owner_settings FORCE ROW LEVEL SECURITY;

ALTER TABLE public.branches ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.branches FORCE ROW LEVEL SECURITY;

ALTER TABLE public.employees ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.employees FORCE ROW LEVEL SECURITY;

ALTER TABLE public.employee_branch_history ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.employee_branch_history FORCE ROW LEVEL SECURITY;

ALTER TABLE public.employee_wage_history ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.employee_wage_history FORCE ROW LEVEL SECURITY;

ALTER TABLE public.attendance ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.attendance FORCE ROW LEVEL SECURITY;

ALTER TABLE public.salary_payments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.salary_payments FORCE ROW LEVEL SECURITY;

ALTER TABLE public.attendance_audit_log ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.attendance_audit_log FORCE ROW LEVEL SECURITY;

-- 7.1 owner_settings policies
CREATE POLICY owner_settings_select_own
  ON public.owner_settings FOR SELECT TO authenticated
  USING (owner_id = auth.uid());

CREATE POLICY owner_settings_insert_own
  ON public.owner_settings FOR INSERT TO authenticated
  WITH CHECK (owner_id = auth.uid());

CREATE POLICY owner_settings_update_own
  ON public.owner_settings FOR UPDATE TO authenticated
  USING (owner_id = auth.uid())
  WITH CHECK (owner_id = auth.uid());

-- 7.2 branches policies
CREATE POLICY branches_select_own
  ON public.branches FOR SELECT TO authenticated
  USING (owner_id = auth.uid());

CREATE POLICY branches_insert_own
  ON public.branches FOR INSERT TO authenticated
  WITH CHECK (owner_id = auth.uid());

CREATE POLICY branches_update_own
  ON public.branches FOR UPDATE TO authenticated
  USING (owner_id = auth.uid())
  WITH CHECK (owner_id = auth.uid());

-- 7.3 employees policies (SELECT only; all writes via controlled RPCs)
CREATE POLICY employees_select_own
  ON public.employees FOR SELECT TO authenticated
  USING (owner_id = auth.uid());

-- 7.4 employee_branch_history policies (SELECT only; all writes via controlled RPCs)
CREATE POLICY employee_branch_history_select_own
  ON public.employee_branch_history FOR SELECT TO authenticated
  USING (owner_id = auth.uid());

-- 7.5 employee_wage_history policies (SELECT only; all writes via controlled RPCs)
CREATE POLICY employee_wage_history_select_own
  ON public.employee_wage_history FOR SELECT TO authenticated
  USING (owner_id = auth.uid());

-- 7.6 attendance policies (full CRUD for owner; enforced by validation & audit triggers)
CREATE POLICY attendance_select_own
  ON public.attendance FOR SELECT TO authenticated
  USING (owner_id = auth.uid());

CREATE POLICY attendance_insert_own
  ON public.attendance FOR INSERT TO authenticated
  WITH CHECK (owner_id = auth.uid());

CREATE POLICY attendance_update_own
  ON public.attendance FOR UPDATE TO authenticated
  USING (owner_id = auth.uid())
  WITH CHECK (owner_id = auth.uid());

CREATE POLICY attendance_delete_own
  ON public.attendance FOR DELETE TO authenticated
  USING (owner_id = auth.uid());

-- 7.7 salary_payments policies (SELECT only; all writes/voids via controlled RPCs)
CREATE POLICY salary_payments_select_own
  ON public.salary_payments FOR SELECT TO authenticated
  USING (owner_id = auth.uid());

-- 7.8 attendance_audit_log policies (SELECT only; written strictly by trg_attendance_audit)
CREATE POLICY attendance_audit_log_select_own
  ON public.attendance_audit_log FOR SELECT TO authenticated
  USING (owner_id = auth.uid());

-- 7.9 Explicit Table Grants (revoke defaults from PUBLIC and anon)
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

COMMIT;
