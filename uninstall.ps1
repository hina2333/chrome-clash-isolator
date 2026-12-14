#Requires -Version 5.1
# ============================================================================
# Chrome Clash Isolator - 一键安全卸载与回滚脚本
# 说明：绝不会删除任何 Google Chrome 配置文件、书签、Cookie 或账号登录态
# ============================================================================

$ErrorActionPreference = "Stop"

$repoRoot = if ($PSScriptRoot) { $PSScriptRoot } else { (Get-Location).Path }
$settingsPath = Join-Path $repoRoot "config\settings.json"
$backupDir = Join-Path $repoRoot "backups"

Write-Host "============================================================" -ForegroundColor Yellow
Write-Host "  Chrome Clash Isolator - 安全卸载与配置回滚" -ForegroundColor Yellow
Write-Host "============================================================" -ForegroundColor Yellow
Write-Host "注意：本脚本不会删除 Chrome 内的任何个人资料或账号登录数据。" -ForegroundColor Cyan
Write-Host ""

$confirm = Read-Host "确认移除桌面快捷方式并回滚 Clash Verge 全局脚本吗？[y/N]"
if ($confirm -notmatch '^[Yy]') {
    Write-Host "已取消卸载。" -ForegroundColor Gray
    exit 0
}

# 1. 删除桌面快捷方式
$shortcutPath = Join-Path ([Environment]::GetFolderPath("Desktop")) "Chrome Clash Isolator.lnk"
if (Test-Path $shortcutPath) {
    Remove-Item -Path $shortcutPath -Force
    Write-Host "[1/3] 已删除桌面快捷方式：$shortcutPath" -ForegroundColor Green
} else {
    Write-Host "[1/3] 桌面快捷方式不存在，跳过。" -ForegroundColor Gray
}

# 2. 回滚 Clash Verge Script.js
$clashDir = ""
if (Test-Path $settingsPath) {
    try {
        $s = [System.IO.File]::ReadAllText($settingsPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
        if ($s.clashVergeDir) { $clashDir = [string]$s.clashVergeDir }
    } catch {}
}
if (-not $clashDir) {
    foreach ($d in @(
        (Join-Path $env:APPDATA "io.github.clash-verge-rev.clash-verge-rev"),
        (Join-Path $env:APPDATA "clash-verge")
    )) {
        if (Test-Path $d) { $clashDir = $d; break }
    }
}

if ($clashDir -and (Test-Path (Join-Path $clashDir "profiles"))) {
    $liveScript = Join-Path $clashDir "profiles\Script.js"
    $bakFile = $null
    if (Test-Path $backupDir) {
        $bakFile = Get-ChildItem -Path $backupDir -Filter "Script.js.*.bak" -ErrorAction SilentlyContinue | Sort-Object LastWriteTime | Select-Object -First 1
    }
    if ($bakFile) {
        Copy-Item -Path $bakFile.FullName -Destination $liveScript -Force
        Write-Host "[2/3] 已从备份恢复原始 Script.js：$($bakFile.Name)" -ForegroundColor Green
    } else {
        $defaultScript = "// Define main function (script entry)`r`n`r`nfunction main(config, profileName) {`r`n  return config;`r`n}`r`n"
        $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
        [System.IO.File]::WriteAllText($liveScript, $defaultScript, $utf8NoBom)
        Write-Host "[2/3] 未找到历史备份，已将 Script.js 恢复为默认空模板。" -ForegroundColor Green
    }
    Write-Host "      请手动在 Clash Verge 中重载配置或重启 Clash Verge 使回滚生效。" -ForegroundColor Cyan
} else {
    Write-Host "[2/3] 未找到 Clash Verge 目录，跳过 Script.js 回滚。" -ForegroundColor Gray
}

# 3. 可选移除 HKCU ZeroOmega 自动推送键
$extKey = "HKCU:\SOFTWARE\Google\Chrome\Extensions\pfnededegaaopdmhkdmcofjmoldfiped"
if (Test-Path $extKey) {
    $ans = Read-Host "[3/3] 是否同时移除 ZeroOmega 自动推送注册表项 (HKCU)？[y/N]"
    if ($ans -match '^[Yy]') {
        Remove-Item -Path $extKey -Recurse -Force
        Write-Host "      已移除 HKCU ZeroOmega 推送项。" -ForegroundColor Green
    } else {
        Write-Host "      已保留 HKCU ZeroOmega 推送项。" -ForegroundColor Gray
    }
} else {
    Write-Host "[3/3] 未检测到 HKCU ZeroOmega 推送项，跳过。" -ForegroundColor Gray
}

Write-Host ""
Write-Host "卸载与回滚已完成。你可以随时删除本项目目录。" -ForegroundColor Green
