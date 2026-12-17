#Requires -Version 5.1
# ============================================================================
# Chrome Clash Isolator - 一键安装与初始化脚本
# 用法：在项目根目录右键「使用 PowerShell 运行」，或执行：
#       powershell -ExecutionPolicy Bypass -File .\install.ps1
# ============================================================================

$ErrorActionPreference = "Stop"

$repoRoot = if ($PSScriptRoot) { $PSScriptRoot } else { (Get-Location).Path }
$configDir = Join-Path $repoRoot "config"
$backupDir = Join-Path $repoRoot "backups"
$outputDir = Join-Path $repoRoot "output\zeroomega-configs"
$settingsPath = Join-Path $configDir "settings.json"
$templateScript = Join-Path $repoRoot "clash-verge\Script.template.js"
$launchVbs = Join-Path $repoRoot "src\Launch.vbs"

New-Item -ItemType Directory -Force -Path $configDir, $backupDir, $outputDir | Out-Null

Write-Host "============================================================" -ForegroundColor Cyan
Write-Host "  Chrome Clash Isolator - 一键环境检测与初始化" -ForegroundColor Cyan
Write-Host "============================================================" -ForegroundColor Cyan
Write-Host ""

# 1. 自动探测 Chrome
$chromeExe = ""
foreach ($c in @(
    (Join-Path $env:ProgramFiles "Google\Chrome\Application\chrome.exe"),
    (Join-Path ${env:ProgramFiles(x86)} "Google\Chrome\Application\chrome.exe"),
    (Join-Path $env:LOCALAPPDATA "Google\Chrome\Application\chrome.exe")
)) {
    if ($c -and (Test-Path $c)) { $chromeExe = $c; break }
}
if (-not $chromeExe) {
    foreach ($rk in @("HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\chrome.exe", "HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\chrome.exe")) {
        if (Test-Path $rk) {
            $val = (Get-ItemProperty -Path $rk -ErrorAction SilentlyContinue).'(default)'
            if ($val -and (Test-Path $val)) { $chromeExe = $val; break }
        }
    }
}
$chromeUserData = Join-Path $env:LOCALAPPDATA "Google\Chrome\User Data"

# 2. 自动探测 Clash Verge Rev
$clashExe = ""
$cvProc = Get-Process -Name "clash-verge" -ErrorAction SilentlyContinue | Select-Object -First 1
if ($cvProc -and $cvProc.Path -and (Test-Path $cvProc.Path)) {
    $clashExe = $cvProc.Path
}
if (-not $clashExe) {
    foreach ($root in @(
        "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*",
        "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*",
        "HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*"
    )) {
        $apps = Get-ItemProperty $root -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -match 'Clash Verge' }
        foreach ($app in $apps) {
            if ($app.InstallLocation) {
                $cand = Join-Path $app.InstallLocation "clash-verge.exe"
                if (Test-Path $cand) { $clashExe = $cand; break }
            }
            if ($app.DisplayIcon) {
                $cand = ($app.DisplayIcon -split ',')[0].Trim('"')
                if ($cand -match 'clash-verge\.exe$' -and (Test-Path $cand)) { $clashExe = $cand; break }
            }
        }
        if ($clashExe) { break }
    }
}
if (-not $clashExe) {
    foreach ($c in @(
        (Join-Path $env:ProgramFiles "Clash Verge\clash-verge.exe"),
        (Join-Path $env:LOCALAPPDATA "Programs\Clash Verge\clash-verge.exe")
    )) {
        if ($c -and (Test-Path $c)) { $clashExe = $c; break }
    }
}

$clashDir = ""
foreach ($d in @(
    (Join-Path $env:APPDATA "io.github.clash-verge-rev.clash-verge-rev"),
    (Join-Path $env:APPDATA "clash-verge")
)) {
    if (Test-Path $d) { $clashDir = $d; break }
}

Write-Host "[1/5] 环境路径探测结果：" -ForegroundColor Yellow
Write-Host ("  Google Chrome     : " + $(if ($chromeExe) { $chromeExe } else { "未找到（请稍后在 config\settings.json 填写）" }))
Write-Host ("  Chrome User Data  : " + $chromeUserData)
Write-Host ("  Clash Verge Exe   : " + $(if ($clashExe) { $clashExe } else { "未自动探测到" }))
Write-Host ("  Clash Verge Data  : " + $(if ($clashDir) { $clashDir } else { "未找到（请先运行一次 Clash Verge Rev）" }))

if (-not $clashExe) {
    Write-Host ""
    $customClash = Read-Host "未自动找到 clash-verge.exe，如需支持自动重载请粘贴完整路径（直接回车跳过）"
    $customClash = $customClash.Trim().Trim('"')
    if ($customClash -and (Test-Path $customClash)) {
        $clashExe = $customClash
    }
}

# 3. 写入 config/settings.json
Write-Host ""
Write-Host "[2/5] 生成本机配置文件 config\settings.json ..." -ForegroundColor Yellow
$settingsObj = [ordered]@{
    chromeExe         = $chromeExe
    chromeUserDataDir = $chromeUserData
    clashVergeExe     = $clashExe
    clashVergeDir     = $clashDir
    startPort         = 17801
}
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
[System.IO.File]::WriteAllText($settingsPath, ($settingsObj | ConvertTo-Json -Depth 4), $utf8NoBom)
Write-Host "  已写入：$settingsPath" -ForegroundColor Green

# 4. 备份并初始化 Clash Verge 全局扩展脚本 Script.js
Write-Host ""
Write-Host "[3/5] 初始化 Clash Verge 全局扩展脚本 (Script.js) ..." -ForegroundColor Yellow
if ($clashDir -and (Test-Path (Join-Path $clashDir "profiles"))) {
    $liveScript = Join-Path $clashDir "profiles\Script.js"
    $markerProfiles = '(?s)// >>> BEGIN CHROME_PROFILES_AUTO.*?// <<< END CHROME_PROFILES_AUTO'
    $markerProviders = '(?s)// >>> BEGIN EXTRA_PROVIDERS_AUTO.*?// <<< END EXTRA_PROVIDERS_AUTO'
    $markerHelpers = '(?s)// >>> BEGIN EXTRA_HELPER_GROUPS_AUTO.*?// <<< END EXTRA_HELPER_GROUPS_AUTO'
    $extraProxiesRegex = '(?ms)^const EXTRA_PROXIES\s*=\s*\[.*?\];'

    $alreadyV11 = $false
    $existing = ""
    if (Test-Path $liveScript) {
        $existing = [System.IO.File]::ReadAllText($liveScript, [System.Text.Encoding]::UTF8)
        if ([regex]::IsMatch($existing, $markerProfiles) -and [regex]::IsMatch($existing, $markerProviders) -and [regex]::IsMatch($existing, $markerHelpers)) {
            $alreadyV11 = $true
            Write-Host "  检测到现有 Script.js 已包含 v1.1 全部同步标记，保持原样不覆盖。" -ForegroundColor Green
        } else {
            $ts = Get-Date -Format "yyyyMMdd_HHmmss"
            $bak = Join-Path $backupDir "Script.js.$ts.bak"
            Copy-Item -Path $liveScript -Destination $bak -Force
            Write-Host "  已备份原有 Script.js 到：$bak" -ForegroundColor Cyan
        }
    }
    if (-not $alreadyV11) {
        $tpl = [System.IO.File]::ReadAllText($templateScript, [System.Text.Encoding]::UTF8)
        # 若从 v1.0.0 升级，自动保留已有的 CHROME_PROFILES_AUTO 与 EXTRA_PROXIES 内容
        if ($existing) {
            $mProf = [regex]::Match($existing, $markerProfiles)
            if ($mProf.Success) {
                $tpl = [regex]::Replace($tpl, $markerProfiles, [System.Text.RegularExpressions.MatchEvaluator]{ param($m) $mProf.Value }, 1)
            }
            $mExtra = [regex]::Match($existing, $extraProxiesRegex)
            if ($mExtra.Success) {
                $tpl = [regex]::Replace($tpl, $extraProxiesRegex, [System.Text.RegularExpressions.MatchEvaluator]{ param($m) $mExtra.Value }, 1)
            }
        }
        [System.IO.File]::WriteAllText($liveScript, $tpl, $utf8NoBom)
        Write-Host "  已部署/升级全局脚本模板到：$liveScript" -ForegroundColor Green
    }
} else {
    Write-Host "  跳过：未找到 Clash Verge profiles 目录，请先启动一次 Clash Verge Rev 后再运行本脚本。" -ForegroundColor DarkYellow
}

# 5. 检查 Chrome 后台常驻设置 + 可选配置 ZeroOmega 商店自动推送
Write-Host ""
Write-Host "[4/5] 安全检查与 ZeroOmega 兜底扩展配置 ..." -ForegroundColor Yellow
$lsPath = Join-Path $chromeUserData "Local State"
if (Test-Path $lsPath) {
    try {
        $ls = [System.IO.File]::ReadAllText($lsPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
        if ($ls.background_mode -and $ls.background_mode.enabled -eq $true) {
            Write-Host "  [重要提醒] 检测到 Chrome「关闭后继续运行后台应用」当前为开启状态！" -ForegroundColor Red
            Write-Host "             请务必到 Chrome 设置 -> 系统 -> 关闭「关闭 Google Chrome 后继续运行后台应用」，" -ForegroundColor Red
            Write-Host "             否则关闭窗口后后台残留进程可能吞掉下一个配置的代理参数。" -ForegroundColor Red
        } else {
            Write-Host "  Chrome 后台常驻检查通过（background_mode.enabled = false）。" -ForegroundColor Green
        }
    } catch {}
}

$ansOmega = Read-Host "是否配置 ZeroOmega 扩展官方商店自动推送（写入 HKCU，免管理员、不触发组织管理）？[Y/n]"
if ([string]::IsNullOrWhiteSpace($ansOmega) -or $ansOmega -match '^[Yy]') {
    $extKey = "HKCU:\SOFTWARE\Google\Chrome\Extensions\pfnededegaaopdmhkdmcofjmoldfiped"
    New-Item -Path $extKey -Force | Out-Null
    New-ItemProperty -Path $extKey -Name "update_url" -Value "https://clients2.google.com/service/update2/crx" -PropertyType String -Force | Out-Null
    Write-Host "  已启用 ZeroOmega 官方商店自动推送（打开各 Chrome 配置时点击启用即可）。" -ForegroundColor Green
} else {
    Write-Host "  已跳过 ZeroOmega 自动推送（你也可以稍后手动在 Chrome 应用商店安装）。" -ForegroundColor DarkYellow
}

# 6. 创建桌面快捷方式
Write-Host ""
Write-Host "[5/5] 创建桌面快捷方式 ..." -ForegroundColor Yellow
$desktopDir = [Environment]::GetFolderPath("Desktop")
$shortcutPath = Join-Path $desktopDir "Chrome Clash Isolator.lnk"
$wsh = New-Object -ComObject WScript.Shell
$sc = $wsh.CreateShortcut($shortcutPath)
$sc.TargetPath = "wscript.exe"
$sc.Arguments = "`"$launchVbs`""
$sc.WorkingDirectory = (Split-Path -Parent $launchVbs)
if ($chromeExe -and (Test-Path $chromeExe)) {
    $sc.IconLocation = "$chromeExe,0"
}
$sc.Description = "Chrome Clash Isolator - 单开独立节点启动器"
$sc.Save()
Write-Host "  已创建桌面快捷方式：$shortcutPath" -ForegroundColor Green

Write-Host ""
Write-Host "============================================================" -ForegroundColor Cyan
Write-Host "  初始化完成！下一步：" -ForegroundColor Green
Write-Host "  1. 双击桌面「Chrome Clash Isolator」启动主界面" -ForegroundColor White
Write-Host "  2. 点击「扫描/纳管配置」，一键纳管已有配置或预建空白新配置" -ForegroundColor White
Write-Host "  3. 到 Clash Verge -> 代理 页面，为每个「🌐 Chrome-*」挑选不同节点" -ForegroundColor White
Write-Host "  4. 建议按 docs\ZEROOMEGA_GUIDE.md 导入生成的 .bak 加上防手滑双保险" -ForegroundColor White
Write-Host "============================================================" -ForegroundColor Cyan
