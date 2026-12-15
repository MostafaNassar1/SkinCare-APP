# Starts the SkinCare PRODUCTION server on this laptop and opens the public ngrok address
# (Phase 6 Step 1: the laptop is the server, started by hand for testing and the presentation).
#
#   1. loads the production settings (secret file, never in the repository)
#   2. backs up the production database (keeps the last 14 copies)
#   3. checks the database against the code's migrations (asks before upgrading, refuses an older code)
#   4. starts the backend on 127.0.0.1:8001 (reachable only through the tunnel; dev keeps port 8000)
#   5. opens the tunnel https://<domain> -> 127.0.0.1:8001
# Close the window or press Ctrl+C to stop everything. Nothing secret is ever printed.

param(
    [string]$Secrets = 'C:\SkinCareData\secrets',
    [string]$BackupDir = 'C:\SkinCareData\backups\production',
    [string]$LogDir = 'C:\SkinCareData\logs\production',
    [int]$Port = 8001,
    [string]$Domain = 'fame-battalion-corridor.ngrok-free.dev',
    [int]$KeepBackups = 14
)

$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $PSScriptRoot
$Backend = Join-Path $Root 'backend'
$Python = Join-Path $Backend '.venv\Scripts\python.exe'
$PgBin = 'C:\Program Files\PostgreSQL\16\bin'
$EnvFile = Join-Path $Secrets 'backend-production.env'
$NgrokConfig = Join-Path $Secrets 'ngrok.yml'
$Ngrok = Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Packages\Ngrok.Ngrok_Microsoft.Winget.Source_8wekyb3d8bbwe\ngrok.exe'

function Write-Step([string]$text) { Write-Host "`n== $text" -ForegroundColor Cyan }
function Stop-WithError([string]$text) {
    Write-Host "`nNOT STARTED: $text" -ForegroundColor Red
    Read-Host 'Press Enter to close'
    exit 1
}

$Host.UI.RawUI.WindowTitle = 'SkinCare server (production)'
Set-Location $Backend

# ---- 1. settings ---------------------------------------------------------------------------
Write-Step 'Production settings'
# Windows Defender flagged ngrok 3.39 as "Trojan:Win32/Kepavll!rfn" on 2026-12-15 (a false alarm: the file is signed
# by ngrok, Inc.) and removed or blocked it; the fix is a Defender exclusion for this ONE file (deploy/README.md)
$ngrokHelp = "ngrok cannot run. If Windows Security removed or blocked it, see 'Windows Defender and ngrok' in deploy\README.md"
if (-not (Test-Path $Ngrok)) { Stop-WithError "missing: $Ngrok`n$ngrokHelp" }
try { $null = & $Ngrok version 2>&1; $ngrokOk = ($LASTEXITCODE -eq 0) } catch { $ngrokOk = $false }
if (-not $ngrokOk) { Stop-WithError $ngrokHelp }
foreach ($file in $EnvFile, $NgrokConfig, $Python, (Join-Path $PgBin 'pg_dump.exe')) {
    if (-not (Test-Path $file)) { Stop-WithError "missing: $file" }
}
# The settings go into THIS window's environment only (they override backend/.env)
foreach ($line in Get-Content $EnvFile) {
    if ($line -match '^\s*([A-Z_][A-Z0-9_]*)=(.*)$') { Set-Item "env:$($Matches[1])" $Matches[2] }
}
if ($env:ENVIRONMENT -ne 'production') { Stop-WithError "ENVIRONMENT=production is missing in $EnvFile" }
$branch = (git -C $Root rev-parse --abbrev-ref HEAD).Trim()
$commit = (git -C $Root log -1 --format='%h %s').Trim()
Write-Host "database $env:DB_NAME as $env:DB_USER, code on branch $branch ($commit)"
if ($branch -ne 'main') {
    Write-Host "Note: this is not main. Real users get the code of '$branch'." -ForegroundColor Yellow
}
if (Get-NetTCPConnection -State Listen -LocalPort $Port -ErrorAction SilentlyContinue) {
    Stop-WithError "port $Port is already in use: is the production server already running in another window?"
}

# ---- 2. backup -----------------------------------------------------------------------------
Write-Step 'Backup of the production database'
New-Item -ItemType Directory -Force -Path $BackupDir, $LogDir | Out-Null
$stamp = Get-Date -Format 'yyyy-MM-dd_HHmmss'
$backup = Join-Path $BackupDir "$($env:DB_NAME)_$stamp.dump"
$env:PGPASSWORD = $env:DB_PASSWORD  # pg_dump reads it from the environment: never on the command line
& (Join-Path $PgBin 'pg_dump.exe') --host $env:DB_HOST --port $env:DB_PORT --username $env:DB_USER `
    --dbname $env:DB_NAME --format custom --no-owner --file $backup
$dumpExit = $LASTEXITCODE
Remove-Item env:PGPASSWORD
if ($dumpExit -ne 0 -or -not (Test-Path $backup) -or (Get-Item $backup).Length -eq 0) {
    Remove-Item $backup -ErrorAction SilentlyContinue
    Stop-WithError 'the backup failed (see the message above): the server is not started without one'
}
Write-Host ("saved {0} ({1:N0} KB)" -f $backup, ((Get-Item $backup).Length / 1KB))
$old = Get-ChildItem $BackupDir -Filter "$($env:DB_NAME)_*.dump" | Sort-Object Name -Descending | Select-Object -Skip $KeepBackups
foreach ($file in $old) { Remove-Item $file.FullName; Write-Host "removed old backup $($file.Name)" }

# ---- 3. migrations -------------------------------------------------------------------------
Write-Step 'Database version'
& $Python -m app.scripts.migration_status
$status = $LASTEXITCODE
if ($status -eq 10) {
    $answer = Read-Host 'Apply these database changes to PRODUCTION now? (the backup above was just made) [y/N]'
    if ($answer -notmatch '^(y|yes)$') { Stop-WithError 'database changes not applied' }
    & $Python -m alembic upgrade head
    if ($LASTEXITCODE -ne 0) { Stop-WithError "the upgrade failed: restore $backup (see deploy/README.md)" }
} elseif ($status -ne 0) {
    Stop-WithError 'the database is newer than this code (another branch?): check out the right branch first'
}

# ---- 4. backend ----------------------------------------------------------------------------
Write-Step "Backend on 127.0.0.1:$Port"
$serverLog = Join-Path $LogDir "server_$stamp.log"
$serverErr = Join-Path $LogDir "server_$stamp.err.log"
# same window (closing it stops the server too), output in log files so ngrok's screen stays readable
$server = Start-Process -FilePath $Python -NoNewWindow -PassThru `
    -ArgumentList '-m', 'uvicorn', 'app.main:app', '--host', '127.0.0.1', '--port', "$Port", '--workers', '1', '--no-access-log' `
    -RedirectStandardOutput $serverLog -RedirectStandardError $serverErr
$ready = $false
for ($i = 0; $i -lt 60 -and -not $server.HasExited; $i++) {
    Start-Sleep -Seconds 1
    try {
        $health = Invoke-RestMethod "http://127.0.0.1:$Port/health" -TimeoutSec 3
        if ($health.status -eq 'ok') { $ready = $true; break }
    } catch { }
}
if (-not $ready) {
    if (-not $server.HasExited) { Stop-Process -Id $server.Id -Force }
    Get-Content $serverErr -Tail 15 -ErrorAction SilentlyContinue
    Stop-WithError "the backend did not start (log: $serverErr)"
}
Write-Host "backend ready (log: $serverErr)"

# ---- 5. tunnel -----------------------------------------------------------------------------
Write-Step "Public address https://$Domain"
Write-Host 'The app works while this window is open. Ctrl+C or closing the window stops everything.' -ForegroundColor Green
try {
    & $Ngrok http "http://127.0.0.1:$Port" --url "https://$Domain" --config $NgrokConfig
} finally {
    if (-not $server.HasExited) { Stop-Process -Id $server.Id -Force }
    Write-Host 'Server stopped.'
}
