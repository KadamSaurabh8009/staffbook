<!-- BEGIN:nextjs-agent-rules -->

## This is NOT the Next.js you know

This version has breaking changes — APIs, conventions, and file structure may all differ from your training data. Read the relevant guide in `node_modules/next/dist/docs/` (resolved from this file's directory; in monorepos the `next` package may not be visible from the repo root) before writing any code. Heed deprecation notices.

This block is written and re-added by `next dev` — verify at `node_modules/next/dist/server/lib/generate-agent-files.js`. Removing it from a diff only re-creates the uncommitted change; committing it with your work keeps the tree clean.

<!-- END:nextjs-agent-rules -->

<!-- BEGIN:nextjs-agent-upgrade -->

## Next.js upgrade reminders

Upgrade reminders emitted by this project's installed Next.js CLI during `next dev` or `next build` are part of the `experimental.agentUpgrade` workflow. Follow these reminders' instructions while respecting user instructions declining upgrades.

<!-- END:nextjs-agent-upgrade -->

## StaffBook

StaffBook helps the owner of Market N Basket Mart manage attendance and daily wages
across branches on desktop and mobile. Use Next.js App Router, TypeScript, Tailwind CSS,
Supabase PostgreSQL and Auth, GitHub, and Vercel.

### Sources of truth

- `PROJECT_SPEC.md` defines approved requirements and business rules.
- `DATABASE_DESIGN.md` defines the approved schema and access model.
- `project_progress.md` records verified milestones and pending work.
- Check `package.json` for dependencies and relevant migrations for database implementation.
- Report conflicts before making changes. Get explicit approval before changing
  finalized database architecture or business rules.

### Business rules and security

- Use INR, Asia/Kolkata business dates, and calendar-month payroll.
- Each active employee belongs to one branch. Archive employees and deactivate
  branches instead of deleting them. Preserve history across transfers and reactivation.
- Allow Full, Half, Absent, or pending unmarked attendance on eligible dates through today.
  Mark All Full fills only unmarked entries. Historical edits use the wage effective
  on that date and recalculate earnings. Never apply wage changes retroactively.
- Track partial, full, and advance payments by employee and salary month across branches.
  Prevent double-counting. Correct payments by voiding and reissuing them. Preserve audit history.
- Restrict access to the owner via email and password. Keep public signup disabled.
  Enforce owner isolation with RLS and controlled RPCs. Never expose, log, or commit
  credentials, secrets, or privileged Supabase keys.

### Workflow

- Only one coding agent may modify the shared workspace at a time.
- Before resuming incomplete work, check Git status, the progress checkpoint, and
  existing implementation. Read only task-relevant files and avoid full repository scans.
- Work on one approved task at a time. Get approval before installing dependencies
  or running remote migrations. Never commit or push without explicit approval.
- Run relevant validation after implementation. Update `project_progress.md` after
  verified milestones. Keep summaries concise and include changed files, validation
  results, and unresolved issues.
