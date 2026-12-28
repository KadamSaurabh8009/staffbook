-- Post-deployment containment only. No automatic re-enable, no DDL or Auth writes.
-- Default is a rollback rehearsal. See OWNER_SECURITY.md for the approval gates.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL search_path = pg_catalog, pg_temp;
DO $disable$
BEGIN
  IF NOT EXISTS (SELECT FROM pg_class WHERE oid = 'staffbook_private.staffbook_owner'::regclass
                 AND relowner = current_user::regrole::oid) THEN
    RAISE EXCEPTION 'Registry owner required';
  END IF;
  UPDATE staffbook_private.staffbook_owner SET enabled = false, updated_at = statement_timestamp()
    WHERE singleton;
  IF NOT FOUND OR EXISTS (SELECT FROM staffbook_private.staffbook_owner WHERE enabled) THEN
    RAISE EXCEPTION 'Containment could not be confirmed';
  END IF;
END;
$disable$;
-- After explicit incident approval only, replace the final ROLLBACK with COMMIT
-- in a private execution copy. Verify on a separate connection before resuming.
ROLLBACK;
