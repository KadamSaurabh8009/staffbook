# Owner authorization deployment and rollback

**Task 22.6.8. Execution requires separate approval.** The candidate is
`migrations/20261224000100_owner_session_security.sql`. Never run a blanket migration push:
the baseline was applied manually. Use only the approved project and a trusted administrator.
Never put user IDs, JWTs, session data or keys in source, logs, screenshots or test reports.

## Task 22.6.8 — Option B development cutover

Owner-reported PostgreSQL 17.12 Free development rehearsal passed with approved
evidence, eight empty tables, event handlers reviewed and no sequence-backed
business columns. Both snapshots contained 262 rows with zero differences.
Post-rollback catalog passed. The owner accepts rebuilding the empty environment
and re-provisioning the account if recovery fails. This one development cutover
may omit a full logical backup and isolated restore. It does not authorize execution.
No real data or production use until verified backup and restoration.

### Only after separate deployment approval

1. Stop app servers and writers. Confirm project, independent admin access, retained
   snapshots and unchanged candidate. Re-run the read-only snapshot under the
   deployment pause. Compare to the accepted baseline. Stop on differences, data,
   irreversible hooks, unexpected grants or changed scope. Keep containment ready.
2. From the repository root in private PowerShell with clipboard history/sync off,
   independently confirm the existing account in Auth and use the masked prompt.

   ```powershell
   $sql = & .\supabase\tests\Prepare-OwnerRehearsal.ps1 -DevelopmentCutover -BindOwner
   if (!$sql -or !$sql.Contains('DO $empty_development$') -or !$sql.Contains('PENDING_EVIDENCE') -or
       $sql -match 'OWNER_MATCH|OWNER_NONCE|\bCOMMIT\b|SB-rehearsal|DO \$fixture\$|SET LOCAL ROLE' -or
       !$sql.EndsWith('ROLLBACK;')) { throw 'Stop' }
   Set-Clipboard -Value $sql
   ```

3. Paste in one private development SQL Editor query as the same direct administrator.
   Clear clipboard and variable with `Set-Clipboard -Value 'cleared'` and
   `Remove-Variable sql`. Verify one BEGIN, strict selection, candidate, catalog,
   policy and empty-development assertions, no fixture or role switching.
   In this approved private copy only replace PENDING_EVIDENCE with yes inside
   the quotes and the final ROLLBACK; with COMMIT;. Never edit either migration.
   Run all once without selection or result limit. Stop on errors or uncertain status.
4. On a fresh connection run all of `supabase/tests/owner_security_catalog.sql`.
   Require successful candidate checks, both new functions and the private registry
   present, eight counts still zero (use the counts query below, not the baseline
   snapshot which rejects the candidate). Confirm private schema unexposed.
   If API cache is stale, under administrative approval run `NOTIFY pgrst, 'reload schema';`
   and verify again. Do not grant extra privileges to fix missing RPCs.
5. Follow DATABASE_TEST_PLAN.md section 17 for restricted local API acceptance.
   Keep other clients offline. Never switch back to an older, less restrictive app.

### Failure and executable containment

- Before commit roll back on the same connection. On disconnect or timeout do
  not retry. Confirm transaction termination and locks administratively. From a
  fresh connection check the catalog and object presence. If baseline, require
  the unchanged snapshot before planning a retry. If uncertain or partial,
  keep clients stopped, restrict project access administratively and investigate.
- If committed and unsafe, keep traffic paused. With separate incident approval
  run `supabase/disable_owner_access.sql` as registry owner in a fresh private
  query, changing only its final ROLLBACK; to COMMIT;. Verify from a new query
  `SELECT count(*) = 1 AND bool_and(NOT enabled) AS contained FROM staffbook_private.staffbook_owner;`
  must return true. Verify business denial on fresh requests. This blocks registry
  access paths only. If grants or policies are suspect, isolate the Data API too.
  Never automatically re-enable. Prefer a reviewed corrective migration.
- If unrecoverable, independently reconfirm zero data and obtain explicit rebuild
  and account approval. Preserve the isolated project and snapshots. Use a clean
  development project, reapply the reviewed original schema, restore disabled
  signup/anonymous access, email provider and local redirect allowlist, provision
  only the confirmed owner through Auth and update local public configuration
  privately. A new account can have a different UUID. Repeat baseline, evidence,
  rehearsal and approval gates before binding it. Never delete the old project,
  drop schemas, or run the initial migration over a partial install as recovery.

## Go / no-go

1. Complete the mandatory evidence gate in DATABASE_TEST_PLAN.md sections 14 and 16 before migration execution. Stop on
   missing evidence, unrecognized methods, recovery that can pass the password rule, or
   legitimate renewed sessions denied by the proposed rule. Revisit the design if necessary.
2. Confirm the account independently with the owner in the Auth dashboard. Confirm the
   project and inspect the live schema, function owners, overloads, policy commands and
   expressions, grants (including column ACLs), view options, defaults, triggers, Auth
   fields and role privileges against the baseline. Stop on drift. Verify the deployment
   role can read all domain rows despite forced RLS and can read auth.users and
   auth.sessions, including not_after. Never grant those reads to app roles.
3. Require staffbook_private to be unused and excluded from Data API exposed schemas.
   Only trusted roles may CREATE in public. Verify no app-accessible function permits
   arbitrary SQL or editing JWT context. Ensure the existing function owners can call
   the new private functions. Test in a maintenance window with traffic paused.
4. Except for the narrow Option B waiver below, capture a protected backup. Always retain pre-change definitions and ACLs, including all
   14 replaced functions via pg_get_functiondef, the 15 policies, owner_id defaults,
   view options and dependencies. Outside Option B prepare and peer-review the inverse
   before deployment. Confirm independent administrative access.
5. Rehearse on the development project only after explicit authorization. Use the SQL
   transaction test instructions below. Review lock duration and performance before
   separately approving a commit.

## Initial provisioning

Use one trusted administrative connection. In an ephemeral, untracked execution copy,
immediately after BEGIN supply transaction-local settings `staffbook.provision_user`
(the independently verified existing account UUID) and `staffbook.claims_verified`
(the literal `yes` only after the evidence gate passes). Bind the selection privately
using the administrative client's parameter mechanism, for example the equivalent of
`SET LOCAL staffbook.provision_user = '<verified account UUID>'` and
`SET LOCAL staffbook.claims_verified = 'yes'`. Do not save populated statements in
shared history. These settings are operator safeguards, never runtime authorization.
The checked-in file aborts without them. The application cannot provision itself.

The migration locks all eight tables, checks eligibility and refuses conflicting owner
IDs. Both registry IDs start equal. No existing Auth or business rows are rewritten.
It adds an owner default for the three direct insert paths. Omit owner_id on new
inserts so replacement logins need no knowledge of the historical business key.

For the rehearsal use the offline assembler in step 2 below. Never paste the
deployment migration into a rehearsal query or run its parts individually.
For separately approved deployment use the reviewed migration with its final COMMIT
and no test statements. Recheck the catalog and Auth/API tests immediately. Keep
traffic paused until the application integration and all acceptance checks pass.

## Application cutover

For business access use the authenticated, argument-free boolean RPC
`staffbook_can_access_business`. Keep the prepared build offline until both RPCs
are deployed and visible. The coordinated application release requires explicit true after
verified password identity and active user validation in requireUser, before every
business operation and for the authenticated login redirect. Fail closed on RPC errors.
Avoid redirect loops by using the same decision on /login and /. Keep local sign-out
available for denied users. Keep recovery separate and limit the reset action to the
designated account using an independently reviewed identity-only check, never by
relaxing the business gate. Do not deploy an automatic fallback on missing RPC.
Complete and verify this wiring before opening access.

## Disable and replace

- Emergency stop: an administrator sets enabled=false and updated_at to the current
  time for the singleton in a short transaction. Confirm exactly one row and commit.
  Check denial on a fresh statement. Revoke affected Auth sessions separately.
- Prefer retaining the original confirmed account and UUID. For a separately approved
  replacement account, pause traffic, disable access, revoke old sessions and verify
  the replacement account administratively. Lock the registry row FOR UPDATE, check
  the expected old mapping, change only authorized_user_id and updated_at while
  disabled, and require exactly one affected row. Never assign the role by email alone.
- Keep business_owner_id fixed. Its original Auth row must be retained because of
  RESTRICT foreign keys in the registry, owner_settings, branches and employees.
  Block sign-in for a retired account. Preserve all composite references, immutable
  payments and the actual changed_by actor. Re-enable only after review. Test the new
  login, rejection of the old login, reporting and audit integrity. Never rewrite
  historical rows to transfer access. Revert the mapping only under separate approval.

## Rollback procedure

1. Before COMMIT, ROLLBACK on any failure. After COMMIT, pause traffic, disable the
   singleton and prefer a corrective migration. Rolling back to the initial schema
   removes the owner and session controls. Require explicit risk acceptance.
2. Never roll back to auth.uid() policies after account replacement or if any
   pre-change definitions, ownership or dependencies differ. Use forward repair.
3. In one new administrative transaction lock the eight domain tables as in the
   migration. Restore the captured 12 RPCs and both attendance trigger functions with
   CREATE OR REPLACE, retaining ownership, signatures, privileges and search paths.
   Restore all 15 policy expressions and command/role settings, three column defaults,
   four view options and original table, column and function ACLs from the snapshot.
   Keep forced RLS enabled. Compare restored definitions to the approved snapshot.
4. Remove both public boolean RPCs with RESTRICT. Remove private functions in
   order: require_business_owner_id, business_owner_id, owner_identity_matches,
   session_business_key and password_only(jsonb), all with RESTRICT. Preserve the disabled
   registry and its administrative history in the non-exposed schema. Revoke app
   schema usage. Do not use CASCADE. A later reapplication must account for this
   retained schema. Stop and roll back on unexpected dependencies or discrepancies.
5. Coordinate application rollback while traffic is paused. Commit only after all
   checks pass. Verify anonymous denial and approved owner access in fresh requests.
   Keep the app offline if the reverted authorization risk is unacceptable. No SQL
   transaction reverses independent HTTP calls, Auth changes or an earlier commit.

## 22.6.4A review gates

**No execution authorized.** Run tests/owner_security_catalog.sql separately, with
approval, on the baseline under the intended migration role. Recheck inside the
rollback rehearsal immediately before the fixture, omitting the catalog script's
BEGIN READ ONLY and ROLLBACK. Keep the fixture's final ROLLBACK. Never concatenate
a COMMIT before the fixture. Use a trusted single connection with stop-on-error.
Disable verbose statement/parameter logging for the rehearsal; do not share raw
database exception details. The fixture needs an existing eligible owner session.

### Catalog and rollback checklist

- The candidate requires the trusted migration role to own the existing replacement
  functions and to have BYPASSRLS or superuser authority. FORCE RLS applies even
  to an ordinary table owner. SECURITY DEFINER alone does not bypass it. Never
  grant bypass to client roles or relax FORCE RLS. Stop on ownership drift and
  review a least-privilege alternative before changing any ownership. The registry
  has RLS and no client policies. Its owner is trusted, with no application membership.
- The read-only script checks the expected 18 baseline functions (12 RPCs, five
  trigger functions and date utility), definer modes, restricted search paths,
  anonymous and authenticated access, all effective column permissions, table
  DELETE/TRUNCATE/TRIGGER privileges, forced RLS and security-invoker view options.
  Check actual overload signatures, trigger bindings and enabled state, policy
  expressions/roles, view definitions, default privileges, inherited rights and
  schema ownership against the baseline as a separate catalog diff. Verify no
  untrusted CREATE in public and no unexpected role memberships or grant options.
  Check Data API exposed schemas in the dashboard. The private schema needs USAGE
  for authenticated invoker calls but must never be exposed. Restrict helper EXECUTE.
- Check auth.jwt() returns jsonb, auth.uid() returns uuid, and verify the types and
  availability of users.id/email_confirmed_at/is_anonymous/deleted_at/banned_until
  and sessions.id/user_id/not_after/created_at. Confirm the session key lookup is
  indexed. These are managed Auth assumptions. Presence of a row is insufficient
  to prove inactivity timeout behavior. Never add Auth grants to app roles.
- Capture the exact acl and owner snapshot before migration including pg_attribute
  attacl, pg_class relacl, pg_proc proacl, pg_default_acl and pg_namespace nspacl.
  Record pg_get_functiondef, pg_get_viewdef, pg_get_triggerdef, policy qual and
  with_check, defaults and RLS flags. Prepare an inverse from that snapshot and
  rehearse it separately before production. Preserve column grants explicitly.
  A previous grant through another role may remain effective after a direct revoke.
- The fixture inserts a unique branch, employee, histories, prior-month attendance
  and partial payment, plus settings only when absent. Require positive visibility
  through every table and view, two attributed attendance events, and an unpaid
  balance before accepting denials. Refuse to run if triggers or integrations
  could cause nontransactional side effects. After rollback independently confirm
  baseline row counts, fixture absence and expected catalog state. This does not
  authorize a persistent branch test, a second account or any Auth change.

### Identity boundary prepared for cutover

The session_business_key definer validates subject, active registry, eligible user
and matching unexpired session. App roles cannot execute it directly. The private
boolean wrapper owner_identity_matches and public invoker staffbook_is_owner_identity
reveal only a match. They deliberately do not classify sign-in methods. The separate
business_owner_id definer requires password_only before resolving the key. Policies,
business RPCs and triggers use only this stricter path. The identity check cannot
restrict direct Auth API calls outside StaffBook.

After rollout call staffbook_is_owner_identity() on the isolated recovery client
only after PKCE exchange, recovery event, verified recovery-only claims and matching
getUser identity. Require explicit true before updateUser. Deny mixed methods and all
errors, retain generic responses and sign out in finally. Never use the identity
RPC to authorize business data. Both checks are wired locally. No baseline fallback exists.

### Backup and attendance audit

Protect the administrative registry separately from business exports. Restore the
stable business key and its Auth foreign-key target before dependent data. Historical
changed_by remains the original actor. A privileged restore still fires the two
attendance triggers. Their explicit session checks reject a sessionless import even
for BYPASSRLS. Replaying attendance as the owner can create duplicate audit events
and rederive wages. Do not bypass checks with client flags or manufacture claims for
restoration. Block production until an independently approved isolated restore
procedure preserves original wages, references, event counts and actors, restores
all trigger states and passes reconciliation before reopening traffic.

## 22.6.5 execution sequence

1. **Baseline only, separately approved.** Select the existing development project
   in Supabase SQL Editor. Confirm the intended migration role and no pending editor
   transaction. Open a fresh query. Paste only the complete file
   `supabase/tests/owner_security_catalog.sql`, including BEGIN READ ONLY and
   ROLLBACK, and run once. Expect a successful transaction and, where notices are
   displayed, "Baseline catalog checks passed". The candidate notice on an allegedly
   untouched project is drift. Stop on any discrepancy. Roll back an aborted session.
   Do not run the migration, fixture or containment script as part of this step.
   Report only success or the sanitized failed check. Verify schema exposure,
   trigger definitions, full policy/ACL snapshot and overloads separately using
   the checklist. This script is an assertion set, not a backup or proof of every ACL.
2. Follow the rollback-only SQL Editor procedure below after evidence and approval.
3. Rehearse emergency containment separately inside the same candidate DDL
   transaction, substituting the body of `disable_owner_access.sql` without its
   BEGIN for COMMIT. Its default ROLLBACK removes all changes. For controlled
   post-deployment containment the script must run as registry owner in a fresh
   transaction. Only after specific incident approval replace its final ROLLBACK
   with COMMIT. Verify both booleans deny in a fresh previously authorized request
   and that business reads and writes remain denied. This is executable forward
   containment, not a schema downgrade. Apply the backup rules below.
4. During the approved release pause traffic, deploy and verify the database,
   reload the PostgREST schema cache if required, then enable the application
   integration in a coordinated release. Verify denied identities cannot loop
   between login and home. Test the real two-RPC matrix before reopening.
   On failure keep traffic paused and use approved containment. Never open access
   by skipping a failed RPC. The temporary recovery observer has been removed.

### Completed empty development rehearsal

The owner reports PostgreSQL 17.12 on Supabase Free, all eight business tables
empty, and accepted catalog and Auth evidence. For **one separately approved
rollback-only development rehearsal**, defer the full logical backup and isolated
restore exercise. Use the snapshot below and retain independent administrator
access and the original migration for comparison. Do not reapply it blindly.
The exception expires on any data, drift, uncontrolled writer or change of scope.

The snapshot cannot restore Auth accounts, sessions, managed settings or lost
data. Accidental commit, an interrupted session holding locks, unreviewed DDL hooks
or external effects can still cause downtime or require manual repair. A rollback
cannot retract external requests or reverse sequence advances. If the baseline
cannot be confirmed, keep traffic paused and obtain a reviewed recovery plan.

**Next read-only check, separately approved.** Pause writers, jobs and schema
changes. In a fresh private SQL Editor query on the verified development project
use the intended trusted direct administrator. Paste only
`supabase/tests/owner_rehearsal_snapshot.sql`. Select no text, disable the result
limit and run the whole file once. Save the complete ordered result privately as
CSV outside Git. Do not share definitions, identifiers, ACLs or raw errors.

- Require eight zero counts, 12 relations, 15 policies and 18 baseline functions.
  Compare definitions, column defaults, owners, grants, RLS, views and trigger
  bindings to the approved baseline. Null ACLs can imply default privileges.
  Retain the earlier effective privilege checks. Stop for missing/truncated
  output, errors, any nonzero count or drift.
- Review sequence defaults and identity columns, enabled DML and event triggers,
  review_calls, review_args and integration extensions. Trigger arguments are
  withheld. Inspect handlers privately, including indirect calls. Check dashboard
  webhooks, scheduled jobs and external consumers independently. Flags are leads,
  not proof of side effects or their absence. Stop on unresolved risks.
- If writers resume, repeat the snapshot under the final pause. Compare a fresh
  snapshot after rollback with the saved baseline before reopening access.
  Snapshot approval never authorizes the rehearsal.

### Mandatory backup and restoration before real data or production

Only the single empty development cutover below is exempt. Complete the verified
backup, reviewed inverse and isolated restoration exercise before any real data,
production use or subsequent permanent change.

1. Pause writers and jobs first. In Database > Backups confirm the latest usable
   restore point, scope, timestamp and independent restore operator. If unavailable,
   require a verified protected logical backup including the Auth dependencies
   and a tested compatible restore target. Stop if restoration cannot be demonstrated.
   Keep an encrypted off-project copy. A public-only export cannot restore Auth.
2. After administrative approval, use matching PostgreSQL tools on a trusted host.
   Use a private empty encrypted directory outside Git, with a preconfigured
   TLS-verified direct libpq service named staffbook_dev and protected credentials.
   Confirm its project first. Stop on errors, skipped data or unexpected warnings.

   ```powershell
   pg_dump -d 'service=staffbook_dev' -Fc -f baseline.dump
   if ($LASTEXITCODE) { throw 'Backup incomplete' }
   pg_restore --list baseline.dump > inventory.txt
   if ($LASTEXITCODE) { throw 'Archive unreadable' }
   pg_restore --schema-only --file=definitions.sql baseline.dump
   if ($LASTEXITCODE) { throw 'Definition export failed' }
   Get-FileHash baseline.dump,definitions.sql | Export-Csv hashes.csv -NoTypeInformation
   ```

3. Inspect inventory and definitions privately against the catalog checklist above.
   Preserve owners and grants. Confirm Auth coverage, role dependencies, eight
   table data entries, all function signatures, policies, triggers, defaults and
   views. Archive listing alone does not prove restorability. Require a reviewed
   inverse and isolated restore evidence preserving audit counts, actors and wages.
   Check enabled event triggers, DML triggers, webhooks, jobs and function bodies
   for external calls, independent connections or sequence use. Rollback cannot
   undo sent requests or sequence advances. Stop if side effects are possible.
4. Retain the passed baseline catalog result. With writers paused, capture private
   counts before and after using the same read-only query. Compare definitions
   after rollback via a fresh schema-only dump, accounting for dump metadata.

   ```sql
   SELECT (SELECT count(*) FROM public.owner_settings) AS settings,
          (SELECT count(*) FROM public.branches) AS branches,
          (SELECT count(*) FROM public.branches WHERE name LIKE 'SB-rehearsal-%') AS labels,
          (SELECT count(*) FROM public.employees) AS employees,
          (SELECT count(*) FROM public.employee_branch_history) AS branches_history,
          (SELECT count(*) FROM public.employee_wage_history) AS wages,
          (SELECT count(*) FROM public.attendance) AS attendance,
          (SELECT count(*) FROM public.salary_payments) AS payments,
          (SELECT count(*) FROM public.attendance_audit_log) AS audit;
   ```

### Rollback-only SQL Editor procedure

**Execution blocked pending administrative readiness and separate approval.**
The owner accepted the baseline catalog and section 16 evidence. Both preUpdate
and postUpdate verified fresh RECOVERY tokens, unchanged subject and session,
no mixed methods and no password match. Manual recovery succeeded. Neither
the migration nor the assembler activates the evidence setting automatically.

1. Complete the go/no-go checklist and the empty development snapshot above.
   Keep traffic and jobs paused. Outside that exception stop and reassess backup
   and restoration readiness. Rule out external hooks, sequence advances and other irreversible
   trigger effects. Confirm the private schema is absent and unexposed. Use the
   intended trusted direct login (session_user = current_user), able to SET ROLE
   authenticated and RESET ROLE. Confirm an existing eligible owner session with
   sufficient time left. Stop if any prerequisite is missing.
2. Independently confirm the existing account in Auth. From the repository root
   in a private PowerShell with clipboard history/sync disabled, run only after approval:

   ```powershell
   $sql = & .\supabase\tests\Prepare-OwnerRehearsal.ps1 -BindOwner
   if (!$sql -or $sql -match 'OWNER_MATCH|OWNER_NONCE|\bCOMMIT\b' -or !$sql.EndsWith('ROLLBACK;')) { throw 'Stop' }
   Set-Clipboard -Value $sql
   ```

   Enter the verified UUID at the masked prompt only. The one-use salted match
   selects exactly one record inside SQL. No UUID goes into query text. Treat the
   selector as private. Never share the query or save it in the repository.
3. Open one fresh private query in the development SQL Editor as that administrator.
   Paste once. Clear the clipboard with `Set-Clipboard -Value 'cleared'` and
   `Remove-Variable sql`. Verify one BEGIN, blocked evidence setting, strict owner
   selection, migration preflight and DDL, candidate catalog, policy assertions,
   fixture, positive, denial, disabled and restored blocks, final RESET ROLE,
   SET CONSTRAINTS ALL IMMEDIATE and ROLLBACK. No COMMIT. Stop on truncation,
   unexpected edits, editor splitting or unsupported transaction handling.
4. Only after both evidence acceptance and explicit rehearsal approval replace
   the single PENDING_EVIDENCE placeholder in this private copy with the approved
   literal described under Initial provisioning. Never edit the migration or
   remove its preflight. Deselect all text and Run the entire query once without
   a result limit. No separate statements, API requests or containment script.
5. Expect successful completion without data rows, and candidate notice if shown.
   On errors or timeouts stop. Roll back on the same connection if available.
   A new editor request may use another backend. Have the administrator verify
   transaction termination and release of locks, closing only a confirmed stranded
   rehearsal backend if required. Do not retry or apply an inverse blindly.
6. With traffic still paused, independently verify the baseline from a fresh
   connection using the read-only catalog file and snapshot comparison. Require
   absent private schema and both new RPCs absent, unchanged definitions, grants,
   counts and audit history, and no new rehearsal labels or fixture rows. Stop
   on drift, retain the snapshot and escalate for reviewed recovery. Remove the
   private query and report sanitized outcomes only. This rehearsal never
   authorizes deployment or tests live Auth or Data API behavior.
