# StaffBook – Project Initialization and Master Specification

**Client / Initial Business:** Market N Basket Mart  
**Document Status:** Master Specification (Version 1 Baseline – Architecture Reviewed)  
**Target Stack:** Next.js (App Router), TypeScript, Tailwind CSS, Supabase (PostgreSQL & Auth), GitHub, Vercel  

---

## 1. Project Objective

StaffBook is a simple, fast, responsive employee attendance and salary management web application built for a business owner managing multiple branches (initially for the supermarket business **Market N Basket Mart**).

The application prioritizes:
- Ease of use for daily operations
- Accuracy in attendance tracking and salary calculations
- Maintainability and clean separation of concerns
- Security and data integrity
- Scalability across branches and historical periods without unnecessary enterprise-level complexity

---

## 2. Technology Stack & Existing Project Verification

- **Framework:** Next.js with App Router (`next` `16.5.1`, `react` `19.3.1`, `react-dom` `19.3.1` — **installed**)
- **Language:** TypeScript (`typescript` `^5` — **installed**; strict typing and `@/*` -> `./src/*` path alias enabled in `tsconfig.json`)
- **Styling:** Tailwind CSS v4 (`tailwindcss` `4.3.3`, `@tailwindcss/turbopack` `4.3.3` — **installed**; configured in `next.config.ts` and `src/app/globals.css`)
- **Linting & Type Definitions:** `eslint` `^10`, `eslint-config-next` `16.5.1`, `@types/node` `^20`, `@types/react` `^19`, `@types/react-dom` `^19` (**installed**)
- **Database & Auth (Target):** Supabase PostgreSQL & Supabase Auth (`@supabase/supabase-js`, `@supabase/ssr` — **planned, not yet installed**)
- **Automated Testing (Target):** Unit/integration test runner such as `vitest` (**planned, not yet installed**)
- **UI Icon / Utility Packages (Target):** Lightweight icon/helper packages such as `lucide-react` if needed during UI implementation (**planned, not yet installed**)
- **Version Control:** GitHub (`main` branch)
- **Deployment:** Vercel
- **Client Form Factor:** Responsive web application for desktop and mobile browsers
- **Future Enhancement:** Progressive Web App (PWA) support (deferred beyond initial build)

### 2.1 Dependency Status & Baseline Notes

- **Currently Installed (`package.json`):**
  - `dependencies`: `next` (`16.5.1`), `react` (`19.3.1`), `react-dom` (`19.3.1`)
  - `devDependencies`: `@tailwindcss/turbopack` (`4.3.3`), `@types/node` (`^20`), `@types/react` (`^19`), `@types/react-dom` (`^19`), `eslint` (`^10`), `eslint-config-next` (`16.5.1`), `tailwindcss` (`4.3.3`), `typescript` (`^5`)
- **Planned for Implementation (Not Yet Installed):**
  - `@supabase/supabase-js` and `@supabase/ssr` for Supabase database/RPC access and Next.js App Router cookie-based SSR authentication
  - An automated test runner (e.g., `vitest`) to cover salary calculation logic, attendance eligibility, wage changes, payment voiding, and branch transfer edge cases
  - Optional lightweight UI icon/styling utilities (e.g., `lucide-react`) as approved per module
- **Existing Project Baseline:**
  - Use the existing initialized Next.js `src/app/` project structure (`package-lock.json`, `next.config.ts`, `tsconfig.json`, `eslint.config.mjs`, `src/app/layout.tsx`, `src/app/page.tsx`, `src/app/globals.css`). Do not reinitialize the project.
  - Because `next` is `16.5.1` (with `cacheComponents: true` and `partialPrefetching: true` enabled in `next.config.ts`), follow `AGENTS.md` and verify Next.js 16 conventions in `node_modules/next/dist/docs/` before writing application code.

---

## 3. Finalized Business Rules

| ID | Rule Name | Specification |
| --- | --- | --- |
| **BR-01** | Multiple branches | Support multiple branches under a single owner account. Branches are deactivated rather than permanently deleted; deactivation is blocked while active employees remain assigned. |
| **BR-02** | Attendance editing | The owner can add, edit, or clear attendance for previous eligible dates, including previous months, even after an employee has been archived (for dates when they were employed). Salary calculations must update accordingly without altering existing payment transactions. |
| **BR-03** | Daily wage calculation | Employees are paid according to attendance:<br>- **Full day (`Full` / `F`):** Full-day wage<br>- **Half day (`Half` / `H`):** Configurable half-day wage (defaults to **50% of the full-day wage rounded to 2 decimal places**, e.g., `₹501` → `₹250.50`; customizable per employee and preserved unless explicitly changed)<br>- **Absent (`Absent` / `A`):** Zero wages<br>- **Unmarked:** Pending; not counted as absent or earned wages |
| **BR-04** | Partial salary payments | Support multiple payments against an employee's monthly salary, including advance payments. Each payment must include **amount**, **payment date**, and **optional note or transaction reference**. Payments are immutable after creation except for a controlled void workflow; incorrect entries are corrected by voiding the original and recording a new payment. |
| **BR-05** | Calendar month | Attendance and salary calculations follow the calendar month, from the first day to the last day of the month. Payments belong to an employee and the intended salary month, independently of the actual payment date (and independently of branch). |
| **BR-06** | Branch switcher | The owner can switch between individual branches and also select an **All Branches** option for combined reporting. |
| **BR-07** | Employee archiving | Employees who leave must be archived rather than permanently deleted. The archive date is the employee's **last eligible working date**. Historical attendance and salary records remain available. Support employee reactivation starting a new employment interval without overlapping prior intervals. |
| **BR-08** | Unmarked attendance | Unmarked attendance remains in a pending state (represented by no attendance record) until explicitly marked by the owner. Future dates and ineligible dates (before `joining_date` or during archived gaps) must **not** contribute to unmarked attendance counts. |
| **BR-09** | Attendance marking | Use simple **Full (F)**, **Half (H)**, and **Absent (A)** controls. Support clearing attendance and marking all eligible, unmarked employees as Full (**Mark All Full** must never overwrite existing `Half` or `Absent` marks). Disallow attendance before `joining_date`, during archived gaps, or on future dates (`> today` in `Asia/Kolkata`). Do not implement biometric attendance, GPS tracking, or check-in/check-out systems. |
| **BR-10** | Wage changes | Wage changes apply from today or a future effective date onwards (no retroactive wage revisions in Version 1). Historical attendance must use the wage applicable on the attendance date, even when historical attendance is edited later. Maintain contiguous, non-overlapping wage history. |
| **BR-11** | Salary reminders | Display pending salary reminders within the application dashboard for **previous completed calendar months** where the remaining payable balance is greater than zero (`> 0`). Reminders disappear automatically once settled (`balance <= 0`). No automatic external notifications in Version 1. |
| **BR-12** | Data backup | Use cloud database storage (Supabase PostgreSQL) and provide manual versioned JSON backup (all domain tables, excluding passwords/auth secrets/privileged keys) and CSV exports. A JSON import UI is not required in V1; document an administrative restoration procedure and verify Supabase plan backup/PITR features and costs before production deployment. |
| **BR-13** | Owner-only access | Only the business owner can access and manage the application. No employee or branch-manager accounts in Version 1. |
| **BR-14** | Authentication | Use Supabase Auth with email and password, administratively provisioned owner account, secure sessions, and password reset. Disable unrestricted public registration. |
| **BR-15** | Language | English only. |
| **BR-16** | Appearance | Support light and dark modes with persistent theme preferences. |
| **BR-17** | Monthly attendance sheet | Use a monthly attendance matrix. Employees appear in rows and valid dates of the selected month appear in columns. Each eligible attendance cell displays `Full`, `Half`, `Absent`, or `Unmarked` and supports editing (excluding future/ineligible dates). |

---

## 4. Employee and Branch Relationship

- An employee belongs to **exactly one active branch at a time** during active employment.
- Employees can be transferred between branches **without creating duplicate employee records**.
- In Version 1, branch transfers take effect on the **current `Asia/Kolkata` business date**, keeping the employee's current branch and effective-dated branch assignment history consistent.
- Transfers that would invalidate existing attendance are rejected unless handled by an explicit safe correction workflow.
- The system must maintain **branch assignment history** (`employee_branch_history`) and preserve all historical attendance and payment records across transfers.
- Archiving sets the archive date as the employee's **last eligible working date**; reactivation starts a new employment interval from the reactivation date, leaving any archived gap ineligible for attendance. Modifications to `joining_date` or `archive_date` that would invalidate existing attendance are rejected.

---

## 5. Main Application Modules

Main navigation consists of five top-level sections in the following order:

1. **Today**
2. **Sheet**
3. **Employees**
4. **Summary**
5. **Settings**

### 5.1 Today

Daily operational view for marking and reviewing attendance:
- Daily attendance view (restricted to `<= today` in `Asia/Kolkata`)
- Date selector and previous/next date navigation
- Employee list (filtered by active branch switcher selection and eligible on the selected date)
- **Full (F)**, **Half (H)**, and **Absent (A)** marking buttons (plus clearing attendance)
- Attendance summary counts (`Full`, `Half`, `Absent`, `Unmarked` — excluding ineligible/future dates)
- **Mark All Full** action for eligible, unmarked employees only (never overwrites existing `Full`, `Half`, or `Absent` marks)
- Pending salary reminders for previous completed calendar months with remaining payable `> 0`

### 5.2 Sheet

Monthly attendance matrix view:
- Monthly attendance grid with employees as rows and valid calendar dates of the selected month as columns
- Month selector
- Branch filtering (individual branch or All Branches, showing historical branch assignment per attendance date)
- Editable attendance cells displaying `Full`, `Half`, `Absent`, or `Unmarked` for eligible past/present dates (future and ineligible dates clearly disabled/excluded from unmarked counts)
- Per-employee attendance totals (`Full`, `Half`, `Absent`, `Unmarked`)
- Earned wage summary for the selected month

### 5.3 Employees

Employee directory and lifecycle management:
- Active employees list
- Archived employees list
- Search employees
- Add employee
- Edit employee (validating that `joining_date` changes do not invalidate existing attendance; preserving custom `half_day_wage` unless explicitly edited)
- Archive employee (last eligible working date) and reactivate archived employee (new employment interval)
- Transfer employee between branches (effective current `Asia/Kolkata` business date)
- Employee details and history (wage history, branch assignment history, attendance/payment context)

**Employee Fields:**
- **Full name** (required)
- **Phone number** (optional)
- **Joining date** (required)
- **Branch** (required)
- **Full-day wage** (required; `NUMERIC(10, 2)`)
- **Half-day wage** (required; `NUMERIC(10, 2)`, defaults to 50% of full-day wage rounded to 2 decimal places, customizable and preserved on unrelated edits)

### 5.4 Summary

Monthly payroll calculation, payment recording, and reporting:
- Monthly salary summary per employee (`All Branches` or single-branch filtering)
- Attendance breakdown counts (`Full`, `Half`, `Absent`, `Unmarked` across eligible dates)
- Financial totals:
  - Total earned wages (historical branch-accurate for single-branch reports; combined for All Branches)
  - Total paid (employee-wide monthly sum of non-voided payments)
  - Remaining balance / Advance or overpayment
  - Payment status (`No Wages`, `Unpaid`, `Partial`, `Paid`, `Advance / Overpaid`)
- Record payment (amount, payment date, intended salary month, optional note or transaction reference, with idempotency protection against duplicate submissions)
- Void payment (controlled void operation with required reason; voided entries remain visible in payment history and excluded from `Total Paid`)
- Payment history
- CSV export
- Print report

### 5.5 Settings

Owner configuration, branch setup, and data portability:
- Owner account details / password reset & update
- Branch management (create, rename, deactivate branches — deactivation blocked while active employees remain assigned; no permanent deletion)
- Light and dark appearance preference (persisted)
- Data export and backup (manual full JSON backup across all 8 tables excluding secrets, and CSV exports)
- Sign out

---

## 6. Salary Calculation & Reporting Rules

1. **Earned Wages:**
   - Calculated per attendance record using the employee's wage effective on that specific `attendance_date` (per **BR-10**), stored using exact `NUMERIC(10, 2)` arithmetic.
   - `Full` = effective `full_day_wage`
   - `Half` = effective `half_day_wage` (defaults to `ROUND(full_day_wage * 0.5, 2)`, e.g., `₹501` → `₹250.50`)
   - `Absent` = `0.00`
   - `Unmarked` = `0.00` (pending, not counted as absent or earned; future/ineligible dates are excluded from unmarked counts)
   - Monthly Earned Wages = sum of daily earned wages across all calendar days from the 1st to the last day of the selected month.
2. **Total Paid:**
   - Equals the sum of all **non-voided** (`is_voided = false`) payment transactions associated with the employee and target `salary_month`, regardless of `payment_date` (**BR-04**, **BR-05**).
   - Payments belong to an employee and salary month, not a branch.
3. **Remaining Balance & Payment Status:**
   - $\text{Balance} = \text{Total Earned Wages} - \text{Total Paid}$
   - Negative balance is displayed clearly as **Advance / Overpaid** rather than a negative pending salary.
   - Mutually exclusive payment status labels (for $\text{Earned} \ge 0, \text{Paid} \ge 0$):
     - **`No Wages`:** $\text{Earned} = 0 \text{ and } \text{Paid} = 0$
     - **`Unpaid`:** $\text{Earned} > 0 \text{ and } \text{Paid} = 0$
     - **`Partial`:** $\text{Earned} > 0 \text{ and } 0 < \text{Paid} < \text{Earned}$
     - **`Paid`:** $\text{Earned} > 0 \text{ and } \text{Paid} = \text{Earned}$
     - **`Advance / Overpaid`:** $\text{Paid} > \text{Earned}$
4. **Branch-Wise Salary Reporting Rules:**
   - **All Branches:** Calculates each employee's total monthly earned wages, total paid, and balance **exactly once** (no duplicate rows or double-counted payments).
   - **Single-Branch Report:** Displays **branch-specific earned wages** based on `attendance.branch_id` (the historical branch on each attendance date). For employees who transferred during the month, employee-wide monthly `Total Paid` and `Balance` are clearly distinguished from branch-specific earned wages and never presented as branch-specific liabilities or summed into duplicate branch payment aggregates.
5. **Post-Payment Attendance Edits:**
   - If attendance is added, edited, or cleared after payments are recorded, earned wages recalculate using the wage applicable on that date and update the balance without modifying payment history (**BR-02**).

---

## 7. UI and UX Requirements

- **Visual Direction:** Clean, modern, and minimal interface
- **Accent Color:** Coral or salmon accent color
- **Components:** Rounded cards and buttons, clear typography, consistent spacing
- **Navigation:**
  - Desktop: Sidebar navigation
  - Mobile: Mobile-friendly navigation
  - Navigation items: `Today`, `Sheet`, `Employees`, `Summary`, `Settings`
- **Responsiveness & Accessibility:**
  - Responsive layouts across desktop and mobile viewports
  - Fast, low-friction attendance marking
  - Accessible buttons, labels, keyboard focus, and forms
  - Consistent light and dark themes with persistent preference
- **Simplicity Guardrails:** Avoid unnecessary animations, complicated analytics dashboards, and excessive visual clutter.

---

## 8. Engineering Principles & Architecture Constraints

- **Single Codebase:** Maintain one monolithic Next.js application; avoid microservices and unnecessary abstractions.
- **Modularity & Typing:** Build reusable UI components, enforce strict TypeScript typing, and separate business logic (e.g., salary calculations, date utilities, validation) from UI components.
- **Validation & Data Integrity:** Validate all user inputs on client, server, and PostgreSQL boundaries; enforce relational integrity, composite owner-scoping foreign keys, and controlled RPC mutations so direct PostgREST calls cannot bypass business workflows.
- **Security:**
  - Enforce Supabase Row Level Security (RLS) on all domain tables, and enforce `security_invoker = true` on reporting views so views respect RLS.
  - Use `SECURITY DEFINER` only where strictly needed (controlled RPCs and audit triggers), always with `SET search_path = public, pg_temp`, explicit ownership validation, and restricted `EXECUTE` grants.
  - Never expose privileged Supabase service-role credentials or secrets to the browser.
  - Disable unrestricted public sign-ups in Supabase Auth.
- **Localization & Domain Standards:**
  - Currency: Indian Rupee (**INR**, `₹`), `NUMERIC(10, 2)`.
  - Business Timezone: **`Asia/Kolkata`** (all "today" date resolution, calendar month boundaries, and date-keyed attendance records must align to `Asia/Kolkata` business dates).
  - Historical Preservation: Never destructively overwrite wage history, branch transfer history, payment records, audit logs, or archived employee data.
- **Quality & Delivery Process:**
  - Write automated tests covering salary calculation logic, attendance eligibility, wage changes, payment voiding, and transfer edge cases.
  - Build one module at a time and verify each module before proceeding to the next.
  - Do not introduce features outside this approved specification without explicit approval.

---

## 9. Out of Scope for Version 1

The following features are explicitly excluded from Version 1:
- Employee login
- Branch manager login
- Biometric attendance
- GPS attendance
- Fixed monthly salary model
- Automated WhatsApp notifications
- Native Android and iOS applications
- Complex HR management
- Inventory management
- Retroactive wage revisions
- JSON import/restore UI
