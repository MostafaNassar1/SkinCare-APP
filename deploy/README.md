# Running the production server (Phase 6 Step 1)

The laptop is the server. It runs only when started by hand (testing, the presentation), and phones
reach it from anywhere through ngrok's free tunnel:

```
Phone (any network) --https--> fame-battalion-corridor.ngrok-free.dev (ngrok) --tunnel--> 127.0.0.1:8001 (this laptop)
                                                                              backend --> PostgreSQL 16, skincare_app_prod
```

Why this and not a cloud host: no payment card and no host's free plan with enough memory for the
scan models (~550 MB) without one (Oracle, Azure, Render... compared on 2026-12-13). Limits: online only
while the laptop and its internet are on; reminders and the 11:00 forecast are sent only while it runs;
ngrok's free plan (1 GB out, 20,000 requests a month) suits testers, not a public launch; ngrok ends
the https connection, so its servers could technically read the traffic (said in the privacy notice).

## Start and stop

Double-click **Start SkinCare server.cmd** (a copy is on the Desktop). The window shows each step:

1. production settings from `C:\SkinCareData\secrets\backend-production.env` (never committed)
2. a backup of `skincare_app_prod` into `C:\SkinCareData\backups\production` (the last 14 are kept);
   no backup = no start
3. the database version against the code (`python -m app.scripts.migration_status`): new migrations
   are applied only after you answer `y`; a database NEWER than the code (another branch checked out)
   is refused
4. the backend on `127.0.0.1:8001`, one worker (the scheduler and the AI models must exist only once);
   logs in `C:\SkinCareData\logs\production`
5. the ngrok tunnel (`C:\SkinCareData\secrets\ngrok.yml`, local request viewer off)

Close the window or press Ctrl+C to stop everything. The development server keeps port 8000 and the
`skincare_app` database, so both can run at the same time.

Check from anywhere: `https://fame-battalion-corridor.ngrok-free.dev/health` → `{"status":"ok",...}`.
Production does not serve `/docs`.

## Windows Defender and ngrok

On 2026-12-15 Windows Defender flagged ngrok 3.39.14 as `Trojan:Win32/Kepavll!rfn` (a detection by reputation:
tunnel programs are often misused by attackers) and removed it two seconds after the server started; the start
script then stopped the server, as designed. The fix, done once:

1. Reinstall from the official source: `winget install --id Ngrok.Ngrok --exact --force`, then `ngrok update`.
2. Check the file before allowing it: `Get-AuthenticodeSignature <path to ngrok.exe>` must say `Valid`, signed by
   `CN="ngrok, Inc."` (EV certificate from DigiCert). If not: do NOT add the exclusion.
3. In PowerShell **as Administrator**, allow that ONE file (not its folder):
   `Add-MpPreference -ExclusionPath "C:\Users\user\AppData\Local\Microsoft\WinGet\Packages\Ngrok.Ngrok_Microsoft.Winget.Source_8wekyb3d8bbwe\ngrok.exe"`

The exclusion stays after restarts and after `ngrok update` (same path). The start script runs `ngrok version` first
and stops with a clear message if ngrok is missing or blocked. Trade-off for the report: Defender no longer scans that
one file; the risk is limited to the official, signed copy in one exact place.

## Restore a backup

Stop the server first. Then, in PowerShell (the admin password is `DB_PASSWORD` in `backend/.env`):

```powershell
$env:PGPASSWORD = '<postgres admin password>'
$pg = 'C:\Program Files\PostgreSQL\16\bin'
$file = 'C:\SkinCareData\backups\production\skincare_app_prod_YYYY-MM-DD_HHMMSS.dump'
& "$pg\psql.exe" -h 127.0.0.1 -p 5433 -U postgres -d postgres -c "DROP DATABASE skincare_app_prod WITH (FORCE)"
& "$pg\psql.exe" -h 127.0.0.1 -p 5433 -U postgres -d postgres -c "CREATE DATABASE skincare_app_prod OWNER skincare_app"
& "$pg\psql.exe" -h 127.0.0.1 -p 5433 -U postgres -d postgres -c "REVOKE CONNECT, TEMPORARY ON DATABASE skincare_app_prod FROM PUBLIC; GRANT CONNECT, TEMPORARY ON DATABASE skincare_app_prod TO skincare_app"
& "$pg\pg_restore.exe" -h 127.0.0.1 -p 5433 -U postgres -d skincare_app_prod --no-owner --role skincare_app $file
Remove-Item env:PGPASSWORD
```

Everything restored belongs to `skincare_app` again (`--role`). Then start the server as usual.

## Locked out of the admin website

5 wrong passwords lock an admin email for 15 minutes. Wait, or lift the lock on the laptop, in a new
PowerShell window (the server may keep running; close the window afterwards, it holds the production settings):

```powershell
cd <repo>\backend
foreach ($line in Get-Content 'C:\SkinCareData\secrets\backend-production.env') {
    if ($line -match '^\s*([A-Z_][A-Z0-9_]*)=(.*)$') { Set-Item "env:$($Matches[1])" $Matches[2] }
}
.venv\Scripts\python.exe -m app.scripts.unlock_admin --email you@example.com
```

It must print `Database: skincare_app_prod`. The same way runs `create_admin` for the production database.

## How production was set up (2026-12-14, once)

- PostgreSQL 16 asks a password on every connection (`pg_hba.conf`: `trust` → `scram-sha-256`) and
  listens only on the laptop (`listen_addresses = 'localhost'`); the `postgres` password is strong.
- Login `skincare_app` (no admin rights) owns `skincare_app_prod` and cannot open the dev database.
- `alembic upgrade head` as `skincare_app`, then `python -m app.scripts.import_osm_places` (1,338
  places) and the 32 product picture links copied from the dev database (same Cloudinary pictures).
- `ENVIRONMENT=production` + its own `JWT_SECRET` (dev tokens never work here); production refuses
  unsafe settings at start-up (`app/core/config.py`, `production_is_safe`).
- The app sends `User-Agent: SkinCare/<version>`, so ngrok never shows it its browser warning page.
