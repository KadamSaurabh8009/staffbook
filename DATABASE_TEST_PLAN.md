# StaffBook – PostgreSQL & Supabase Database Test Plan

**Target Migration:** `supabase/migrations/20261209000100_initial_schema.sql`  
**Reference Specs:** `PROJECT_SPEC.md`, `DATABASE_DESIGN.md`  
**Deployment Method:** Executed manually via **Supabase SQL Editor** (not via Supabase CLI)  
**Overall Validation Status:** Core SQL checks, manual owner authentication and anonymous API read denials passed. Authenticated API integration and other production checks remain pending. See section 13.

---

## 1. Execution & Verification Summary

### 1.1 Deployment Verification (Completed Manually via Supabase SQL Editor)
- Supabase project created in the **Singapore** region.
- Initial SQL migration (`supabase/migrations/20261209000100_initial_schema.sql`) tested inside a transaction with `ROLLBACK`, then executed with `COMMIT` manually through the **Supabase SQL Editor** (not through Supabase CLI).
- Verified all **8 tables**, **12 business RPC functions**, and **4 reporting views**.
- Verified **RLS** (`ENABLE ROW LEVEL SECURITY`) and **`FORCE ROW LEVEL SECURITY`** on all 8 tables.
- Owner authentication account created manually (no credentials, passwords, UIDs, or API keys stored in repository docs).

### 1.2 Test Scope Rules
- All manual database tests performed so far ran in the Supabase SQL Editor using temporary test data inside transactions ending with `ROLLBACK`.
- **Authenticated PostgREST tests (section 13)**, **comprehensive negative/edge tests**, **concurrent database operations**, **future-dated wage scheduling**, and **backup/restoration testing** remain **Pending**.

---

## 2. Employee Management & Validation

| ID | Test Case | Steps / Input | Expected Result | Status |
| --- | --- | --- | --- | --- |
| **EMP-01** | Create employee with odd full-day wage default & auto half-day calc | Call `rpc_create_employee` with odd `full_day_wage` (e.g., `501.00`) and `p_half_day_wage = NULL`. | Creates 1 `employees` row (`active`), 1 `employee_branch_history` row (`initial`), and 1 `employee_wage_history` row with `half_day_wage = ROUND(full * 0.5, 2)`. | **Passed** *(Manual SQL, ROLLBACK)* |
| **EMP-02** | Create employee with custom half-day wage | Call `rpc_create_employee` with explicit custom `p_half_day_wage`. | Succeeds with the specified custom `half_day_wage`. | **Passed** *(Manual SQL, ROLLBACK)* |
| **EMP-03** | Reject `NaN` / `Infinity` / `-Infinity` / `<= 0` wages | Call `rpc_create_employee` and direct table inserts with `'NaN'::numeric`, `'Infinity'::numeric`, `0`, `-100`, or `half_day_wage > full_day_wage`. | Rejected with explicit validation error at both RPC and `CHECK` constraint boundaries. | **Pending** |
| **EMP-04** | Reject employee creation on inactive branch | Deactivate a branch, then call `rpc_create_employee` targeting that inactive branch. | Rejected (`Cannot assign a new employee to an inactive branch`). | **Pending** |
| **EMP-05** | Edit profile preserves custom half-day wage | Call `rpc_update_employee` to change name/phone while custom `half_day_wage` is active. | Profile updates; `employee_wage_history` remains untouched. | **Pending** |
| **EMP-06** | Move `joining_date` safely vs. conflict | (a) Move `joining_date` with no prior attendance.<br>(b) Attempt move past existing attendance.<br>(c) Attempt move after transfer/archive. | (a) Succeeds and shifts initial history `effective_from`.<br>(b) Rejected.<br>(c) Rejected. | **Pending** |

---

## 3. Attendance Marking, Editing & Permissions

| ID | Test Case | Steps / Input | Expected Result | Status |
| --- | --- | --- | --- | --- |
| **ATT-01** | Full-day, half-day, and absent attendance | Mark `full`, `half`, and `absent` attendance for eligible dates. | Succeeds; `branch_id` populated from `employee_branch_history`. | **Passed** *(Manual SQL, ROLLBACK)* |
| **ATT-02** | Atomic single-cell upsert via `rpc_upsert_attendance` | Call `rpc_upsert_attendance` to insert `'full'`, then update existing row to `'absent'`. | Inserts on first call, updates `status` on conflict without altering `id`, `attendance_date`, or `branch_id`. | **Pending** |
| **ATT-03** | Direct PostgREST multi-column `.upsert()` guard | Attempt `INSERT ... ON CONFLICT (employee_id, attendance_date) DO UPDATE SET` including `owner_id`, `employee_id`, `attendance_date`, `status` as `authenticated`. | Rejected (`permission denied for table attendance`) due to column-level `GRANT UPDATE (status)`. | **Pending** |
| **ATT-04** | Block reassigning `attendance_date` or `employee_id` on `UPDATE` | Attempt `UPDATE attendance SET attendance_date = ...` or `SET employee_id = ...`. | Rejected by `GRANT UPDATE (status)` and `trg_attendance_validate_and_enrich`. | **Pending** |
| **ATT-05** | Disallow future, pre-joining, and archived-gap dates | Attempt attendance on `today_kolkata + 1`, `joining_date - 1`, and archived gap dates. | All rejected by `trg_attendance_validate_and_enrich`. | **Pending** |
| **ATT-06** | Unmarked attendance exclusion rules | Verify pre-joining, archived-gap, and future dates are excluded from `unmarked_days` in `v_monthly_salary_summary`. | `unmarked_days` counts only unmarked eligible dates `<= today_kolkata`. | **Pending** |
| **ATT-07** | `Mark All Full` (`rpc_mark_all_full`) preserves existing marks | Call `rpc_mark_all_full` on a date with existing `half`, `absent`, and unmarked employees across branches. | Marks eligible unmarked employees in the target branch as `full` without overwriting existing `half`/`absent` marks. | **Pending** |
| **ATT-08** | Historical attendance correction & salary recalculation (BR-02) | Edit/correct attendance on an earlier eligible date and verify monthly salary totals recalculate. | Attendance updates and earned wages / remaining balance recalculate accurately without modifying `salary_payments`. *(Archived-employee historical edit boundary test remains Pending.)* | **Partially Tested** *(Core Historical Correction Passed via ROLLBACK; Archived Boundary Pending)* |

---

## 4. Attendance Audit Logging

| ID | Test Case | Steps / Input | Expected Result | Status |
| --- | --- | --- | --- | --- |
| **AUD-01** | Audit on insert, update, and clear | Insert, update, and clear attendance; inspect `attendance_audit_log`. | Logs `'insert'`, `'update'`, and `'clear'` events with status/branch/date transitions. | **Passed** *(Manual SQL, ROLLBACK)* |
| **AUD-02** | Audit records survive attendance deletion | Inspect `attendance_audit_log` after clearing an `attendance` row. | Audit rows remain intact (`attendance_id` has no cascading FK). | **Passed** *(Manual SQL, ROLLBACK)* |
| **AUD-03** | Client tampering & bypass prevention | As `authenticated`, attempt `SET staffbook.restoring = 'true'` or direct `INSERT`/`UPDATE`/`DELETE` on `attendance_audit_log`. | Bypass has no effect; direct writes fail with `permission denied`. | **Pending** |
| **AUD-04** | Non-JWT administrative edit attribution | As `postgres` (`auth.uid()` NULL), update an `attendance` row. | Audit row records `changed_by IS NULL` (never attributed to `owner_id`). | **Pending** |

---

## 5. Historical Wage Calculations & Wage Changes

| ID | Test Case | Steps / Input | Expected Result | Status |
| --- | --- | --- | --- | --- |
| **WAG-01** | Historical wage preservation after wage increment | Record attendance at initial wage, apply a wage increment, and verify historical attendance keeps the prior wage. | Historical dates retain the earlier `full_day_wage`/`half_day_wage` while dates from the new `effective_from` use the new wage. | **Passed** *(Manual SQL, ROLLBACK)* |
| **WAG-02** | Reject retroactive wage revision | Call `rpc_change_wage` with `p_effective_date < today_kolkata`. | Rejected (`Retroactive wage revisions are not allowed`). | **Pending** |
| **WAG-03** | Future-dated wage scheduling & current wage isolation | Schedule a wage change for `today_kolkata + N`; check `v_employees_current` and today's attendance calculation. | `v_employees_current` and today's attendance continue using today's active wage until `p_effective_date` arrives. | **Pending** |
| **WAG-04** | Preserve customized half-day wage on wage change | (a) Change `full_day_wage` with `p_half_day_wage = NULL` when custom `half_day_wage` exists.<br>(b) Lower `full_day_wage` below preserved custom `half_day_wage` with `p_half_day_wage = NULL`. | (a) Custom `half_day_wage` preserved.<br>(b) Negative guard rejects unless `p_half_day_wage` is explicitly provided. | **Partially Tested** *(Preservation Passed via ROLLBACK; Negative Guard Pending)* |
| **WAG-05** | Wage schedule cases A, B, C, D | Test same-day correction (Case A), future addition (Case B), updating exact future date (Case C), and intermediate date conflict (Case D). | Cases A, B, C succeed contiguously; Case D rejects intermediate conflict. | **Pending** |

---

## 6. Branch Transfers & Branch Deactivation

| ID | Test Case | Steps / Input | Expected Result | Status |
| --- | --- | --- | --- | --- |
| **TRN-01** | Branch transfer preserves historical attendance | Mark attendance at Branch A, call `rpc_transfer_employee` to Branch B, and verify prior attendance keeps Branch A. | Prior `attendance` rows retain `branch_id = Branch A`; `employees.branch_id` and new `employee_branch_history` row reflect Branch B. | **Passed** *(Manual SQL, ROLLBACK)* |
| **TRN-02** | Reject transfer if today's attendance already exists | Mark attendance on `today_kolkata`, attempt `rpc_transfer_employee`, then clear today's attendance and retry. | First attempt rejects; retry after clearing succeeds. | **Pending** |
| **TRN-03** | Same-day transfer correction (no attendance today) | Create employee joining `today_kolkata` at Branch A, then transfer to Branch B on `today_kolkata`. | Updates open `employee_branch_history` row in place without overlap. | **Pending** |
| **TRN-04** | Branch deactivation guard | Attempt `rpc_deactivate_branch` and direct `UPDATE branches SET is_active = false` while active employees remain; retry after emptying branch. | Direct `UPDATE` denied by `GRANT UPDATE (name)`; RPC rejects while active employees exist and succeeds once empty. | **Pending** |

---

## 7. Employee Archiving & Reactivation

| ID | Test Case | Steps / Input | Expected Result | Status |
| --- | --- | --- | --- | --- |
| **ARC-01** | Employee archiving & reactivation using same employee identity | Archive employee via `rpc_archive_employee`, then reactivate via `rpc_reactivate_employee`. | Same `employees.id` transitions `active -> archived -> active` with non-overlapping `employee_branch_history` intervals. | **Passed** *(Manual SQL, ROLLBACK)* |
| **ARC-02** | Reject archive if attendance exists after `archive_date` | Attendance exists on date D; call `rpc_archive_employee` with `p_archive_date < D`. | Rejected (`attendance records exist after that date`). | **Pending** |
| **ARC-03** | Negative archive/reactivation boundary checks | Attempt: (a) reactivation `<= archived_at`, (b) future reactivation `> today_kolkata`, (c) attendance during archived gap, (d) future `archive_date > today_kolkata`. | All rejected. | **Pending** |

---

## 8. Salary Payments, Idempotency & Voiding

| ID | Test Case | Steps / Input | Expected Result | Status |
| --- | --- | --- | --- | --- |
| **PAY-01** | Partial and full salary payments | Record partial payment, then remaining balance payment for a salary month. | Both non-voided payments sum into `total_paid`; balance reaches `0.00` (`Partial -> Paid`). *(Advance/overpaid edge test remains Pending.)* | **Partially Tested** *(Partial & Full Passed via ROLLBACK; Advance/Overpaid Pending)* |
| **PAY-02** | Reject `NaN`, `Infinity`, `<= 0`, or non-1st-of-month | Call `rpc_record_salary_payment` with `'NaN'::numeric`, `'Infinity'::numeric`, `0`, `-50`, or mid-month `salary_month`. | All rejected. | **Pending** |
| **PAY-03** | Idempotent retry vs. payload mismatch | (a) Repeat `rpc_record_salary_payment` with identical `idempotency_key` and payload.<br>(b) Repeat with same `idempotency_key` and different payload (e.g., different `amount`). | (a) Returns existing payment row without duplicate.<br>(b) Rejects payload mismatch. | **Partially Tested** *(Duplicate Retry Prevention Passed via ROLLBACK; Payload Mismatch Negative Test Pending)* |
| **PAY-04** | Controlled payment voiding & ledger immutability | (a) Void payment via `rpc_void_salary_payment` and check payment history & `total_paid`.<br>(b) Attempt empty void reason, re-voiding, or direct `UPDATE`/`DELETE` on `salary_payments`. | (a) Voided row retained in `salary_payments` and excluded from `total_paid`.<br>(b) Negative/immutability attempts rejected. | **Partially Tested** *(Voiding & History Preservation Passed via ROLLBACK; Negative & Trigger Immutability Tests Pending)* |

---

## 9. Monthly Salary Calculations & Reporting

| ID | Test Case | Steps / Input | Expected Result | Status |
| --- | --- | --- | --- | --- |
| **RPT-01** | Monthly salary calculation (core earned/paid/balance) | Mark attendance and record payments; query `v_monthly_salary_summary` / `rpc_get_monthly_salary_summary`. | Accurate `earned_wages`, `total_paid`, and `balance`/`remaining_payable`. *(Unmarked-only employee row inclusion remains Pending explicit test.)* | **Partially Tested** *(Core Monthly Calc Passed via ROLLBACK; Unmarked-Only Inclusion Pending)* |
| **RPT-02** | Mid-month transfer single-branch vs. All Branches reporting | Employee works in Branch A and Branch B in same month with a monthly payment; query `rpc_get_monthly_salary_summary` for `NULL`, Branch A, and Branch B. | `All Branches` counts employee once; single-branch reports isolate `branch_earned_wages` and never double-count `total_paid`. | **Pending** |
| **RPT-03** | Pending salary reminders (`v_pending_salary_reminders`) | Verify previous completed months with `remaining_payable > 0` appear and clear once paid (`<= 0`), while current month does not appear. | Matches BR-11 reminder behavior. | **Pending** |
| **RPT-04** | Archived employee historical reporting | Query `v_monthly_salary_summary` and `v_pending_salary_reminders` for archived employee with historical wages/balance. | Archived employee remains visible in historical reports. | **Pending** |
| **RPT-05** | Aggregate precision `> 99,999,999.99` (`NUMERIC(12, 2)`) | Sum monthly wages/payments exceeding `100,000,000.00`. | Returns exact `NUMERIC(12, 2)` totals without overflow. | **Pending** |

---

## 10. Concurrent Database Operations

| ID | Test Case | Steps / Input | Expected Result | Status |
| --- | --- | --- | --- | --- |
| **CNC-01** | Concurrent `rpc_mark_all_full` vs `rpc_transfer_employee` | Run overlapping transactions in both commit orders. | No cross-branch attendance leakage and zero deadlocks. | **Pending** |
| **CNC-02** | Concurrent `rpc_mark_all_full` vs `rpc_archive_employee` | Run overlapping transactions. | Either mark-first blocks archive or archive-first skips employee cleanly. | **Pending** |
| **CNC-03** | Concurrent `rpc_deactivate_branch` vs employee branch assignment | Run `rpc_deactivate_branch` concurrently with `rpc_create_employee` / `rpc_reactivate_employee` / `rpc_transfer_employee`. | Serializes via `branches` lock; never leaves an active employee on an inactive branch. | **Pending** |
| **CNC-04** | Concurrent duplicate `rpc_record_salary_payment` | Fire two concurrent calls with same `(owner_id, idempotency_key)`. | Exactly 1 row inserted; both receive same record. | **Pending** |

---

## 11. Cross-Owner Isolation & Unauthorized Access Prevention

| ID | Test Case | Steps / Input | Expected Result | Status |
| --- | --- | --- | --- | --- |
| **SEC-01** | Anonymous role (`anon`) permission verification | Verify `anon` table/view/function permissions. | `anon` has zero access and cannot read or mutate domain objects. | **Passed** *(Manual SQL, ROLLBACK)* |
| **SEC-02** | Cross-owner read isolation (simulated authenticated identity) | Simulate a second `authenticated` user (`auth.uid()`) in SQL and query domain tables/views. | Returns 0 rows across owner-scoped tables and `security_invoker` views. | **Passed** *(Manual SQL, ROLLBACK)* |
| **SEC-03** | Live Auth and PostgREST | See section 13 for test evidence and procedures. | Verify settings, owner access and anonymous denial. | **Partial** (owner Data API tests pending) |
| **SEC-04** | Cross-owner write, RPC & composite FK rejection tests | As Owner B, attempt RPC calls and forged `owner_id` inserts referencing Owner A's `branch_id`/`employee_id`/`payment_id`. | All rejected; 0 rows mutated. | **Pending** |
| **SEC-05** | Direct write denials on controlled tables | As `authenticated`, attempt direct `INSERT`/`UPDATE`/`DELETE` on `employees`, `employee_branch_history`, `employee_wage_history`, `salary_payments`, `attendance_audit_log`, and `DELETE` on `owner_settings`/`branches`. | All fail with `permission denied`. | **Pending** |
| **SEC-06** | Column-level privilege enforcement on `owner_settings` & `branches` | As `authenticated`, attempt `UPDATE branches SET is_active = false`, `UPDATE owner_settings SET currency = 'USD'`, or `INSERT` specifying `id`/`created_at`/`updated_at`. | All fail with `permission denied`. | **Pending** |

---

## 12. Backup, Export & Restoration Testing

| ID | Test Case | Steps / Input | Expected Result | Status |
| --- | --- | --- | --- | --- |
| **BKP-01** | Full 8-table versioned JSON export (BR-12) | Export all 8 tables (`owner_settings`, `branches`, `employees`, `employee_branch_history`, `employee_wage_history`, `attendance`, `salary_payments`, `attendance_audit_log`) excluding auth secrets. | Complete, consistent JSON snapshot with no credentials or service-role keys. | **Pending** |
| **BKP-02** | Administrative SQL restoration dry-run | Restore exported data into an isolated staging schema/project in strict FK order and verify row counts and salary totals. | Clean restore with zero constraint violations and matching payroll totals. | **Pending** |

## 13. Task 22.6 authentication and Data API checks (18 December 2026)

### Evidence and scope

| Check | Result | Evidence |
| --- | --- | --- |
| Owner authentication | Passed manually | Owner reports 9/9 route tests and 10/10 logout tests passed. Live password recovery, login, persistence on reload, redirects and device-specific logout worked without runtime errors. |
| Live Auth settings | Passed | Publishable key only, GET /auth/v1/settings returned 200. Email enabled, signup and anonymous sign-ins disabled. No signup attempt. |
| Anonymous Data API | Passed for 14 reads | No user session. GET with limit=0 on all eight domain tables and all four reporting views, plus GET of staffbook_today_kolkata and rpc_get_monthly_salary_summary (December 2026, limit=0). Every request returned 401 and PostgreSQL 42501. No business data retrieved. This tests grants, not authenticated cross-owner RLS. |
| Local regression | Passed with simulated Auth | Production HTTP requests verified protected home, POST logout, local scope, cookie expiry, failure redirect, anonymous routes and recovery denial. Mock SDK network responses verified refresh and cookie forwarding, no-store on refresh, OTP/recovery rejection, PKCE exchange, reset, sign-out and replay rejection. No live reset or logout initiated by these tests. |
| Static review and build | Passed checks with authorization findings below | TypeScript, ESLint and production build passed. No privileged key found in reviewed auth source or built browser chunks. The SDK checks a key prefix. Local environment file ignored and untracked. No shared server client, cached identity or sensitive application logging found in reviewed paths. Infrastructure logs were not audited. |

### Historical Task 22.6.2 Stage B evidence review (updated 24 December 2026)

The owner confirmed all eight workflows and observed all required stages. Shared output directly verified PASSWORD and protected-page access. The terminal was restarted and other detailed values are unavailable. No renewed or recovery method, mixed-method flag, sameToken, sameSession, session validity or logout flag is inferred. Temporary diagnostics were removed in 22.6.3. See section 14 before deployment.

### Authorization findings requiring review

- BR-13 is not independently enforced. The application validates password authentication, role, non-anonymous status and matching verified user ID, but has no designated owner check. The migration assumes administrative provisioning and disabled signup. Another valid password account could enter the app and create its own rows. This does not establish access to existing owner rows.
- RLS compares owner_id with auth.uid(). The reviewed policies and business RPC checks do not require a password sign-in or live session. The app isolates recovery in a separate request-scoped client, but a valid authenticated recovery token with the owner's subject may have owner API privileges. This is a source finding, not a live exploit result.
- Local logout clears cookies and requests revocation. [Supabase sign-out](https://supabase.com/docs/guides/auth/signout) allows issued access tokens to remain valid until expiry. A fresh signed-out request and immediate rejection of a previously issued token are distinct requirements.
- Before production, review explicit owner authorization and session-method checks across server guards, policies and privileged RPCs. Decide if immediate database revocation is required. No enforcement changes made.

### Pending live checks (development project only)

Use an approved temporary local test harness with the existing request-scoped client and publishable key. No harness is deployed. Sign in only through StaffBook. Never copy or log session material, identifiers or row contents. Report pass/fail and sanitized status only. Do not use SQL Editor as evidence of API authorization.

1. **Owner reads and RLS.** For the original equal-ID mapping only, verify the owner through requireUser(). Run the following read-only checks inside the authenticated server request. An empty successful response proves permission only. Without a known foreign fixture, zero foreign rows is inconclusive. SEC-02 remains SQL simulation only.

```ts
const user = await requireUser();
const db = await createClient();
for (const table of ["branches", "employees"]) {
  const own = await db.from(table).select("id,owner_id").limit(1);
  if (own.error || own.data.some(row => row.owner_id !== user.id)) {
    throw new Error("Owner read failed");
  }
  const foreign = await db.from(table).select("id", { head: true, count: "exact" })
    .neq("owner_id", user.id);
  if (foreign.error || foreign.count !== 0) throw new Error("Isolation check failed");
}
const report = await db.rpc("rpc_get_monthly_salary_summary",
  { p_salary_month: "2026-12-01" }, { get: true }).limit(0);
if (report.error) throw new Error("Report access failed");
```

2. **Token refresh.** Keep the owner signed in beyond the configured access-token lifetime. Repeat step 1. Verify a successful refresh in Auth events and unchanged identity in memory. Reload alone does not prove renewal.
3. **After logout.** Sign out in that browser. Verify Back and direct navigation require login. Repeat the anonymous branch read from a fresh client in that browser, expecting 401/42501. A guard redirect alone does not test PostgREST. Do not retain or replay real credentials.
4. **Recovery.** In a separate signed-out browser, initiate recovery through StaffBook. Before submission verify that / redirects to /login. The real recovery session exists only inside the reset action. An approved test-only server probe must use that same client after exchange and identity validation, before update, to attempt a zero-row branch read and read-only reporting RPC. Require business authorization false, no visible rows and explicit RPC denial. A zero-row request alone cannot prove RLS. Do not expose the session or change the password for this probe. Always sign out locally and clear temporary recovery state. Pending separate approval for this live recovery run.
5. **Cross-owner limits.** No additional accounts or real foreign IDs. Full two-account isolation remains untested. Do not create a second account to complete it.

### Branch write protocol (not run, approval required for test and cleanup)

- Separate HTTP calls commit independently. SQL Editor ROLLBACK cannot undo a Data API write. Branch DELETE is not granted to authenticated users. Do not start without explicit approval for fixture creation and exact cleanup by the development project administrator.
- Generate two unique names with a fresh UUID suffix, SB22-6-valid-<uuid> and SB22-6-forged-<uuid>. Confirm neither exists. Use the verified owner client only, never a privileged API key.
- POST /rest/v1/branches with Prefer: return=representation and only owner_id (verified user ID) and name (valid fixture). Require 201 and one matching row. Keep its ID in memory. GET by that ID and confirm owner and name. Never assign employees or modify existing rows.
- Repeat the insert once with the forged name and a fresh random UUID as owner_id. Expect 403/42501 from WITH CHECK. A foreign-key failure does not prove RLS. Stop on unexpected results, including timeout. Do not retry an ambiguous insert.
- Cleanup even on failure. The administrator must reconcile both exact names, expected owner IDs and returned IDs against the preflight, including any unexpected insert. In a new explicit SQL transaction lock only confirmed test rows, verify no references or unexpected changes, and delete only those fixtures by exact ID, owner and name. Verify affected count and absence before committing. Roll back on mismatch and escalate for review. Do not disable constraints or delete dependencies. Recheck absence after commit. Without approved cleanup, skip writes entirely.

## 14. Task 22.6.3 release gates (24 December 2026)

Local static comparison passed for policy inventory, view modes, original ACL statements, RPC and privileged trigger bodies outside authorization, and the unchanged initial migration. SQL syntax and runtime permissions have not been validated by PostgreSQL.

**Historical checkpoint. See section 16 for current evidence and remaining gates.** No migration, SQL tests or live Auth/API
tests were executed during preparation. No branch creation is approved.

### Mandatory before any migration execution

1. Under separate approval use a short-lived, server-only development observer with
   the existing scoped client. Inspect verified getClaims results only. Record
   classifications and boolean predicates only. Never persist raw tokens, keys,
   identifiers or claim payloads. Remove the observer and revalidate afterward.
2. Confirm password login and a genuine TOKEN_REFRESHED event, including the resulting
   method format, password-only decision, non-anonymous boolean, verified subject
   continuity, session ID validity and continuity, and updated expiry. An ordinary
   reload or a successful page render alone cannot prove renewal.
3. In a separate signed-out browser, the owner manually initiates PKCE recovery.
   Inspect verified claims immediately after exchange and after update before local
   sign-out. Record whether the SDK returned a new token, whether the same session
   remained, mixed-method detection and password-only denial at each point. Document
   absent or unchanged token outcomes explicitly. Never assume a recovery marker.
   Verify normal password re-login. Stop if recovery could satisfy the candidate
   predicate, the refreshed owner fails it, or evidence is incomplete.
4. Under separate administrative approval verify session ownership, expiry and
   revocation using boolean-only observations, and confirm the Auth schema and ACLs
   in the operations guide. A removed cookie does not establish session revocation.

### SQL rehearsal and post-deployment checks (all pending)

- Use [the single-transaction fixture](supabase/tests/owner_session_security.sql)
  as specified in [the runbook](supabase/OWNER_SECURITY.md). It simulates claims
  against an existing session without printing IDs, checks malformed and forged
  context, all eight tables, four views, 12 RPC denial paths, a disabled registry,
  ordinary password resolution and restricted registry grants. It ends in ROLLBACK.
  No simulated result establishes real JWT issuance. A random subject with an
  unmatched session is not a second real account. Re-run prior SQL functional tests
  only with valid session context. Preserve the unapproved branch-test restriction.
- After separate deployment approval verify the boolean RPC returns true for a live
  authorized owner, false for recovery and denied identities, and denies anonymous
  execution. Repeat the section 13 reads, reporting RPC, direct anonymous requests,
  real token renewal, logout and independent-device tests. Check recovery with an
  approved probe inside the actual isolated session, never by exporting credentials.
  Expect no visible table/view records and reporting RPC denial. Use a known existing
  owner row where available. Empty tables alone cannot prove isolation.
- Confirm cookie clearing separately from revocation. Verify fresh signed-out denial,
  the revoked session's absence and continued authorization in browser B. Recheck
  query plans with EXPLAIN on reads only and measure bulk trigger cost in an approved
  rollback rehearsal. Do not run EXPLAIN ANALYZE on production mutations.
- Require separate approval for any business mutation or new account. No production
  readiness sign-off until these checks and application cutover are complete.

## 15. Task 22.6.4A focused review (24 December 2026)

- Static checks passed for the 12 RPC guard placements and negative-call arities,
  both privileged attendance triggers, 15 policies, eight forced-RLS tables, four
  invoker views, positive/negative fixture coverage and rollback endings. TypeScript,
  lint and the production build passed. No SQL was executed or parsed by PostgreSQL.
  Both [catalog checks](supabase/tests/owner_security_catalog.sql) and
  [fixture tests](supabase/tests/owner_session_security.sql) remain unexecuted.
- Controlled local tests of the focused observer passed for disabled/default and
  production modes, refresh event filtering, listener release, malformed/unsupported
  methods, mixed methods, unchanged/changed recovery tokens and redaction. These were
  synthetic inputs with file output intercepted. Production client and server JS
  contained no focused output markers. General authentication tests were not repeated.
- All temporary observers retired. See section 16 for accepted recovery evidence.

## 16. Task 22.6.5 verified evidence and remaining sign-off

The following live results were supplied by the owner and corroborated by the
saved sanitized outputs. No live authentication was repeated during this review.

| Observation | Result |
| --- | --- |
| Controlled SDK renewal | originalVerified=true, renewedVerified=true. Original and renewed classifications PASSWORD, mixed=false, baseClaimsMatch=true and passwordClaimsMatch=true for both. newToken=true, laterIssue=true, laterExpiry=true, sameSession=true, sameSubject=true, localSignOutOk=true and passed=true. |
| Live recovery exchange | verified=true, classification=RECOVERY, mixed=false, sessionValidFormat=true, baseClaimsMatch=true, passwordClaimsMatch=false. |
| Immediately after manual password update | verified=true, classification=RECOVERY, mixed=false, passwordClaimsMatch=false, sameToken=true, sameSession=true, sameSubject=true. Owner confirmed successful recovery and subsequent ordinary password login. |

### Recovery refresh evidence accepted

The owner reported successful manual recovery and preserved three sanitized
evidence files privately in Documents. Both preUpdate and postUpdate returned
identical results on the combined live run.

- beforeClassification and classification were RECOVERY.
- beforeVerified, refreshAttempted, renewedVerified, passed, identityMatch,
  baseClaimsMatch, newToken, laterIssue, sameSession and sameSubject were true.
- beforeMixed, mixed and passwordClaimsMatch were false.

Both stages issued new recovery-only tokens. The earlier unchanged token after
update was a separate observation. The temporary probe and warning were removed.
This closes the refresh evidence gate for the observed flows. Automatic browser
renewal and the database authorization decisions remain separate. Reassess
session-origin enforcement if Auth behavior changes or recovery can elevate.

### Rehearsal accepted, live database acceptance pending

Owner reported successful read-only baseline catalog verification in the development
Supabase SQL Editor (Success. No rows returned). The rehearsed matrix requires both
RPCs true for the enabled password owner, both false for invalid identity/session
or disabled registry, and identity true with business false for recovery and mixed
methods. The latter must still fail the complete read/write/RPC matrix. Identity
alone is never permission to update a password or read data. Confirm the same
decisions through the real Data API after coordinated deployment. No persistent
branch creation is authorized.

The rollback-only matrix now attempts settings and direct attendance inserts
and updates under wrong-subject, unknown-session, recovery and mixed claims.
Inserts must fail with insufficient privilege, updates must affect zero rows.
After re-enable require unchanged settings, branch and attendance row fingerprints
and exactly two audit events attributed to the owner.

## 17. Task 22.6.8 — Development cutover acceptance

Owner reports successful complete rollback-only rehearsal with approved evidence
on PostgreSQL 17.12 Free, eight empty tables, reviewed event handlers and no
sequence-backed business columns. Pre/post snapshots each had 262 rows with
zero differences. Post-rollback catalog passed. These were simulated SQL claims.
Option B permits one empty development cutover without full logical backup or
isolated restore, accepting potential rebuild and account re-provisioning. Both
remain mandatory before real data or production. Deployment completed per section 18.

The development cutover and application checks passed. See section 18 for the final results.

## 18. Tasks 22.6.9 and 22.6.10 - Development verification complete (28 December 2026)

The owner confirmed successful development security migration deployment and post-deployment catalog verification. All five registry and authorization checks and all six application authorization tests passed. All eight business tables remained empty.

Owner-confirmed live API results

- Anonymous access passed all five denial checks covering both authorization RPCs, branches, the current employee view and the monthly salary report.
- Authorized owner access passed both authorization checks, reads of eight tables and four reporting views, the reporting RPC and local sign-out.
- Recovery session passed with identity=true, businessDenied=true, noVisibleRows=true, reportDenied=true, localSignOut=true and passed=true.

Temporary verification tools were removed in E:\Development\staffbook. These checks do not establish cross-owner isolation with populated data or retained-token rejection after logout. Verified backup and restore remain mandatory before real data or production.
