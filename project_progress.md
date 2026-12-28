# StaffBook — Project Progress & AI Handover

Last updated: 25 December 2026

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

E:\Development\staffbook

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
- Task 21 - Added browser and request-scoped server clients in `src/lib/supabase/`, plus a `getClaims()` session refresh utility wired to `src/proxy.ts`.
- TypeScript, ESLint, and production build passed. Local matcher and simulated cookie refresh checks passed, including request forwarding, response cookies, and cache headers. Live session refresh remains unverified.
- Task 22.1 - Owner-reported manual verification confirmed email authentication is enabled, public signup and anonymous sign-ins are disabled, and the owner account exists with a confirmed email.
- Task 22.2 - Added responsive `/login` with required email and password validation, password visibility control, duplicate submission prevention, friendly errors, and Supabase `signInWithPassword`. Success redirects to `/`.
- Automated checks passed for TypeScript, ESLint, and production build. Built markup checks confirmed required input types. Mocked submission checks covered loading, duplicate prevention, failure, retry, and redirect. Live login was subsequently verified manually.
- Task 22.2 - Desktop login UI verified manually by the owner.
- Task 22.5 - Password recovery implemented ahead of 22.3 and 22.4. Owner reports Supabase Site URL http://localhost:3001 and allowed redirects http://localhost:3001/auth/confirm and http://localhost:3001/reset-password. The request targets the fixed local callback. Update the trusted origin and allowlist before deployment.
- Request from /forgot-password using the default email template. Only the newest request in the same browser profile has the matching PKCE verifier. Dashboard requests do not initiate this browser flow and are unsupported. Built-in mail is rate-limited and restricted to organization team addresses.
- /auth/confirm redirects to /reset-password with a five-minute HttpOnly code cookie. Submission checks 12 characters and matching entries before exchanging the code. The server requires PASSWORD_RECOVERY and getUser(), updates the password, signs out locally and redirects to /login?reset=success. Recovery tokens stay in request memory. Request a fresh link after exchange failure or server password rejection.
- Automated checks passed for TypeScript, ESLint, production build and local HTTP rendering/invalid callbacks. Installed SDK with mocked Auth responses passed generic request failure, PKCE challenge, weak/mismatched passwords, invalid exchange, identity check, update, local logout, redirect and replay checks. No email sent or real account changed.
- Owner-confirmed manual results: router DNS caused the connectivity failure. Switching Windows to Google DNS restored Supabase access without SMTP or application changes. Recovery email received, password reset completed, and live owner login and redirect to / verified before Task 22.3.
- Task 22.3 - Proxy requires verified password claims by default for application routes. Login redirects active users to /. Recovery pages and callback remain public. Refresh cookies and cache headers are preserved. The root page independently calls requireUser() to verify claims and active identity. Use this helper in future protected pages and operations. RLS remains the database authorization boundary.
- Recovery request diagnostics are development-only with allowlisted codes and sanitized HTTP status. The public response remains generic.
- TypeScript, ESLint and production build passed. Local production HTTP checks passed for anonymous root and future-route redirects, login, recovery pages and callback after fixing relative proxy redirects. Mocked checks passed for authenticated redirects, revoked users, recovery isolation, missing password claims, server verification, cookie forwarding and diagnostic sanitization.
- Task 22.3 runtime fix - Reproduced the Next.js 16.5.1 unstable Date.now() error twice on authenticated / requests in development. Supabase getClaims() reads time in __loadSession and validateExp during prerendering. Added await io() from next/cache before authentication in requireUser() under the existing Suspense boundary. No authentication data cached. Cache Components and Partial Prefetching remain enabled.
- Validation passed: TypeScript, ESLint, production build, 12 development HTTP checks using local mock Auth (including repeated authenticated renders without the diagnostic, guest redirects and recovery isolation), and mocked PKCE reset, sign-out and replay checks.
- Task 22.3 approved. Owner confirmed all nine manual checks passed, including live login, persistence after refresh, both redirect directions and no remaining Date.now() or prerender errors.
- Task 22.4 - Added verified POST logout using the request-scoped Supabase client and local scope. The temporary home button disables while pending and rechecks restored history pages. Success replaces the history entry with /login. A failed revocation after cookie removal displays a warning on login.
- TypeScript, ESLint and production build passed. Production HTTP and headless Edge checks with synthetic sessions and mocked Auth confirmed local scope, one request on double-click, cookie deletion, Back and direct access protection, and the failed revocation warning. Mocked recovery exchange, update, sign-out and replay checks passed.
- Task 22.4 approved. Owner reports all 10 logout tests passed, including device-specific logout. All nine route tests remain approved. Live login, recovery, persistence and logout worked without unexpected runtime errors.
- Task 22.6 - Partial integration verification on 18 December. Live development settings matched expected email and signup restrictions. Publishable-key-only reads of eight tables, four views and two reporting functions all returned HTTP 401 / PostgreSQL 42501. No live data writes or account changes.
- Task 22.6.2 Stage A - Temporary development diagnostics implemented on 22 December and removed on 24 December.
- Stage A checks passed: TypeScript, ESLint, production build with opt-in set, browser/server output marker scan, default-off and production silence. Synthetic tests covered missing/malformed/unknown/mixed methods, changed and unchanged tokens, verification failure, listener cleanup and diagnostic failure isolation. Mocked Auth passed route, expiry refresh, cookie propagation, local logout and PKCE recovery regression tests.
- Task 22.6.2 Stage B - Owner confirmed all eight workflows and observing every required stage. Shared evidence verified PASSWORD and protected access. Initial output was lost. Subsequent evidence is recorded under Task 22.6.5.
- Task 22.6.3 (24 December) - Removed temporary probes, restored sanitized request diagnostics and tightened password-only method validation. Preserved request-time io(), Cache Components and Partial Prefetching.
- Task 22.6.4A (24 December) - Prepared owner/privilege preflight checks, guarded candidate migration, rollback-only positive business fixtures and denial tests, plus recovery identity proposal and restoration requirements. No SQL executed or deployment approved.
- Task 22.6.4B (25 December) - Prepared scripts/verify-renewal.mjs for a user-run, isolated SDK renewal check. Syntax, targeted lint and eight mocked cases passed. No live sign-in or renewal executed. Controlled SDK results cannot establish automatic browser/proxy renewal. Recovery diagnostics unchanged.
- Task 22.6.5 final evidence - Owner confirmed the baseline catalog passed and manual recovery succeeded. Both preUpdate and postUpdate passed with verified new, later-issued RECOVERY tokens, matching identity, subject, session and base claims. No mixed methods or password match. Evidence accepted, three sanitized files preserved privately by owner in Documents. See DATABASE_TEST_PLAN.md section 16.
- Removed temporary diagnostics, flag, forced refreshes and warning. Extended rollback-only direct settings and attendance denials, unchanged-row and audit checks. TypeScript, ESLint, production build and static SQL checks passed. Offline assembler retains a blocked evidence setting, one BEGIN and final ROLLBACK with no COMMIT.
- Task 22.6.8 - Owner reports successful full rollback rehearsal with approved evidence on PostgreSQL 17.12 Free. Eight empty tables, event handlers reviewed, no sequence-backed business columns. Snapshots 262 rows each, zero differences, post-rollback catalog passed. Option B accepted for one empty development cutover without full logical backup or isolated restore. Rebuild and owner re-provisioning risk accepted. Verified backup and restore mandatory before real data or production.
- Task 22.6.8 integration - Strict business authorization for login, proxy and protected pages, identity-only authorization for verified recovery and logout access on denial. TypeScript, ESLint, production build, 19 mocked paths and both offline template checks passed.
- Task 22.6.9 - Owner confirmed successful development deployment, post-deployment catalog pass, all five registry and authorization existence checks true, eight empty business tables and all six live application authorization tests passed without runtime errors. Prepared isolated SDK and development-only recovery checks. Node syntax, TypeScript, ESLint, production build and 17 mocked cases passed. No live calls or SQL by agent. See DATABASE_TEST_PLAN.md section 18.
- Task 22.6.5 (25 December) - Owner-supplied live evidence confirmed. Controlled SDK originalVerified, renewedVerified, baseClaimsMatch and passwordClaimsMatch true for PASSWORD, mixed false. newToken, laterIssue, laterExpiry, sameSession, sameSubject, localSignOutOk and passed true. This does not prove automatic proxy refresh.
- Earlier recovery exchange verified RECOVERY, mixed false, sessionValidFormat and baseClaimsMatch true, passwordClaimsMatch false. Immediately after manual password update verified RECOVERY, mixed false, passwordClaimsMatch false, sameToken, sameSession and sameSubject true. Normal login succeeded.
- Both authorization RPCs are deployed in development per owner. Retain the containment procedure in supabase/OWNER_SECURITY.md.
- Local TypeScript, ESLint and production build passed. Mocked Auth checks passed for malformed/mixed methods, guarded routes, refresh, cookie propagation, local logout and PKCE recovery. Static comparison confirmed 15 policies, four invoker views, preserved baseline grants and unchanged function bodies outside the 12 RPC and two trigger authorization changes. No new live Auth or API testing.
- TypeScript, ESLint, production build and local simulated Auth tests passed for routing, logout, cookie removal, failure handling, refresh, recovery isolation and PKCE reset. No privileged credentials, cached identities or sensitive application logs found in reviewed auth paths.
- Task 22.6.10 (28 December 2026) - Development authentication and security milestone complete. The owner confirmed successful development security migration deployment and post-deployment catalog verification. All five registry and authorization checks and all six application authorization tests passed. All eight business tables remained empty. The owner confirmed all five anonymous denials, owner access to eight tables, four reporting views and the reporting RPC, and successful local sign-out. Recovery identity passed, business and report access were denied, no rows were visible and local sign-out passed. See DATABASE_TEST_PLAN.md section 18.
- Removed the temporary CLI, recovery probe, flag and verification UI. ESLint and the production build passed. Standalone TypeScript passed after the build generated missing route types. Installation peer warnings did not recur during lint. No live tests repeated.
- Pending checks include authenticated cross-owner isolation, owner-ID rejection, branch creation and retrieval, automatic browser renewal, retained-token behavior after logout, expired or reused links and mobile flows.

- Task 23.2 (28 December 2026) - Added semantic light/dark tokens, shared original StaffBook logo and keyboard-accessible theme toggle on authentication pages. CSS follows system appearance until an explicit light or dark choice is saved in localStorage (staffbook-theme). Root initialization applies that choice before hydration. No authentication or security configuration changes.
- TypeScript, ESLint and production build passed. Headless Edge on the locally served production forgot-password HTML at 320px verified system changes, Tab focus, Enter and Space activation, reload persistence and explicit override with no observed runtime errors. Sampled text contrast exceeded 6:1 and focus contrast exceeded 6:1. Physical-device and screen reader review remain manual.
- Task 23.3 - Moved Today (/) into the protected route group alongside /sheet, /employees, /summary and /settings. Added a shared shell with one navigation definition, existing logo, theme toggle and secure logout. Layout and each page independently call requireUser() under Suspense. Authentication pages remain separate. Module content is placeholder-only.
- TypeScript, ESLint and production build passed. Offline checks with mocked Supabase responses verified the layout, all five pages, Proxy redirects and authentication route handling for owner, anonymous, recovery, mixed-method, denied and authorization error scenarios. Browser navigation and logout/Back checks remain manual. Responsive sidebar, mobile navigation and header styling follow in Task 23.4.
- Task 23.3.1 - Reproduced the uncached requireUser() insight on each page in Next.js development. The shared layout boundary did not cover sibling transitions. Added segment loading.tsx boundaries with a shared status fallback and a non-sensitive layout fallback. Request-time checks remain unchanged.
- Headless Edge with a loopback Supabase fixture passed all 20 directed client-side transitions with no observed insights or runtime errors. Loading UI appeared on all five destinations. Six offline authorization scenarios, TypeScript, ESLint and production build passed. Local reproduction showed one insight per route. Confirm both entries from the original browser session are clear manually.

- Task 23.4 - Added shared responsive navigation (240px sidebar at 1024px and above, fixed bottom bar below), active section links, skip link, safe-area padding and header with existing branding, theme toggle and logout. No auth changes.
- TypeScript, ESLint, production build, six mocked authorization scenarios and 15 pathname checks passed. Edge on the development server with a local fixture passed layout checks at 320, 375, 768, 1024 and 1440px in both themes. Verified link activation on desktop and mobile, keyboard focus and long-content clearance. The floating Next.js development badge can cover Today on mobile. Move it in DevTools for visual review. Physical safe-area and screen reader checks remain manual.

- Task 23.5 - Added a disabled Branch selector marked "Not available yet", compact theme control and Owner disclosure with Settings and the existing mounted logout component. Mobile uses a second row for Branch. No business reads or authentication changes.
- Headless Edge with a local Supabase fixture passed both themes at 320, 375, 768, 1024 and 1440px, keyboard and outside dismissal, focus restoration, Settings navigation, theme switching and local sign-out redirect. Six simulated authorization scenarios, TypeScript, ESLint and production build passed. Screen reader and physical device checks remain manual.

- Task 23.6 - Added reusable PageHeader and EmptyState components to all five protected pages. Placeholders describe unavailable features without asserting database contents. Removed the shared content width cap and styled both loading messages without changing authorization or Suspense boundaries.
- TypeScript, ESLint, production build and six offline authorization scenarios passed. Edge with a local fixture verified all five pages at 320, 375, 768, 1024 and 1440px in both themes, one visible page heading per route, active navigation, content clearance and skip-link focus. At 1920px the content card had 1614px of inner width. Physical device and screen reader review remain manual.

### Task 23.8 - Application shell complete

All Task 23 implementation subtasks are approved. The owner passed all 10 manual acceptance checks on the local production build.

1. Unauthenticated access redirected to login.
2. Owner login opened Today.
3. All five navigation destinations worked.
4. Active navigation highlighted the correct destination.
5. Refreshing a protected page preserved authentication.
6. Light and dark themes worked and persisted.
7. The Owner menu opened, closed and navigated to Settings.
8. Desktop and mobile headers were visually consistent.
9. Mobile bottom navigation was accessible.
10. Logout succeeded and protected pages required login again.

These owner results are separate from the earlier automated browser checks with local fixtures and simulated authorization scenarios. The five modules still show placeholders. The branch selector remains disabled pending Task 24.

 **The application is not yet production-ready.**

### Validation summary & remaining pending work

- **Completed (Manual SQL Editor, `ROLLBACK` test transactions):** Deployment of all 8 tables, 12 RPCs, 4 views, RLS/`FORCE RLS`, and core functional + simulated cross-owner/`anon` checks (detailed in `DATABASE_TEST_PLAN.md`).
- **Pending before production readiness:**
  1. Verify automatic browser renewal and residual token access after logout.
  2. Comprehensive negative/boundary tests (`NaN`/`Infinity`/`<= 0` rejections, retroactive/future-date rejections, column-level `UPDATE` restrictions, idempotency payload mismatch rejection, immutable payment trigger tests, branch deactivation guard, archived-gap attendance blocking).
  3. Concurrent database operations (`rpc_mark_all_full` vs transfer/archive, concurrent branch deactivation vs employee assignment, concurrent payment retries).
  4. Future-dated wage scheduling (`v_employees_current` isolation and Cases C/D) and mid-month transfer branch-reporting verification (`All Branches` vs single-branch non-double-counting, unmarked-only months, `v_pending_salary_reminders`).
  5. Backup (8-table JSON export / CSV export) and administrative restoration testing.
  6. Cleanup of CRLF/LF git working-tree status on `DATABASE_DESIGN.md` and reviewing whether minor `DATABASE_DESIGN.md` sync notes (`changed_by` nullability, `rpc_mark_all_full` `SECURITY DEFINER`, `rpc_upsert_attendance`) should be documented after approval.

## 9. Remaining development roadmap

- Complete remaining session, isolation, negative, concurrency, future-dated wage, and backup/restoration tests.
- Next milestone: Task 24 — Branch Management.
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
