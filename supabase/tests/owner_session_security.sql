-- Approval required. Simulated identities in a single transaction, NO live JWT.
-- Run after the migration in an approved rehearsal. To test uncommitted DDL,
-- substitute this file (without its BEGIN) for the migration's final COMMIT.
BEGIN;
SET LOCAL search_path = pg_catalog, public, pg_temp;
DO $fixture$
DECLARE
  owner_uid uuid;
  existing_sid uuid;
BEGIN
  SELECT o.authorized_user_id, s.id INTO owner_uid, existing_sid
  FROM staffbook_private.staffbook_owner o
  JOIN auth.sessions s ON s.user_id = o.authorized_user_id
  WHERE o.enabled AND (s.not_after IS NULL OR s.not_after > statement_timestamp())
  ORDER BY s.created_at DESC LIMIT 1;
  IF existing_sid IS NULL THEN
    RAISE EXCEPTION 'Requires an existing active owner session';
  END IF;
  -- Use transaction-local context only. Never return identifiers or claim payloads.
  PERFORM set_config('request.jwt.claim.sub', '', true);
  PERFORM set_config('request.jwt.claims', jsonb_build_object(
    'sub', owner_uid, 'session_id', existing_sid,
    'role', 'authenticated', 'is_anonymous', false,
    'exp', floor(extract(epoch FROM now()))::bigint + 600,
    'amr', jsonb_build_array(jsonb_build_object('method','password'))
  )::text, true);
END;
$fixture$;

SET LOCAL ROLE authenticated;
-- Visible positive controls must precede every denial test. Only new fixture
-- rows are written. Existing settings are read, never modified.
DO $positive$
DECLARE
  business uuid := staffbook_private.require_business_owner_id();
  branch_key uuid;
  employee_key uuid;
  label text := 'SB-rehearsal-' || gen_random_uuid()::text;
  work_day date := date_trunc('month', public.staffbook_today_kolkata())::date - 1;
  pay_month date := date_trunc('month', work_day)::date;
  relation_name text;
  matches boolean;
BEGIN
  IF current_user <> 'authenticated' OR
     public.staffbook_can_access_business() IS NOT TRUE THEN
    RAISE EXCEPTION 'Positive control requires the authorized application role';
  END IF;
  IF NOT EXISTS (SELECT FROM public.owner_settings WHERE owner_id = business) THEN
    INSERT INTO public.owner_settings (business_name, theme) VALUES ('Rehearsal', 'light');
  END IF;
  INSERT INTO public.branches (name) VALUES (label) RETURNING id INTO STRICT branch_key;
  UPDATE public.branches SET name = label || '-ok' WHERE id = branch_key;
  IF NOT EXISTS (SELECT FROM public.owner_settings WHERE owner_id = business)
     OR NOT EXISTS (SELECT FROM public.branches
                    WHERE id = branch_key AND owner_id = business AND name = label || '-ok') THEN
    RAISE EXCEPTION 'Owner read or direct write failed';
  END IF;

  SELECT e.id INTO STRICT employee_key
    FROM public.rpc_create_employee('Rehearsal', branch_key, work_day, 100, 50, NULL) e;
  PERFORM public.rpc_upsert_attendance(employee_key, work_day, 'half');
  PERFORM public.rpc_upsert_attendance(employee_key, work_day, 'full');
  PERFORM public.rpc_record_salary_payment(employee_key, pay_month, 10,
    work_day, gen_random_uuid(), NULL, NULL);

  IF NOT EXISTS (SELECT FROM public.employees WHERE id = employee_key AND owner_id = business)
     OR NOT EXISTS (SELECT FROM public.attendance WHERE employee_id = employee_key AND status = 'full')
     OR (SELECT count(*) FROM public.attendance_audit_log
         WHERE employee_id = employee_key AND changed_by = auth.uid()) <> 2
     OR NOT EXISTS (SELECT FROM public.rpc_get_monthly_salary_summary(pay_month, NULL)
                    WHERE employee_id = employee_key AND total_earned_wages = 100 AND total_paid = 10) THEN
    RAISE EXCEPTION 'Employee, attendance, audit actor or reporting assertion failed';
  END IF;

  FOREACH relation_name IN ARRAY ARRAY['employee_branch_history','employee_wage_history',
      'salary_payments','v_employees_current','v_attendance_with_wages',
      'v_monthly_salary_summary','v_pending_salary_reminders'] LOOP
    EXECUTE format('SELECT EXISTS (SELECT FROM public.%I x
      WHERE coalesce(to_jsonb(x)->>''employee_id'',to_jsonb(x)->>''id'') = $1)', relation_name)
      INTO matches USING employee_key::text;
    IF matches IS NOT TRUE THEN RAISE EXCEPTION 'Missing positive fixture in %', relation_name; END IF;
  END LOOP;

  -- A forged owner must fail RLS, not merely a foreign key check.
  BEGIN
    INSERT INTO public.branches(owner_id, name) VALUES (gen_random_uuid(), label);
    RAISE EXCEPTION 'Forged owner accepted';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
  BEGIN
    UPDATE public.branches SET is_active = false WHERE id = branch_key;
    RAISE EXCEPTION 'Protected column writable';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
  PERFORM set_config('staffbook.fixture_branch', branch_key::text, true);
  PERFORM set_config('staffbook.fixture_employee', employee_key::text, true);
  PERFORM set_config('staffbook.fixture_business', business::text, true);
  -- Compare complete rows after denial tests without returning business values.
  PERFORM set_config('staffbook.fixture_snapshot', (
    SELECT encode(sha256(convert_to(jsonb_build_array(s, b, a)::text, 'UTF8')), 'hex')
    FROM public.owner_settings s, public.branches b, public.attendance a
    WHERE s.owner_id = business AND b.id = branch_key AND a.employee_id = employee_key
  ), true);
END;
$positive$;

DO $checks$
DECLARE
  good jsonb := auth.jwt();
  bad jsonb;
  entity text;
  visible boolean;
  denied_call text;
  target uuid := current_setting('staffbook.fixture_branch')::uuid;
  worker uuid := current_setting('staffbook.fixture_employee')::uuid;
  work_day date := date_trunc('month', public.staffbook_today_kolkata())::date - 1;
  business uuid := current_setting('staffbook.fixture_business')::uuid;
BEGIN
  IF public.staffbook_is_owner_identity() IS NOT TRUE
     OR public.staffbook_can_access_business() IS NOT TRUE THEN
    RAISE EXCEPTION 'Valid fixture rejected';
  END IF;
  PERFORM set_config('request.jwt.claims',
    (good || '{"amr":["password"]}'::jsonb)::text, true);
  IF public.staffbook_can_access_business() IS NOT TRUE THEN
    RAISE EXCEPTION 'Password string fixture rejected';
  END IF;
  IF has_function_privilege(current_user,'staffbook_private.session_business_key()','EXECUTE')
     OR has_function_privilege('anon','public.staffbook_is_owner_identity()','EXECUTE')
     OR has_table_privilege(current_user,'staffbook_private.staffbook_owner','SELECT')
     OR has_table_privilege(current_user,'staffbook_private.staffbook_owner','UPDATE') THEN
    RAISE EXCEPTION 'Registry exposed';
  END IF;

  -- Invalid identity/session data must fail even the narrower identity RPC.
  FOR bad IN
    SELECT good - 'session_id'
    UNION ALL SELECT good - 'sub'
    UNION ALL SELECT good - 'exp'
    UNION ALL SELECT good - 'is_anonymous'
    UNION ALL SELECT good || jsonb_build_object('sub', gen_random_uuid())
    UNION ALL SELECT good || jsonb_build_object('session_id', gen_random_uuid())
    UNION ALL SELECT good || patch FROM jsonb_array_elements('[
      {"role":"anon"}, {"is_anonymous":true}, {"exp":1}, {"exp":"bad"},
      {"session_id":"bad"}, {"sub":"bad"}]'::jsonb) AS cases(patch)
  LOOP
    PERFORM set_config('request.jwt.claims', bad::text, true);
    IF public.staffbook_is_owner_identity() IS NOT FALSE OR
       public.staffbook_can_access_business() IS NOT FALSE THEN
      RAISE EXCEPTION 'Invalid principal or session accepted';
    END IF;
  END LOOP;

  FOR bad IN
    SELECT good - 'amr'
    UNION ALL SELECT good - 'session_id'
    UNION ALL SELECT good - 'sub'
    UNION ALL SELECT good - 'exp'
    UNION ALL SELECT good || jsonb_build_object('sub', gen_random_uuid())
    UNION ALL SELECT good || jsonb_build_object('session_id', gen_random_uuid())
    UNION ALL SELECT good || patch FROM jsonb_array_elements('[
      {"sub":"bad"}, {"session_id":"bad"}, {"is_anonymous":true},
      {"role":"anon"}, {"exp":1}, {"exp":"bad"},
      {"amr":[]}, {"amr":null}, {"amr":{}}, {"amr":[null]},
      {"amr":[{"method":"password","timestamp":"bad"}]},
      {"amr":["otp"]}, {"amr":["unknown"]}, {"amr":["recovery"]},
      {"amr":["password","recovery"]}, {"amr":["password","unknown"]},
      {"amr":[{"method":"recovery"},{"method":"password"}]}
    ]'::jsonb) AS cases(patch)
  LOOP
    PERFORM set_config('request.jwt.claims', bad::text, true);
    IF public.staffbook_can_access_business() IS NOT FALSE THEN
      RAISE EXCEPTION 'Unauthorized fixture accepted';
    END IF;
  END LOOP;

  -- Re-run real reads and writes for a wrong subject, a missing session,
  -- recovery-only and mixed-method requests, always using the real fixture key.
  FOR bad IN
    SELECT good || jsonb_build_object('sub', gen_random_uuid())
    UNION ALL SELECT good || jsonb_build_object('session_id', gen_random_uuid())
    UNION ALL SELECT good || '{"amr":[{"method":"recovery"}]}'::jsonb
    UNION ALL SELECT good || '{"amr":["password","recovery"]}'::jsonb
  LOOP
    PERFORM set_config('request.jwt.claims', bad::text, true);
    -- Switching only AMR preserves identity but never unlocks business data.
    IF public.staffbook_is_owner_identity() IS DISTINCT FROM
        ((bad -> 'sub') = (good -> 'sub') AND (bad -> 'session_id') = (good -> 'session_id'))
       OR public.staffbook_can_access_business() IS NOT FALSE
       OR staffbook_private.business_owner_id() IS NOT NULL THEN
      RAISE EXCEPTION 'Identity and business boundaries diverged';
    END IF;
    FOREACH entity IN ARRAY ARRAY['owner_settings','branches','employees',
      'employee_branch_history','employee_wage_history','attendance',
      'salary_payments','attendance_audit_log','v_employees_current',
      'v_attendance_with_wages','v_monthly_salary_summary','v_pending_salary_reminders'] LOOP
      EXECUTE format('SELECT EXISTS (SELECT FROM public.%I)',entity) INTO visible;
      IF visible THEN RAISE EXCEPTION 'Unauthorized rows in %', entity; END IF;
    END LOOP;
    BEGIN
      INSERT INTO public.branches (owner_id, name)
        VALUES (business, 'Denied-' || gen_random_uuid()::text);
      RAISE EXCEPTION 'Unauthorized branch insert succeeded';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
    UPDATE public.branches SET name = 'Denied-' || gen_random_uuid()::text WHERE id = target;
    IF FOUND THEN RAISE EXCEPTION 'Unauthorized branch update succeeded'; END IF;
    BEGIN
      -- A unique violation on the existing settings key is NOT a policy denial.
      INSERT INTO public.owner_settings (owner_id, business_name, theme)
        VALUES (business, 'Denied', 'light');
      RAISE EXCEPTION 'Unauthorized settings insert succeeded';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
    UPDATE public.owner_settings SET business_name = 'Denied' WHERE owner_id = business;
    IF FOUND THEN RAISE EXCEPTION 'Unauthorized settings update succeeded'; END IF;
    BEGIN
      -- The following day is eligible and unmarked for this fixture employee.
      INSERT INTO public.attendance (owner_id, employee_id, attendance_date, status)
        VALUES (business, worker, work_day + 1, 'half');
      RAISE EXCEPTION 'Unauthorized attendance insert succeeded';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
    UPDATE public.attendance SET status = 'half'
      WHERE employee_id = worker AND attendance_date = work_day;
    IF FOUND THEN RAISE EXCEPTION 'Unauthorized attendance update succeeded'; END IF;
    DELETE FROM public.attendance WHERE employee_id = worker;
    IF FOUND THEN RAISE EXCEPTION 'Unauthorized attendance delete succeeded'; END IF;
    BEGIN
      PERFORM public.rpc_create_employee('Denied', target, public.staffbook_today_kolkata(), 100, 50, NULL);
      RAISE EXCEPTION 'Unauthorized employee creation succeeded';
    EXCEPTION WHEN insufficient_privilege THEN
      IF SQLERRM <> 'Business access denied' THEN RAISE; END IF;
    END;
    -- Null arguments ensure no valid mutation payload. Authorization must precede
    -- input validation. Any unexpected success raises and aborts this transaction.
    FOREACH denied_call IN ARRAY ARRAY[
      'rpc_create_employee(NULL,NULL,NULL,NULL,NULL,NULL)',
      'rpc_update_employee(NULL,NULL,NULL,NULL)',
      'rpc_archive_employee(NULL,NULL)',
      'rpc_reactivate_employee(NULL,NULL,NULL,NULL)',
      'rpc_transfer_employee(NULL,NULL,NULL)',
      'rpc_change_wage(NULL,NULL,NULL,NULL,NULL)',
      'rpc_deactivate_branch(NULL)',
      'rpc_mark_all_full(NULL,NULL)',
      'rpc_upsert_attendance(NULL,NULL,NULL)',
      'rpc_record_salary_payment(NULL,NULL,NULL,NULL,NULL,NULL,NULL)',
      'rpc_void_salary_payment(NULL,NULL)',
      'rpc_get_monthly_salary_summary(NULL,NULL)'
    ] LOOP
      BEGIN
        EXECUTE 'SELECT * FROM public.' || denied_call;
        RAISE EXCEPTION 'RPC did not deny access';
      EXCEPTION WHEN insufficient_privilege THEN
        IF SQLERRM <> 'Business access denied' THEN RAISE; END IF;
      END;
    END LOOP;
  END LOOP;
  PERFORM set_config('request.jwt.claims', good::text, true);
END;
$checks$;
RESET ROLE;
-- Reversible registry fault injection. Auth rows are never modified.
UPDATE staffbook_private.staffbook_owner SET enabled = false WHERE singleton;
SET LOCAL ROLE authenticated;
DO $disabled$
DECLARE
  target uuid := current_setting('staffbook.fixture_branch')::uuid;
BEGIN
  IF public.staffbook_is_owner_identity() IS NOT FALSE OR public.staffbook_can_access_business() IS NOT FALSE THEN
    RAISE EXCEPTION 'Disabled registry granted access';
  END IF;
  IF EXISTS (SELECT FROM public.branches WHERE id = target)
     OR EXISTS (SELECT FROM public.v_employees_current) THEN
    RAISE EXCEPTION 'Disabled owner read succeeded';
  END IF;
  BEGIN
    INSERT INTO public.branches(owner_id, name)
      VALUES (current_setting('staffbook.fixture_business')::uuid, 'Disabled-' || gen_random_uuid()::text);
    RAISE EXCEPTION 'Disabled owner write succeeded';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
  BEGIN
    PERFORM public.rpc_create_employee('Denied', target, public.staffbook_today_kolkata(), 100, 50, NULL);
    RAISE EXCEPTION 'Disabled owner definer write succeeded';
  EXCEPTION WHEN insufficient_privilege THEN
    IF SQLERRM <> 'Business access denied' THEN RAISE; END IF;
  END;
END;
$disabled$;
RESET ROLE;
UPDATE staffbook_private.staffbook_owner SET enabled = true WHERE singleton;
SET LOCAL ROLE authenticated;
DO $restored$
DECLARE
  worker uuid := current_setting('staffbook.fixture_employee')::uuid;
  snapshot_after text;
BEGIN
  IF public.staffbook_is_owner_identity() IS NOT TRUE OR public.staffbook_can_access_business() IS NOT TRUE OR NOT EXISTS (
    SELECT FROM public.branches WHERE id = current_setting('staffbook.fixture_branch')::uuid
  ) THEN RAISE EXCEPTION 'Fixture no longer visible after re-enable'; END IF;
  SELECT encode(sha256(convert_to(jsonb_build_array(s, b, a)::text, 'UTF8')), 'hex')
    INTO STRICT snapshot_after
    FROM public.owner_settings s, public.branches b, public.attendance a
    WHERE s.owner_id = current_setting('staffbook.fixture_business')::uuid
      AND b.id = current_setting('staffbook.fixture_branch')::uuid AND a.employee_id = worker;
  IF snapshot_after IS DISTINCT FROM current_setting('staffbook.fixture_snapshot')
     OR (SELECT count(*) FROM public.attendance_audit_log
         WHERE employee_id = worker AND changed_by = auth.uid()) <> 2
     OR (SELECT count(*) FROM public.attendance_audit_log WHERE employee_id = worker) <> 2 THEN
    RAISE EXCEPTION 'Denied attempts changed fixture values or attendance audit';
  END IF;
END;
$restored$;
RESET ROLE;
ROLLBACK;
