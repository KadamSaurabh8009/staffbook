-- Read-only preflight. Approval required. Run as the intended migration role
-- before and again during rehearsal (omit BEGIN and ROLLBACK when embedded).
BEGIN READ ONLY;
SET LOCAL search_path = pg_catalog, pg_temp;
DO $catalog$
DECLARE
  app_role text;
  obj text;
  col text;
  priv text;
  rel regclass;
  allowed boolean;
  f record;
  reviewed integer := 0;
  owner_oid oid := current_user::regrole::oid;
BEGIN
  IF NOT EXISTS (SELECT FROM pg_roles WHERE oid = owner_oid AND (rolsuper OR rolbypassrls)) THEN
    RAISE EXCEPTION 'Migration role cannot bypass FORCE RLS';
  END IF;
  IF NOT has_schema_privilege(current_user,'auth','USAGE')
    OR NOT has_table_privilege(current_user,'auth.users','SELECT')
    OR NOT has_table_privilege(current_user,'auth.sessions','SELECT')
    OR NOT has_column_privilege(current_user,'auth.users','id','REFERENCES')
    OR NOT has_function_privilege(current_user,'auth.jwt()','EXECUTE')
    OR NOT has_function_privilege(current_user,'auth.uid()','EXECUTE') THEN
    RAISE EXCEPTION 'Missing required Auth privileges';
  END IF;
  -- Resolve actual columns and operators, without returning or reading Auth rows.
  PERFORM 1 FROM auth.users u JOIN auth.sessions s ON s.user_id = u.id
    WHERE false AND u.id = auth.uid() AND s.id = auth.uid()
    AND u.email_confirmed_at IS NOT NULL AND u.is_anonymous IS FALSE
    AND u.deleted_at IS NULL AND u.banned_until <= now()
    AND s.not_after > now() AND s.created_at <= now();
  IF pg_typeof(auth.jwt()) <> 'jsonb'::regtype THEN RAISE EXCEPTION 'Unexpected JWT type'; END IF;
  FOREACH app_role IN ARRAY ARRAY['anon','authenticated'] LOOP
    IF has_schema_privilege(app_role,'public','CREATE')
       OR pg_has_role(app_role,owner_oid,'MEMBER')
       OR EXISTS (SELECT FROM pg_roles WHERE rolname = app_role AND (rolsuper OR rolbypassrls)) THEN
      RAISE EXCEPTION 'Unsafe application role or public schema';
    END IF;
    FOREACH obj IN ARRAY ARRAY['owner_settings','branches','employees','employee_branch_history',
      'employee_wage_history','attendance','salary_payments','attendance_audit_log',
      'v_employees_current','v_attendance_with_wages','v_monthly_salary_summary','v_pending_salary_reminders']
    LOOP
      rel := format('public.%I',obj)::regclass;
      IF NOT EXISTS (SELECT FROM pg_class WHERE oid = rel AND
        ((relkind = 'r' AND relrowsecurity AND relforcerowsecurity)
        OR (relkind = 'v' AND reloptions @> ARRAY['security_invoker=true']))) THEN
        RAISE EXCEPTION 'Unexpected RLS or view mode on %',obj;
      END IF;
      IF has_table_privilege(app_role,rel,'TRUNCATE,TRIGGER')
        OR has_table_privilege(app_role,rel,'DELETE') IS DISTINCT FROM
          (app_role = 'authenticated' AND obj = 'attendance') THEN
        RAISE EXCEPTION 'Unexpected table privileges on %',obj;
      END IF;
      FOR col IN SELECT attname FROM pg_attribute WHERE attrelid = rel AND attnum > 0 AND NOT attisdropped LOOP
        FOREACH priv IN ARRAY ARRAY['SELECT','INSERT','UPDATE','REFERENCES'] LOOP
          allowed := app_role = 'authenticated' AND (
            priv = 'SELECT' OR
            (priv = 'INSERT' AND (
              (obj = 'owner_settings' AND col IN ('owner_id','business_name','theme')) OR
              (obj = 'branches' AND col IN ('owner_id','name')) OR
              (obj = 'attendance' AND col IN ('owner_id','employee_id','attendance_date','status')))) OR
            (priv = 'UPDATE' AND (
              (obj = 'owner_settings' AND col IN ('business_name','theme')) OR
              (obj = 'branches' AND col = 'name') OR
              (obj = 'attendance' AND col = 'status'))));
          IF has_column_privilege(app_role,rel,col,priv) IS DISTINCT FROM allowed
             OR has_column_privilege(app_role,rel,col,priv || ' WITH GRANT OPTION') THEN
            RAISE EXCEPTION 'Column ACL drift on %.% (%)',obj,col,priv;
          END IF;
        END LOOP;
      END LOOP;
    END LOOP;
  END LOOP;
  FOR f IN SELECT p.* FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public' AND (left(p.proname,4) = 'rpc_' OR p.proname IN (
      'trg_attendance_validate_and_enrich','trg_attendance_audit','staffbook_today_kolkata',
      'staffbook_set_updated_at','trg_branches_guard_deactivation','trg_salary_payments_guard_immutable'))
  LOOP
    reviewed := reviewed + 1;
    IF f.proowner <> owner_oid OR has_function_privilege('anon',f.oid,'EXECUTE')
      OR has_function_privilege('authenticated',f.oid,'EXECUTE') IS DISTINCT FROM
        (left(f.proname,4) = 'rpc_' OR f.proname = 'staffbook_today_kolkata')
      OR has_function_privilege('authenticated',f.oid,'EXECUTE WITH GRANT OPTION')
      OR f.prosecdef IS DISTINCT FROM (f.proname IN (
        'trg_attendance_validate_and_enrich','trg_attendance_audit','rpc_create_employee',
        'rpc_update_employee','rpc_archive_employee','rpc_reactivate_employee',
        'rpc_transfer_employee','rpc_change_wage','rpc_deactivate_branch','rpc_mark_all_full',
        'rpc_record_salary_payment','rpc_void_salary_payment'))
      OR (f.prosecdef AND NOT coalesce(f.proconfig @> ARRAY['search_path=pg_catalog, public, pg_temp'],false)) THEN
      RAISE EXCEPTION 'Function ACL, owner, mode or search path mismatch on %',f.proname;
    END IF;
  END LOOP;
  IF reviewed <> 18 THEN RAISE EXCEPTION 'Unexpected baseline function inventory'; END IF;
  -- Baseline and candidate share these objects. Never infer state from a
  -- single object. A partial installation is an error.
  IF pg_typeof(auth.uid()) <> 'uuid'::regtype THEN
    RAISE EXCEPTION 'Unexpected subject type';
  END IF;
  IF (SELECT count(*) FROM pg_policies WHERE schemaname = 'public' AND
      tablename IN ('owner_settings','branches','employees','employee_branch_history',
        'employee_wage_history','attendance','salary_payments','attendance_audit_log')) <> 15 THEN
    RAISE EXCEPTION 'Unexpected domain policy inventory';
  END IF;
  IF NOT EXISTS (
    SELECT FROM pg_index i JOIN pg_attribute a ON a.attrelid = i.indrelid AND a.attnum = i.indkey[0]
    WHERE i.indrelid = 'auth.sessions'::regclass AND i.indisvalid AND i.indisunique
      AND i.indpred IS NULL AND i.indnkeyatts = 1 AND a.attname = 'id'
  ) THEN RAISE EXCEPTION 'Session key index missing'; END IF;

  SELECT count(*) INTO reviewed FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public' AND p.proname IN
      ('staffbook_is_owner_identity','staffbook_can_access_business');
  IF to_regnamespace('staffbook_private') IS NULL THEN
    IF reviewed <> 0 THEN RAISE EXCEPTION 'Authorization name collision'; END IF;
    RAISE NOTICE 'Baseline catalog checks passed';
  ELSE
    IF reviewed <> 2 OR to_regclass('staffbook_private.staffbook_owner') IS NULL
       OR has_schema_privilege('anon','staffbook_private','USAGE')
       OR has_schema_privilege('authenticated','staffbook_private','CREATE')
       OR NOT has_schema_privilege('authenticated','staffbook_private','USAGE') THEN
      RAISE EXCEPTION 'Incomplete authorization schema or unexpected privileges';
    END IF;
    IF NOT EXISTS (SELECT FROM pg_class WHERE oid = 'staffbook_private.staffbook_owner'::regclass
       AND relowner = owner_oid AND relrowsecurity)
       OR EXISTS (SELECT FROM pg_policies WHERE schemaname = 'staffbook_private'
          AND tablename = 'staffbook_owner') THEN
      RAISE EXCEPTION 'Unexpected registry ownership or policies';
    END IF;
    FOREACH app_role IN ARRAY ARRAY['anon','authenticated','service_role'] LOOP
      IF has_any_column_privilege(app_role,'staffbook_private.staffbook_owner','SELECT,INSERT,UPDATE,REFERENCES')
        OR has_table_privilege(app_role,'staffbook_private.staffbook_owner','DELETE,TRUNCATE,TRIGGER') THEN
        RAISE EXCEPTION 'Registry access exposed';
      END IF;
    END LOOP;
    reviewed := 0;
    FOR f IN SELECT p.*, n.nspname FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
      WHERE n.nspname = 'staffbook_private' OR
        (n.nspname = 'public' AND p.proname IN ('staffbook_is_owner_identity','staffbook_can_access_business'))
    LOOP
      reviewed := reviewed + 1;
      allowed := f.proname NOT IN ('session_business_key','password_only');
      IF f.proowner <> owner_oid OR f.provolatile = 'v'
         OR f.prosecdef IS DISTINCT FROM (f.proname IN ('session_business_key','owner_identity_matches','business_owner_id'))
         OR NOT coalesce(f.proconfig @> ARRAY['search_path=pg_catalog, pg_temp'],false)
         OR has_function_privilege('anon',f.oid,'EXECUTE')
         OR has_function_privilege('service_role',f.oid,'EXECUTE')
         OR has_function_privilege('authenticated',f.oid,'EXECUTE') IS DISTINCT FROM allowed
         OR has_function_privilege('authenticated',f.oid,'EXECUTE WITH GRANT OPTION')
         OR (f.nspname = 'public' AND (f.pronargs <> 0 OR f.proretset OR f.prorettype <> 'boolean'::regtype)) THEN
        RAISE EXCEPTION 'Authorization function ownership, signature or ACL mismatch';
      END IF;
    END LOOP;
    IF reviewed <> 7 OR to_regprocedure('public.staffbook_can_access_business()') IS NULL
       OR to_regprocedure('public.staffbook_is_owner_identity()') IS NULL
       OR to_regprocedure('staffbook_private.session_business_key()') IS NULL
       OR to_regprocedure('staffbook_private.password_only(jsonb)') IS NULL
       OR to_regprocedure('staffbook_private.owner_identity_matches()') IS NULL
       OR to_regprocedure('staffbook_private.business_owner_id()') IS NULL
       OR to_regprocedure('staffbook_private.require_business_owner_id()') IS NULL THEN
      RAISE EXCEPTION 'Unexpected authorization signatures';
    END IF;
    RAISE NOTICE 'Candidate catalog checks passed';
  END IF;
END;
$catalog$;
ROLLBACK;
