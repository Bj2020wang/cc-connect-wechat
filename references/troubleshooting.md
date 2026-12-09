# cc-connect Troubleshooting Guide

> **Note:** Sections mentioning CC Switch (GUI blank in RDP, provider sync, model not
> switching after CC Switch change, provider list empty) apply only to the legacy
> `install_all.ps1` flow or manual CC Switch installs. The recommended
> `install_wechat_assistant.ps1` does NOT install CC Switch — DeepSeek is configured
> directly in `~/.claude/settings.json`. For those installs, change models via
> `-Model <name>` or by editing settings.json, then `cc-connect daemon restart`.

## Service Status is "Paused"

**Symptom:** `Get-Service cc-connect` shows `Paused` status. Service stderr log shows
repeated "config loaded" entries every 5 seconds with no further output.

**Cause:** The service runs as LocalSystem, which does not have the user's PATH environment
variable. cc-connect cannot find the `claude` command, crashes immediately, and NSSM pauses
the service.

**Fix:** Inject the full PATH and user environment variables into the service:

```powershell
$nssm = "C:\Program Files\nssm\nssm.exe"
net stop cc-connect
& $nssm set cc-connect AppEnvironmentExtra "PATH=$env:PATH" "HOME=$env:USERPROFILE" "USERPROFILE=$env:USERPROFILE" "APPDATA=$env:APPDATA"
net start cc-connect
```

Verify `claude` is in PATH:
```powershell
where.exe claude
# Should output: C:\Users\<username>\AppData\Roaming\npm\claude
```

---

## WeChat Shows "暂无法连接" (Cannot Connect)

**Symptom:** WeChat messages to the bot return "暂无法连接" error.

**Cause:** The cc-connect process is not running. This typically happens after RDP
disconnection (if running in foreground/hidden window mode) or after a server restart.

**Fix (if not using service mode):**
```powershell
# Check if process is running
Get-Process | Where-Object { $_.ProcessName -like "*cc-connect*" }

# If empty, restart:
Remove-Item "$env:USERPROFILE\.cc-connect\.config.toml.lock" -ErrorAction SilentlyContinue
Start-Process -FilePath "C:\Program Files\cc-connect\cc-connect.exe" -WindowStyle Hidden
```

**Permanent fix:** Register as Windows service (see `scripts/setup_ccconnect_service.ps1`).
The service runs in Session 0, independent of RDP sessions.

**Fix (if using service mode):**
```powershell
net stop cc-connect
net start cc-connect
Get-Service cc-connect | Select-Object Name, Status
```

---

## WeChat Shows "启动 AGENT 会话失败" (Agent Session Failed)

**Symptom:** WeChat message returns "错误，启动AGENT会话失败".

**Cause:** The `work_dir` in config.toml points to a non-existent path (e.g., the default
`/path/to/your/project` placeholder, or a Unix-style path on Windows).

**Fix:** Edit config.toml and set `work_dir` to a real Windows directory using double
backslashes:

```toml
[projects.agent.options]
work_dir = "C:\\Users\\<username>"
```

Also verify Claude Code is installed: `claude --version`

---

## RDP Disconnection Kills the Process

**Symptom:** cc-connect process dies when RDP session is disconnected.

**Cause:** When running via `Start-Process -WindowStyle Hidden` or directly in PowerShell,
the process is tied to the user's Windows session. RDP disconnection ends the session and
all associated processes.

**Fix:** Register cc-connect as a Windows service using NSSM. Services run in Session 0,
which is independent of user sessions:

```powershell
& "scripts/setup_ccconnect_service.ps1"
```

---

## Multiple Instance Lock Conflict

**Symptom:** cc-connect fails to start with "acquired instance lock" error, or a second
instance exits immediately.

**Cause:** Another cc-connect process is already running and holding the
`.config.toml.lock` file. Only one instance can run at a time.

**Fix:**
```powershell
# Kill all instances
Get-Process | Where-Object { $_.ProcessName -like "*cc-connect*" } | Stop-Process -Force
# Remove stale lock file
Remove-Item "$env:USERPROFILE\.cc-connect\.config.toml.lock" -ErrorAction SilentlyContinue
# Start fresh
Start-Process -FilePath "C:\Program Files\cc-connect\cc-connect.exe" -WindowStyle Hidden
```

---

## NSSM Download Fails (nssm.cc 503)

**Symptom:** `Invoke-WebRequest` to nssm.cc returns 503 Service Temporarily Unavailable.

**Cause:** The official nssm.cc website is frequently down or rate-limited.

**Fix:** Use the GitHub mirror instead:
- URL: `https://github.com/fightroad/nssm/releases/download/v3.0.0/nssm-win64-Release.zip`
- This is a Chinese-maintained fork with releases on GitHub, more reliable than nssm.cc.

The bundled `setup_ccconnect_service.ps1` script already uses this mirror.

---

## CC Switch GUI Blank in RDP

**Symptom:** CC Switch desktop app opens but shows a blank/white window. No UI renders.

**Cause:** CC Switch uses WebView2 (Tauri). In RDP environments, GPU acceleration causes
rendering failures.

**Fix:** Disable GPU acceleration for WebView2 globally:

```powershell
[Environment]::SetEnvironmentVariable(
  "WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS",
  "--disable-gpu",
  "User"
)
```

Restart CC Switch (right-click tray icon -> Exit, then relaunch).

---

## Feishu Platform Error Spam

**Symptom:** cc-connect logs show repeated Feishu errors: "app_id is invalid",
"failed to get bot open_id".

**Cause:** The default config.toml includes a Feishu platform section with placeholder
credentials. If not using Feishu, this causes error spam.

**Fix:** Comment out or delete the Feishu platform section in config.toml:

```toml
# [[projects.platforms]]
# type = "feishu"
# [projects.platforms.options]
# app_id = "your-feishu-app-id"
# app_secret = "your-feishu-app-secret"
```

---

## Finding Your WeChat ID for allow_from

**Symptom:** Need to set `allow_from` but don't know the WeChat ID format.

**Fix:**
1. Start cc-connect (foreground or service mode)
2. Send any message from WeChat to the bot
3. Check logs for the `user=` field:
   ```
   level=INFO msg="message received" platform=weixin user=o9cqXXXXXXXXXXXXXXXXXXXXXXX@im.wechat
   ```
4. Use that value in config.toml:
   ```toml
   allow_from = "o9cqXXXXXXXXXXXXXXXXXXXXXXX@im.wechat"
   admin_from = "o9cqXXXXXXXXXXXXXXXXXXXXXXX@im.wechat"
   ```

---

## Model Not Switching After CC Switch Change

**Symptom:** Switched provider in CC Switch, but WeChat bot still responds with the old model.

**Cause:** CC Switch updates `~/.claude/settings.json` instantly, but cc-connect's running
Claude Code session has already loaded the old config into memory. The new provider settings
only take effect when Claude Code restarts.

**Fix:** Restart the cc-connect service after switching providers in CC Switch:

```powershell
net stop cc-connect
net start cc-connect
```

Verify the new config is in place:
```powershell
Get-Content "$env:USERPROFILE\.claude\settings.json" | ConvertFrom-Json | Select-Object -ExpandProperty env
```

You should see the new `ANTHROPIC_BASE_URL`, `ANTHROPIC_AUTH_TOKEN`, and `ANTHROPIC_MODEL`.

---

## CC Switch Cannot Find Claude Code

**Symptom:** CC Switch shows "Claude Code not found" or provider switching doesn't write
to settings.json.

**Cause:** CC Switch looks for Claude Code's config at `~/.claude/settings.json`. If Claude
Code was never run, this file may not exist.

**Fix:** Run Claude Code once to initialize its config:
```powershell
claude --version
# Then launch claude once and exit
claude
# Press Ctrl+C or type /exit
```

Now check that `~/.claude/settings.json` exists:
```powershell
Test-Path "$env:USERPROFILE\.claude\settings.json"
```

---

## CC Switch Provider List is Empty

**Symptom:** CC Switch opens but shows no providers.

**Cause:** First run — no providers configured yet.

**Fix:** Click "Add Provider" and either:
1. Select from 50+ built-in presets (recommended)
2. Create a custom provider with your API key and base URL

You need at least one provider configured and activated for Claude Code to work.

---

## PowerShell Call Operator Error with Quoted Paths

**Symptom:** Running `& "path1" "path2"` in PowerShell gives "unexpected token" parser error.

**Cause:** PowerShell requires the `&` call operator when executing a command with a quoted
path. Without `&`, PowerShell interprets the quoted string as a string literal, not a command.

**Fix:** Always use `&` before the executable path:
```powershell
# Wrong:
"C:\path\to\python.exe" "C:\path\to\script.py"

# Right:
& "C:\path\to\python.exe" "C:\path\to\script.py"
```

---

# Runtime Issues (after successful install)

These are covered in detail in **`quota_and_sessions.md`**. Quick pointers:

## WeChat Stuck on "对方正在输入" / Quota Exhausted

**Symptom:** Bot shows typing indicator for a long time, no reply, or send fails with
`ret=-2 prepare failed`.

**Cause:** ilink has a **server-side outbound quota** — only bot-to-user messages consume
it, charged by message count + length. A long report split into 10+ WeChat messages burns
it quickly. Dense bursts also trigger a ~1 hour cooldown. **Client side cannot bypass it.**

**Fix (three layers):**
1. `config.toml`: enable `[outgoing_rate_limit.platforms.weixin]` (0.5/s, burst 1) and
   `[display] mode = "compact"` with thinking/tool/footer messages off.
2. Project `CLAUDE.md`: short replies (<=800 chars) direct; long reports must NOT be sent
   as WeChat long text.
3. Long reports: save local Markdown → `python scripts/publish_report.py <report.md>` →
   GitHub Pages URL → WeChat gets ONE <=200-char summary + one link.

If quota is truly exhausted: re-scan QR with `weixin new --project <name> ...`, and the
user MUST send one WeChat message afterwards to bind `context_token`. QR codes expire in
~5 minutes — scan immediately, otherwise "网络错误".

## CLAUDE.md / Config Changes Not Taking Effect

**Symptom:** Edited CLAUDE.md (or switched model), restarted the service, but WeChat still
replies with long full reports / old behavior.

**Cause:** cc-connect keeps one long-lived session per chat window. `CLAUDE.md` loads only
when a session is **created**; restarting the service does not refresh existing sessions.

**Fix:** Send `/new` in WeChat → "✅ 新会话已创建" → new session (`s2`) becomes active,
old `s1` history is cleared, and the latest CLAUDE.md is loaded.
Check with `cc-connect sessions list` and `cc-connect sessions show 1 -n 5`.

Fallback (if `/new` unavailable): stop service FIRST → backup `~/.cc-connect/sessions/`
→ replace with empty dir → start service. Never edit session files while the service runs.

## Cron Prompt Changes Being Reverted

**Symptom:** Edited `crons/jobs.json` directly; after a service restart the old prompt is back.

**Cause:** The service holds cron config in memory and writes it back on shutdown/restart.

**Fix:** Always use `cc-connect cron edit` (or `cron add` / `cron del`). Verify with
`cc-connect cron info <id> prompt`.

## Heavy Cron Job Hangs With No Output

**Symptom:** Job runs 60+ minutes, session has only 1 user message, no report file,
`claude.exe` CPU near zero.

**Cause:** Complex multi-step research jobs hang waiting on API/tool calls.

**Fix:** Kill only the zombie `claude.exe` PID (`taskkill /PID <n> /F`), not the whole
service. Prefer deleting heavy jobs (`cc-connect cron del <id>`) and keeping lightweight
ones. Light jobs finish reliably in ~3-6 minutes.

## Report Link Returns 404 / Chinese Filename Fails

**Fix:** GitHub Pages needs ~1 minute to build — wait and retry. Chinese report names
must be URL-encoded (`urllib.parse.quote`) both in the API path and the returned public
link, otherwise GitHub returns 404. See `scripts/publish_report.py` for a working version.

## Service Commands Blocked by Security Policy

**Symptom:** `sc.exe` / `wmic.exe` refused by a program blacklist.

**Fix:** Do NOT attempt workarounds. Use NSSM directly:
`& "C:\Program Files\nssm\nssm.exe" status|start|stop|restart cc-connect`.

## New One-Click Installer: QR PNG Does Not Open

**Symptom:** `install_wechat_assistant.ps1` prints "QR image was not generated" or the
PNG does not open automatically.

**Fix:** The image is saved to `%USERPROFILE%\Desktop\wechat-qr.png`. Open it manually.
If it was never created, run the binding command directly:

```powershell
cc-connect weixin setup --qr-image "$env:USERPROFILE\Desktop\wechat-qr.png" --set-allow-from-empty
```

QR codes expire in ~5 minutes. Re-run the installer with `-Rebind` if it expired.

## New One-Click Installer: Node Installed but `node` Not Found

**Symptom:** The MSI/winget step succeeds, but the script says Node.js is still missing.

**Cause:** The current process has a stale PATH.

**Fix:** Close the PowerShell window and re-run the installer. The script refreshes
PATH on each run; a new process picks up the updated environment.

## New One-Click Installer: DeepSeek 401 / Model Not Found

**Symptom:** WeChat replies with an authentication error or "model not found".

**Fix:** Check `~/.claude/settings.json`:
- `ANTHROPIC_BASE_URL` must be `https://api.deepseek.com/anthropic` (no `/v1`)
- `ANTHROPIC_AUTH_TOKEN` must be a valid DeepSeek key
- Model defaults to `deepseek-v4-flash`; pass `-Model <exact-model-id>` if your account
  uses a different identifier
- Re-run the installer to replace the key; it prompts with hidden input

## New One-Click Installer: CC Switch Provider Sync Skipped

**Symptom:** Warning says Python not found, database missing, or schema mismatch.

**Impact:** None — DeepSeek is already active in Claude Code via `settings.json`.
CC Switch is still installed and can be used manually later.

**Fix (optional):** Install Python 3 and re-run the installer to sync the provider into
CC Switch's SQLite database. The script backs up the database before writing.

## New One-Click Installer: UAC Does Not Appear

**Symptom:** Running from WorkBuddy's built-in terminal does nothing.

**Cause:** The built-in shell cannot display the UAC prompt triggered by self-elevation.

**Fix:** Open a normal Administrator PowerShell window from the Start menu and run the
script there. Do not run it from an IDE-integrated terminal.

## New One-Click Installer: Daemon Status Is Failed

**Symptom:** `cc-connect daemon install` succeeds but status is Failed.

**Fix:** Inspect logs and restart:

```powershell
cc-connect daemon logs -n 80
cc-connect daemon restart --force
```

Make sure `config.toml` has a non-empty WeChat token and that `claude --version` works
in a normal terminal. The daemon uses Windows Task Scheduler, not NSSM.
