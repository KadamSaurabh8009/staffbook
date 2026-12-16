# StaffBook — Project Progress & AI Handover

Last updated: 16 December 2026

## 1. Project overview

StaffBook is a simple, responsive, owner-only employee attendance and daily wage management application for Market N Basket Mart.

The application must work on desktop and mobile browsers using a single codebase.

The objective is to build a simple and practical application, not a complex enterprise HR management system.

## 2. Technical stack

- Next.js App Router
- TypeScript
- Tailwind CSS
- Supabase PostgreSQL
- Supabase Authentication
- GitHub for version control
- Vercel for deployment
- Windows development environment
- Google Antigravity as the development assistant

## 3. Project environment

Local workspace:

C:\Users\hp\Documents\staffbook

GitHub repository:

https://github.com/KadamSaurabh8009/staffbook.git

Git branch: main

Supabase project name: staffbook

Supabase region: Singapore

Supabase plan: Free

Business timezone: Asia/Kolkata

Currency: INR

Never request, expose or commit database passwords, API secrets or service-role credentials.

## 4. Source of truth

Read these files completely before implementing changes:

- PROJECT_SPEC.md — approved requirements and business rules.
- DATABASE_DESIGN.md — approved database architecture.
- AGENTS.md — repository-specific development instructions.
- PROJECT_PROGRESS.md — current implementation progress.
- supabase/migrations/20261209000100_initial_schema.sql — current database implementation.
- package.json — actual installed dependencies.

If these documents conflict, report the conflict before making changes.

Do not assume that planned dependencies are already installed.

## 5. Finalized business rules

1. Multiple branches under one owner.
2. Historical attendance can be edited and cleared.
3. Daily wage salary calculation.
4. Partial and full salary payments.
5. Calendar-month salary periods.
6. Branch switcher and All Branches reporting.
7. Archive employees instead of deleting them.
8. Unmarked attendance remains pending.
9. Full, Half and Absent attendance buttons, with Mark All Full.
10. Effective-dated wage history; no retroactive wage changes.
11. Dashboard salary reminders.
12. Cloud database and manual backup/export.
13. Owner-only application.
14. Email/password authentication.
15. English language.
16. Light and dark themes.
17. Monthly attendance matrix.

An employee belongs to exactly one branch at a time. Branch transfers must preserve historical attendance, wages and payment records.

Refer to the approved specification for detailed rules and edge cases.

## 6. Completed work

- Business requirements finalized.
- Application architecture finalized.
- Next.js project initialized.
- Local development server tested successfully.
- GitHub repository connected.
- Project specification created, reviewed and corrected.
- Database design created, reviewed and corrected.
- Specification and database design committed to GitHub.
- Supabase project created.
- PostgreSQL connectivity verified through SQL Editor.
- Initial database migration generated.
- Initial migration statically reviewed.
- Revised migration generated after correcting major review findings.
- Final pre-deployment database hardening completed on `supabase/migrations/20261209000100_initial_schema.sql` (including `NaN`/non-finite monetary rejection, `NUMERIC(12, 2)` aggregates, customized half-day wage preservation, `rpc_mark_all_full` `FOR SHARE` locking, and `rpc_upsert_attendance`).
- `DATABASE_TEST_PLAN.md` created and updated with manual SQL validation results.
- Initial database deployment completed manually through **Supabase SQL Editor** (not through Supabase CLI) in the Singapore region:
  - Migration first dry-run tested inside a transaction with `ROLLBACK`, then applied with `COMMIT`.
  - Verified all 8 domain tables, 12 business RPC functions, 4 reporting views (`security_invoker = true`), and RLS + `FORCE ROW LEVEL SECURITY` on all 8 tables.
  - Owner authentication account created manually (no credentials or UIDs stored in repository).
- Core manual SQL database tests passed inside `ROLLBACK` transactions:
  - Authenticated owner access, branch creation, employee creation, automatic odd-wage half-day calculation, and customized half-day wage preservation.
  - Full-day, half-day, and absent attendance marking; historical attendance correction and salary recalculation; attendance audit logging.
  - Monthly salary calculation, partial and full salary payments, duplicate payment prevention via `idempotency_key`, and payment voiding with preserved history.
  - Historical wage preservation after wage increment, branch transfer preserving historical attendance, and employee archiving + reactivation using the same employee identity.
  - Cross-owner read isolation (simulated authenticated identity) and `anon` role permission denial.

## 7. Database architecture

Eight approved domain tables:

- branches
- employees
- employee_branch_history
- employee_wage_history
- attendance
- salary_payments
- owner_settings
- attendance_audit_log

The deployed schema includes database constraints, indexes, triggers, 12 RPC functions (including `rpc_upsert_attendance` and `rpc_get_monthly_salary_summary`), 4 `security_invoker = true` reporting views, RLS (`ENABLE` + `FORCE`), and explicit column-level/table-level access permissions.

The migration was applied manually through the **Supabase SQL Editor** (not Supabase CLI). All manual test data ran inside `ROLLBACK` transactions, so no real employee data has been entered.

## 8. Current development stage

Initial database deployment, core manual SQL verification, and Next.js Supabase integration completed.

- Task 19 - Verified installed versions of `@supabase/supabase-js` 2.120.1 and `@supabase/ssr` 0.12.7 with Next.js 16.5.1.
- Task 20 - Verified both public variable formats in ignored `.env.local` and confirmed trackable `.env.example` contains both variable names. Live credentials were not tested.
- Task 21 - Added browser and request-scoped server clients in `src/lib/supabase/`, plus a `getClaims()` session refresh utility wired to `src/proxy.ts`. No login UI, redirects, or access enforcement yet.
- TypeScript, ESLint, and production build passed. Local matcher and simulated cookie refresh checks passed, including request forwarding, response cookies, and cache headers. Live session refresh remains unverified.

 **The application is not yet production-ready.**

### Validation summary & remaining pending work

- **Completed (Manual SQL Editor, `ROLLBACK` test transactions):** Deployment of all 8 tables, 12 RPCs, 4 views, RLS/`FORCE RLS`, and core functional + simulated cross-owner/`anon` checks (detailed in `DATABASE_TEST_PLAN.md`).
- **Pending before production readiness:**
  1. Actual Supabase Auth / PostgREST API authentication verification (real owner login, verifying `ENABLE_SIGNUP = false`, and live session refresh).
  2. Comprehensive negative/boundary tests (`NaN`/`Infinity`/`<= 0` rejections, retroactive/future-date rejections, column-level `UPDATE` restrictions, idempotency payload mismatch rejection, immutable payment trigger tests, branch deactivation guard, archived-gap attendance blocking).
  3. Concurrent database operations (`rpc_mark_all_full` vs transfer/archive, concurrent branch deactivation vs employee assignment, concurrent payment retries).
  4. Future-dated wage scheduling (`v_employees_current` isolation and Cases C/D) and mid-month transfer branch-reporting verification (`All Branches` vs single-branch non-double-counting, unmarked-only months, `v_pending_salary_reminders`).
  5. Backup (8-table JSON export / CSV export) and administrative restoration testing.
  6. Cleanup of CRLF/LF git working-tree status on `DATABASE_DESIGN.md` and reviewing whether minor `DATABASE_DESIGN.md` sync notes (`changed_by` nullability, `rpc_mark_all_full` `SECURITY DEFINER`, `rpc_upsert_attendance`) should be documented after approval.

## 9. Remaining development roadmap

- Verify Supabase Auth settings (`ENABLE_SIGNUP = false`) and test real owner authentication, session refresh, and PostgREST access when approved.
- Complete pending API auth, negative, concurrency, future-dated wage, and backup/restoration tests.
- Implement responsive application layout.
- Implement branch management.
- Implement employee management.
- Implement daily attendance.
- Implement monthly attendance matrix.
- Implement salary calculations and payment history.
- Implement dashboard and reports.
- Implement settings and backup/export.
- Final end-to-end testing and production deployment.

## 10. Development working style

The user prefers step-by-step development with one clearly defined task at a time.

- Do not implement multiple unrelated phases together.
- Keep the application simple.
- Follow the approved requirements.
- Do not redesign previously approved architecture unnecessarily.
- Do not introduce unapproved business rules.
- Do not install dependencies without approval.
- Do not execute remote migrations without approval.
- Do not commit or push without approval.
- Report changed files, actual test results and unresolved issues.
- Stop after completing each assigned task.

Update this progress document after each approved development milestone.