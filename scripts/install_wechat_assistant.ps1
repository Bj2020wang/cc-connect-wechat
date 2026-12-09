# ==============================================================================
# WeChat AI Assistant - One-Click Installer
# ==============================================================================
# Installs and configures:
#   - Node.js LTS (if missing)
#   - Claude Code + DeepSeek provider (key entered securely at runtime)
#   - cc-connect (WeChat iLink bridge)
#   - Windows scheduled task via cc-connect daemon
#
# NOTE: CC Switch is intentionally NOT installed. It is only a model-switching GUI;
#       DeepSeek is configured directly via ~/.claude/settings.json, which Claude Code
#       reads natively. Skipping it avoids the RDP/WebView2 white-screen install failures.
#       To change model later: re-run with -Model <name>, or edit ~/.claude/settings.json.
#
# Usage:
#   Right-click PowerShell -> Run as Administrator (script can self-elevate)
#   Set-ExecutionPolicy Bypass -Scope Process -Force
#   .\install_wechat_assistant.ps1
#
# Optional:
#   .\install_wechat_assistant.ps1 -Model deepseek-v4-flash
#   .\install_wechat_assistant.ps1 -SkipDaemon
#   .\install_wechat_assistant.ps1 -Rebind
#
# The DeepSeek key is NEVER hard-coded or printed. Supply it via:
#   1. Environment variable DEEPSEEK_API_KEY, or
#   2. Secure hidden prompt at runtime.
# ==============================================================================

#requires -Version 5.1
[CmdletBinding()]
param(
    [string]$Model = "deepseek-v4-flash",
    [switch]$SkipDaemon,
    [switch]$Rebind,
    # Deprecated no-op, kept for backward compatibility with older command examples.
    [switch]$SkipCCSwitch
)

$ErrorActionPreference = "Stop"
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$script:Utf8NoBom = New-Object System.Text.UTF8Encoding($false)

# ------------------------------------------------------------------------------
# Helpers
# ------------------------------------------------------------------------------
function Write-Step([int]$Num, [string]$Message) {
    Write-Host "`n[$Num/7] $Message" -ForegroundColor Cyan
}
function Write-OK([string]$Message) {
    Write-Host "  [OK] $Message" -ForegroundColor Green
}
function Write-Warn([string]$Message) {
    Write-Host "  [!] $Message" -ForegroundColor Yellow
}
function Write-Info([string]$Message) {
    Write-Host "  $Message" -ForegroundColor Gray
}
function Write-Fail([string]$Message) {
    Write-Host "  [X] $Message" -ForegroundColor Red
}

function Test-IsAdmin {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Request-Elevation {
    $argList = @(
        "-NoProfile",
        "-ExecutionPolicy", "Bypass",
        "-File", "`"$PSCommandPath`""
    )
    if ($Model -ne "deepseek-v4-flash") { $argList += "-Model `"$Model`"" }
    if ($SkipCCSwitch) { $argList += "-SkipCCSwitch" }
    if ($SkipDaemon) { $argList += "-SkipDaemon" }
    if ($Rebind) { $argList += "-Rebind" }
    Write-Host "Requesting administrator privileges..." -ForegroundColor Yellow
    Start-Process -FilePath "powershell.exe" -Verb RunAs -ArgumentList $argList
}

function Refresh-Path {
    $machine = [Environment]::GetEnvironmentVariable("Path", "Machine")
    $user = [Environment]::GetEnvironmentVariable("Path", "User")
    $env:Path = "$machine;$user"
}

function Download-File {
    param(
        [Parameter(Mandatory = $true)][string]$Url,
        [Parameter(Mandatory = $true)][string]$Destination
    )
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    Invoke-WebRequest -Uri $Url -OutFile $Destination -UseBasicParsing -TimeoutSec 240
    if (!(Test-Path $Destination)) { throw "Download failed: $Url" }
}

function Get-GitHubLatestRelease {
    param([Parameter(Mandatory = $true)][string]$Repository)
    $headers = @{ "User-Agent" = "wechat-assistant-installer" }
    return Invoke-RestMethod -Uri "https://api.github.com/repos/$Repository/releases/latest" -Headers $headers -TimeoutSec 30
}

function Test-NodeReady {
    $node = Get-Command node -ErrorAction SilentlyContinue
    if (!$node) { return $false }
    $version = (& node --version 2>$null)
    if ($version -match "^v(\d+)") { return ([int]$matches[1] -ge 18) }
    return $false
}

function Install-NodeIfNeeded {
    if (Test-NodeReady) {
        Write-OK ("Node.js ready: " + (& node --version))
        return
    }

    Write-Info "Node.js 18+ not found. Installing LTS..."
    $winget = Get-Command winget -ErrorAction SilentlyContinue
    if ($winget) {
        Write-Info "Trying winget..."
        & $winget.Source install OpenJS.NodeJS.LTS --silent --accept-package-agreements --accept-source-agreements
        Refresh-Path
        Start-Sleep -Seconds 3
        if (Test-NodeReady) {
            Write-OK ("Node.js installed: " + (& node --version))
            return
        }
        Write-Warn "winget install did not make node available; trying MSI fallback."
    }

    Write-Info "Fetching Node.js LTS metadata..."
    $index = Invoke-RestMethod -Uri "https://nodejs.org/dist/index.json" -TimeoutSec 30
    $lts = $index | Where-Object {
        $_.lts -and ([int](($_.version.TrimStart("v")) -split "\.")[0] -ge 18)
    } | Select-Object -First 1
    if (!$lts) { throw "Could not determine a Node.js LTS version." }

    $version = $lts.version
    $msiName = "node-$version-x64.msi"
    $msiUrl = "https://nodejs.org/dist/$version/$msiName"
    $msiPath = Join-Path $env:TEMP $msiName
    Write-Info "Downloading $msiUrl"
    Download-File -Url $msiUrl -Destination $msiPath

    Write-Info "Installing Node.js silently..."
    $process = Start-Process -FilePath "msiexec.exe" -ArgumentList "/i `"$msiPath`" /quiet /norestart" -Wait -PassThru
    Remove-Item $msiPath -Force -ErrorAction SilentlyContinue
    Refresh-Path
    Start-Sleep -Seconds 3

    if (!(Test-NodeReady)) { throw "Node.js installation failed. Install Node.js 18+ manually and re-run this script." }
    Write-OK ("Node.js installed: " + (& node --version))
}

function Install-ClaudeCode {
    $claude = Get-Command claude -ErrorAction SilentlyContinue
    if ($claude) {
        Write-OK ("Claude Code already installed: " + (& claude --version 2>&1))
        return
    }

    Write-Info "Installing Claude Code via npm..."
    & npm install -g "@anthropic-ai/claude-code"
    if ($LASTEXITCODE -ne 0) {
        Write-Warn "Official npm registry failed; retrying with npmmirror..."
        & npm install -g "@anthropic-ai/claude-code" --registry=https://registry.npmmirror.com
    }
    Refresh-Path
    $claude = Get-Command claude -ErrorAction SilentlyContinue
    if (!$claude) { throw "Claude Code installation failed. Try: npm install -g @anthropic-ai/claude-code" }
    Write-OK ("Claude Code installed: " + (& claude --version 2>&1))
}

function Read-DeepSeekKey {
    if ($env:DEEPSEEK_API_KEY) {
        Write-OK "Using DEEPSEEK_API_KEY from environment."
        return $env:DEEPSEEK_API_KEY.Trim()
    }

    $settingsPath = Join-Path $env:USERPROFILE ".claude\settings.json"
    $existingKey = ""
    if (Test-Path $settingsPath) {
        try {
            $existing = Get-Content $settingsPath -Raw | ConvertFrom-Json
            if ($existing.env -and $existing.env.ANTHROPIC_AUTH_TOKEN) { $existingKey = [string]$existing.env.ANTHROPIC_AUTH_TOKEN }
        } catch {}
    }

    if ($existingKey) {
        $secure = Read-Host "检测到已有 DeepSeek Key。按 Enter 保留，或输入新 Key 替换（输入不回显）" -AsSecureString
    } else {
        $secure = Read-Host "请输入 DeepSeek API Key（输入不回显）" -AsSecureString
    }

    $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
    try { $entered = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr).Trim() }
    finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr) }

    if ([string]::IsNullOrWhiteSpace($entered)) {
        if ($existingKey) { Write-OK "Keeping existing DeepSeek Key."; return $existingKey }
        throw "DeepSeek API Key cannot be empty."
    }
    return $entered
}

function Set-ClaudeSettings {
    param(
        [Parameter(Mandatory = $true)][string]$Key,
        [Parameter(Mandatory = $true)][string]$ModelName
    )

    $dir = Join-Path $env:USERPROFILE ".claude"
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    $path = Join-Path $dir "settings.json"
    $config = [pscustomobject]@{}

    if (Test-Path $path) {
        $backup = "$path.bak-installer-" + (Get-Date -Format "yyyyMMdd-HHmmss")
        Copy-Item $path $backup -Force
        Write-Info "Backed up settings.json to $backup"
        $raw = Get-Content $path -Raw
        if (![string]::IsNullOrWhiteSpace($raw)) {
            try { $config = $raw | ConvertFrom-Json } catch { $config = [pscustomobject]@{} }
        }
    }

    if (!($config.PSObject.Properties.Name -contains "env")) {
        $config | Add-Member -NotePropertyName "env" -NotePropertyValue ([pscustomobject]@{})
    }

    $envValues = [ordered]@{
        "ANTHROPIC_AUTH_TOKEN"           = $Key
        "ANTHROPIC_BASE_URL"             = "https://api.deepseek.com/anthropic"
        "ANTHROPIC_DEFAULT_HAIKU_MODEL"  = $ModelName
        "ANTHROPIC_DEFAULT_OPUS_MODEL"   = $ModelName
        "ANTHROPIC_DEFAULT_SONNET_MODEL" = $ModelName
        "ANTHROPIC_MODEL"                = $ModelName
    }
    foreach ($item in $envValues.GetEnumerator()) {
        $config.env | Add-Member -NotePropertyName $item.Key -NotePropertyValue $item.Value -Force
    }

    $permissions = [pscustomobject]@{
        defaultMode = "bypassPermissions"
        allow = @("Bash", "Read", "Write", "Edit", "Glob", "Grep", "WebFetch", "WebSearch")
        deny = @("Bash(rm -rf *)", "Bash(sudo *)")
    }
    $config | Add-Member -NotePropertyName "permissions" -NotePropertyValue $permissions -Force

    $json = $config | ConvertTo-Json -Depth 100
    [IO.File]::WriteAllText($path, $json, $script:Utf8NoBom)
    Write-OK "Claude Code configured for DeepSeek ($ModelName)."
}

function Install-CCConnect {
    $dir = "C:\Program Files\cc-connect"
    $exe = Join-Path $dir "cc-connect.exe"
    if (Test-Path $exe) {
        Write-OK ("cc-connect already installed: " + (& $exe --version 2>&1))
        return $exe
    }

    Write-Info "Fetching latest cc-connect release..."
    $release = Get-GitHubLatestRelease -Repository "chenhg5/cc-connect"
    $asset = $release.assets | Where-Object { $_.name -match "windows-amd64\.zip$" } | Select-Object -First 1
    if (!$asset) { throw "No windows-amd64 ZIP asset found in cc-connect release $($release.tag_name)." }

    $zip = Join-Path $env:TEMP $asset.name
    Write-Info "Downloading cc-connect $($release.tag_name)..."
    Download-File -Url $asset.browser_download_url -Destination $zip

    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    Expand-Archive -Path $zip -DestinationPath $dir -Force
    $found = Get-ChildItem $dir -Recurse -Filter "*.exe" | Select-Object -First 1
    if (!$found) { throw "cc-connect executable not found after extraction." }
    if ($found.FullName -ne $exe) { Copy-Item $found.FullName $exe -Force }
    Remove-Item $zip -Force -ErrorAction SilentlyContinue

    $pathDirs = [Environment]::GetEnvironmentVariable("PATH", "User") -split ";"
    if ($dir -notin $pathDirs) {
        [Environment]::SetEnvironmentVariable("PATH", ([Environment]::GetEnvironmentVariable("PATH", "User") + ";$dir"), "User")
    }
    Refresh-Path
    Write-OK ("cc-connect installed: " + (& $exe --version 2>&1))
    return $exe
}

function New-CCConnectConfig {
    param(
        [Parameter(Mandatory = $true)][string]$CCExe,
        [Parameter(Mandatory = $true)][string]$ModelName
    )

    $configDir = Join-Path $env:USERPROFILE ".cc-connect"
    New-Item -ItemType Directory -Force -Path $configDir | Out-Null
    $configPath = Join-Path $configDir "config.toml"
    $workDir = Join-Path $env:USERPROFILE "workspaces\assistant"
    New-Item -ItemType Directory -Force -Path $workDir | Out-Null

    $existingToken = ""
    $existingAccount = ""
    if (Test-Path $configPath) {
        $old = Get-Content $configPath -Raw
        if ($old -match 'token\s*=\s*"([^"]*)"') { $existingToken = $matches[1] }
        if ($old -match 'account_id\s*=\s*"([^"]*)"') { $existingAccount = $matches[1] }
    }

    $keepExisting = $existingToken -and (-not $Rebind)
    if ($keepExisting) {
        Write-OK "Existing WeChat token found; preserving current configuration."
        $old = Get-Content $configPath -Raw
        $old = [regex]::Replace($old, '(?m)^\s*mode\s*=\s*"[^"]*"', 'mode = "yolo"')
        $old = [regex]::Replace($old, '(?m)^(\s*model\s*=\s*)"[^"]*"', ('$1"' + $ModelName + '"'))
        [IO.File]::WriteAllText($configPath, $old, $script:Utf8NoBom)
        return $configPath
    }

    if (Test-Path $configPath) {
        $backup = "$configPath.bak-installer-" + (Get-Date -Format "yyyyMMdd-HHmmss")
        Copy-Item $configPath $backup -Force
        Write-Info "Backed up old config to $backup"
    }

    $workDirToml = $workDir.Replace('\', '\\')
    $config = @"
language = "zh"

[log]
level = "info"

[outgoing_rate_limit.platforms.weixin]
max_per_second = 0.5
burst = 1

[display]
mode = "compact"
thinking_messages = false
tool_messages = false
reply_footer = false
show_context_indicator = false

[[projects]]
name = "assistant"

[projects.agent]
type = "claudecode"

[projects.agent.options]
work_dir = "$workDirToml"
mode = "yolo"
model = "$ModelName"

[[projects.platforms]]
type = "weixin"

[projects.platforms.options]
token = ""
base_url = "https://ilinkai.weixin.qq.com"
account_id = ""
allow_from = []
admin_from = []
"@
    [IO.File]::WriteAllText($configPath, $config, $script:Utf8NoBom)
    Write-OK "cc-connect configuration generated."
    return $configPath
}

function Invoke-WeChatBinding {
    param(
        [Parameter(Mandatory = $true)][string]$CCExe,
        [Parameter(Mandatory = $true)][string]$ConfigPath
    )

    $current = Get-Content $ConfigPath -Raw
    if (-not $Rebind -and $current -match 'token\s*=\s*"([^"]+)"' -and $matches[1]) {
        Write-OK "WeChat already bound. Use -Rebind to scan a new QR code."
        return
    }

    $qrPath = Join-Path ([Environment]::GetFolderPath("Desktop")) "wechat-qr.png"
    Remove-Item $qrPath -Force -ErrorAction SilentlyContinue
    Write-Host "`n  >>> ACTION REQUIRED: Scan the QR code with your mobile WeChat <<<" -ForegroundColor Yellow
    Write-Info "The QR image will open automatically. It is valid for about 5 minutes."

    $argLine = "weixin setup --config `"$ConfigPath`" --qr-image `"$qrPath`" --set-allow-from-empty"
    $process = Start-Process -FilePath $CCExe -ArgumentList $argLine -NoNewWindow -PassThru

    $timer = [Diagnostics.Stopwatch]::StartNew()
    while (-not (Test-Path $qrPath) -and -not $process.HasExited -and $timer.Elapsed.TotalSeconds -lt 90) {
        Start-Sleep -Milliseconds 500
    }

    if (Test-Path $qrPath) {
        Start-Process $qrPath
        Write-OK "QR code opened: $qrPath"
    } else {
        Write-Warn "QR image was not generated. Check the terminal output above."
    }

    $process.WaitForExit()
    if ($process.ExitCode -ne 0) { throw "WeChat QR setup failed with exit code $($process.ExitCode)." }

    $updated = Get-Content $ConfigPath -Raw
    if ($updated -notmatch 'token\s*=\s*"([^"]+)"' -or -not $matches[1]) {
        throw "WeChat binding finished but no token was saved. Re-run with -Rebind."
    }

    if ($updated -match 'allow_from\s*=\s*\[\s*"([^"]+)"') {
        $openid = $matches[1]
        $updated = [regex]::Replace($updated, 'admin_from\s*=\s*\[[^\]]*\]', "admin_from = [`"$openid`"]")
        [IO.File]::WriteAllText($ConfigPath, $updated, $script:Utf8NoBom)
    }
    Remove-Item $qrPath -Force -ErrorAction SilentlyContinue
    Write-OK "WeChat bound successfully."
}

function Install-Daemon {
    param(
        [Parameter(Mandatory = $true)][string]$CCExe,
        [Parameter(Mandatory = $true)][string]$ConfigPath
    )

    $configDir = Split-Path $ConfigPath
    $logFile = Join-Path $configDir "logs\cc-connect.log"
    New-Item -ItemType Directory -Force -Path (Split-Path $logFile) | Out-Null
    Write-Info "Installing cc-connect daemon (Windows Task Scheduler)..."
    & $CCExe daemon install --config $ConfigPath --log-file $logFile --force
    if ($LASTEXITCODE -ne 0) { throw "cc-connect daemon install failed. Check the output above." }
    & $CCExe daemon status
    Write-OK "Background daemon installed."
}

# ------------------------------------------------------------------------------
# Main
# ------------------------------------------------------------------------------
if (!(Test-IsAdmin)) {
    Request-Elevation
    exit 0
}

try {
    Write-Host "============================================================" -ForegroundColor Magenta
    Write-Host "  WeChat AI Assistant - One-Click Installer" -ForegroundColor Magenta
    Write-Host "============================================================" -ForegroundColor Magenta

    Write-Step 1 "Checking prerequisites..."
    Install-NodeIfNeeded
    $npm = Get-Command npm -ErrorAction SilentlyContinue
    if (!$npm) { throw "npm not found after Node.js installation." }
    Write-OK ("npm ready: " + (& npm --version))

    Write-Step 2 "Installing Claude Code..."
    Install-ClaudeCode

    Write-Step 3 "Configuring DeepSeek..."
    $key = Read-DeepSeekKey
    Set-ClaudeSettings -Key $key -ModelName $Model

    Write-Step 4 "Installing cc-connect..."
    $ccExe = Install-CCConnect

    Write-Step 5 "Generating configuration..."
    $configPath = New-CCConnectConfig -CCExe $ccExe -ModelName $Model

    Write-Step 6 "Binding WeChat (QR scan)..."
    Invoke-WeChatBinding -CCExe $ccExe -ConfigPath $configPath

    if (!$SkipDaemon) {
        Write-Step 7 "Installing background daemon..."
        Install-Daemon -CCExe $ccExe -ConfigPath $configPath
    } else {
        Write-Step 7 "Skipping daemon (-SkipDaemon)."
    }

    Write-Host "`n============================================================" -ForegroundColor Magenta
    Write-Host "  Installation Complete!" -ForegroundColor Magenta
    Write-Host "============================================================" -ForegroundColor Magenta
    Write-Host ""
    Write-Host "Installed:" -ForegroundColor White
    Write-Host "  - Claude Code + DeepSeek ($Model)"
    Write-Host "  - cc-connect: $ccExe"
    Write-Host "  - Config: $configPath"
    if (!$SkipDaemon) { Write-Host "  - Background: Windows Task Scheduler (cc-connect daemon)" }
    Write-Host ""
    Write-Host "Next: send a message from WeChat to test your assistant." -ForegroundColor Green
    Write-Host "New topic: send /new in WeChat." -ForegroundColor Green
    Write-Host "Rebind: re-run this script with -Rebind." -ForegroundColor Green
    Write-Host ""
    Write-Host "Management:" -ForegroundColor White
    Write-Host "  cc-connect daemon status"
    Write-Host "  cc-connect daemon restart"
    Write-Host "  cc-connect daemon logs -n 50"
    exit 0
} catch {
    Write-Host ""
    Write-Fail $_.Exception.Message
    Write-Host ""
    Write-Host "Troubleshooting:" -ForegroundColor Yellow
    Write-Host "  1. Make sure you run this in a normal Administrator PowerShell window."
    Write-Host "  2. Check internet access to github.com, nodejs.org and api.deepseek.com."
    Write-Host "  3. Re-run the script; it is safe to run multiple times."
    Write-Host "  4. Docs: https://github.com/Bj2020wang/cc-connect-wechat"
    exit 1
}
