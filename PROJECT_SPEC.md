# StaffBook – Project Initialization and Master Specification

**Client / Initial Business:** Market N Basket Mart  
**Document Status:** Master Specification (Version 1 Baseline)  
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

## 2. Technology Stack & Existing Setup

- **Framework:** Next.js with App Router
- **Language:** TypeScript (strict typing)
- **Styling:** Tailwind CSS
- **Database:** Supabase PostgreSQL
- **Authentication:** Supabase Auth
- **Version Control:** GitHub
- **Deployment:** Vercel
- **Client Form Factor:** Responsive web application for desktop and mobile browsers
- **Future Enhancement:** Progressive Web App (PWA) support (deferred beyond initial build)

> **Initialization Constraint:** Use the existing initialized Next.js project setup (`next`, `react`, `typescript`, `tailwindcss`, `@supabase/supabase-js` already present in `package.json`). Do not reinitialize the project.

---

## 3. Finalized Business Rules

| ID | Rule Name | Specification |
| --- | --- | --- |
| **BR-01** | Multiple branches | Support multiple branches under a single owner account. |
| **BR-02** | Attendance editing | The owner can add, edit, or clear attendance for previous dates, including previous months. Salary calculations must update accordingly without altering existing payment transactions. |
| **BR-03** | Daily wage calculation | Employees are paid according to attendance:<br>- **Full day (`Full` / `F`):** Full-day wage<br>- **Half day (`Half` / `H`):** Configurable half-day wage (default is 50% of the full-day wage, customizable per employee)<br>- **Absent (`Absent` / `A`):** Zero wages<br>- **Unmarked:** Pending; not counted as absent or earned wages |
| **BR-04** | Partial salary payments | Support multiple payments against an employee's monthly salary, including advance payments. Each payment must include **amount**, **payment date**, and **optional note or transaction reference**. Preserve full payment history. |
| **BR-05** | Calendar month | Attendance and salary calculations follow the calendar month, from the first day to the last day of the month. Payments must be associated with the intended salary month, independently of the actual payment date. |
| **BR-06** | Branch switcher | The owner can switch between individual branches and also select an **All Branches** option for combined reporting. |
| **BR-07** | Employee archiving | Employees who leave must be archived rather than permanently deleted. Historical attendance and salary records must remain available. Support employee reactivation. |
| **BR-08** | Unmarked attendance | Unmarked attendance remains in a pending state until explicitly marked by the owner. |
| **BR-09** | Attendance marking | Use simple **Full (F)**, **Half (H)**, and **Absent (A)** controls. Support clearing attendance and marking all eligible employees as Full. Do not implement biometric attendance, GPS tracking, or check-in/check-out systems. |
| **BR-10** | Wage changes | Wage changes apply from their effective date onwards. Historical attendance must use the wage applicable on the attendance date, even when historical attendance is edited later. Maintain wage history. |
| **BR-11** | Salary reminders | Display pending salary reminders within the application dashboard. No automatic external notifications in Version 1. |
| **BR-12** | Data backup | Use cloud database storage (Supabase PostgreSQL) and provide manual JSON backup and CSV exports. Configure appropriate database backups and restoration procedures before production use. |
| **BR-13** | Owner-only access | Only the business owner can access and manage the application. No employee or branch-manager accounts in Version 1. |
| **BR-14** | Authentication | Use Supabase Auth with email and password, secure sessions, and password reset. Do not enable unrestricted public registration. |
| **BR-15** | Language | English only. |
| **BR-16** | Appearance | Support light and dark modes with persistent theme preferences. |
| **BR-17** | Monthly attendance sheet | Use a monthly attendance matrix. Employees appear in rows and valid dates of the selected month appear in columns. Each attendance cell displays `Full`, `Half`, `Absent`, or `Unmarked` and supports editing. |

---

## 4. Employee and Branch Relationship

- An employee belongs to **exactly one active branch at a time**.
- Employees can be transferred between branches **without creating duplicate employee records**.
- The system must maintain **branch assignment history** and preserve all historical attendance and payment records across transfers.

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
- Daily attendance view
- Date selector
- Previous and next date navigation
- Employee list (filtered by active branch switcher selection)
- **Full (F)**, **Half (H)**, and **Absent (A)** marking buttons (plus clearing attendance)
- Attendance summary counts (Full, Half, Absent, Unmarked)
- **Mark All Full** action for eligible employees
- Pending salary reminders displayed on the dashboard

### 5.2 Sheet

Monthly attendance matrix view:
- Monthly attendance grid with employees as rows and valid calendar dates of the selected month as columns
- Month selector
- Branch filtering (individual branch or All Branches)
- Editable attendance cells displaying `Full`, `Half`, `Absent`, or `Unmarked`
- Per-employee attendance totals (Full, Half, Absent, Unmarked)
- Earned wage summary for the selected month

### 5.3 Employees

Employee directory and lifecycle management:
- Active employees list
- Archived employees list
- Search employees
- Add employee
- Edit employee
- Archive employee and reactivate archived employee
- Transfer employee between branches
- Employee details and history (wage history, branch assignment history, attendance/payment context)

**Employee Fields:**
- **Full name** (required)
- **Phone number** (optional)
- **Joining date** (required)
- **Branch** (required)
- **Full-day wage** (required)
- **Half-day wage** (required; defaults to 50% of full-day wage, customizable)

### 5.4 Summary

Monthly payroll calculation, payment recording, and reporting:
- Monthly salary summary per employee (with branch filtering / All Branches support)
- Attendance breakdown counts:
  - Full-day count
  - Half-day count
  - Absent count
  - Unmarked count
- Financial totals:
  - Total earned wages
  - Total paid
  - Remaining balance
  - Payment status
- Record payment (amount, payment date, intended salary month, optional note or transaction reference)
- Payment history
- CSV export
- Print report

### 5.5 Settings

Owner configuration, branch setup, and data portability:
- Owner account details / security settings
- Branch management (create, view, update branches)
- Light and dark appearance preference (persisted)
- Data export and backup (manual JSON backup and CSV export controls)
- Sign out

---

## 6. Salary Calculation Rules

1. **Earned Wages:**
   - Calculated per attendance record using the employee's wage effective on that specific `attendance_date` (per **BR-10**).
   - `Full` = effective `full_day_wage`
   - `Half` = effective `half_day_wage`
   - `Absent` = `0`
   - `Unmarked` = `0` (pending, not counted as absent or earned)
   - Monthly Earned Wages = sum of daily earned wages across all calendar days from the 1st to the last day of the selected month.
2. **Total Paid:**
   - Equals the sum of all recorded payment transactions associated with the target salary month (`salary_month`), regardless of the actual `payment_date` (**BR-04**, **BR-05**).
3. **Remaining Balance:**
   - $\text{Balance} = \text{Total Earned Wages} - \text{Total Paid}$
   - Positive balance indicates salary remaining to be paid.
   - **Negative balance:** Must be handled and clearly represented as an **advance or overpayment** amount rather than displayed as a negative pending salary.
4. **Post-Payment Attendance Edits:**
   - If attendance for a date is added, edited, or cleared after payments have already been recorded, earned wages must recalculate using the wage applicable on that date.
   - The resulting difference in balance (remaining payable or overpayment/advance) must be reflected cleanly without silently altering or deleting existing payment history records (**BR-02**).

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
- **Validation & Data Integrity:** Validate all user inputs on client and server/database boundaries; enforce relational integrity and owner-scoping constraints in PostgreSQL.
- **Security:**
  - Enforce Supabase Row Level Security (RLS) on all tables so only the authenticated owner can read/write data.
  - Never expose privileged Supabase service-role credentials or secrets to the browser.
  - Disable unrestricted public sign-ups in Supabase Auth.
- **Localization & Domain Standards:**
  - Currency: Indian Rupee (**INR**, `₹`).
  - Business Timezone: **`Asia/Kolkata`** (all "today" date resolution, calendar month boundaries, and date-keyed attendance records must align to `Asia/Kolkata` business dates).
  - Historical Preservation: Never destructively overwrite wage history, branch transfer history, payment records, or archived employee data.
- **Quality & Delivery Process:**
  - Write automated tests covering salary calculation logic and attendance/wage/transfer edge cases.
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

---

## 10. Open Questions

The following items are not fully specified in the current requirements and should be clarified before database schema design and module implementation:

1. **Employee Eligibility on Attendance Views & "Mark All Full":**
   - Should an employee appear on the `Today` / `Sheet` view for dates **before** their `joining_date`?
   - When an employee is archived on a given date, should they still appear on past dates (before archiving) when reviewing or editing historical attendance, and should "Mark All Full" exclude future dates or pre-joining/archived employees?
   - Can attendance be marked for future dates (after the current `Asia/Kolkata` date), or should future dates be read-only / disallowed?
2. **Branch Attribution After Mid-Month Transfers:**
   - When an employee is transferred from Branch A to Branch B mid-month and the owner filters `Sheet` or `Summary` by a single branch (Branch A vs. Branch B), should the report show:
     - Only the attendance days worked while assigned to that branch, or
     - The employee's entire month under their current (or month-end) branch?
   - How should payments recorded for that salary month be attributed when filtering `Summary` by a single branch after a mid-month transfer?
3. **Wage History & Half-Day Wage Behavior:**
   - Can a wage change be entered with a past effective date (retroactive adjustment), or only today/future dates?
   - When editing an employee's `full_day_wage`, if their `half_day_wage` was previously customized (not 50%), should the UI keep the custom value unless explicitly changed, or prompt/recalculate to 50%?
   - Should wages support decimal values (paise) or whole INR integers only? If decimals or odd numbers are halved (e.g., ₹501 × 50%), what rounding rule applies?
4. **Pending Salary Reminders (BR-11):**
   - What rule defines a "pending salary reminder" on the `Today` dashboard? For example:
     - Any unpaid balance from **completed previous months**, or also accruing balances in the **current month**?
     - Should reminders appear immediately on the 1st of the next month, or after a configurable/fixed day (e.g., after the 5th)?
     - Can the owner dismiss a reminder, or does it clear automatically once the remaining balance reaches `0` (or `<= 0`)?
5. **Payment Status Labels:**
   - What exact payment status labels should be displayed in `Summary` (e.g., `Unpaid`, `Partial`, `Paid`, `Advance / Overpaid`, and how should an employee with `0` earned wages and `0` paid be labeled)?
6. **Branch Lifecycle in Settings:**
   - Can a branch with existing or historical employees be deleted, or only renamed / archived / deactivated?
7. **Owner Account Provisioning & Settings:**
   - Since unrestricted public registration is disabled, will the single owner account be created directly in Supabase Auth (dashboard/seed script) prior to deployment, and what account actions are expected in Settings (e.g., change password, view email)?
8. **Backup & Export Formats (BR-12):**
   - Should the manual JSON backup export the entire database state (branches, employees, wage history, branch history, attendance, payments) in a single structured file? Is a JSON restore/import UI required in Version 1, or export-only?
   - Which exact columns should be included in the `Summary` CSV export?
9. **Existing Project Template Cleanup:**
   - The current `package.json` includes packages such as `bcryptjs`, `@types/bcryptjs`, and `@vercel/analytics`, plus Next.js `16.3.0` (note `AGENTS.md` regarding Next.js breaking changes). Should unused dependencies or template files in `app/`, `components/`, `lib/`, and `supabase/` be audited and cleaned up before Phase 1 database/auth implementation?
