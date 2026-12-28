-- Private development snapshot only. Keep the entire result outside Git.
BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY;
SET LOCAL search_path = pg_catalog, pg_temp;
DO $guard$
BEGIN
  IF current_user <> session_user OR NOT pg_has_role(current_user,'authenticated','SET')
     OR NOT EXISTS (SELECT FROM pg_roles WHERE rolname = current_user AND (rolsuper OR rolbypassrls))
     OR to_regnamespace('staffbook_private') IS NOT NULL
     OR EXISTS (SELECT FROM pg_proc WHERE pronamespace = 'public'::regnamespace
       AND proname IN ('staffbook_is_owner_identity','staffbook_can_access_business')) THEN
    RAISE EXCEPTION 'Unexpected administrator or baseline. Stop.';
  END IF;
END;
$guard$;

WITH counts(name, n) AS (VALUES
  ('owner_settings', (SELECT count(*) FROM public.owner_settings)),
  ('branches', (SELECT count(*) FROM public.branches)),
  ('employees', (SELECT count(*) FROM public.employees)),
  ('employee_branch_history', (SELECT count(*) FROM public.employee_branch_history)),
  ('employee_wage_history', (SELECT count(*) FROM public.employee_wage_history)),
  ('attendance', (SELECT count(*) FROM public.attendance)),
  ('salary_payments', (SELECT count(*) FROM public.salary_payments)),
  ('attendance_audit_log', (SELECT count(*) FROM public.attendance_audit_log))
), objects AS (
  SELECT * FROM pg_class WHERE relnamespace = 'public'::regnamespace AND
    (relname IN (SELECT name FROM counts) OR relname IN ('v_employees_current',
      'v_attendance_with_wages','v_monthly_salary_summary','v_pending_salary_reminders'))
), snapshot(section, object_name, detail) AS (
  SELECT '01 rows', name, to_jsonb(n) FROM counts
  UNION ALL SELECT '02 relation', relname, jsonb_build_object('owner',relowner::regrole,
    'acl',relacl,'rls',relrowsecurity,'forced',relforcerowsecurity,'options',reloptions,
    'view',CASE WHEN relkind='v' THEN pg_get_viewdef(oid) END) FROM objects
  UNION ALL SELECT '03 column', c.relname || '.' || a.attname, jsonb_build_object(
    'type',format_type(a.atttypid,a.atttypmod),'required',a.attnotnull,'acl',a.attacl,
    'identity',a.attidentity,'default',pg_get_expr(d.adbin,d.adrelid))
    FROM objects c JOIN pg_attribute a ON a.attrelid=c.oid
    LEFT JOIN pg_attrdef d ON d.adrelid=c.oid AND d.adnum=a.attnum
    WHERE a.attnum>0 AND NOT a.attisdropped
  UNION ALL SELECT '04 policy', p.tablename || '.' || p.policyname, to_jsonb(p)
    FROM pg_policies p WHERE schemaname='public' AND tablename IN (SELECT name FROM counts)
  UNION ALL SELECT '05 function', p.oid::regprocedure::text, jsonb_build_object(
    'owner',p.proowner::regrole,'acl',p.proacl,'definition',pg_get_functiondef(p.oid),
    'review_calls',p.prosrc ~* '(nextval|setval|http|webhook|dblink|notify|execute|cron|net[.])')
    FROM pg_proc p WHERE p.pronamespace='public'::regnamespace AND p.prokind='f'
      AND (left(p.proname,4)='rpc_' OR p.proname IN ('staffbook_today_kolkata',
        'staffbook_set_updated_at','trg_branches_guard_deactivation','trg_attendance_audit',
        'trg_attendance_validate_and_enrich','trg_salary_payments_guard_immutable'))
  UNION ALL SELECT '06 trigger', c.relname || '.' || t.tgname, jsonb_build_object(
    'enabled',t.tgenabled,'handler',t.tgfoid::regprocedure,'review_args',t.tgnargs>0,
    'definition',CASE WHEN t.tgnargs=0 THEN pg_get_triggerdef(t.oid) END)
    FROM objects c JOIN pg_trigger t ON t.tgrelid=c.oid WHERE NOT t.tgisinternal
  UNION ALL SELECT '07 event trigger', evtname, jsonb_build_object('enabled',evtenabled,
    'event',evtevent,'tags',evttags,'handler',evtfoid::regprocedure) FROM pg_event_trigger
  UNION ALL SELECT '08 schema', nspname, jsonb_build_object('owner',nspowner::regrole,
    'acl',nspacl) FROM pg_namespace WHERE nspname='public'
  UNION ALL SELECT '09 defaults', concat(defaclrole::regrole, '/',defaclnamespace,'/',defaclobjtype),
    to_jsonb(defaclacl) FROM pg_default_acl WHERE defaclnamespace IN (0,'public'::regnamespace)
  UNION ALL SELECT '10 integration', extname, to_jsonb(extversion) FROM pg_extension
    WHERE extname IN ('pg_net','http','dblink','pg_cron','postgres_fdw','pgmq')
  UNION ALL SELECT '11 constraint', c.relname || '.' || k.conname, to_jsonb(pg_get_constraintdef(k.oid))
    FROM objects c JOIN pg_constraint k ON k.conrelid=c.oid
)
SELECT section, object_name, detail FROM snapshot ORDER BY section, object_name;
ROLLBACK;
