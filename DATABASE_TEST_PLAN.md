# StaffBook – PostgreSQL & Supabase Database Test Plan

**Target Migration:** `supabase/migrations/20261209000100_initial_schema.sql`  
**Reference Specs:** `PROJECT_SPEC.md`, `DATABASE_DESIGN.md`  
**Deployment Method:** Executed manually via **Supabase SQL Editor** (not via Supabase CLI)  
**Overall Validation Status:** Initial manual SQL deployment and core happy-path/isolation verification completed inside `ROLLBACK` transactions; comprehensive negative tests, concurrency tests, future-dated wage scheduling, actual API authentication, and backup/restoration tests remain **Pending**. Not yet production-ready.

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
- **Actual Supabase Auth API / PostgREST end-to-end testing** (real JWT login, public sign-up disabled verification, Next.js client calls), **comprehensive negative/edge tests**, **concurrent database operations**, **future-dated wage scheduling**, and **backup/restoration testing** remain **Pending**.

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
| **SEC-03** | Actual Supabase Auth API / PostgREST end-to-end auth | Authenticate real owner via Supabase Auth API, verify `ENABLE_SIGNUP = false`, test unauthenticated API calls and real JWT RPC calls. | Owner JWT succeeds; unauthenticated/signup attempts fail. | **Pending** |
| **SEC-04** | Cross-owner write, RPC & composite FK rejection tests | As Owner B, attempt RPC calls and forged `owner_id` inserts referencing Owner A's `branch_id`/`employee_id`/`payment_id`. | All rejected; 0 rows mutated. | **Pending** |
| **SEC-05** | Direct write denials on controlled tables | As `authenticated`, attempt direct `INSERT`/`UPDATE`/`DELETE` on `employees`, `employee_branch_history`, `employee_wage_history`, `salary_payments`, `attendance_audit_log`, and `DELETE` on `owner_settings`/`branches`. | All fail with `permission denied`. | **Pending** |
| **SEC-06** | Column-level privilege enforcement on `owner_settings` & `branches` | As `authenticated`, attempt `UPDATE branches SET is_active = false`, `UPDATE owner_settings SET currency = 'USD'`, or `INSERT` specifying `id`/`created_at`/`updated_at`. | All fail with `permission denied`. | **Pending** |

---

## 12. Backup, Export & Restoration Testing

| ID | Test Case | Steps / Input | Expected Result | Status |
| --- | --- | --- | --- | --- |
| **BKP-01** | Full 8-table versioned JSON export (BR-12) | Export all 8 tables (`owner_settings`, `branches`, `employees`, `employee_branch_history`, `employee_wage_history`, `attendance`, `salary_payments`, `attendance_audit_log`) excluding auth secrets. | Complete, consistent JSON snapshot with no credentials or service-role keys. | **Pending** |
| **BKP-02** | Administrative SQL restoration dry-run | Restore exported data into an isolated staging schema/project in strict FK order and verify row counts and salary totals. | Clean restore with zero constraint violations and matching payroll totals. | **Pending** |
