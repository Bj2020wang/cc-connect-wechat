---
name: cc-connect-wechat
description: |
  One-click install: connect personal WeChat (个人微信) to Claude Code via cc-connect,
  with DeepSeek configured directly in ~/.claude/settings.json (no CC Switch needed).
  Also covers runtime best practices:
  ilink quota saving, long-report delivery via GitHub Pages link (short WeChat summary),
  cron job rules, and /new session reset. Triggers on: 微信接入Claude、cc-connect安装、
  cc-connect setup、个人微信连AI、微信机器人Claude、connect wechat to claude code、
  one-click cc-connect install、AI编程微信助手、ilink额度、省额度、长报告、对方正在输入、
  cc-connect卡顿、清理会话、/new、定时任务卡住
---

# cc-connect-wechat: One-Click Install

Connect personal WeChat to Claude Code. The recommended installer sets up
everything automatically: Node.js, Claude Code, DeepSeek (written directly to
`~/.claude/settings.json`), cc-connect, QR binding, and a background scheduled
task. The only manual action is scanning the QR code with your phone.

CC Switch is deliberately NOT installed — it is only a model-switching GUI and
its silent MSI install frequently fails under RDP. Claude Code reads the
settings.json directly, so DeepSeek works without it.

## Agent Instructions (Read First)

When this skill is triggered, follow these steps IN ORDER:

1. **Check prerequisites** — the user needs:
   - Windows 10/11 or Windows Server with Administrator access
   - A DeepSeek API Key (https://platform.deepseek.com/)
   - A phone with WeChat installed
   - Internet access to GitHub, nodejs.org/npm, and api.deepseek.com

2. **Tell the user to open an Administrator PowerShell window.**
   The installer can self-elevate via UAC, but a normal Administrator window is
   the most reliable (WorkBuddy's built-in shell may block UAC).

   > Right-click Start menu → "Windows PowerShell (Admin)" or "Terminal (Admin)"
   > Click "Yes" on the UAC prompt

3. **Tell the user to paste this command in the admin PowerShell:**

   ```powershell
   Set-ExecutionPolicy Bypass -Scope Process -Force
   & "$env:USERPROFILE\.workbuddy\skills\cc-connect-wechat\scripts\install_wechat_assistant.ps1"
   ```

4. **Explain what will happen next:**
   - Installs Node.js LTS if missing, Claude Code, and cc-connect (no CC Switch)
   - Prompts for the DeepSeek key using hidden input (never printed or hard-coded)
   - Writes DeepSeek config directly to `~/.claude/settings.json`
   - Generates `config.toml` with yolo permissions, compact rendering, and rate limits
   - Runs `cc-connect weixin setup --qr-image ...` and **opens the QR PNG automatically**
   - Installs the cc-connect daemon (Windows Task Scheduler) and verifies status
   - Prints management commands

5. **Stay available for troubleshooting.** If the user reports errors,
   check `references/troubleshooting.md` for solutions.

DO NOT run the installer from WorkBuddy's built-in PowerShell — it requires
Administrator elevation and may trigger UAC, which the built-in shell cannot show.

## What Gets Installed

```
WeChat (your phone)  →  cc-connect (Windows service)  →  Claude Code
                          ^                                ^
                          |___ forwards messages __________|
                                       DeepSeek configured via ~/.claude/settings.json
                                       service auto-starts on boot,
                                       survives RDP disconnect,
                                       auto-restarts on crash
```

## The 3-Step Flow

### Step 1: Run the installer (automatic, ~3-5 min)

The recommended script `scripts/install_wechat_assistant.ps1` handles:
- Admin self-elevation via UAC (or run in an Administrator window)
- Node.js LTS install if missing (winget, then MSI fallback)
- Claude Code install via npm (official registry, then npmmirror fallback)
- Secure DeepSeek key input (environment variable or hidden prompt)
- Claude Code settings write directly to `~/.claude/settings.json` (no CC Switch, no SQLite)
- cc-connect latest Windows release download and PATH setup
- `config.toml` generation with `mode = "yolo"`, compact display, and rate limit
- WeChat QR binding with automatic PNG opening
- cc-connect daemon install (Windows Task Scheduler) + status check
- Management command summary

The script is idempotent: re-running it preserves an existing WeChat token and
settings unless you pass `-Rebind`.

### Step 2: Enter key + scan QR (the only manual actions)

**A — DeepSeek API Key:**
- The script prompts with hidden input; the key is never echoed or written to the script
- Alternatively set the `DEEPSEEK_API_KEY` environment variable before running
- The key is written directly to `~/.claude/settings.json`, which Claude Code reads natively

**B — WeChat QR scan:**
- The script runs `cc-connect weixin setup --qr-image <Desktop>\wechat-qr.png --set-allow-from-empty`
- The PNG opens automatically; scan it with the phone's WeChat
- The QR is valid for about 5 minutes
- Token, account ID, and `allow_from` are written automatically; `admin_from` is filled from the scanned user

### Step 3: Verify (automatic + one manual test)

The script installs the background daemon and prints its status. Send a WeChat
message to test. In WeChat, use `/new` to start a fresh topic.

Legacy installer `scripts/install_all.ps1` is still available for NSSM-based
deployments, but it requires Claude Code to be pre-installed and the API key to
be configured manually.

## What the User Needs Before Starting

1. **Windows 10/11 or Windows Server** with Administrator access
2. **Claude Code installed** (`npm install -g @anthropic-ai/claude-code`)
3. **Node.js 18+** (for Claude Code)
4. **An API Key** from any provider:
   - DeepSeek (recommended, cheap): https://platform.deepseek.com/
   - Anthropic: https://console.anthropic.com/
   - Any OpenAI-compatible API
5. **Phone with WeChat** (for QR scan)

## Post-Install: Changing AI Model

No CC Switch needed. Pick one:

1. **Re-run the installer with a new model** (recommended):
   `.\install_wechat_assistant.ps1 -Model deepseek-v4-flash`
   This rewrites `~/.claude/settings.json` for Claude Code only.
2. **Edit directly**: open `~/.claude/settings.json` and change the `env.*MODEL`
   values plus `ANTHROPIC_BASE_URL` / `ANTHROPIC_AUTH_TOKEN`.
3. Restart the daemon to reload: `cc-connect daemon restart`
   Then send a WeChat message to confirm.

## Post-Install: Runtime Best Practices (IMPORTANT for daily use)

Installing is only half the job. Personal WeChat (ilink) has a **server-side outbound
quota** — long replies sent as many WeChat messages burn it fast and cause
"对方正在输入" (stuck). All verified fixes are in `references/quota_and_sessions.md`.
Read it when the user reports quota issues, stuck replies, long reports, cron problems,
or asks how to keep multi-turn chat cheap.

Quick summary of the three layers:

1. **config.toml** — enable outbound rate limit + `mode = "compact"`, and set
   `[projects.agent.options].mode = "yolo"` so unattended cron jobs never stall on
   permission prompts (also set `~/.claude/settings.json` ->
   `permissions.defaultMode = "bypassPermissions"` with a deny list. Single-user
   private machines only — see `references/quota_and_sessions.md` section 8).
   (see `references/config_template.toml`).
2. **Project `CLAUDE.md`** — add WeChat reply rules. CRITICAL: classify by **request
   type**, NOT by estimated length. Research requests (company/entity lookup, financials,
   due diligence, policy digest, project monitoring, "full report / details / expand")
   MUST go to a public link regardless of how short the answer could be compressed.
   Explicitly forbid "compressing a full report into <=800 chars to dodge the rule" —
   a real case showed the model did exactly that (622 chars, no report, no link).
   Only genuine small talk / simple factual Q&A / status checks go direct.
3. **Long-report delivery** — save full report as local Markdown, then run
   `python scripts/publish_report.py <report.md>` to publish to GitHub Pages;
   WeChat gets only ONE message, <=200 chars: date + 3 conclusions + one public URL.

Cron jobs: add the same "one short summary + link" rule to every prompt, use
`session_mode = "new_per_run"`, and ALWAYS edit with `cc-connect cron edit`
(editing `jobs.json` directly gets overwritten by the service). Delete heavy
multi-step monitoring jobs — they tend to hang with no output.

Session management: cc-connect keeps ONE long-lived session per chat window and
never auto-cleans it. **`CLAUDE.md` only loads when a session is created**, so
after editing CLAUDE.md, restarting the service is NOT enough — the user must send
`/new` in WeChat (returns "✅ 新会话已创建", creates `s2`, clears `s1` history,
reloads CLAUDE.md). Recommend "一题一清": send `/new` after finishing each topic.
Other commands: `/list`, `/switch <id>`, `/current`, `/history [n]`.

## Management Commands

```powershell
# Service status (NSSM is preferred; some environments block sc.exe)
& "C:\Program Files\nssm\nssm.exe" status cc-connect

# Restart (after editing ~/.claude/settings.json or config.toml)
& "C:\Program Files\nssm\nssm.exe" restart cc-connect

# View logs
Get-Content "$env:USERPROFILE\.cc-connect\service-stderr.log" -Tail 50

# Scheduled tasks / sessions
& "C:\Program Files\cc-connect\cc-connect.exe" cron list
& "C:\Program Files\cc-connect\cc-connect.exe" sessions list

# Re-run WeChat setup (re-bind different WeChat account)
& "C:\Program Files\cc-connect\cc-connect.exe" weixin setup
```

WeChat-side chat commands (sent by the user in the chat, not PowerShell):
`/new` new session, `/list` sessions, `/switch <id>`, `/current`, `/history [n]`.

## Troubleshooting

**Install-time issues** — see `references/troubleshooting.md`:
- Service stuck on Paused
- WeChat shows "暂无法连接"
- WeChat shows "启动AGENT会话失败"
- Model doesn't change after editing settings.json
- NSSM download failures
- PowerShell path quoting errors

**Runtime issues** — see `references/quota_and_sessions.md`:
- ilink quota exhausted / `ret=-2` / WeChat stuck on "对方正在输入"
- Long replies burning quota → short summary + public link
- CLAUDE.md changes not taking effect (need `/new`, not just service restart)
- Cron prompt changes overwritten; heavy cron job hanging
- Session bloat, GitHub Pages link 404, Chinese filename encoding

## Files

```
cc-connect-wechat/
├── SKILL.md                          # This file (install + runtime overview)
├── scripts/
│   ├── install_wechat_assistant.ps1   # RECOMMENDED: full auto-install + QR PNG + daemon
│   ├── install_all.ps1               # Legacy NSSM installer (manual API key step)
│   ├── setup_ccconnect_service.ps1   # NSSM service registration
│   ├── download_cc_connect.py        # Latest-version downloader
│   └── publish_report.py             # MD -> GitHub Pages HTML, prints public URL
└── references/
    ├── troubleshooting.md            # Install-time issues + fixes
    ├── config_template.toml          # Reference config incl. quota-saving settings
    └── quota_and_sessions.md         # Quota / long-report / cron / session management
```

**Security:** `scripts/.github_token` must never be committed (see `.gitignore`).
The recommended installer never hard-codes or prints the DeepSeek key. It uses
hidden console input or the `DEEPSEEK_API_KEY` environment variable.
