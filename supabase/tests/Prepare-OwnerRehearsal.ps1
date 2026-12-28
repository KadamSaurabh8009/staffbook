# Offline only. Returns a blocked SQL template, never opens a database connection.
[CmdletBinding()]
param([switch]$BindOwner, [switch]$DevelopmentCutover)
$ErrorActionPreference = 'Stop'

function Read-TransactionBody([string]$Path, [string]$Opening, [string]$Ending) {
    $source = (Get-Content -LiteralPath (Join-Path $PSScriptRoot $Path) -Raw -Encoding UTF8).Trim()
    $source = $source -replace '(?m)^\s*--[^\r\n]*', ''
    $source = $source.Trim()
    if (!$source.StartsWith($Opening) -or !$source.EndsWith($Ending)) {
        throw "Unexpected wrapper in $Path"
    }
    $body = $source.Substring($Opening.Length, $source.Length - $Opening.Length - $Ending.Length)
    if ($body -match '(?i)\b(BEGIN\s*;|START\s+TRANSACTION|COMMIT\b|ROLLBACK\b|PREPARE\s+TRANSACTION)') {
        throw "Unexpected transaction control in $Path"
    }
    return $body.Trim()
}

$migration = Read-TransactionBody '../migrations/20261224000100_owner_session_security.sql' 'BEGIN;' 'COMMIT;'
$catalog = Read-TransactionBody 'owner_security_catalog.sql' 'BEGIN READ ONLY;' 'ROLLBACK;'
$fixture = Read-TransactionBody 'owner_session_security.sql' 'BEGIN;' 'ROLLBACK;'
$prefix = @'
BEGIN;
SET LOCAL search_path = pg_catalog, pg_temp;
SET LOCAL staffbook.claims_verified = 'PENDING_EVIDENCE';
DO $selection$
DECLARE
  selected uuid;
BEGIN
  IF current_setting('staffbook.claims_verified') <> 'yes' THEN
    RAISE EXCEPTION 'Blocked pending evidence and approval';
  END IF;
  IF current_user <> session_user THEN
    RAISE EXCEPTION 'Use the trusted migration login directly for RESET ROLE';
  END IF;
  SELECT id INTO STRICT selected FROM auth.users
    WHERE encode(sha256(convert_to('OWNER_NONCE' || id::text, 'UTF8')), 'hex') = 'OWNER_MATCH';
  PERFORM set_config('staffbook.provision_user', selected::text, true);
END;
$selection$;
'@

# Only after approval. Bind a one-use selector without putting a UUID in editor history.
if ($BindOwner) {
    $secret = Read-Host 'Independently verified existing owner UUID' -AsSecureString
    $sha = [Security.Cryptography.SHA256]::Create()
    try {
        $id = [guid]::Empty
        if (![guid]::TryParse(([pscredential]::new('owner',$secret)).GetNetworkCredential().Password, [ref]$id) -or $id -eq [guid]::Empty) {
            throw 'Invalid owner selection'
        }
        $nonce = [guid]::NewGuid().ToString('N')
        $bytes = [Text.Encoding]::UTF8.GetBytes($nonce + $id.ToString('D'))
        $digest = [BitConverter]::ToString($sha.ComputeHash($bytes)).Replace('-','').ToLowerInvariant()
        $prefix = $prefix.Replace('OWNER_NONCE',$nonce).Replace('OWNER_MATCH',$digest)
    } finally {
        $secret.Dispose()
        $sha.Dispose()
    }
}

$policyCheck = @'
DO $policies$
BEGIN
  IF (SELECT count(*) FROM pg_policy p JOIN pg_class c ON c.oid = p.polrelid
      WHERE c.relnamespace = 'public'::regnamespace
        AND c.relname IN ('owner_settings','branches','employees','employee_branch_history',
          'employee_wage_history','attendance','salary_payments','attendance_audit_log')
        AND p.polroles = ARRAY['authenticated'::regrole::oid] AND p.polpermissive
        AND p.polname = c.relname || '_' || CASE p.polcmd WHEN 'r' THEN 'select'
          WHEN 'a' THEN 'insert' WHEN 'w' THEN 'update' WHEN 'd' THEN 'delete' END || '_own'
        AND (p.polqual IS NOT NULL) = (p.polcmd IN ('r','w','d'))
        AND (p.polwithcheck IS NOT NULL) = (p.polcmd IN ('a','w'))
        AND EXISTS (SELECT FROM pg_depend d WHERE d.classid = 'pg_policy'::regclass
          AND d.objid = p.oid AND d.refclassid = 'pg_proc'::regclass
          AND d.refobjid = 'staffbook_private.business_owner_id()'::regprocedure)) <> 15 THEN
    RAISE EXCEPTION 'Unexpected policy binding, command or role';
  END IF;
END;
$policies$;
'@
if ($DevelopmentCutover) {
    # Candidate holds exclusive locks through this final empty-project check.
    # Never include the fixture or emit a commit, even with owner binding.
    $fixture = @'
DO $empty_development$
BEGIN
  IF EXISTS (SELECT FROM public.owner_settings) OR EXISTS (SELECT FROM public.branches)
    OR EXISTS (SELECT FROM public.employees) OR EXISTS (SELECT FROM public.employee_branch_history)
    OR EXISTS (SELECT FROM public.employee_wage_history) OR EXISTS (SELECT FROM public.attendance)
    OR EXISTS (SELECT FROM public.salary_payments) OR EXISTS (SELECT FROM public.attendance_audit_log)
    OR (SELECT count(*) FROM staffbook_private.staffbook_owner
        WHERE enabled AND singleton AND authorized_user_id = business_owner_id
          AND authorized_user_id = current_setting('staffbook.provision_user')::uuid) <> 1 THEN
    RAISE EXCEPTION 'Empty development cutover prerequisites failed';
  END IF;
END;
$empty_development$;
'@
}
$sql = @($prefix,$migration,$catalog,$policyCheck,$fixture,'SET CONSTRAINTS ALL IMMEDIATE;','ROLLBACK;') -join "`n"
if (!$sql.Contains('PENDING_EVIDENCE') -or !$sql.Contains('Candidate catalog checks passed') -or
    ($DevelopmentCutover -and (!$sql.Contains('DO $empty_development$') -or
      $sql -match 'DO \$fixture\$|request\.jwt\.claims|SET LOCAL ROLE|SB-rehearsal')) -or
    (!$DevelopmentCutover -and !$sql.Contains('DO $restored$')) -or $sql -match '(?i)\bCOMMIT\b') {
    throw 'Incomplete or unsafe template'
}
return $sql
