# StaffBook – PostgreSQL Database Architecture & Design

**Client / Initial Business:** Market N Basket Mart  
**Reference Specification:** `PROJECT_SPEC.md` (Version 1 Baseline – Architecture Reviewed)  
**Target Database:** Supabase PostgreSQL (`Asia/Kolkata` business timezone, `INR` currency)  
**Status:** Finalized Architecture Design (Pre-Migration)  

---

## 1. Architecture Overview

StaffBook uses a **single-owner, multi-branch relational PostgreSQL schema** hosted on Supabase, with owner-only authentication managed by **Supabase Auth** (`auth.users`).

### 1.1 Core Design Principles

1. **Temporal Accuracy Over Mutable Snapshots:** Branch assignments (`employee_branch_history`) and daily wage rates (`employee_wage_history`) are modeled as non-overlapping effective-dated intervals (`effective_from` to `effective_to`). Historical attendance resolves to the employee's branch and wage applicable on that specific `attendance_date`.
2. **Calculated Payroll Over Redundant Totals:** Monthly earned wages, total paid, and remaining balances (or advances/overpayments) are **never stored as mutable summary columns**. They are computed deterministically from `attendance`, `employee_wage_history`, and non-voided `salary_payments` so post-payment historical attendance edits (**BR-02**, **BR-10**) never leave stale balances.
3. **Defense-in-Depth Security & Data Integrity:** Every domain table carries `owner_id` and uses **composite foreign keys `(owner_id, id)`** alongside **Row Level Security (RLS)**, strict **table-level `GRANT` / `REVOKE` restrictions**, **controlled PostgreSQL RPC functions**, and **database triggers**. Direct PostgREST table mutations cannot bypass business workflows.
4. **Simplicity & Maintainability:** Single monolithic codebase and 8 focused PostgreSQL tables—no microservices, no EAV schemas, and no HR/payroll bloat outside Version 1 scope.

### 1.2 Eight-Table Schema Summary

| Table | Role | Client Write Access |
| --- | --- | --- |
| `owner_settings` | Single-owner preferences (theme, business name) | Controlled / RLS owner-scoped |
| `branches` | Business locations under an owner (`is_active` soft deactivation) | Create/rename via RLS or RPC; deactivate via `rpc_deactivate_branch` |
| `employees` | Employee master record and lifecycle status (`active` / `archived`) | **RPC-only** (no direct `INSERT`/`UPDATE`/`DELETE`) |
| `employee_branch_history` | Effective-dated branch assignment & active employment intervals | **RPC-only** (no direct `INSERT`/`UPDATE`/`DELETE`) |
| `employee_wage_history` | Effective-dated full-day and half-day wage rates | **RPC-only** (no direct `INSERT`/`UPDATE`/`DELETE`) |
| `attendance` | Explicit `full` / `half` / `absent` daily records (absence of row = `unmarked`) | RLS owner-scoped + strict `BEFORE` validation trigger / RPC (`Mark All Full`) |
| `salary_payments` | Immutable payment & advance ledger with controlled soft-void support | **RPC-only** (`rpc_record_salary_payment`, `rpc_void_salary_payment`) |
| `attendance_audit_log` | Immutable audit log for `attendance` inserts, edits (status/branch/date), and clears | **Trigger-only** (no client writes) |

#### Why `attendance_audit_log` Is Included (and Why Other Tables Are Rejected)

- **`attendance_audit_log` (Justified 8th Table):** Unmarked attendance is represented by the **absence of a row** in `attendance` (**BR-08**), meaning clearing attendance deletes the `attendance` row. An append-only trigger-populated `attendance_audit_log` preserves accountability whenever attendance is created, edited (status, branch, or date), or cleared—especially after salary payments (**BR-02**).
- **`employment_periods` (Rejected):** Unnecessary because closing `employee_branch_history.effective_to` on archive and inserting a new `employee_branch_history` row on reactivation models both active employment intervals and branch assignments in one table.
- **`monthly_salary_snapshots` (Rejected):** Unnecessary and would risk stale totals when past attendance is edited (**BR-02**).

---

## 2. Table-by-Table Column Definitions

### 2.1 `owner_settings`

Stores single-owner configuration and UI preferences (`1:1` with `auth.users`).

| Column | PostgreSQL Type | Nullable | Default | Description |
| --- | --- | --- | --- | --- |
| `id` | `UUID` | `NOT NULL` | `gen_random_uuid()` | Primary key |
| `owner_id` | `UUID` | `NOT NULL` | — | References `auth.users(id)`; `UNIQUE` |
| `business_name` | `TEXT` | `NOT NULL` | `'Market N Basket Mart'` | Display name of the business |
| `theme` | `TEXT` | `NOT NULL` | `'light'` | Persisted appearance (`'light'` or `'dark'`) |
| `currency` | `TEXT` | `NOT NULL` | `'INR'` | Currency code (fixed `'INR'` in V1) |
| `timezone` | `TEXT` | `NOT NULL` | `'Asia/Kolkata'` | Business timezone (fixed `'Asia/Kolkata'` in V1) |
| `created_at` | `TIMESTAMPTZ` | `NOT NULL` | `now()` | Record creation timestamp |
| `updated_at` | `TIMESTAMPTZ` | `NOT NULL` | `now()` | Last modification timestamp |

### 2.2 `branches`

Stores business branches managed by the owner. Branches are deactivated (`is_active = false`), never permanently deleted.

| Column | PostgreSQL Type | Nullable | Default | Description |
| --- | --- | --- | --- | --- |
| `id` | `UUID` | `NOT NULL` | `gen_random_uuid()` | Primary key |
| `owner_id` | `UUID` | `NOT NULL` | — | Owner user ID (`auth.users.id`) |
| `name` | `TEXT` | `NOT NULL` | — | Branch display name (unique per owner, case-insensitive) |
| `is_active` | `BOOLEAN` | `NOT NULL` | `true` | Active flag; cannot become `false` while active employees are assigned |
| `created_at` | `TIMESTAMPTZ` | `NOT NULL` | `now()` | Record creation timestamp |
| `updated_at` | `TIMESTAMPTZ` | `NOT NULL` | `now()` | Last modification timestamp |

### 2.3 `employees`

Master record for every employee (`active` or `archived`). Current wage rates are resolved by the current `Asia/Kolkata` business date from `employee_wage_history` (not duplicated here).

| Column | PostgreSQL Type | Nullable | Default | Description |
| --- | --- | --- | --- | --- |
| `id` | `UUID` | `NOT NULL` | `gen_random_uuid()` | Primary key |
| `owner_id` | `UUID` | `NOT NULL` | — | Owner user ID |
| `branch_id` | `UUID` | `NOT NULL` | — | Current active branch (or last branch if archived) |
| `full_name` | `TEXT` | `NOT NULL` | — | Employee full name (required) |
| `phone` | `TEXT` | `NULL` | `NULL` | Optional phone number |
| `joining_date` | `DATE` | `NOT NULL` | — | Original joining date (`Asia/Kolkata` date) |
| `status` | `TEXT` | `NOT NULL` | `'active'` | `'active'` or `'archived'` |
| `archived_at` | `DATE` | `NULL` | `NULL` | Employee's **last eligible working date** when `'archived'`; `NULL` when `'active'` |
| `created_at` | `TIMESTAMPTZ` | `NOT NULL` | `now()` | Record creation timestamp |
| `updated_at` | `TIMESTAMPTZ` | `NOT NULL` | `now()` | Last modification timestamp |

### 2.4 `employee_branch_history`

Tracks non-overlapping effective-dated branch assignments and active employment periods.
- **Initial hire:** `effective_from = joining_date`, `effective_to = NULL`, `assignment_type = 'initial'`.
- **Branch transfer (V1):** Takes effect on `today_kolkata`; closes open row (`effective_to = today_kolkata - 1`) and inserts a new open row (`effective_from = today_kolkata`, `effective_to = NULL`, `assignment_type = 'transfer'`).
- **Archive:** Closes open row with `effective_to = archive_date` (last eligible working date).
- **Reactivation:** Inserts a new open row with `effective_from = reactivation_date`, `effective_to = NULL`, `assignment_type = 'reactivation'`, leaving any archived gap uncovered.

| Column | PostgreSQL Type | Nullable | Default | Description |
| --- | --- | --- | --- | --- |
| `id` | `UUID` | `NOT NULL` | `gen_random_uuid()` | Primary key |
| `owner_id` | `UUID` | `NOT NULL` | — | Owner user ID |
| `employee_id` | `UUID` | `NOT NULL` | — | Employee ID |
| `branch_id` | `UUID` | `NOT NULL` | — | Assigned branch for this inclusive date range |
| `effective_from` | `DATE` | `NOT NULL` | — | Inclusive start date of assignment |
| `effective_to` | `DATE` | `NULL` | `NULL` | Inclusive end date (`NULL` = open-ended) |
| `assignment_type` | `TEXT` | `NOT NULL` | `'initial'` | `'initial'`, `'transfer'`, or `'reactivation'` |
| `note` | `TEXT` | `NULL` | `NULL` | Optional transfer or reactivation note |
| `created_at` | `TIMESTAMPTZ` | `NOT NULL` | `now()` | Record creation timestamp |
| `updated_at` | `TIMESTAMPTZ` | `NOT NULL` | `now()` | Last modification timestamp |

### 2.5 `employee_wage_history`

Tracks non-overlapping effective-dated daily wage rates. Because future scheduled wage changes (`effective_from > today_kolkata`) are supported in Version 1, an employee's **current** wage is resolved by finding the row covering `today_kolkata` (`effective_from <= today_kolkata AND (effective_to IS NULL OR today_kolkata <= effective_to)`), **not** merely `effective_to IS NULL`.

| Column | PostgreSQL Type | Nullable | Default | Description |
| --- | --- | --- | --- | --- |
| `id` | `UUID` | `NOT NULL` | `gen_random_uuid()` | Primary key |
| `owner_id` | `UUID` | `NOT NULL` | — | Owner user ID |
| `employee_id` | `UUID` | `NOT NULL` | — | Employee ID |
| `full_day_wage` | `NUMERIC(10, 2)` | `NOT NULL` | — | Full-day wage in INR (`> 0`) |
| `half_day_wage` | `NUMERIC(10, 2)` | `NOT NULL` | — | Half-day wage in INR (`>= 0`, `<= full_day_wage`; defaults to `ROUND(full_day_wage * 0.5, 2)`) |
| `effective_from` | `DATE` | `NOT NULL` | — | Inclusive start date of wage rate |
| `effective_to` | `DATE` | `NULL` | `NULL` | Inclusive end date (`NULL` = open-ended) |
| `note` | `TEXT` | `NULL` | `NULL` | Optional reason/note for wage change |
| `created_at` | `TIMESTAMPTZ` | `NOT NULL` | `now()` | Record creation timestamp |
| `updated_at` | `TIMESTAMPTZ` | `NOT NULL` | `now()` | Last modification timestamp |

### 2.6 `attendance`

Stores explicit daily attendance marks. **Unmarked attendance is represented by the absence of a row.**

| Column | PostgreSQL Type | Nullable | Default | Description |
| --- | --- | --- | --- | --- |
| `id` | `UUID` | `NOT NULL` | `gen_random_uuid()` | Primary key |
| `owner_id` | `UUID` | `NOT NULL` | — | Owner user ID |
| `employee_id` | `UUID` | `NOT NULL` | — | Employee ID |
| `branch_id` | `UUID` | `NOT NULL` | — | Historical branch on `attendance_date` (derived & verified from `employee_branch_history`) |
| `attendance_date` | `DATE` | `NOT NULL` | — | Business calendar date (`Asia/Kolkata`, `<= today_kolkata`) |
| `status` | `TEXT` | `NOT NULL` | — | `'full'`, `'half'`, or `'absent'` |
| `created_at` | `TIMESTAMPTZ` | `NOT NULL` | `now()` | Record creation timestamp |
| `updated_at` | `TIMESTAMPTZ` | `NOT NULL` | `now()` | Last modification timestamp |

### 2.7 `salary_payments`

Immutable financial ledger of salary payments and advances associated with an employee and intended salary month. Direct `UPDATE` and `DELETE` are blocked; mistakes are corrected only by voiding the erroneous transaction (`rpc_void_salary_payment`) and recording a new payment.

| Column | PostgreSQL Type | Nullable | Default | Description |
| --- | --- | --- | --- | --- |
| `id` | `UUID` | `NOT NULL` | `gen_random_uuid()` | Primary key |
| `owner_id` | `UUID` | `NOT NULL` | — | Owner user ID |
| `employee_id` | `UUID` | `NOT NULL` | — | Employee ID |
| `salary_month` | `DATE` | `NOT NULL` | — | First day of intended salary month (e.g., `2026-03-01`) |
| `amount` | `NUMERIC(10, 2)` | `NOT NULL` | — | Payment amount in INR (`> 0`) |
| `payment_date` | `DATE` | `NOT NULL` | — | Actual date payment was made (`Asia/Kolkata`) |
| `reference` | `TEXT` | `NULL` | `NULL` | Optional transaction reference (UPI/bank/cash ref) |
| `note` | `TEXT` | `NULL` | `NULL` | Optional payment note |
| `idempotency_key` | `UUID` | `NOT NULL` | — | Client-generated submission token preventing duplicate payments on retries |
| `is_voided` | `BOOLEAN` | `NOT NULL` | `false` | `true` if voided via controlled workflow; excluded from `Total Paid` |
| `voided_at` | `TIMESTAMPTZ` | `NULL` | `NULL` | UTC timestamp when voided (`NULL` when active) |
| `void_reason` | `TEXT` | `NULL` | `NULL` | Required non-empty reason when `is_voided = true` |
| `created_at` | `TIMESTAMPTZ` | `NOT NULL` | `now()` | Record creation timestamp |
| `updated_at` | `TIMESTAMPTZ` | `NOT NULL` | `now()` | Last modification timestamp |

### 2.8 `attendance_audit_log`

Immutable audit log recording every `INSERT`, `UPDATE` (status, branch, or date changes), and `DELETE` (clear) on `attendance`.

| Column | PostgreSQL Type | Nullable | Default | Description |
| --- | --- | --- | --- | --- |
| `id` | `UUID` | `NOT NULL` | `gen_random_uuid()` | Primary key |
| `owner_id` | `UUID` | `NOT NULL` | — | Owner user ID |
| `attendance_id` | `UUID` | `NOT NULL` | — | Affected `attendance.id` (no cascading FK so logs survive `DELETE`) |
| `employee_id` | `UUID` | `NOT NULL` | — | Employee ID |
| `branch_id` | `UUID` | `NOT NULL` | — | Current (or deleted) `attendance.branch_id` |
| `previous_branch_id` | `UUID` | `NULL` | `NULL` | Prior `branch_id` on `UPDATE` (captures branch changes) |
| `new_branch_id` | `UUID` | `NULL` | `NULL` | Updated `branch_id` on `UPDATE` (or `branch_id` on `INSERT`) |
| `attendance_date` | `DATE` | `NOT NULL` | — | Current (or deleted) `attendance_date` |
| `previous_attendance_date` | `DATE` | `NULL` | `NULL` | Prior `attendance_date` on `UPDATE` (captures date changes) |
| `action` | `TEXT` | `NOT NULL` | — | `'insert'`, `'update'`, or `'clear'` |
| `previous_status` | `TEXT` | `NULL` | `NULL` | `'full'`, `'half'`, `'absent'`, or `NULL` (on insert) |
| `new_status` | `TEXT` | `NULL` | `NULL` | `'full'`, `'half'`, `'absent'`, or `NULL` (on clear) |
| `changed_by` | `UUID` | `NOT NULL` | `auth.uid()` | Authenticated user ID performing the change |
| `changed_at` | `TIMESTAMPTZ` | `NOT NULL` | `now()` | UTC timestamp of audit event |

---

## 3. PostgreSQL Data Types Rationale

| Domain Concept | PostgreSQL Type | Rationale |
| --- | --- | --- |
| Primary & Foreign Keys | `UUID` | Non-sequential, globally unique, matches `auth.users.id` (`gen_random_uuid()`). |
| Idempotency Key | `UUID` | Client-generated per payment submission dialog (`crypto.randomUUID()`), ensuring retry safety. |
| Monetary Values (Wages & Payments) | `NUMERIC(10, 2)` | Exact fixed-point decimal arithmetic. Prevents floating-point errors (`₹501 * 0.5 = ₹250.50`). Supports up to `99,999,999.99` INR. |
| Calendar Dates | `DATE` | Calendar-date representation without UTC offset shifts. All business dates align to `Asia/Kolkata`. |
| Salary Month | `DATE` (1st of month) | Constrained via `date_trunc('month', salary_month)::date` for native sorting, interval arithmetic, and direct month joins. |
| Effective Intervals | `daterange` (in GiST index) | Native discrete `daterange(effective_from, effective_to, '[]')` permits adjacent periods (`2026-03-14` followed by `2026-03-15`) and rejects any overlap. |
| Audit & Record Timestamps | `TIMESTAMPTZ` | Stored in UTC (`now()`), formatted in `Asia/Kolkata` in the UI. |
| Enumerated Statuses | `TEXT` + `CHECK` | Easier to migrate than PostgreSQL `ENUM` types while enforcing strict allowed values. |

---

## 4. Primary Keys and Foreign Keys

### 4.1 Primary Keys & Composite Unique Keys

- Every table uses `id UUID PRIMARY KEY DEFAULT gen_random_uuid()`.
- Parent tables expose composite unique keys to enforce same-owner integrity across all relationships:
  - `branches`: `UNIQUE (owner_id, id)`
  - `employees`: `UNIQUE (owner_id, id)`

### 4.2 Foreign Key Relationships

| Child Table | Foreign Key Columns | Referenced Table & Columns | Delete Action | Purpose |
| --- | --- | --- | --- | --- |
| `owner_settings` | `(owner_id)` | `auth.users(id)` | `RESTRICT` | Links settings to Supabase Auth owner |
| `branches` | `(owner_id)` | `auth.users(id)` | `RESTRICT` | Scopes branch to owner |
| `employees` | `(owner_id)` | `auth.users(id)` | `RESTRICT` | Scopes employee to owner |
| `employees` | `(owner_id, branch_id)` | `branches(owner_id, id)` | `RESTRICT` | Prevents cross-owner branch assignment & branch deletion |
| `employee_branch_history` | `(owner_id, employee_id)` | `employees(owner_id, id)` | `RESTRICT` | Prevents cross-owner history & preserves employee records |
| `employee_branch_history` | `(owner_id, branch_id)` | `branches(owner_id, id)` | `RESTRICT` | Prevents cross-owner branch history |
| `employee_wage_history` | `(owner_id, employee_id)` | `employees(owner_id, id)` | `RESTRICT` | Prevents cross-owner wage history |
| `attendance` | `(owner_id, employee_id)` | `employees(owner_id, id)` | `RESTRICT` | Prevents cross-owner attendance |
| `attendance` | `(owner_id, branch_id)` | `branches(owner_id, id)` | `RESTRICT` | Prevents cross-owner branch attribution |
| `salary_payments` | `(owner_id, employee_id)` | `employees(owner_id, id)` | `RESTRICT` | Prevents cross-owner payment records |
| `attendance_audit_log` | `(owner_id, employee_id)` | `employees(owner_id, id)` | `RESTRICT` | Preserves audit integrity per owner |
| `attendance_audit_log` | `(owner_id, branch_id)` | `branches(owner_id, id)` | `RESTRICT` | Preserves branch audit integrity per owner |

> **`ON DELETE RESTRICT` Everywhere:** No operational table uses `ON DELETE CASCADE` from `branches` or `employees`.

---

## 5. Constraints and Indexes

### 5.1 Check Constraints

- `owner_settings`:
  - `CHECK (theme IN ('light', 'dark'))`
  - `CHECK (currency = 'INR')`
  - `CHECK (timezone = 'Asia/Kolkata')`
  - `CHECK (length(trim(business_name)) > 0)`
- `branches`:
  - `CHECK (length(trim(name)) > 0)`
- `employees`:
  - `CHECK (length(trim(full_name)) > 0)`
  - `CHECK (status IN ('active', 'archived'))`
  - `CHECK ((status = 'active' AND archived_at IS NULL) OR (status = 'archived' AND archived_at IS NOT NULL))`
  - `CHECK (archived_at IS NULL OR archived_at >= joining_date)`
- `employee_branch_history`:
  - `CHECK (effective_to IS NULL OR effective_to >= effective_from)`
  - `CHECK (assignment_type IN ('initial', 'transfer', 'reactivation'))`
- `employee_wage_history`:
  - `CHECK (full_day_wage > 0)`
  - `CHECK (half_day_wage >= 0 AND half_day_wage <= full_day_wage)`
  - `CHECK (effective_to IS NULL OR effective_to >= effective_from)`
- `attendance`:
  - `CHECK (status IN ('full', 'half', 'absent'))`
  - *(Note: `attendance_date <= today_kolkata` cannot be a static `CHECK` constraint because `now()` is not `IMMUTABLE` in PostgreSQL; it is strictly enforced in `trg_attendance_validate_and_enrich`.)*
- `salary_payments`:
  - `CHECK (salary_month = date_trunc('month', salary_month)::date)`
  - `CHECK (amount > 0)`
  - `CHECK ((is_voided = false AND voided_at IS NULL AND void_reason IS NULL) OR (is_voided = true AND voided_at IS NOT NULL AND length(trim(void_reason)) > 0))`
- `attendance_audit_log`:
  - `CHECK (action IN ('insert', 'update', 'clear'))`
  - `CHECK (previous_status IS NULL OR previous_status IN ('full', 'half', 'absent'))`
  - `CHECK (new_status IS NULL OR new_status IN ('full', 'half', 'absent'))`

### 5.2 Unique & Exclusion Constraints (Requires `btree_gist` Extension)

| Table | Constraint / Index Definition | Purpose |
| --- | --- | --- |
| `owner_settings` | `UNIQUE (owner_id)` | One settings row per owner |
| `branches` | `UNIQUE (owner_id, id)` | Composite FK target |
| `branches` | `CREATE UNIQUE INDEX uq_branches_owner_name ON branches (owner_id, lower(trim(name)))` | Prevents duplicate branch names per owner |
| `employees` | `UNIQUE (owner_id, id)` | Composite FK target |
| `employee_branch_history` | `EXCLUDE USING gist (employee_id WITH =, daterange(effective_from, effective_to, '[]') WITH &&)` | Guarantees **at most one branch** per employee on any calendar date |
| `employee_branch_history` | `CREATE UNIQUE INDEX uq_branch_history_open ON employee_branch_history (employee_id) WHERE (effective_to IS NULL)` | At most one open-ended branch period |
| `employee_wage_history` | `EXCLUDE USING gist (employee_id WITH =, daterange(effective_from, effective_to, '[]') WITH &&)` | Guarantees **at most one wage rule** per employee on any calendar date |
| `employee_wage_history` | `CREATE UNIQUE INDEX uq_wage_history_open ON employee_wage_history (employee_id) WHERE (effective_to IS NULL)` | At most one open-ended wage rate |
| `attendance` | `UNIQUE (employee_id, attendance_date)` | Prevents duplicate attendance for the same employee and date |
| `salary_payments` | `UNIQUE (owner_id, idempotency_key)` | Prevents accidental duplicate payments from double-clicks or network retries |

### 5.3 Performance Indexes

| Table | Index | Query Pattern Supported |
| --- | --- | --- |
| `employees` | `(owner_id, status, branch_id, full_name)` | **Today**, **Employees** directory, active/archived filtering |
| `employee_branch_history` | `(owner_id, employee_id, effective_from DESC)` | Employee branch history timeline & date lookup |
| `employee_branch_history` | `(owner_id, branch_id, effective_from, effective_to)` | Eligible employees in a branch on a date/month |
| `employee_wage_history` | `(owner_id, employee_id, effective_from DESC)` | Wage history view & `attendance_date` / `today_kolkata` wage lookup |
| `attendance` | `(owner_id, attendance_date, branch_id)` | **Today** view & daily counts |
| `attendance` | `(owner_id, employee_id, attendance_date)` | **Sheet** monthly matrix & **Summary** earned wage aggregation |
| `attendance` | `(owner_id, branch_id, attendance_date)` | Branch-filtered **Sheet** & **Summary** |
| `salary_payments` | `(owner_id, salary_month, employee_id) WHERE (is_voided = false)` | **Summary** non-voided totals paid & pending salary reminders |
| `salary_payments` | `(owner_id, employee_id, payment_date DESC, created_at DESC)` | Full payment history including voided rows |
| `attendance_audit_log` | `(owner_id, employee_id, attendance_date, changed_at DESC)` | Auditing attendance edits and clears |

---

## 6. Entity Relationship Diagram

```mermaid
erDiagram
    auth_users ||--|| owner_settings : configures
    auth_users ||--o{ branches : owns
    auth_users ||--o{ employees : employs

    branches ||--o{ employees : currently_assigned
    branches ||--o{ employee_branch_history : assigned_in
    branches ||--o{ attendance : recorded_at

    employees ||--o{ employee_branch_history : has_branch_periods
    employees ||--o{ employee_wage_history : has_wage_periods
    employees ||--o{ attendance : marks
    employees ||--o{ salary_payments : receives
    employees ||--o{ attendance_audit_log : audited_for

    owner_settings {
        uuid id PK
        uuid owner_id UK
        text business_name
        text theme
        text currency
        text timezone
    }

    branches {
        uuid id PK
        uuid owner_id FK
        text name
        boolean is_active
    }

    employees {
        uuid id PK
        uuid owner_id FK
        uuid branch_id FK
        text full_name
        text phone
        date joining_date
        text status
        date archived_at
    }

    employee_branch_history {
        uuid id PK
        uuid owner_id FK
        uuid employee_id FK
        uuid branch_id FK
        date effective_from
        date effective_to
        text assignment_type
    }

    employee_wage_history {
        uuid id PK
        uuid owner_id FK
        uuid employee_id FK
        numeric full_day_wage
        numeric half_day_wage
        date effective_from
        date effective_to
    }

    attendance {
        uuid id PK
        uuid owner_id FK
        uuid employee_id FK
        uuid branch_id FK
        date attendance_date
        text status
    }

    salary_payments {
        uuid id PK
        uuid owner_id FK
        uuid employee_id FK
        date salary_month
        numeric amount
        date payment_date
        text reference
        text note
        uuid idempotency_key UK
        boolean is_voided
        timestamptz voided_at
        text void_reason
    }

    attendance_audit_log {
        uuid id PK
        uuid owner_id FK
        uuid attendance_id
        uuid employee_id FK
        uuid branch_id FK
        uuid previous_branch_id
        uuid new_branch_id
        date attendance_date
        date previous_attendance_date
        text action
        text previous_status
        text new_status
        uuid changed_by
        timestamptz changed_at
    }
```

---

## 7. Security, Grants, RLS & Authentication Strategy

### 7.1 Defense-in-Depth Table Grants & RLS

This section describes the initial migration. See section 15 for the pending authorization changes.

RLS is enabled (`ENABLE ROW LEVEL SECURITY` + `FORCE ROW LEVEL SECURITY`) on all 8 tables, with **zero policies for `anon`**. Additionally, table-level SQL privileges (`GRANT` / `REVOKE`) ensure direct PostgREST calls **cannot bypass** controlled multi-table or immutable workflows:

| Table | `authenticated` Table Grants | RLS Policies (`owner_id = auth.uid()`) | Write Path |
| --- | --- | --- | --- |
| `owner_settings` | `SELECT`, `INSERT`, `UPDATE` | `SELECT`, `INSERT`, `UPDATE` (`DELETE` disallowed) | Direct RLS-protected or RPC |
| `branches` | `SELECT`, `INSERT`, `UPDATE` | `SELECT`, `INSERT`, `UPDATE` (`DELETE` disallowed) | `INSERT`/`UPDATE(name)`; `is_active = false` guarded by `rpc_deactivate_branch` + `BEFORE UPDATE` trigger blocking deactivation if active employees exist |
| `employees` | **`SELECT` only** | `SELECT` | Controlled RPCs only (`create`, `update`, `archive`, `reactivate`, `transfer`) |
| `employee_branch_history` | **`SELECT` only** | `SELECT` | Controlled RPCs only |
| `employee_wage_history` | **`SELECT` only** | `SELECT` | Controlled RPCs only (`create_employee`, `change_wage`) |
| `attendance` | `SELECT`, `INSERT`, `UPDATE`, `DELETE` | `SELECT`, `INSERT`, `UPDATE`, `DELETE` | Direct/RPC (`Mark All Full`), strictly validated by `trg_attendance_validate_and_enrich` and audited by `trg_attendance_audit` |
| `salary_payments` | **`SELECT` only** | `SELECT` | Controlled RPCs only (`rpc_record_salary_payment`, `rpc_void_salary_payment`) |
| `attendance_audit_log` | **`SELECT` only** | `SELECT` | Trigger `trg_attendance_audit` only |

> **Why `REVOKE INSERT, UPDATE, DELETE` on Controlled Tables?** If `authenticated` had direct `INSERT`/`UPDATE` grants on `employees`, `employee_branch_history`, `employee_wage_history`, or `salary_payments`, a malicious or buggy client calling PostgREST directly could insert an employee without initial wage history, create overlapping/invalid history dates, or tamper with a payment amount. Revoking direct write grants forces all writes through validated PostgreSQL RPC functions.

### 7.2 `SECURITY INVOKER` vs `SECURITY DEFINER` Rules

1. **Controlled Mutation RPCs & Audit Trigger (`SECURITY DEFINER`):**
   - Required for RPCs that write to tables where `authenticated` only holds `SELECT` (`rpc_create_employee`, `rpc_update_employee`, `rpc_archive_employee`, `rpc_reactivate_employee`, `rpc_transfer_employee`, `rpc_change_wage`, `rpc_deactivate_branch`, `rpc_record_salary_payment`, `rpc_void_salary_payment`) and for `trg_attendance_audit`.
   - **Mandatory Hardening on Every `SECURITY DEFINER` Function:**
     1. `SET search_path = public, pg_temp` on the function definition to prevent search-path hijacking.
     2. Explicit authentication & ownership check as the first step:
        `v_owner_id := auth.uid(); IF v_owner_id IS NULL THEN RAISE EXCEPTION 'Unauthorized'; END IF;` and verifying `owner_id = v_owner_id` on every accessed row.
     3. Explicit permission restriction: `REVOKE ALL ON FUNCTION ... FROM PUBLIC; GRANT EXECUTE ON FUNCTION ... TO authenticated;`.
2. **Batch / Read Functions & Reporting Views:**
   - `rpc_mark_all_full` uses `SECURITY DEFINER` for row locks. `rpc_upsert_attendance` and `rpc_get_monthly_salary_summary` use `SECURITY INVOKER`.
   - **Every PostgreSQL reporting view** (e.g., `v_employees_current`, `v_monthly_salary_summary`) **MUST** be created with `WITH (security_invoker = true)` so PostgreSQL 15+ enforces RLS as the invoking user rather than bypassing RLS as the view owner.

### 7.3 Cross-Owner Protection & Key Management

- Composite foreign keys `(owner_id, employee_id)` and `(owner_id, branch_id)` make cross-owner row references impossible even at the SQL engine level.
- **Authentication:** Owner-only email/password via Supabase Auth, provisioned administratively before deployment. Public sign-ups disabled (`ENABLE_SIGNUP = false`). Password reset supported via Supabase Auth email flow.
- **Key Hygiene:** Only `NEXT_PUBLIC_SUPABASE_URL` and `NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY` are exposed to the browser. `SUPABASE_SERVICE_ROLE_KEY` is never exposed to the client or used for routine app requests.

---

## 8. Attendance, Salary Calculation & Reporting Strategy

### 8.1 Business Timezone (`Asia/Kolkata`) & Attendance Eligibility

- Current business date: `today_kolkata := (now() AT TIME ZONE 'Asia/Kolkata')::date`.
- **Eligibility Rules (Enforced in DB Trigger & Queries):**
  1. **No pre-joining attendance:** `attendance_date >= joining_date`.
  2. **No future attendance:** `attendance_date <= today_kolkata`.
  3. **No attendance during archived gaps:** There must exist an `employee_branch_history` row covering `attendance_date` (`effective_from <= attendance_date AND (effective_to IS NULL OR attendance_date <= effective_to)`).
  4. **Historical edits for archived employees:** Allowed on any past date `<= today_kolkata` that falls inside one of the employee's valid `employee_branch_history` intervals (i.e., dates when they were employed).
- **Unmarked Count Rule:**
  - For employee `e` in calendar month `[month_start, month_end]`, eligible dates are only those dates `d` in `[month_start, LEAST(month_end, today_kolkata)]` covered by `employee_branch_history`.
  - `unmarked_count = count(eligible_dates_up_to_today) - count(attendance_rows_on_those_dates)`.
  - **Future dates (`> today_kolkata`) and ineligible dates (pre-joining or archived gaps) NEVER contribute to `unmarked_count`.**
- **`Mark All Full` (`rpc_mark_all_full`):**
  - Rejects `p_date > today_kolkata`.
  - Selects only employees matching the active branch filter (if specified) who have an `employee_branch_history` row covering `p_date`.
  - Inserts `'full'` using `ON CONFLICT (employee_id, attendance_date) DO NOTHING`, guaranteeing existing `'full'`, `'half'`, or `'absent'` rows are **never overwritten**.

### 8.2 Wage Lookup & Earned Wages

- **Current Wage Lookup:** Resolved by `today_kolkata` (`effective_from <= today_kolkata AND (effective_to IS NULL OR today_kolkata <= effective_to)`), not `effective_to IS NULL`, so future scheduled wages do not prematurely replace today's active wage.
- **Default Half-Day Wage:** `ROUND(full_day_wage * 0.5, 2)` (e.g., `₹501.00` → `₹250.50`). Customized `half_day_wage` values are preserved on unrelated employee edits unless explicitly changed.
- **Earned Wages per Attendance Row `a`:** Resolved from `employee_wage_history` `w` covering `a.attendance_date`:

$$\text{DailyEarned}(a) = \begin{cases} w.\text{full\_day\_wage} & \text{if } a.\text{status} = \text{'full'} \\ w.\text{half\_day\_wage} & \text{if } a.\text{status} = \text{'half'} \\ 0.00 & \text{if } a.\text{status} = \text{'absent'} \end{cases}$$

### 8.3 Total Paid, Remaining Balance & Mutually Exclusive Payment Statuses

For employee `e` and intended calendar month `M` (`salary_month`):

$$\text{Earned}(e, M) = \sum_{a \in \text{attendance}(e, M)} \text{DailyEarned}(a)$$

$$\text{Paid}(e, M) = \sum_{\substack{p \in \text{salary\_payments}(e, M) \\ p.\text{is\_voided} = \text{false}}} p.\text{amount}$$

$$\text{Balance}(e, M) = \text{Earned}(e, M) - \text{Paid}(e, M)$$

Every $(\text{Earned} \ge 0, \text{Paid} \ge 0)$ maps to **exactly one** mutually exclusive payment status:

| Payment Status | Condition | Display Semantics |
| --- | --- | --- |
| **`No Wages`** | `Earned = 0 AND Paid = 0` | No payable balance (`0.00`) |
| **`Unpaid`** | `Earned > 0 AND Paid = 0` | Remaining payable = `Earned` |
| **`Partial`** | `Earned > 0 AND Paid > 0 AND Paid < Earned` | Remaining payable = `Earned - Paid` |
| **`Paid`** | `Earned > 0 AND Paid = Earned` | Settled (`0.00`) |
| **`Advance / Overpaid`** | `Paid > Earned` | Advance / overpayment = `Paid - Earned` (never shown as negative pending salary) |

### 8.4 Branch-Wise Salary Reporting (Mid-Month Transfer Integrity)

1. **`All Branches` Report:**
   - Groups by `employee_id` once per employee for month `M`.
   - `Earned` sums all monthly attendance across all branches; `Paid` sums all non-voided `salary_payments` for `(employee_id, M)`; `Balance = Earned - Paid`.
   - Aggregate totals sum each employee exactly once—payments are never duplicated.
2. **Single-Branch Report (e.g., `Branch B`):**
   - Attendance counts (`Full`, `Half`, `Absent`, `Unmarked`) and **Branch Earned Wages** are calculated strictly from `attendance` rows where `attendance.branch_id = Branch B` (historical branch on each attendance date) and eligible dates assigned to `Branch B`.
   - Because `salary_payments` belongs to `(employee_id, salary_month)` rather than a branch, for an employee who worked in multiple branches during month `M`:
     - The row clearly separates **Branch Earned Wages** (for `Branch B`) from **Employee-Wide Monthly Paid** and **Employee-Wide Net Balance** (labeled with a `"Transferred"` indicator).
     - Branch summary footer totals aggregate **Branch Earned Wages only** and **must never** present employee-wide balances as `Branch B`-only liabilities or sum duplicated employee-wide payments across branch views.

### 8.5 Pending Salary Reminders (**BR-11**)

- Computed dynamically from `attendance` + `employee_wage_history` + non-voided `salary_payments`:
  - Include any `(employee_id, salary_month)` where `salary_month < date_trunc('month', today_kolkata)::date` (**previous completed calendar months only**) AND `Earned(e, M) - Paid(e, M) > 0`.
  - Disappears automatically as soon as `Paid(e, M) >= Earned(e, M)` (via payment recording or attendance adjustment).

---

## 9. Branch Management & Transfer Workflow

### 9.1 Branch Transfer (`rpc_transfer_employee`)

In Version 1, branch transfers take effect on the **current `Asia/Kolkata` business date** (`today_kolkata`):

1. Lock the employee row (`SELECT ... FROM employees WHERE id = p_employee_id AND owner_id = v_owner_id FOR UPDATE`).
2. Verify `status = 'active'` and `joining_date <= today_kolkata`.
3. Verify `p_new_branch_id <> employee.branch_id`, and that `p_new_branch_id` exists, belongs to `v_owner_id`, and has `is_active = true`.
4. Locate current open `employee_branch_history` row `H_curr` (`effective_to IS NULL`).
5. Handle `H_curr.effective_from` relative to `today_kolkata`:
   - If `H_curr.effective_from > today_kolkata`: **Reject** (cannot transfer before employment interval starts).
   - If `H_curr.effective_from = today_kolkata` (same-day transfer correction):
     - If attendance already exists on `today_kolkata` under the old branch, **reject** unless the owner explicitly clears/re-marks or confirms same-day reassignment (recommended safe behavior: reject if attendance exists on `today_kolkata` for the old branch, or atomically update `H_curr.branch_id = p_new_branch_id` and `employees.branch_id = p_new_branch_id` when no conflicting attendance exists).
   - If `H_curr.effective_from < today_kolkata` (standard transfer):
     - If an `attendance` row already exists on `today_kolkata` under the old branch: **reject** the transfer with a clear message instructing the owner to clear today's attendance first (ensuring historical attendance is never silently altered).
     - Close `H_curr`: `UPDATE employee_branch_history SET effective_to = today_kolkata - 1 WHERE id = H_curr.id`.
     - Insert new open row: `INSERT INTO employee_branch_history (..., branch_id = p_new_branch_id, effective_from = today_kolkata, effective_to = NULL, assignment_type = 'transfer', note = p_note)`.
     - Update `employees.branch_id = p_new_branch_id`.
6. All historical attendance on dates `< today_kolkata` preserves the prior `branch_id` untouched.

### 9.2 Branch Deactivation (`rpc_deactivate_branch`)

- Permanent deletion is blocked (`ON DELETE RESTRICT` + no RLS `DELETE` policy).
- `rpc_deactivate_branch(p_branch_id)` locks the branch row (`FOR UPDATE`), verifies `owner_id = v_owner_id`, checks `NOT EXISTS (SELECT 1 FROM employees WHERE owner_id = v_owner_id AND branch_id = p_branch_id AND status = 'active')`, and sets `is_active = false`.
- A `BEFORE UPDATE` trigger on `branches` also blocks setting `is_active = false` if active employees remain assigned, preventing direct PostgREST bypasses.

---

## 10. Wage Change Workflow

Version 1 supports wage changes effective **today or a future date** (`p_effective_date >= today_kolkata`). **Retroactive wage revisions (`p_effective_date < today_kolkata`) are disallowed.**

`rpc_change_wage(p_employee_id, p_full_day_wage, p_half_day_wage, p_effective_date, p_note)`:
1. Lock employee (`SELECT ... FROM employees WHERE id = p_employee_id AND owner_id = v_owner_id FOR UPDATE`).
2. Validate `p_effective_date >= today_kolkata`, `p_full_day_wage > 0`, and `0 <= p_half_day_wage <= p_full_day_wage`.
3. Verify `p_effective_date >= employee.joining_date` (or covers active/upcoming employment).
4. Handle existing wage rows starting at or after `today_kolkata`:
   - **Check for future scheduled changes (`effective_from > today_kolkata`):**
     - **Case A (Same-day correction on today's wage):** If `p_effective_date = today_kolkata` and the currently active row `W_active` (`effective_from <= today_kolkata AND (effective_to IS NULL OR today_kolkata <= effective_to)`) has `W_active.effective_from = today_kolkata`, update `W_active` (`full_day_wage`, `half_day_wage`, `note`) in place without touching `W_active.effective_to` (so any later future scheduled change remains intact).
     - **Case B (Standard change effective `p_effective_date > W_active.effective_from` with no existing row at `>= p_effective_date`):** Close `W_active` (`effective_to = p_effective_date - 1`) and insert `[p_effective_date, NULL]`.
     - **Case C (Updating/replacing an existing future scheduled row where `W_sched.effective_from = p_effective_date > today_kolkata`):** Update `W_sched` in place.
     - **Case D (Scheduling an intermediate date before an existing future change):** Reject overlapping/ambiguous multi-future schedules unless the existing unstarted future row (`effective_from > p_effective_date`) is explicitly replaced, keeping Version 1 simple (at most one active rate + one pending future rate, or strictly contiguous non-overlapping segments).
5. Because salary calculation resolves `employee_wage_history` by `attendance_date`, all historical attendance keeps its original date-applicable rate, today's attendance uses the rate covering `today_kolkata`, and future dates automatically switch on `p_effective_date`.

---

## 11. Data Integrity, Payment Voiding & Concurrency Strategy

### 11.1 Controlled RPC Workflows

| RPC Function | Security | Tables Touched | Key Validation & Concurrency Controls |
| --- | --- | --- | --- |
| `rpc_create_employee` | `DEFINER` | `employees`, `employee_branch_history`, `employee_wage_history` | Validates active branch (`is_active = true`), creates contiguous initial branch + wage rows starting at `joining_date`. |
| `rpc_update_employee` | `DEFINER` | `employees`, optionally `employee_branch_history` / `employee_wage_history` | Locks employee `FOR UPDATE`. Rejects `joining_date` changes if any `attendance` exists `< new_joining_date` or if transfers/archives already split the initial period. |
| `rpc_archive_employee` | `DEFINER` | `employees`, `employee_branch_history` | Locks employee `FOR UPDATE`. Validates `archive_date <= today_kolkata`, `archive_date >= current_period.effective_from`, and **rejects if any `attendance` exists `> archive_date`**. Sets `archived_at = archive_date` and `effective_to = archive_date`. |
| `rpc_reactivate_employee` | `DEFINER` | `employees`, `employee_branch_history` | Locks employee `FOR UPDATE`. Validates `status = 'archived'`, `reactivation_date > archived_at` (prevents overlap), active target branch; inserts new open `employee_branch_history` row. |
| `rpc_transfer_employee` | `DEFINER` | `employees`, `employee_branch_history` | Locks employee `FOR UPDATE`; executes Section 9.1 atomically. |
| `rpc_change_wage` | `DEFINER` | `employee_wage_history` | Locks employee `FOR UPDATE`; executes Section 10 atomically. |
| `rpc_deactivate_branch` | `DEFINER` | `branches` | Locks branch `FOR UPDATE`; rejects if active employees exist. |
| `rpc_mark_all_full` | `DEFINER` | `attendance` | Rejects future `p_date`; inserts `'full'` for eligible unmarked employees with `ON CONFLICT DO NOTHING`. |
| `rpc_record_salary_payment` | `DEFINER` | `salary_payments` | Locks employee `FOR UPDATE`; enforces `amount > 0`, valid `salary_month` (1st of month), and idempotency via `UNIQUE (owner_id, idempotency_key)` (returning existing record if retried). |
| `rpc_void_salary_payment` | `DEFINER` | `salary_payments` | Locks payment `FOR UPDATE`; verifies `owner_id = v_owner_id`, `is_voided = false`, non-empty `void_reason`; sets `is_voided = true, voided_at = now(), void_reason = trim(p_reason)`. Cannot be un-voided. |

### 11.2 Database Triggers

1. **`trg_set_updated_at` (`BEFORE UPDATE` on all mutable tables):** Sets `NEW.updated_at = now()`.
2. **`trg_branches_guard_deactivation` (`BEFORE UPDATE` on `branches`):** Rejects changing `is_active` from `true` to `false` if any employee has `branch_id = NEW.id AND status = 'active'`.
3. **`trg_attendance_validate_and_enrich` (`BEFORE INSERT OR UPDATE` on `attendance`):**
   - Rejects `NEW.attendance_date > (now() AT TIME ZONE 'Asia/Kolkata')::date`.
   - Locks/reads `employees` to verify `NEW.owner_id = employee.owner_id`.
   - Resolves `employee_branch_history` covering `NEW.attendance_date`; raises exception if none exists (blocks pre-joining and archived-gap dates).
   - Sets `NEW.branch_id` from that matching `employee_branch_history` row.
   - Verifies an `employee_wage_history` row covers `NEW.attendance_date`; raises exception if missing.
4. **`trg_attendance_audit` (`AFTER INSERT OR UPDATE OR DELETE` on `attendance`, `SECURITY DEFINER`, `SET search_path = public, pg_temp`):**
   - **Proposed administrative restoration guard (absent from both migrations, do not rely on it):** If `current_setting('staffbook.restoring', true) = 'true'` AND the session belongs to a privileged DB admin role (`pg_has_role(session_user, 'postgres', 'MEMBER')` / `current_user IN ('postgres', 'supabase_admin')`), skips inserting duplicate audit events so restored `attendance_audit_log` rows remain exact. Authenticated app sessions cannot bypass auditing.
   - On `INSERT`: logs `action = 'insert'`, `new_status = NEW.status`, `new_branch_id = NEW.branch_id`, `attendance_date = NEW.attendance_date`.
   - On `UPDATE`: logs `action = 'update'` whenever `OLD.status IS DISTINCT FROM NEW.status OR OLD.branch_id IS DISTINCT FROM NEW.branch_id OR OLD.attendance_date IS DISTINCT FROM NEW.attendance_date`, recording `previous_status`, `new_status`, `previous_branch_id`, `new_branch_id`, `previous_attendance_date`, and `attendance_date`.
   - On `DELETE`: logs `action = 'clear'`, `previous_status = OLD.status`, `previous_branch_id = OLD.branch_id`, `attendance_date = OLD.attendance_date`.

---

## 12. Backup and Restoration Considerations

1. **Plan Verification (No Free-Plan Assumptions):**
   - Do **not** assume daily managed backups or Point-in-Time Recovery (PITR) are included on the Supabase free tier.
   - Before production deployment for Market N Basket Mart, verify Supabase plan backup retention, PITR availability, and upgrade costs, and configure automated backups + test a staging restore.
2. **Manual Versioned JSON Export (**BR-12**):**
   - Provided in **Settings** (export-only in Version 1; no JSON import UI required).
   - Exports a single versioned JSON file containing metadata (`schema_version`, `exported_at_utc`, `timezone`, `owner_id`) and **all 8 business tables**:
     1. `owner_settings`
     2. `branches`
     3. `employees`
     4. `employee_branch_history`
     5. `employee_wage_history`
     6. `attendance`
     7. `salary_payments`
     8. `attendance_audit_log`
   - **Security Exclusion:** Never include passwords, session tokens, auth secrets, or privileged Supabase API keys in any export.
3. **CSV Exports (**BR-12**):**
   - Provided for monthly **Summary** payroll reporting (and optional attendance export).
4. **Secure Administrative Restoration Procedure:**
   - Performed only by a database administrator via privileged SQL/CLI (`psql` / Supabase SQL Editor) inside an explicit transaction:
     1. Provision or locate target owner UUID in `auth.users`; remap `owner_id` (and `changed_by`) if restoring into a new project/account.
     2. Stop until a privileged restore path has been separately implemented and validated.
     3. Insert records in strict foreign-key order: `owner_settings` → `branches` → `employees` → `employee_branch_history` → `employee_wage_history` → `attendance` → `salary_payments` → `attendance_audit_log`.
     4. Verify row counts, exclusion constraints, and sample monthly salary totals before `COMMIT`.

---

## 13. Important Edge Cases

1. **Archive Date = Last Working Day + Same-Day Reactivation:**
   - Archiving on `2026-06-30` sets `effective_to = '2026-06-30'`; attendance on `2026-06-30` remains eligible, while `2026-07-01` onward is blocked.
   - Reactivation requires `reactivation_date > archived_at` (`>= 2026-07-01`) so intervals never overlap; if an employee was archived by mistake on `today_kolkata` and needs immediate reactivation on the same day, reopening is rejected unless `reactivation_date > archived_at` (or handled as an explicit undo-archive check only when `archived_at = today_kolkata` and no gap exists).
2. **Post-Payment Attendance Edits & Clearing (**BR-02**):**
   - Clearing or changing attendance after a payment is recorded updates `Earned` and `Balance` immediately and records an entry in `attendance_audit_log`, without modifying `salary_payments`. If `Paid > Earned`, status becomes `Advance / Overpaid`.
3. **Voiding a Mistaken Payment:**
   - If ₹5,000 was recorded instead of ₹500, the owner voids the ₹5,000 transaction with a reason (e.g., `"Typo in amount"`) and records a new ₹500 transaction with a fresh `idempotency_key`. Both appear in payment history; only ₹500 counts toward `Paid`.
4. **Double-Click / Network Retry on Payment Submission:**
   - Submitting the same payment form twice sends the same `idempotency_key`; `rpc_record_salary_payment` catches the conflict on `(owner_id, idempotency_key)` and returns the original payment row without creating a duplicate.
5. **Future Scheduled Wage Change Active Date Lookup:**
   - When a wage change is scheduled for the 1st of next month, `employee_wage_history` has two rows: current (`effective_to = month_end`) and future (`effective_from = next_month_start, effective_to = NULL`). Resolving current wage with `today_kolkata BETWEEN effective_from AND COALESCE(effective_to, 'infinity'::date)` ensures UI displays today's rate, not next month's rate.
6. **Odd Full-Day Wage 50% Calculation:**
   - `₹501.00` defaults to `ROUND(501.00 * 0.5, 2) = ₹250.50`, stored accurately in `NUMERIC(10, 2)`.
7. **Mid-Month Transfer & Single-Branch Reporting:**
   - Days worked in Branch A vs Branch B sum cleanly by `attendance.branch_id`; employee-wide `Paid` and `Balance` are labeled clearly without being double-counted across branch aggregates.

---

## 14. Architecture Review Resolution Summary & Pre-Migration Checklist

All previously open business and technical questions from `PROJECT_SPEC.md` and the initial design review have been resolved and incorporated into this specification:

| Topic | Finalized Resolution |
| --- | --- |
| **Attendance Eligibility & Future Dates** | Disallow pre-joining, archived-gap, and future dates (`> today_kolkata`); exclude ineligible/future dates from `unmarked_count`; allow historical edits for archived employees on employed dates; `Mark All Full` marks eligible unmarked employees only. |
| **Branch Transfers & Deactivation** | V1 transfers effective `today_kolkata`; reject transfers conflicting with existing attendance; branches soft-deactivated only (`is_active = false`), blocked while active employees remain. |
| **Branch-Wise Salary Reporting** | Earned wages follow `attendance.branch_id`; payments belong to `(employee_id, salary_month)`; `All Branches` counts each employee once; single-branch view distinguishes branch earned wages from employee-wide payment balance. |
| **Wage History & Rounding** | `NUMERIC(10, 2)`; default half-day = `ROUND(full * 0.5, 2)` (`₹501` → `₹250.50`); custom half-day preserved; effective `today_kolkata` or future only (no retroactive revisions); current wage resolved by `today_kolkata`. |
| **Payment Integrity & Statuses** | Immutable `salary_payments` with `is_voided`/`voided_at`/`void_reason` + `idempotency_key`; controlled RPC creation & voiding; 5 mutually exclusive statuses (`No Wages`, `Unpaid`, `Partial`, `Paid`, `Advance / Overpaid`). |
| **Salary Reminders** | Previous completed calendar months with `remaining_payable > 0`; auto-clears when `<= 0`. |
| **Security & Controlled Writes** | `REVOKE` direct write grants on controlled tables; hardened `SECURITY DEFINER` RPCs (`search_path`, ownership checks, restricted `EXECUTE`); `security_invoker = true` on all reporting views; `FOR UPDATE` concurrency locks; enhanced audit trigger with admin-only restore flag. |
| **Backup & Recovery** | Full 8-table versioned JSON export + CSV export (no secrets); no JSON import UI in V1; verify Supabase backup/PITR plan & costs before production. |

### Pre-Migration Readiness Checklist (Next Step)
- Confirm whether the pre-existing prototype files (`app/api/*`, `components/dashboard/*`, `lib/backend/*`, `supabase/schema.sql`, `supabase/seed.sql`) and unused packages (`bcryptjs`, `@vercel/analytics`) should be archived/removed before creating StaffBook's Phase 1 SQL migrations.
- Confirm Supabase project configuration (`ENABLE_SIGNUP = false`, owner account provisioning, and backup tier) prior to production launch.

## 15. Task 22.6.3 proposed authorization delta (not deployed)

The deployed baseline is described above. The separate 20261224000100 migration
supersedes its authorization rules only after approval and deployment.

- One administrator-controlled row in staffbook_private.staffbook_owner maps
  authorized_user_id to business_owner_id. Both initially equal the existing owner.
  The schema must remain outside the exposed schemas. A boolean primary key constrained
  to true allows at most one row. Missing or disabled means denial. No direct client
  grants or client provisioning path. The definer resolver must have a trusted owner.
- business_owner_id() consumes trusted PostgREST request claims, matches auth.uid()
  to the confirmed, enabled, unbanned account, checks role, explicit non-anonymous state,
  expiration, UUID shape and session ownership, and looks up auth.sessions by primary
  key with a not_after check. Invalid inputs yield no business key. It assumes gateway
  signature, issuer and audience validation. Never let clients set the database claim
  context. The scalar password_only() accepts a nonempty homogeneous array of password
  strings or method objects, validating timestamps when present. Any recovery, mixed,
  unknown or malformed method fails closed. Both formats are provisional pending live
  evidence. No authorization is inferred from refresh events or editable metadata.
- Existing policies retain USING and WITH CHECK per command. All eight tables retain
  forced RLS. The 15 policies compare owner_id with a scalar subquery so PostgreSQL
  can use a statement init plan. All four reporting views stay security invoker.
  Denied reads can yield empty results. All 12 RPCs call require_business_owner_id()
  before work, including ten definers and two invokers. Denied RPCs raise 42501.
  The business-date utility remains independent and exposes no business records.
- Both privileged attendance triggers check the mapped owner. The audit actor remains
  auth.uid(). The other three non-definer triggers and existing financial validations
  are unchanged. The migration does not implement the proposed administrative restore
  bypass in section 12. Privileged restores need a separately reviewed procedure;
  ordinary unauthenticated trigger writes now fail. No client-set restoration flag
  confers authority.
- The session lookup blocks subsequent statements once a revoked session disappears.
  JWT expiry, configured inactivity limits and actual deletion of a session row are
  distinct. An existing session row alone cannot prove all timeout rules. Long-running
  statements and older snapshots may observe prior state. No cross-request caching.
  Benchmark query plans, repeated view references, per-row trigger and default calls,
  bulk attendance marking, Auth joins and lock time before release.
- Application cutover, grant review, stable-key owner replacement and rollback are
  detailed in [the operations guide](supabase/OWNER_SECURITY.md). Future modules must
  enforce the authorization RPC server-side, derive business ownership from the database
  and never substitute the login ID after a replacement. The private registry is
  administrative configuration, excluded from end-user exports. Protect and verify its
  mapping separately during restoration.
