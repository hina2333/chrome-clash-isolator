#Requires -Version 5.1
# ============================================================================
# Chrome Clash Isolator - Native Chrome Multi-Profile Node Isolator Launcher
# License: MIT
# 功能：
# 1. 自动探测本机 Google Chrome 与 Clash Verge Rev 路径（支持 config/settings.json 覆写）
# 2. 严格单开防串 IP：检测到任意 chrome.exe 运行时锁定全部启动入口
# 3. 实时读取 Clash Verge 订阅、策略组已选节点与本地端口状态，支持 REJECT 拦截与重复节点预警
# 4. 支持逐配置一键切换「100% 全局锁单节点」与「国内直连 + 海外锁单节点」
# 5. 支持自定义别名与备注（本地 JSON 持久化）+ ZeroOmega 精确端口锁定状态监测
# 6. 支持一键扫描本机未纳管 Chrome 配置 / 预建全新空白防风控配置 / 解除纳管
# 7. 保留国内直连访客模式（--guest --no-proxy-server），与受控配置互斥
# ============================================================================

Add-Type -AssemblyName PresentationFramework
Add-Type -AssemblyName PresentationCore
Add-Type -AssemblyName WindowsBase
Add-Type -AssemblyName System.Windows.Forms

# 单实例互斥锁：防止打开多个启动器窗口
$createdNew = $false
$script:LauncherMutex = New-Object System.Threading.Mutex($true, "Local\ChromeClashIsolator_UnifiedUI_v1", [ref]$createdNew)
if (-not $createdNew) {
    [System.Windows.MessageBox]::Show("「Chrome Clash Isolator」已经在运行中，请在任务栏查看现有窗口。", "提示", "OK", "Information") | Out-Null
    exit 0
}

# 仓库相对路径定位（零硬编码本机路径）
$script:SrcDir = if ($PSScriptRoot) { $PSScriptRoot } else { (Get-Location).Path }
$script:RepoRoot = Split-Path -Parent $script:SrcDir
$script:ConfigDir = Join-Path $script:RepoRoot "config"
$script:OutputDir = Join-Path $script:RepoRoot "output"
$script:BackupDir = Join-Path $script:RepoRoot "backups"
$script:ScriptTemplatePath = Join-Path $script:RepoRoot "clash-verge\Script.template.js"

$script:SettingsJsonPath = Join-Path $script:ConfigDir "settings.json"
$script:ManagedProfilesJsonPath = Join-Path $script:ConfigDir "managed-profiles.json"
$script:ExtraProvidersJsonPath = Join-Path $script:ConfigDir "extra-providers.json"
$script:NotesJsonPath = Join-Path $script:ConfigDir "profile-notes.json"
$script:ZeroOmegaDir = Join-Path $script:OutputDir "zeroomega-configs"
$script:ZeroOmegaExtId = "pfnededegaaopdmhkdmcofjmoldfiped"

$script:ColorPalette = @("#2563eb", "#db2777", "#059669", "#d97706", "#7c3aed", "#0891b2", "#dc2626", "#4f46e5", "#65a30d", "#ea580c")

# ----------------------------------------------------------------------------
# 环境路径自动探测与配置加载
# ----------------------------------------------------------------------------

function Find-ChromeExecutable {
    $candidates = @(
        (Join-Path $env:ProgramFiles "Google\Chrome\Application\chrome.exe"),
        (Join-Path ${env:ProgramFiles(x86)} "Google\Chrome\Application\chrome.exe"),
        (Join-Path $env:LOCALAPPDATA "Google\Chrome\Application\chrome.exe")
    )
    foreach ($c in $candidates) {
        if ($c -and (Test-Path $c)) { return $c }
    }
    foreach ($rk in @("HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\chrome.exe", "HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\chrome.exe")) {
        try {
            if (Test-Path $rk) {
                $val = (Get-ItemProperty -Path $rk -ErrorAction SilentlyContinue).'(default)'
                if ($val -and (Test-Path $val)) { return $val }
            }
        } catch {}
    }
    return (Join-Path $env:ProgramFiles "Google\Chrome\Application\chrome.exe")
}

function Find-ClashVergeExecutable {
    try {
        $proc = Get-Process -Name "clash-verge" -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($proc -and $proc.Path -and (Test-Path $proc.Path)) { return $proc.Path }
    } catch {}

    $uninstallRoots = @(
        "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*",
        "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*",
        "HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*"
    )
    foreach ($root in $uninstallRoots) {
        try {
            $apps = Get-ItemProperty $root -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -match 'Clash Verge' }
            foreach ($app in $apps) {
                if ($app.InstallLocation) {
                    $exe = Join-Path $app.InstallLocation "clash-verge.exe"
                    if (Test-Path $exe) { return $exe }
                }
                if ($app.DisplayIcon) {
                    $iconPath = ($app.DisplayIcon -split ',')[0].Trim('"')
                    if ($iconPath -match 'clash-verge\.exe$' -and (Test-Path $iconPath)) { return $iconPath }
                }
            }
        } catch {}
    }

    $candidates = @(
        (Join-Path $env:ProgramFiles "Clash Verge\clash-verge.exe"),
        (Join-Path $env:LOCALAPPDATA "Programs\Clash Verge\clash-verge.exe"),
        "C:\Program Files\Clash Verge\clash-verge.exe"
    )
    foreach ($c in $candidates) {
        if ($c -and (Test-Path $c)) { return $c }
    }
    return ""
}

function Find-ClashVergeDataDir {
    $candidates = @(
        (Join-Path $env:APPDATA "io.github.clash-verge-rev.clash-verge-rev"),
        (Join-Path $env:APPDATA "clash-verge")
    )
    foreach ($c in $candidates) {
        if (Test-Path $c) { return $c }
    }
    return (Join-Path $env:APPDATA "io.github.clash-verge-rev.clash-verge-rev")
}

function Load-AppSettings {
    $cfg = @{
        chromeExe         = ""
        chromeUserDataDir = ""
        clashVergeExe     = ""
        clashVergeDir     = ""
        startPort         = 17801
    }
    if (Test-Path $script:SettingsJsonPath) {
        try {
            $raw = [System.IO.File]::ReadAllText($script:SettingsJsonPath, [System.Text.Encoding]::UTF8)
            if (-not [string]::IsNullOrWhiteSpace($raw)) {
                $obj = $raw | ConvertFrom-Json
                if ($obj.chromeExe) { $cfg.chromeExe = [string]$obj.chromeExe }
                if ($obj.chromeUserDataDir) { $cfg.chromeUserDataDir = [string]$obj.chromeUserDataDir }
                if ($obj.clashVergeExe) { $cfg.clashVergeExe = [string]$obj.clashVergeExe }
                if ($obj.clashVergeDir) { $cfg.clashVergeDir = [string]$obj.clashVergeDir }
                if ($obj.startPort -and ([int]$obj.startPort -ge 1024) -and ([int]$obj.startPort -le 60000)) {
                    $cfg.startPort = [int]$obj.startPort
                }
            }
        } catch {}
    }

    if ([string]::IsNullOrWhiteSpace($cfg.chromeExe) -or (-not (Test-Path $cfg.chromeExe))) {
        $cfg.chromeExe = Find-ChromeExecutable
    }
    if ([string]::IsNullOrWhiteSpace($cfg.chromeUserDataDir)) {
        $cfg.chromeUserDataDir = Join-Path $env:LOCALAPPDATA "Google\Chrome\User Data"
    }
    if ([string]::IsNullOrWhiteSpace($cfg.clashVergeExe) -or (-not (Test-Path $cfg.clashVergeExe))) {
        $cfg.clashVergeExe = Find-ClashVergeExecutable
    }
    if ([string]::IsNullOrWhiteSpace($cfg.clashVergeDir) -or (-not (Test-Path $cfg.clashVergeDir))) {
        $cfg.clashVergeDir = Find-ClashVergeDataDir
    }
    return $cfg
}

$script:AppSettings = Load-AppSettings
$script:ChromeExe = $script:AppSettings.chromeExe
$script:ChromeUserDataDir = $script:AppSettings.chromeUserDataDir
$script:ClashVergeExe = $script:AppSettings.clashVergeExe
$script:ClashVergeDir = $script:AppSettings.clashVergeDir
$script:StartPort = [int]$script:AppSettings.startPort
$script:ClashScriptPath = Join-Path $script:ClashVergeDir "profiles\Script.js"
$script:ProfilesYamlPath = Join-Path $script:ClashVergeDir "profiles.yaml"
$script:ClashMergedYamlPath = Join-Path $script:ClashVergeDir "clash-verge.yaml"

# ----------------------------------------------------------------------------
# 受控配置清单 & 别名备注 本地持久化
# ----------------------------------------------------------------------------

function Load-ManagedProfiles {
    $list = New-Object System.Collections.ArrayList
    if (-not (Test-Path $script:ManagedProfilesJsonPath)) { return ,$list }
    try {
        $raw = [System.IO.File]::ReadAllText($script:ManagedProfilesJsonPath, [System.Text.Encoding]::UTF8)
        if ([string]::IsNullOrWhiteSpace($raw)) { return ,$list }
        $parsed = $raw | ConvertFrom-Json
        foreach ($item in @($parsed)) {
            if ($null -eq $item -or [string]::IsNullOrWhiteSpace($item.dir)) { continue }
            $entry = [ordered]@{
                id    = [string]$item.id
                dir   = [string]$item.dir
                label = [string]$item.label
                group = [string]$item.group
                port  = [int]$item.port
                mode  = if ($item.mode -eq "rule") { "rule" } else { "global" }
                color = if ($item.color) { [string]$item.color } else { "#2563eb" }
            }
            [void]$list.Add($entry)
        }
    } catch {}
    return ,$list
}

function Save-ManagedProfiles {
    param([object]$ProfilesList)
    $parent = Split-Path -Parent $script:ManagedProfilesJsonPath
    if (-not (Test-Path $parent)) { New-Item -ItemType Directory -Force -Path $parent | Out-Null }

    $arr = @()
    foreach ($p in @($ProfilesList)) {
        $arr += [ordered]@{
            id    = [string]$p.id
            dir   = [string]$p.dir
            label = [string]$p.label
            group = [string]$p.group
            port  = [int]$p.port
            mode  = if ($p.mode -eq "rule") { "rule" } else { "global" }
            color = if ($p.color) { [string]$p.color } else { "#2563eb" }
        }
    }
    if ($arr.Count -eq 0) {
        $json = "[]"
    } elseif ($arr.Count -eq 1) {
        $json = "[`r`n" + ($arr[0] | ConvertTo-Json -Depth 4) + "`r`n]"
    } else {
        $json = $arr | ConvertTo-Json -Depth 4
    }
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($script:ManagedProfilesJsonPath, $json, $utf8NoBom)
}

function Load-ProfileNotes {
    $map = @{}
    if (-not (Test-Path $script:NotesJsonPath)) { return $map }
    try {
        $raw = [System.IO.File]::ReadAllText($script:NotesJsonPath, [System.Text.Encoding]::UTF8)
        if ([string]::IsNullOrWhiteSpace($raw)) { return $map }
        $obj = $raw | ConvertFrom-Json
        foreach ($prop in $obj.PSObject.Properties) {
            $aliasVal = if ($prop.Value.alias) { [string]$prop.Value.alias } else { "" }
            $noteVal  = if ($prop.Value.note)  { [string]$prop.Value.note }  else { "" }
            $map[$prop.Name] = @{ alias = $aliasVal.Trim(); note = $noteVal.Trim() }
        }
    } catch {}
    return $map
}

function Save-ProfileNotes {
    param([hashtable]$NotesMap)
    try {
        $parent = Split-Path -Parent $script:NotesJsonPath
        if (-not (Test-Path $parent)) { New-Item -ItemType Directory -Force -Path $parent | Out-Null }

        $ordered = [ordered]@{}
        foreach ($prof in $script:ManagedProfiles) {
            $entry = $NotesMap[$prof.id]
            $a = if ($entry -and $entry.alias) { [string]$entry.alias } else { "" }
            $n = if ($entry -and $entry.note)  { [string]$entry.note }  else { "" }
            $ordered[$prof.id] = [ordered]@{ alias = $a.Trim(); note = $n.Trim() }
        }
        foreach ($k in $NotesMap.Keys) {
            if (-not $ordered.Contains($k)) {
                $entry = $NotesMap[$k]
                $ordered[$k] = [ordered]@{ alias = ([string]$entry.alias).Trim(); note = ([string]$entry.note).Trim() }
            }
        }
        $json = $ordered | ConvertTo-Json -Depth 4
        $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
        [System.IO.File]::WriteAllText($script:NotesJsonPath, $json, $utf8NoBom)
    } catch {
        [System.Windows.MessageBox]::Show("保存别名与备注失败：$($_.Exception.Message)", "错误", "OK", "Error") | Out-Null
    }
}

function Load-ExtraProviders {
    $list = New-Object System.Collections.ArrayList
    if (-not (Test-Path $script:ExtraProvidersJsonPath)) { return ,$list }
    try {
        $raw = [System.IO.File]::ReadAllText($script:ExtraProvidersJsonPath, [System.Text.Encoding]::UTF8)
        if ([string]::IsNullOrWhiteSpace($raw)) { return ,$list }
        $parsed = $raw | ConvertFrom-Json
        foreach ($item in @($parsed)) {
            if ($null -eq $item -or [string]::IsNullOrWhiteSpace($item.id)) { continue }
            $entry = [ordered]@{
                id         = [string]$item.id
                type       = if ($item.type -eq "http") { "http" } else { "file" }
                sourceUid  = if ($item.sourceUid) { [string]$item.sourceUid } else { "" }
                sourceName = if ($item.sourceName) { [string]$item.sourceName } else { "" }
                file       = if ($item.file) { [string]$item.file } else { "" }
                url        = if ($item.url) { [string]$item.url } else { "" }
                prefix     = if ($item.prefix) { [string]$item.prefix } else { "[$($item.id)] " }
                interval   = if ($item.interval -and [int]$item.interval -ge 300) { [int]$item.interval } else { 86400 }
                enabled    = if ($null -ne $item.enabled) { [bool]$item.enabled } else { $true }
            }
            [void]$list.Add($entry)
        }
    } catch {}
    return ,$list
}

function Save-ExtraProviders {
    param([object]$ProvidersList)
    $parent = Split-Path -Parent $script:ExtraProvidersJsonPath
    if (-not (Test-Path $parent)) { New-Item -ItemType Directory -Force -Path $parent | Out-Null }

    $arr = @()
    foreach ($p in @($ProvidersList)) {
        $arr += [ordered]@{
            id         = [string]$p.id
            type       = if ($p.type -eq "http") { "http" } else { "file" }
            sourceUid  = if ($p.sourceUid) { [string]$p.sourceUid } else { "" }
            sourceName = if ($p.sourceName) { [string]$p.sourceName } else { "" }
            file       = if ($p.file) { [string]$p.file } else { "" }
            url        = if ($p.url) { [string]$p.url } else { "" }
            prefix     = if ($p.prefix) { [string]$p.prefix } else { "[$($p.id)] " }
            interval   = if ($p.interval -and [int]$p.interval -ge 300) { [int]$p.interval } else { 86400 }
            enabled    = if ($null -ne $p.enabled) { [bool]$p.enabled } else { $true }
        }
    }
    if ($arr.Count -eq 0) {
        $json = "[]"
    } elseif ($arr.Count -eq 1) {
        $json = "[`r`n" + ($arr[0] | ConvertTo-Json -Depth 4) + "`r`n]"
    } else {
        $json = $arr | ConvertTo-Json -Depth 4
    }
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($script:ExtraProvidersJsonPath, $json, $utf8NoBom)
}

function Unquote-YamlScalar {
    param([string]$Val)
    if ($null -eq $Val) { return "" }
    $s = $Val.Trim()
    if ($s.Length -ge 2 -and $s.StartsWith('"') -and $s.EndsWith('"')) {
        $inner = $s.Substring(1, $s.Length - 2)
        return $inner.Replace('\"', '"').Replace('\\', '\')
    }
    if ($s.Length -ge 2 -and $s.StartsWith("'") -and $s.EndsWith("'")) {
        $inner = $s.Substring(1, $s.Length - 2)
        return $inner.Replace("''", "'")
    }
    if ($s -match '^(.*?)\s+#.*$') {
        $s = $Matches[1].Trim()
    }
    return $s
}

function Read-ProxyNamesFromYamlFile {
    param([string]$YamlPath)
    $names = New-Object System.Collections.ArrayList
    if ([string]::IsNullOrWhiteSpace($YamlPath) -or (-not (Test-Path $YamlPath))) { return ,$names }
    try {
        $lines = Get-Content -Path $YamlPath -Encoding UTF8 -ErrorAction SilentlyContinue
        $inProxies = $false
        $itemPropIndent = -1

        foreach ($line in $lines) {
            if ($line -match '^proxies\s*:') { $inProxies = $true; $itemPropIndent = -1; continue }
            if (-not $inProxies) { continue }
            if ($line -match '^[a-zA-Z0-9_-]+\s*:') { break }
            if ($line -match '^\s*(#|$)') { continue }

            if ($line -match '^\s*-\s*\{') {
                if ($line -match '(?:\{|,)\s*name\s*:\s*"((?:\\.|[^"\\])+)"') {
                    [void]$names.Add($Matches[1].Replace('\"', '"').Replace('\\', '\'))
                } elseif ($line -match "(?:\{|,)\s*name\s*:\s*'((?:''|[^'])+)'") {
                    [void]$names.Add($Matches[1].Replace("''", "'"))
                } elseif ($line -match '(?:\{|,)\s*name\s*:\s*([^,}]+)') {
                    [void]$names.Add($Matches[1].Trim())
                }
                $itemPropIndent = -1
                continue
            }

            if ($line -match '^(\s*-\s+)([a-zA-Z0-9_-]+)\s*:\s*(.*)$') {
                $itemPropIndent = $Matches[1].Length
                if ($Matches[2] -eq 'name') {
                    $v = Unquote-YamlScalar $Matches[3]
                    if (-not [string]::IsNullOrWhiteSpace($v)) { [void]$names.Add($v) }
                }
                continue
            }

            if ($itemPropIndent -gt 0 -and $line -match '^(\s+)name\s*:\s*(.+)$') {
                if ($Matches[1].Length -eq $itemPropIndent) {
                    $v = Unquote-YamlScalar $Matches[2]
                    if (-not [string]::IsNullOrWhiteSpace($v)) { [void]$names.Add($v) }
                }
            }
        }
    } catch {}
    return ,$names
}

function Scan-ClashVergeSubscriptions {
    $subs = New-Object System.Collections.ArrayList
    if (-not (Test-Path $script:ProfilesYamlPath)) { return ,$subs }
    try {
        $pyLines = Get-Content -Path $script:ProfilesYamlPath -Encoding UTF8 -ErrorAction SilentlyContinue
        $curUid = $null
        $curItem = $null
        $rawItems = New-Object System.Collections.ArrayList
        foreach ($l in $pyLines) {
            if ($l -match '^current:\s*(.+)$') { $curUid = $Matches[1].Trim().Trim("'").Trim('"'); continue }
            if ($l -match '^-\s*uid:\s*(.+)$') {
                if ($curItem) { [void]$rawItems.Add($curItem) }
                $curItem = @{ uid = $Matches[1].Trim().Trim("'").Trim('"'); type = ''; name = ''; file = '' }
                continue
            }
            if (-not $curItem) { continue }
            if ($l -match '^\s{2}type:\s*(.+)$') { $curItem.type = $Matches[1].Trim().Trim("'").Trim('"') }
            elseif ($l -match '^\s{2}name:\s*(.+)$') { $curItem.name = $Matches[1].Trim().Trim("'").Trim('"') }
            elseif ($l -match '^\s{2}file:\s*(.+)$') { $curItem.file = $Matches[1].Trim().Trim("'").Trim('"') }
        }
        if ($curItem) { [void]$rawItems.Add($curItem) }

        foreach ($s in $rawItems) {
            if ($s.type -notin @('remote', 'local')) { continue }
            if ([string]::IsNullOrWhiteSpace($s.file)) { continue }
            $fp = Join-Path (Join-Path $script:ClashVergeDir "profiles") $s.file
            $exists = Test-Path $fp
            $pCount = if ($exists) { (Read-ProxyNamesFromYamlFile -YamlPath $fp).Count } else { 0 }
            [void]$subs.Add([ordered]@{
                uid        = $s.uid
                type       = $s.type
                name       = if ($s.name) { $s.name } else { $s.file }
                file       = $s.file
                isActive   = ($s.uid -eq $curUid)
                exists     = $exists
                proxyCount = $pCount
            })
        }
    } catch {}
    return ,$subs
}

$script:ManagedProfiles = Load-ManagedProfiles
$script:ExtraProviders = Load-ExtraProviders
$script:ProfileNotes = Load-ProfileNotes

function Get-ProfileDisplayName {
    param([hashtable]$Profile)
    $meta = $script:ProfileNotes[$Profile.id]
    if ($meta -and -not [string]::IsNullOrWhiteSpace($meta.alias)) {
        return $meta.alias
    }
    return $Profile.label
}

function Get-ProfileNoteText {
    param([string]$ProfileId)
    $meta = $script:ProfileNotes[$ProfileId]
    if ($meta -and -not [string]::IsNullOrWhiteSpace($meta.note)) {
        return $meta.note
    }
    return ""
}

# ----------------------------------------------------------------------------
# 同步 Clash Verge Script.js & 生成 ZeroOmega .bak
# ----------------------------------------------------------------------------

function Escape-JsString {
    param([string]$Text)
    if ($null -eq $Text) { return "" }
    return $Text.Replace('\', '\\').Replace('"', '\"').Replace("`r", "").Replace("`n", " ")
}

function Escape-GoRegex {
    param([string]$Text)
    if ($null -eq $Text) { return "" }
    return ([regex]::Escape($Text)).Replace('\ ', ' ').Replace('\#', '#')
}

function Parse-YamlProxyGroupsFromFile {
    param([string]$YamlPath)
    $groups = @{}
    if (-not (Test-Path $YamlPath)) { return $groups }
    $lines = Get-Content -Path $YamlPath -Encoding UTF8 -ErrorAction SilentlyContinue
    $inPG = $false
    $cur = $null
    $inMembers = $false
    $itemIndent = -1

    foreach ($l in $lines) {
        if ($l -match '^proxy-groups\s*:') { $inPG = $true; continue }
        if (-not $inPG) { continue }
        if ($l -match '^[a-zA-Z0-9_-]+\s*:') { break }
        if ($l -match '^\s*(#|$)') { continue }

        if ($l -match '^(\s*-\s+)([a-zA-Z0-9_-]+)\s*:\s*(.*)$') {
            if ($cur -and $cur.name) { $groups[$cur.name] = $cur }
            $itemIndent = $Matches[1].Length
            $cur = @{ name = ""; type = "select"; proxies = (New-Object System.Collections.ArrayList); url = "https://www.gstatic.com/generate_204"; interval = 180; tolerance = 40 }
            $inMembers = $false
            $k = $Matches[2]; $v = Unquote-YamlScalar $Matches[3]
            if ($k -eq "name") { $cur.name = $v }
            elseif ($k -eq "type") { $cur.type = $v }
            continue
        }
        if ($null -eq $cur) { continue }

        if ($l -match '^(\s+)([a-zA-Z0-9_-]+)\s*:\s*(.*)$' -and $Matches[1].Length -eq $itemIndent) {
            $k = $Matches[2]; $v = Unquote-YamlScalar $Matches[3]
            $inMembers = ($k -eq "proxies")
            if ($k -eq "name") { $cur.name = $v }
            elseif ($k -eq "type") { $cur.type = $v }
            elseif ($k -eq "url" -and $v) { $cur.url = $v }
            elseif ($k -eq "interval" -and $v -match '^\d+$') { $cur.interval = [int]$v }
            elseif ($k -eq "tolerance" -and $v -match '^\d+$') { $cur.tolerance = [int]$v }
            continue
        }
        if ($inMembers -and $l -match '^\s+-\s+(.+)$') {
            $mv = Unquote-YamlScalar $Matches[1]
            if (-not [string]::IsNullOrWhiteSpace($mv)) { [void]$cur.proxies.Add($mv) }
        }
    }
    if ($cur -and $cur.name) { $groups[$cur.name] = $cur }
    return $groups
}

function Build-ResolvedChainProvider {
    param([hashtable]$Provider)
    $result = @{ ResolvedPath = ""; HelperGroups = @() }
    if ($Provider.type -ne "file" -or [string]::IsNullOrWhiteSpace($Provider.file)) { return $result }

    $srcPath = Join-Path (Join-Path $script:ClashVergeDir "profiles") $Provider.file
    if (-not (Test-Path $srcPath)) { return $result }

    $lines = Get-Content -Path $srcPath -Encoding UTF8 -ErrorAction SilentlyContinue
    $inProxies = $false
    $hasDialer = $false
    $dialerTargets = New-Object System.Collections.ArrayList
    $dialerSeen = @{}
    $itemIndent = -1

    foreach ($l in $lines) {
        if ($l -match '^proxies\s*:') { $inProxies = $true; $itemIndent = -1; continue }
        if (-not $inProxies) { continue }
        if ($l -match '^[a-zA-Z0-9_-]+\s*:') { break }

        if ($l -match '^(\s*-\s+)([a-zA-Z0-9_-]+)\s*:\s*(.*)$') {
            $itemIndent = $Matches[1].Length
            if ($Matches[2] -eq 'dialer-proxy') {
                $t = Unquote-YamlScalar $Matches[3]
                if ($t) {
                    $hasDialer = $true
                    if (-not $dialerSeen.ContainsKey($t)) { $dialerSeen[$t] = $true; [void]$dialerTargets.Add($t) }
                }
            }
        } elseif ($itemIndent -gt 0 -and $l -match '^(\s+)dialer-proxy\s*:\s*(.+)$' -and $Matches[1].Length -eq $itemIndent) {
            $t = Unquote-YamlScalar $Matches[2]
            if ($t) {
                $hasDialer = $true
                if (-not $dialerSeen.ContainsKey($t)) { $dialerSeen[$t] = $true; [void]$dialerTargets.Add($t) }
            }
        } elseif ($l -match '^\s*-\s*\{.*dialer-proxy\s*:\s*(?:"((?:\\.|[^"\\])+)"|''((?:''''|[^''])+)''|([^,}]+))') {
            $t = if ($Matches[1]) { $Matches[1] } elseif ($Matches[2]) { $Matches[2] } else { $Matches[3].Trim() }
            if ($t) {
                $hasDialer = $true
                if (-not $dialerSeen.ContainsKey($t)) { $dialerSeen[$t] = $true; [void]$dialerTargets.Add($t) }
            }
        }
    }

    if (-not $hasDialer) { return $result }

    $prefix = if ($Provider.prefix) { [string]$Provider.prefix } else { "[$($Provider.id)] " }
    $fileGroups = Parse-YamlProxyGroupsFromFile -YamlPath $srcPath

    $targetToHelper = @{}
    $helperGroups = New-Object System.Collections.ArrayList
    $idx = 0
    foreach ($t in $dialerTargets) {
        $idx++
        $hgName = "__dialer_$($Provider.id)_$idx"
        $targetToHelper[$t] = $hgName

        if ($fileGroups.ContainsKey($t) -and $fileGroups[$t].proxies.Count -gt 0) {
            $fg = $fileGroups[$t]
            $escapedMembers = @()
            foreach ($m in $fg.proxies) {
                $escapedMembers += (Escape-GoRegex ($prefix + $m))
            }
            $filterRegex = "^(" + ($escapedMembers -join "|") + ")$"
            $hgType = if ($fg.type -in @("url-test", "fallback", "load-balance")) { "url-test" } else { "select" }
            [void]$helperGroups.Add([ordered]@{
                name       = $hgName
                providerId = $Provider.id
                type       = $hgType
                filter     = $filterRegex
                url        = $fg.url
                interval   = $fg.interval
                tolerance  = $fg.tolerance
            })
        } else {
            $filterRegex = "^" + (Escape-GoRegex ($prefix + $t)) + "$"
            [void]$helperGroups.Add([ordered]@{
                name       = $hgName
                providerId = $Provider.id
                type       = "select"
                filter     = $filterRegex
                url        = ""
                interval   = 180
                tolerance  = 40
            })
        }
    }

    $outLines = New-Object System.Collections.ArrayList
    [void]$outLines.Add("proxies:")
    $inProxies = $false
    $itemIndent = -1
    foreach ($l in $lines) {
        if ($l -match '^proxies\s*:') { $inProxies = $true; $itemIndent = -1; continue }
        if (-not $inProxies) { continue }
        if ($l -match '^[a-zA-Z0-9_-]+\s*:') { break }

        if ($l -match '^\s*-\s*\{') {
            $rewritten = $l
            if ($rewritten -match '((?:\{|,)\s*name\s*:\s*)(?:"((?:\\.|[^"\\])+)"|''((?:''''|[^''])+)''|([^,}]+))') {
                $origN = if ($Matches[2]) { $Matches[2] } elseif ($Matches[3]) { $Matches[3] } else { $Matches[4].Trim() }
                $escN = Escape-JsString ($prefix + $origN)
                $rewritten = [regex]::Replace($rewritten, '((?:\{|,)\s*name\s*:\s*)(?:"(?:\\.|[^"\\])+"|''(?:''''|[^''])+''|[^,}]+)', ('$1"' + $escN + '"'), 1)
            }
            if ($rewritten -match '((?:\{|,)\s*dialer-proxy\s*:\s*)(?:"((?:\\.|[^"\\])+)"|''((?:''''|[^''])+)''|([^,}]+))') {
                $origD = if ($Matches[2]) { $Matches[2] } elseif ($Matches[3]) { $Matches[3] } else { $Matches[4].Trim() }
                if ($targetToHelper.ContainsKey($origD)) {
                    $escD = Escape-JsString $targetToHelper[$origD]
                    $rewritten = [regex]::Replace($rewritten, '((?:\{|,)\s*dialer-proxy\s*:\s*)(?:"(?:\\.|[^"\\])+"|''(?:''''|[^''])+''|[^,}]+)', ('$1"' + $escD + '"'), 1)
                }
            }
            [void]$outLines.Add($rewritten)
            $itemIndent = -1
            continue
        }

        if ($l -match '^(\s*-\s+)([a-zA-Z0-9_-]+)\s*:\s*(.*)$') {
            $itemIndent = $Matches[1].Length
            $k = $Matches[2]
            if ($k -eq 'name') {
                $v = Unquote-YamlScalar $Matches[3]
                $esc = Escape-JsString ($prefix + $v)
                [void]$outLines.Add("$($Matches[1])name: `"$esc`"")
                continue
            } elseif ($k -eq 'dialer-proxy') {
                $v = Unquote-YamlScalar $Matches[3]
                if ($targetToHelper.ContainsKey($v)) {
                    $esc = Escape-JsString $targetToHelper[$v]
                    [void]$outLines.Add("$($Matches[1])dialer-proxy: `"$esc`"")
                    continue
                }
            }
        } elseif ($itemIndent -gt 0 -and $l -match '^(\s+)(name|dialer-proxy)\s*:\s*(.+)$' -and $Matches[1].Length -eq $itemIndent) {
            $k = $Matches[2]
            $v = Unquote-YamlScalar $Matches[3]
            if ($k -eq 'name') {
                $esc = Escape-JsString ($prefix + $v)
                [void]$outLines.Add("$($Matches[1])name: `"$esc`"")
                continue
            } elseif ($k -eq 'dialer-proxy' -and $targetToHelper.ContainsKey($v)) {
                $esc = Escape-JsString $targetToHelper[$v]
                [void]$outLines.Add("$($Matches[1])dialer-proxy: `"$esc`"")
                continue
            }
        }
        [void]$outLines.Add($l)
    }

    $provDir = Join-Path $script:ClashVergeDir "proxy_providers"
    if (-not (Test-Path $provDir)) { New-Item -ItemType Directory -Force -Path $provDir | Out-Null }
    $outFileName = "$($Provider.id)_chain.yaml"
    $outFilePath = Join-Path $provDir $outFileName
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($outFilePath, ($outLines -join "`r`n"), $utf8NoBom)

    return @{
        ResolvedPath = "./proxy_providers/$outFileName"
        HelperGroups = @($helperGroups)
    }
}

function Ensure-ClashScriptInitialized {
    $markerProfiles = '(?s)// >>> BEGIN CHROME_PROFILES_AUTO.*?// <<< END CHROME_PROFILES_AUTO'
    $markerProviders = '(?s)// >>> BEGIN EXTRA_PROVIDERS_AUTO.*?// <<< END EXTRA_PROVIDERS_AUTO'
    $markerHelpers = '(?s)// >>> BEGIN EXTRA_HELPER_GROUPS_AUTO.*?// <<< END EXTRA_HELPER_GROUPS_AUTO'
    $extraProxiesRegex = '(?ms)^const EXTRA_PROXIES\s*=\s*\[.*?\];'
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)

    $parent = Split-Path -Parent $script:ClashScriptPath
    if (-not (Test-Path $parent)) {
        throw "未找到 Clash Verge 配置目录：$parent。请先确认 Clash Verge Rev 已安装并至少运行过一次，或在 config/settings.json 中指定 clashVergeDir。"
    }

    $existing = ""
    if (Test-Path $script:ClashScriptPath) {
        $existing = [System.IO.File]::ReadAllText($script:ClashScriptPath, [System.Text.Encoding]::UTF8)
        if ([regex]::IsMatch($existing, $markerProfiles) -and [regex]::IsMatch($existing, $markerProviders) -and [regex]::IsMatch($existing, $markerHelpers)) {
            return
        }

        if (-not (Test-Path $script:BackupDir)) { New-Item -ItemType Directory -Force -Path $script:BackupDir | Out-Null }
        $ts = Get-Date -Format "yyyyMMdd_HHmmss"
        Copy-Item -Path $script:ClashScriptPath -Destination (Join-Path $script:BackupDir "Script.js.$ts.bak") -Force
    }

    if (-not (Test-Path $script:ScriptTemplatePath)) {
        throw "缺少脚本模板：$($script:ScriptTemplatePath)"
    }
    $tpl = [System.IO.File]::ReadAllText($script:ScriptTemplatePath, [System.Text.Encoding]::UTF8)
    # 若从旧版升级，保留已有的 EXTRA_PROXIES 独享节点定义
    if ($existing) {
        $mExtra = [regex]::Match($existing, $extraProxiesRegex)
        if ($mExtra.Success) {
            $tpl = [regex]::Replace($tpl, $extraProxiesRegex, [System.Text.RegularExpressions.MatchEvaluator]{ param($m) $mExtra.Value }, 1)
        }
    }
    [System.IO.File]::WriteAllText($script:ClashScriptPath, $tpl, $utf8NoBom)
}

function Sync-ClashScriptFromProfiles {
    param([bool]$ReloadClash = $true)

    Ensure-ClashScriptInitialized

    $lines = New-Object System.Collections.ArrayList
    [void]$lines.Add("// >>> BEGIN CHROME_PROFILES_AUTO")
    [void]$lines.Add("const CHROME_PROFILES = [")
    for ($i = 0; $i -lt $script:ManagedProfiles.Count; $i++) {
        $p = $script:ManagedProfiles[$i]
        $comma = if ($i -lt ($script:ManagedProfiles.Count - 1)) { "," } else { "" }
        $row = ('  {{ id: "{0}", dir: "{1}", label: "{2}", group: "{3}", port: {4}, mode: "{5}" }}{6}' -f `
            (Escape-JsString $p.id),
            (Escape-JsString $p.dir),
            (Escape-JsString $p.label),
            (Escape-JsString $p.group),
            [int]$p.port,
            (Escape-JsString $p.mode),
            $comma)
        [void]$lines.Add($row)
    }
    [void]$lines.Add("];")
    [void]$lines.Add("// <<< END CHROME_PROFILES_AUTO")
    $replacementBlock = ($lines -join "`r`n")

    $validProvRows = New-Object System.Collections.ArrayList
    $allHelperGroups = New-Object System.Collections.ArrayList
    foreach ($ep in @($script:ExtraProviders)) {
        if ($null -eq $ep -or $ep.enabled -eq $false) { continue }
        $resolvedPath = ""
        if ($ep.type -eq "file") {
            $fp = Join-Path (Join-Path $script:ClashVergeDir "profiles") $ep.file
            if (-not (Test-Path $fp)) { continue }
            $chainInfo = Build-ResolvedChainProvider -Provider $ep
            $resolvedPath = $chainInfo.ResolvedPath
            foreach ($hg in @($chainInfo.HelperGroups)) {
                [void]$allHelperGroups.Add($hg)
            }
        } elseif ($ep.type -eq "http") {
            if ([string]::IsNullOrWhiteSpace($ep.url)) { continue }
        }
        [void]$validProvRows.Add(@{ Provider = $ep; ResolvedPath = $resolvedPath })
    }

    $pLines = New-Object System.Collections.ArrayList
    [void]$pLines.Add("// >>> BEGIN EXTRA_PROVIDERS_AUTO")
    [void]$pLines.Add("const EXTRA_PROVIDERS = [")
    for ($j = 0; $j -lt $validProvRows.Count; $j++) {
        $ep = $validProvRows[$j].Provider
        $rp = $validProvRows[$j].ResolvedPath
        $comma = if ($j -lt ($validProvRows.Count - 1)) { "," } else { "" }
        $row = ('  {{ id: "{0}", type: "{1}", sourceUid: "{2}", sourceName: "{3}", file: "{4}", resolvedPath: "{5}", url: "{6}", prefix: "{7}", interval: {8}, enabled: true }}{9}' -f `
            (Escape-JsString $ep.id),
            (Escape-JsString $ep.type),
            (Escape-JsString $ep.sourceUid),
            (Escape-JsString $ep.sourceName),
            (Escape-JsString $ep.file),
            (Escape-JsString $rp),
            (Escape-JsString $ep.url),
            (Escape-JsString $ep.prefix),
            [int]$ep.interval,
            $comma)
        [void]$pLines.Add($row)
    }
    [void]$pLines.Add("];")
    [void]$pLines.Add("// <<< END EXTRA_PROVIDERS_AUTO")
    $provReplacementBlock = ($pLines -join "`r`n")

    $hLines = New-Object System.Collections.ArrayList
    [void]$hLines.Add("// >>> BEGIN EXTRA_HELPER_GROUPS_AUTO")
    [void]$hLines.Add("const EXTRA_HELPER_GROUPS = [")
    for ($h = 0; $h -lt $allHelperGroups.Count; $h++) {
        $hg = $allHelperGroups[$h]
        $comma = if ($h -lt ($allHelperGroups.Count - 1)) { "," } else { "" }
        $row = ('  {{ name: "{0}", providerId: "{1}", type: "{2}", filter: "{3}", url: "{4}", interval: {5}, tolerance: {6} }}{7}' -f `
            (Escape-JsString $hg.name),
            (Escape-JsString $hg.providerId),
            (Escape-JsString $hg.type),
            (Escape-JsString $hg.filter),
            (Escape-JsString $hg.url),
            [int]$hg.interval,
            [int]$hg.tolerance,
            $comma)
        [void]$hLines.Add($row)
    }
    [void]$hLines.Add("];")
    [void]$hLines.Add("// <<< END EXTRA_HELPER_GROUPS_AUTO")
    $helperReplacementBlock = ($hLines -join "`r`n")

    $markerRegex = '(?s)// >>> BEGIN CHROME_PROFILES_AUTO.*?// <<< END CHROME_PROFILES_AUTO'
    $provMarkerRegex = '(?s)// >>> BEGIN EXTRA_PROVIDERS_AUTO.*?// <<< END EXTRA_PROVIDERS_AUTO'
    $helperMarkerRegex = '(?s)// >>> BEGIN EXTRA_HELPER_GROUPS_AUTO.*?// <<< END EXTRA_HELPER_GROUPS_AUTO'
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)

    $raw = [System.IO.File]::ReadAllText($script:ClashScriptPath, [System.Text.Encoding]::UTF8)
    $updated = [regex]::Replace($raw, $markerRegex, [System.Text.RegularExpressions.MatchEvaluator]{ param($m) $replacementBlock }, 1)
    if ([regex]::IsMatch($updated, $provMarkerRegex)) {
        $updated = [regex]::Replace($updated, $provMarkerRegex, [System.Text.RegularExpressions.MatchEvaluator]{ param($m) $provReplacementBlock }, 1)
    }
    if ([regex]::IsMatch($updated, $helperMarkerRegex)) {
        $updated = [regex]::Replace($updated, $helperMarkerRegex, [System.Text.RegularExpressions.MatchEvaluator]{ param($m) $helperReplacementBlock }, 1)
    }
    [System.IO.File]::WriteAllText($script:ClashScriptPath, $updated, $utf8NoBom)

    if ($ReloadClash) {
        try {
            $exeToStart = $script:ClashVergeExe
            $oldCv = Get-Process -Name "clash-verge" -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($oldCv) {
                if ([string]::IsNullOrWhiteSpace($exeToStart) -and $oldCv.Path) { $exeToStart = $oldCv.Path }
                Stop-Process -Name "clash-verge" -Force -ErrorAction SilentlyContinue
                Start-Sleep -Milliseconds 1500
            }
            if (-not [string]::IsNullOrWhiteSpace($exeToStart) -and (Test-Path $exeToStart)) {
                Start-Process -FilePath $exeToStart
                Start-Sleep -Seconds 3
            } else {
                [System.Windows.MessageBox]::Show("脚本已同步，但未自动定位到 clash-verge.exe。请手动在 Clash Verge 中重载配置使新端口生效。", "提示", "OK", "Information") | Out-Null
            }
        } catch {
            [System.Windows.MessageBox]::Show("脚本已同步，但自动重启 Clash Verge 失败，请手动在 Clash Verge 中重载配置。", "提示", "OK", "Warning") | Out-Null
        }
    }
}

function Generate-ZeroOmegaBakForProfile {
    param([hashtable]$Profile, [int]$SeqIndex)
    if (-not (Test-Path $script:ZeroOmegaDir)) {
        New-Item -ItemType Directory -Force -Path $script:ZeroOmegaDir | Out-Null
    }

    $safeLabel = ($Profile.label -replace '[\\/:*?"<>|\s]+', '').Trim()
    if ([string]::IsNullOrWhiteSpace($safeLabel)) { $safeLabel = $Profile.id }
    $profileName = "Node-$($Profile.port)-$safeLabel"
    $fileName = "{0}_{1}_{2}.bak" -f $SeqIndex, $safeLabel, $Profile.port
    $outPath = Join-Path $script:ZeroOmegaDir $fileName

    $bakObj = [ordered]@{}
    $bakObj["+$profileName"] = [ordered]@{
        bypassList = @(
            [ordered]@{ conditionType = "BypassCondition"; pattern = "127.0.0.1" },
            [ordered]@{ conditionType = "BypassCondition"; pattern = "[::1]" },
            [ordered]@{ conditionType = "BypassCondition"; pattern = "localhost" }
        )
        color = if ($Profile.color) { $Profile.color } else { "#2563eb" }
        fallbackProxy = [ordered]@{
            host   = "127.0.0.1"
            port   = [int]$Profile.port
            scheme = "socks5"
        }
        name = $profileName
        profileType = "FixedProfile"
    }
    $bakObj["-addConditionsToBottom"] = $false
    $bakObj["-confirmDeletion"] = $true
    $bakObj["-downloadInterval"] = 1440
    $bakObj["-enableQuickSwitch"] = $false
    $bakObj["-monitorWebRequests"] = $true
    $bakObj["-quickSwitchProfiles"] = @()
    $bakObj["-refreshOnProfileChange"] = $true
    $bakObj["-revertProxyChanges"] = $true
    $bakObj["-showExternalProfile"] = $false
    $bakObj["-showInspectMenu"] = $false
    $bakObj["-startupProfileName"] = $profileName
    $bakObj["schemaVersion"] = 2

    $json = $bakObj | ConvertTo-Json -Depth 6
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($outPath, $json, $utf8NoBom)
    return $outPath
}

function Get-NextAvailablePort {
    $used = @{}
    foreach ($p in $script:ManagedProfiles) {
        $used[[int]$p.port] = $true
    }
    $candidate = $script:StartPort
    while ($used.ContainsKey($candidate) -or (Test-LocalPortListening -Port $candidate)) {
        $candidate++
        if ($candidate -gt 60000) { throw "可用本地端口已耗尽" }
    }
    return $candidate
}

function Get-NextNewProfileDir {
    $maxNum = 0
    foreach ($p in $script:ManagedProfiles) {
        if ($p.dir -match '^Profile\s+(\d+)$') {
            $num = [int]$Matches[1]
            if ($num -gt $maxNum) { $maxNum = $num }
        }
    }
    $lsPath = Join-Path $script:ChromeUserDataDir "Local State"
    if (Test-Path $lsPath) {
        try {
            $ls = [System.IO.File]::ReadAllText($lsPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
            foreach ($prop in $ls.profile.info_cache.PSObject.Properties) {
                if ($prop.Name -match '^Profile\s+(\d+)$') {
                    $num = [int]$Matches[1]
                    if ($num -gt $maxNum) { $maxNum = $num }
                }
            }
        } catch {}
    }
    if (Test-Path $script:ChromeUserDataDir) {
        Get-ChildItem -Path $script:ChromeUserDataDir -Directory -ErrorAction SilentlyContinue | ForEach-Object {
            if ($_.Name -match '^Profile\s+(\d+)$') {
                $num = [int]$Matches[1]
                if ($num -gt $maxNum) { $maxNum = $num }
            }
        }
    }
    return "Profile $($maxNum + 1)"
}

function Scan-UnmanagedChromeProfiles {
    $discovered = New-Object System.Collections.ArrayList
    $managedDirs = @{}
    foreach ($p in $script:ManagedProfiles) { $managedDirs[$p.dir] = $true }

    $lsPath = Join-Path $script:ChromeUserDataDir "Local State"
    if (-not (Test-Path $lsPath)) { return ,$discovered }

    try {
        $ls = [System.IO.File]::ReadAllText($lsPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
        $cache = $ls.profile.info_cache
        if ($null -eq $cache) { return ,$discovered }

        foreach ($prop in $cache.PSObject.Properties) {
            $dirName = $prop.Name
            if ($dirName -in @("Guest Profile", "System Profile")) { continue }
            if ($managedDirs.ContainsKey($dirName)) { continue }

            $v = $prop.Value
            $dispName = if (-not [string]::IsNullOrWhiteSpace($v.name)) { [string]$v.name } else { $dirName }
            $gaiaName = if (-not [string]::IsNullOrWhiteSpace($v.gaia_name)) { [string]$v.gaia_name } else { "" }
            [void]$discovered.Add([ordered]@{
                dir       = $dirName
                name      = $dispName
                gaia_name = $gaiaName
            })
        }
    } catch {}
    return ,$discovered
}

function Enroll-ChromeProfile {
    param(
        [string]$ProfileDir,
        [string]$Label,
        [string]$Mode = "global",
        [bool]$ReloadClash = $true
    )

    foreach ($p in $script:ManagedProfiles) {
        if ($p.dir -eq $ProfileDir) {
            throw "配置目录 $ProfileDir 已在纳管列表中。"
        }
    }

    $port = Get-NextAvailablePort
    $baseId = ($ProfileDir.ToLower() -replace '[^a-z0-9]+', '')
    if ([string]::IsNullOrWhiteSpace($baseId)) { $baseId = "p$port" }
    $id = $baseId
    $suffix = 2
    while ($null -ne ($script:ManagedProfiles | Where-Object { $_.id -eq $id } | Select-Object -First 1)) {
        $id = "${baseId}_${suffix}"
        $suffix++
    }

    $cleanLabel = if ([string]::IsNullOrWhiteSpace($Label)) { $ProfileDir } else { $Label.Trim() }
    $groupBase = "🌐 Chrome-" + ($cleanLabel -replace '\s+', '')
    $groupName = $groupBase
    if ($null -ne ($script:ManagedProfiles | Where-Object { $_.group -eq $groupName } | Select-Object -First 1)) {
        $groupName = "$groupBase-$port"
    }

    $color = $script:ColorPalette[$script:ManagedProfiles.Count % $script:ColorPalette.Count]

    $newEntry = [ordered]@{
        id    = $id
        dir   = $ProfileDir
        label = $cleanLabel
        group = $groupName
        port  = $port
        mode  = if ($Mode -eq "rule") { "rule" } else { "global" }
        color = $color
    }

    if (-not ($script:ManagedProfiles -is [System.Collections.ArrayList])) {
        $tmpList = New-Object System.Collections.ArrayList
        foreach ($x in @($script:ManagedProfiles)) { [void]$tmpList.Add($x) }
        $script:ManagedProfiles = $tmpList
    }
    [void]$script:ManagedProfiles.Add($newEntry)
    Save-ManagedProfiles -ProfilesList $script:ManagedProfiles
    $bakPath = Generate-ZeroOmegaBakForProfile -Profile $newEntry -SeqIndex $script:ManagedProfiles.Count
    Sync-ClashScriptFromProfiles -ReloadClash $ReloadClash

    return @{
        Profile = $newEntry
        BakPath = $bakPath
    }
}

function Unenroll-ChromeProfile {
    param(
        [string]$ProfileId,
        [bool]$ReloadClash = $true
    )
    $target = $script:ManagedProfiles | Where-Object { $_.id -eq $ProfileId } | Select-Object -First 1
    if ($null -eq $target) { return $false }

    if (-not ($script:ManagedProfiles -is [System.Collections.ArrayList])) {
        $tmpList = New-Object System.Collections.ArrayList
        foreach ($x in @($script:ManagedProfiles)) { [void]$tmpList.Add($x) }
        $script:ManagedProfiles = $tmpList
    }
    [void]$script:ManagedProfiles.Remove($target)
    Save-ManagedProfiles -ProfilesList $script:ManagedProfiles
    Sync-ClashScriptFromProfiles -ReloadClash $ReloadClash
    return $true
}

# ----------------------------------------------------------------------------
# 辅助函数：检测本机状态
# ----------------------------------------------------------------------------

function Get-ZeroOmegaStatus {
    param([string]$ProfileDir, [int]$ExpectedPort)
    $profPath = Join-Path $script:ChromeUserDataDir $ProfileDir
    $secPath = Join-Path $profPath "Secure Preferences"
    $prefPath = Join-Path $profPath "Preferences"

    foreach ($fp in @($secPath, $prefPath)) {
        if (-not (Test-Path $fp)) { continue }
        try {
            $raw = [System.IO.File]::ReadAllText($fp, [System.Text.Encoding]::UTF8)
            if ($raw -notmatch $script:ZeroOmegaExtId) { continue }
            $j = $raw | ConvertFrom-Json
            $ext = $j.extensions.settings.($script:ZeroOmegaExtId)
            if ($null -ne $ext) {
                $reasons = @()
                if ($null -ne $ext.disable_reasons) {
                    $reasons = @($ext.disable_reasons)
                }
                $isEnabled = ($reasons.Count -eq 0 -and ($null -eq $ext.state -or $ext.state -eq 1))
                if (-not $isEnabled) { return "disabled" }

                $srv = $null
                if ($ext.preferences -and $ext.preferences.proxy -and $ext.preferences.proxy.server) {
                    $srv = [string]$ext.preferences.proxy.server
                }
                if ($srv -and $srv -match ("127\.0\.0\.1:" + $ExpectedPort + "\b")) {
                    return "locked"
                }
                return "unlocked"
            }
        } catch {}
    }

    $extDir = Join-Path $profPath ("Extensions\" + $script:ZeroOmegaExtId)
    if (Test-Path $extDir) {
        return "disabled"
    }
    return "missing"
}

function Get-RunningChromeInfo {
    $procs = @(Get-Process -Name "chrome" -ErrorAction SilentlyContinue)
    if ($procs.Count -eq 0) {
        return @{ Running = $false; Count = 0; Detail = ""; ProfileHint = "" }
    }

    $profileHint = "未知配置（可能从桌面裸开）"
    $portHint = ""
    try {
        $wmiProcs = Get-CimInstance Win32_Process -Filter "Name='chrome.exe'" -ErrorAction SilentlyContinue
        foreach ($wp in $wmiProcs) {
            $cmd = $wp.CommandLine
            if ([string]::IsNullOrEmpty($cmd)) { continue }
            if ($cmd -match '--type=') { continue }

            if ($cmd -match '--guest') {
                $profileHint = "访客模式 (Guest)"
            } elseif ($cmd -match '--profile-directory="?([^"]+)"?') {
                $pDir = $Matches[1].Trim()
                $matched = $script:ManagedProfiles | Where-Object { $_.dir -eq $pDir } | Select-Object -First 1
                if ($matched) {
                    $disp = Get-ProfileDisplayName -Profile $matched
                    $profileHint = "$disp ($pDir)"
                } else {
                    $profileHint = $pDir
                }
            } else {
                $profileHint = "默认/未指定配置"
            }

            if ($cmd -match '--proxy-server="?([^"\s]+)"?') {
                $portHint = $Matches[1]
            } elseif ($cmd -match '--no-proxy-server') {
                $portHint = "国内直连"
            } else {
                $portHint = "未强制参数（走系统/扩展）"
            }
            break
        }
    } catch {}

    $detail = if ($portHint) { "$profileHint · $portHint" } else { $profileHint }
    return @{
        Running     = $true
        Count       = $procs.Count
        Detail      = $detail
        ProfileHint = $profileHint
    }
}

function Test-LocalPortListening {
    param([int]$Port)
    try {
        $client = New-Object System.Net.Sockets.TcpClient
        $iar = $client.BeginConnect("127.0.0.1", $Port, $null, $null)
        $ok = $iar.AsyncWaitHandle.WaitOne(180, $false)
        if ($ok -and $client.Connected) {
            $client.EndConnect($iar)
            $client.Close()
            return $true
        }
        $client.Close()
        return $false
    } catch {
        return $false
    }
}

function Read-ValidProxiesFromMergedYaml {
    $set = @{}
    $uncachedHttpPrefixes = New-Object System.Collections.ArrayList

    $mainNames = Read-ProxyNamesFromYamlFile -YamlPath $script:ClashMergedYamlPath
    foreach ($n in $mainNames) {
        $set[$n] = $true
    }

    foreach ($ep in @($script:ExtraProviders)) {
        if ($null -eq $ep -or $ep.enabled -eq $false) { continue }
        $prefix = if ($ep.prefix) { [string]$ep.prefix } else { "[$($ep.id)] " }
        $yamlPath = ""
        if ($ep.type -eq "file" -and $ep.file) {
            $yamlPath = Join-Path (Join-Path $script:ClashVergeDir "profiles") $ep.file
        } elseif ($ep.type -eq "http") {
            $yamlPath = Join-Path (Join-Path $script:ClashVergeDir "proxy_providers") ($ep.id + ".yaml")
        }

        if ($yamlPath -and (Test-Path $yamlPath)) {
            $pNames = Read-ProxyNamesFromYamlFile -YamlPath $yamlPath
            foreach ($pn in $pNames) {
                $set[($prefix + $pn)] = $true
            }
            if ($ep.type -eq "http" -and $pNames.Count -eq 0) {
                [void]$uncachedHttpPrefixes.Add($prefix)
            }
        } elseif ($ep.type -eq "http") {
            [void]$uncachedHttpPrefixes.Add($prefix)
        }
    }

    return @{
        ExactSet             = $set
        UncachedHttpPrefixes = @($uncachedHttpPrefixes)
    }
}

function Read-ClashSelectedState {
    $result = @{
        CurrentSubName = "未知订阅"
        SelectedMap    = @{}
        ClashRunning   = $false
    }
    $result.ClashRunning = ($null -ne (Get-Process -Name "verge-mihomo" -ErrorAction SilentlyContinue))

    if (-not (Test-Path $script:ProfilesYamlPath)) { return $result }

    try {
        $lines = Get-Content -Path $script:ProfilesYamlPath -Encoding UTF8 -ErrorAction SilentlyContinue
        $currentUid = $null
        foreach ($line in $lines) {
            if ($line -match '^current:\s*(.+)$') {
                $currentUid = $Matches[1].Trim().Trim("'").Trim('"')
                break
            }
        }
        if (-not $currentUid) { return $result }

        $inCurrentItem = $false
        $inSelected = $false
        $lastGroupName = $null

        foreach ($line in $lines) {
            if ($line -match '^-\s*uid:\s*(.+)$') {
                $uid = $Matches[1].Trim().Trim("'").Trim('"')
                if ($inCurrentItem) { break }
                if ($uid -eq $currentUid) { $inCurrentItem = $true }
                continue
            }
            if (-not $inCurrentItem) { continue }

            if ($line -match '^\s{2}name:\s*(.+)$') {
                $result.CurrentSubName = $Matches[1].Trim().Trim("'").Trim('"')
                continue
            }
            if ($line -match '^\s{2}selected:\s*$') {
                $inSelected = $true
                continue
            }
            if ($inSelected) {
                if ($line -match '^\s{2}[a-zA-Z0-9_-]+:') {
                    $inSelected = $false
                    continue
                }
                if ($line -match '^\s{2}-\s*name:\s*(.+)$') {
                    $lastGroupName = $Matches[1].Trim().Trim("'").Trim('"')
                } elseif ($line -match '^\s{4}now:\s*(.+)$' -and $lastGroupName) {
                    $nowVal = $Matches[1].Trim().Trim("'").Trim('"')
                    $result.SelectedMap[$lastGroupName] = $nowVal
                    $lastGroupName = $null
                }
            }
        }
    } catch {}

    return $result
}

function Toggle-ProfileMode {
    param([string]$ProfileId)
    $target = $script:ManagedProfiles | Where-Object { $_.id -eq $ProfileId } | Select-Object -First 1
    if ($null -eq $target) { return }

    $newMode = if ($target.mode -eq "global") { "rule" } else { "global" }
    $modeDesc = if ($newMode -eq "global") { "100% 全局锁单节点" } else { "国内直连 + 海外锁单节点" }
    $disp = Get-ProfileDisplayName -Profile $target

    $confirm = [System.Windows.MessageBox]::Show(
        "确定将【$disp】切换为【$modeDesc】吗？`n`n切换后将自动同步并重启 Clash Verge 使新规则立即生效（约 3 秒，已选节点会自动保留）。",
        "切换流量模式",
        "YesNo",
        "Question"
    )
    if ($confirm -ne "Yes") { return }

    $target.mode = $newMode
    Save-ManagedProfiles -ProfilesList $script:ManagedProfiles
    try {
        Sync-ClashScriptFromProfiles -ReloadClash $true
    } catch {
        [System.Windows.MessageBox]::Show("同步 Clash Verge 脚本失败：$($_.Exception.Message)", "错误", "OK", "Error") | Out-Null
    }
}

function Close-RunningChromeSafely {
    $procs = @(Get-Process -Name "chrome" -ErrorAction SilentlyContinue)
    if ($procs.Count -eq 0) { return $true }

    foreach ($p in $procs) {
        if ($p.MainWindowHandle -ne [IntPtr]::Zero) {
            [void]$p.CloseMainWindow()
        }
    }

    for ($i = 0; $i -lt 25; $i++) {
        Start-Sleep -Milliseconds 200
        $left = @(Get-Process -Name "chrome" -ErrorAction SilentlyContinue)
        if ($left.Count -eq 0) { return $true }
    }

    $left = @(Get-Process -Name "chrome" -ErrorAction SilentlyContinue)
    if ($left.Count -gt 0) {
        $ans = [System.Windows.MessageBox]::Show(
            "仍有 $($left.Count) 个 Chrome 进程未退出（可能有未保存弹窗或后台残留）。`n`n是否强制彻底结束所有 Chrome 进程以确保单开隔离安全？",
            "检测到 Chrome 残留进程",
            "YesNo",
            "Warning"
        )
        if ($ans -eq "Yes") {
            Stop-Process -Name "chrome" -Force -ErrorAction SilentlyContinue
            Start-Sleep -Milliseconds 800
            return (@(Get-Process -Name "chrome" -ErrorAction SilentlyContinue).Count -eq 0)
        }
        return $false
    }
    return $true
}

function Launch-ManagedProfile {
    param([hashtable]$Profile, [hashtable]$State)

    $dispName = Get-ProfileDisplayName -Profile $Profile

    $chromeInfo = Get-RunningChromeInfo
    if ($chromeInfo.Running) {
        [System.Windows.MessageBox]::Show(
            "禁止同时多开！`n`n当前已有 Chrome 正在运行：$($chromeInfo.Detail)（共 $($chromeInfo.Count) 个进程）。`n请先彻底关闭现有 Chrome，确认进程归零后再启动【$dispName】。",
            "多开已拦截",
            "OK",
            "Warning"
        ) | Out-Null
        return
    }

    if (-not (Test-Path $script:ChromeExe)) {
        [System.Windows.MessageBox]::Show("未找到 Google Chrome：$($script:ChromeExe)`n请在 config/settings.json 中指定正确的 chromeExe 路径。", "错误", "OK", "Error") | Out-Null
        return
    }

    if (-not (Test-LocalPortListening -Port $Profile.port)) {
        [System.Windows.MessageBox]::Show(
            "已拒绝启动（防止裸连漏 IP）！`n`nClash Verge 本地代理端口 127.0.0.1:$($Profile.port) 未监听。`n请先启动 Clash Verge 并确认配置已生效，再重试。",
            "代理端口未就绪",
            "OK",
            "Error"
        ) | Out-Null
        return
    }

    $nodeName = $State.NodeName
    if ([string]::IsNullOrWhiteSpace($nodeName) -or $nodeName -eq "REJECT") {
        $ans = [System.Windows.MessageBox]::Show(
            "【$dispName】尚未分配专属节点（当前处于 REJECT 断网保护状态）！`n`n为防止多账号串 IP，请先点击「是」打开 Clash Verge → 代理 页面，在【$($Profile.group)】下选择一个独立节点后再启动。",
            "请先分配节点",
            "YesNo",
            "Warning"
        )
        if ($ans -eq "Yes" -and (-not [string]::IsNullOrWhiteSpace($script:ClashVergeExe)) -and (Test-Path $script:ClashVergeExe)) {
            Start-Process -FilePath $script:ClashVergeExe
        }
        return
    }

    if ($State.Duplicates.Count -gt 0) {
        $dupText = ($State.Duplicates -join "、")
        $ans = [System.Windows.MessageBox]::Show(
            "⚠️ 节点重复预警！`n`n【$dispName】当前选中的节点：`n  $nodeName`n与以下配置完全相同：【$dupText】`n`n强烈建议先去 Clash Verge 换一个不同节点。是否仍强制继续启动？",
            "检测到相同节点 IP 风险",
            "YesNo",
            "Warning"
        )
        if ($ans -ne "Yes") { return }
    }

    $argList = @(
        "--profile-directory=`"$($Profile.dir)`"",
        "--proxy-server=`"socks5://127.0.0.1:$($Profile.port)`"",
        "--force-webrtc-ip-handling-policy=disable_non_proxied_udp",
        "--disable-quic",
        "--no-first-run"
    )
    Start-Process -FilePath $script:ChromeExe -ArgumentList $argList
}

function Launch-GuestDomestic {
    $chromeInfo = Get-RunningChromeInfo
    if ($chromeInfo.Running) {
        [System.Windows.MessageBox]::Show(
            "禁止同时多开！`n`n当前已有 Chrome 正在运行：$($chromeInfo.Detail)。`n请先彻底关闭现有 Chrome 后再启动访客模式。",
            "多开已拦截",
            "OK",
            "Warning"
        ) | Out-Null
        return
    }

    if (-not (Test-Path $script:ChromeExe)) {
        [System.Windows.MessageBox]::Show("未找到 Google Chrome：$($script:ChromeExe)", "错误", "OK", "Error") | Out-Null
        return
    }

    $argList = @(
        "--guest",
        "--no-proxy-server",
        "--no-first-run"
    )
    Start-Process -FilePath $script:ChromeExe -ArgumentList $argList
}

# ----------------------------------------------------------------------------
# 弹窗 1：编辑别名与备注
# ----------------------------------------------------------------------------
function Show-EditNoteDialog {
    param([hashtable]$Profile, [System.Windows.Window]$OwnerWindow)

    [xml]$dlgXaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="编辑别名与备注"
        Width="440" Height="305"
        ResizeMode="NoResize"
        WindowStartupLocation="CenterOwner"
        Background="#F8FAFC"
        FontFamily="Microsoft YaHei UI, Segoe UI">
    <Grid Margin="18">
        <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="*"/>
            <RowDefinition Height="Auto"/>
        </Grid.RowDefinitions>

        <TextBlock x:Name="TxtOrigInfo" Grid.Row="0" FontSize="12.5" FontWeight="SemiBold" Foreground="#475569" Margin="0,0,0,12"/>

        <TextBlock Grid.Row="1" Text="自定义别名（留空则显示原配置名）：" FontSize="12.5" Foreground="#1E293B" Margin="0,0,0,4"/>
        <TextBox x:Name="BoxAlias" Grid.Row="2" Height="32" Padding="8,5" FontSize="13" VerticalContentAlignment="Center" BorderBrush="#CBD5E1" BorderThickness="1" Margin="0,0,0,12"/>

        <TextBlock Grid.Row="3" Text="备注说明（账号用途、登录服务、注意事项等）：" FontSize="12.5" Foreground="#1E293B" Margin="0,0,0,4"/>
        <TextBox x:Name="BoxNote" Grid.Row="4" Padding="8,6" FontSize="12.5" AcceptsReturn="True" TextWrapping="Wrap" VerticalScrollBarVisibility="Auto" BorderBrush="#CBD5E1" BorderThickness="1" Margin="0,0,0,14"/>

        <DockPanel Grid.Row="5">
            <Button x:Name="BtnClear" DockPanel.Dock="Left" Content="清空" Width="72" Height="30" Background="#FFFFFF" Foreground="#64748B" BorderBrush="#CBD5E1" BorderThickness="1" Cursor="Hand"/>
            <StackPanel Orientation="Horizontal" HorizontalAlignment="Right">
                <Button x:Name="BtnCancel" Content="取消" Width="76" Height="30" IsCancel="True" Background="#FFFFFF" Foreground="#334155" BorderBrush="#CBD5E1" BorderThickness="1" Margin="0,0,8,0" Cursor="Hand"/>
                <Button x:Name="BtnSave" Content="保存" Width="84" Height="30" IsDefault="True" Background="#2563EB" Foreground="White" FontWeight="SemiBold" BorderThickness="0" Cursor="Hand"/>
            </StackPanel>
        </DockPanel>
    </Grid>
</Window>
"@

    $xr = New-Object System.Xml.XmlNodeReader $dlgXaml
    $dlg = [Windows.Markup.XamlReader]::Load($xr)
    $dlg.Owner = $OwnerWindow

    $txtOrig = $dlg.FindName("TxtOrigInfo")
    $boxAlias = $dlg.FindName("BoxAlias")
    $boxNote = $dlg.FindName("BoxNote")
    $btnClear = $dlg.FindName("BtnClear")
    $btnSave = $dlg.FindName("BtnSave")

    $txtOrig.Text = "原始配置：$($Profile.label) ($($Profile.dir))  ·  本地端口 :$($Profile.port)"
    $existing = $script:ProfileNotes[$Profile.id]
    if ($existing) {
        $boxAlias.Text = $existing.alias
        $boxNote.Text = $existing.note
    }

    $btnClear.Add_Click({
        $boxAlias.Text = ""
        $boxNote.Text = ""
    })

    $btnSave.Add_Click({
        $script:ProfileNotes[$Profile.id] = @{
            alias = $boxAlias.Text.Trim()
            note  = $boxNote.Text.Trim()
        }
        Save-ProfileNotes -NotesMap $script:ProfileNotes
        $dlg.DialogResult = $true
        $dlg.Close()
    })

    $boxAlias.Focus() | Out-Null
    $boxAlias.SelectAll()
    [void]$dlg.ShowDialog()
}

# ----------------------------------------------------------------------------
# 弹窗 2：一键扫描 / 预建 / 管理纳管配置
# ----------------------------------------------------------------------------
function Show-ManageProfilesDialog {
    param([System.Windows.Window]$OwnerWindow)

    [xml]$mgrXaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="扫描与纳管 Chrome 配置文件"
        Width="660" Height="600"
        MinWidth="620" MinHeight="540"
        WindowStartupLocation="CenterOwner"
        Background="#F4F6F9"
        FontFamily="Microsoft YaHei UI, Segoe UI">
    <Grid Margin="18">
        <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="*"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="*"/>
            <RowDefinition Height="Auto"/>
        </Grid.RowDefinitions>

        <DockPanel Grid.Row="0" Margin="0,0,0,8">
            <Button x:Name="BtnRescan" DockPanel.Dock="Right" Content="重新扫描本机 Chrome" Padding="10,4" FontSize="12" Background="#FFFFFF" Foreground="#334155" BorderBrush="#CBD5E1" BorderThickness="1" Cursor="Hand"/>
            <StackPanel>
                <TextBlock Text="1. 扫描本机未纳管的 Chrome 配置文件" FontSize="14" FontWeight="Bold" Foreground="#0F172A"/>
                <TextBlock Text="自动读取 Chrome Local State，发现本机已有配置后可一键分配端口并同步 Clash Verge" FontSize="11.5" Foreground="#64748B" Margin="0,2,0,0"/>
            </StackPanel>
        </DockPanel>

        <Border Grid.Row="1" Background="#FFFFFF" BorderBrush="#E2E8F0" BorderThickness="1" CornerRadius="8" Padding="10" Margin="0,0,0,12">
            <ScrollViewer VerticalScrollBarVisibility="Auto">
                <StackPanel x:Name="PanelDiscovered"/>
            </ScrollViewer>
        </Border>

        <Border Grid.Row="2" Background="#EFF6FF" BorderBrush="#BFDBFE" BorderThickness="1" CornerRadius="8" Padding="12" Margin="0,0,0,12">
            <Grid>
                <Grid.RowDefinitions>
                    <RowDefinition Height="Auto"/>
                    <RowDefinition Height="Auto"/>
                    <RowDefinition Height="Auto"/>
                </Grid.RowDefinitions>
                <TextBlock Grid.Row="0" Text="2. 防风控推荐：预建全新空白配置（首次登录即走独立节点）" FontSize="13.5" FontWeight="Bold" Foreground="#1E3A8A"/>
                <TextBlock x:Name="TxtPreCreateHint" Grid.Row="1" Text="计算下一个空闲目录与端口..." FontSize="11.5" Foreground="#1D4ED8" Margin="0,3,0,8"/>
                <DockPanel Grid.Row="2">
                    <Button x:Name="BtnPreCreate" DockPanel.Dock="Right" Content="一键预建并纳管" Padding="14,6" FontSize="12" FontWeight="SemiBold" Background="#2563EB" Foreground="White" BorderThickness="0" Margin="10,0,0,0" Cursor="Hand"/>
                    <TextBox x:Name="BoxNewLabel" Height="30" Padding="8,4" FontSize="12.5" VerticalContentAlignment="Center" BorderBrush="#93C5FD" BorderThickness="1" ToolTip="给新配置起一个好认的名字，例如：SG-NewAccount"/>
                </DockPanel>
            </Grid>
        </Border>

        <Border Grid.Row="3" Background="#FFFFFF" BorderBrush="#E2E8F0" BorderThickness="1" CornerRadius="8" Padding="10" Margin="0,0,0,12">
            <Grid>
                <Grid.RowDefinitions>
                    <RowDefinition Height="Auto"/>
                    <RowDefinition Height="*"/>
                </Grid.RowDefinitions>
                <TextBlock Grid.Row="0" Text="3. 当前已纳管配置（移除纳管不会删除 Chrome 内的任何数据）" FontSize="13" FontWeight="Bold" Foreground="#0F172A" Margin="0,0,0,6"/>
                <ScrollViewer Grid.Row="1" VerticalScrollBarVisibility="Auto">
                    <StackPanel x:Name="PanelManagedList"/>
                </ScrollViewer>
            </Grid>
        </Border>

        <DockPanel Grid.Row="4">
            <Button x:Name="BtnCloseMgr" DockPanel.Dock="Right" Content="完成并关闭" Width="104" Height="32" IsCancel="True" Background="#FFFFFF" Foreground="#334155" BorderBrush="#CBD5E1" BorderThickness="1" Cursor="Hand"/>
            <TextBlock Text="注：纳管或移除后会自动同步 Clash Verge Script.js、重载内核并生成对应的 ZeroOmega .bak 文件。" FontSize="11.5" Foreground="#64748B" VerticalAlignment="Center"/>
        </DockPanel>
    </Grid>
</Window>
"@

    $xr = New-Object System.Xml.XmlNodeReader $mgrXaml
    $mgrDlg = [Windows.Markup.XamlReader]::Load($xr)
    $mgrDlg.Owner = $OwnerWindow

    $btnRescan = $mgrDlg.FindName("BtnRescan")
    $panelDiscovered = $mgrDlg.FindName("PanelDiscovered")
    $txtPreCreateHint = $mgrDlg.FindName("TxtPreCreateHint")
    $boxNewLabel = $mgrDlg.FindName("BoxNewLabel")
    $btnPreCreate = $mgrDlg.FindName("BtnPreCreate")
    $panelManagedList = $mgrDlg.FindName("PanelManagedList")

    $script:MgrChanged = $false
    $script:MgrUi = @{
        PanelDiscovered  = $panelDiscovered
        TxtPreCreateHint = $txtPreCreateHint
        BoxNewLabel      = $boxNewLabel
        PanelManagedList = $panelManagedList
    }

    $script:RefreshMgrFn = {
        $bc = New-Object System.Windows.Media.BrushConverter
        $nextDir = Get-NextNewProfileDir
        $nextPort = Get-NextAvailablePort
        $script:MgrUi.TxtPreCreateHint.Text = "输入新配置名称后点击预建，将分配目录【$nextDir】与端口【:$nextPort】（默认全局锁单节点 + REJECT 保护），选完节点即可冷启动全新登录"

        $script:MgrUi.PanelDiscovered.Children.Clear()
        $unmanaged = Scan-UnmanagedChromeProfiles
        if ($unmanaged.Count -eq 0) {
            $emptyTxt = New-Object System.Windows.Controls.TextBlock
            $emptyTxt.Text = "当前本机 Chrome 中所有已有配置均已纳管（未扫描到新的未纳管配置）。"
            $emptyTxt.FontSize = 12
            $emptyTxt.Foreground = $bc.ConvertFromString("#64748B")
            $emptyTxt.Margin = New-Object System.Windows.Thickness(4, 10, 4, 10)
            $script:MgrUi.PanelDiscovered.Children.Add($emptyTxt) | Out-Null
        } else {
            foreach ($u in $unmanaged) {
                $rowBorder = New-Object System.Windows.Controls.Border
                $rowBorder.BorderBrush = $bc.ConvertFromString("#E2E8F0")
                $rowBorder.BorderThickness = New-Object System.Windows.Thickness(0, 0, 0, 1)
                $rowBorder.Padding = New-Object System.Windows.Thickness(4, 7, 4, 7)

                $dp = New-Object System.Windows.Controls.DockPanel
                $btnEnroll = New-Object System.Windows.Controls.Button
                $btnEnroll.Content = "一键纳管"
                $btnEnroll.Padding = New-Object System.Windows.Thickness(12, 4, 12, 4)
                $btnEnroll.FontSize = 12
                $btnEnroll.FontWeight = "SemiBold"
                $btnEnroll.Background = $bc.ConvertFromString("#16A34A")
                $btnEnroll.Foreground = [System.Windows.Media.Brushes]::White
                $btnEnroll.BorderThickness = New-Object System.Windows.Thickness(0)
                $btnEnroll.Cursor = "Hand"
                [System.Windows.Controls.DockPanel]::SetDock($btnEnroll, "Right")
                $btnEnroll.Tag = @{ dir = $u.dir; name = $u.name }
                $btnEnroll.Add_Click({
                    param($sender, $e)
                    $info = $sender.Tag
                    try {
                        $res = Enroll-ChromeProfile -ProfileDir $info.dir -Label $info.name -Mode "global"
                        $script:MgrChanged = $true
                        [System.Windows.MessageBox]::Show(
                            "纳管成功！`n`n配置：$($res.Profile.label) ($($res.Profile.dir))`n分配端口：127.0.0.1:$($res.Profile.port)`nClash 策略组：$($res.Profile.group)`nZeroOmega 备份：$($res.BakPath)`n`n请先在 Clash Verge 中为【$($res.Profile.group)】选择一个独立节点后再启动。",
                            "一键纳管完成",
                            "OK",
                            "Information"
                        ) | Out-Null
                        & $script:RefreshMgrFn
                    } catch {
                        [System.Windows.MessageBox]::Show("纳管失败：$($_.Exception.Message)", "错误", "OK", "Error") | Out-Null
                    }
                })
                $dp.Children.Add($btnEnroll) | Out-Null

                $infoTxt = New-Object System.Windows.Controls.TextBlock
                $gaiaSuffix = if ($u.gaia_name) { "  ·  账号：$($u.gaia_name)" } else { "" }
                $infoTxt.Text = "$($u.name)  ($($u.dir))$gaiaSuffix"
                $infoTxt.FontSize = 12.5
                $infoTxt.Foreground = $bc.ConvertFromString("#0F172A")
                $infoTxt.VerticalAlignment = "Center"
                $dp.Children.Add($infoTxt) | Out-Null

                $rowBorder.Child = $dp
                $script:MgrUi.PanelDiscovered.Children.Add($rowBorder) | Out-Null
            }
        }

        $script:MgrUi.PanelManagedList.Children.Clear()
        if ($script:ManagedProfiles.Count -eq 0) {
            $noneTxt = New-Object System.Windows.Controls.TextBlock
            $noneTxt.Text = "暂无已纳管配置，请先在上方扫描已有配置或预建新配置。"
            $noneTxt.FontSize = 12
            $noneTxt.Foreground = $bc.ConvertFromString("#64748B")
            $noneTxt.Margin = New-Object System.Windows.Thickness(4, 8, 4, 8)
            $script:MgrUi.PanelManagedList.Children.Add($noneTxt) | Out-Null
        } else {
            foreach ($mp in $script:ManagedProfiles) {
                $rowBorder = New-Object System.Windows.Controls.Border
                $rowBorder.BorderBrush = $bc.ConvertFromString("#F1F5F9")
                $rowBorder.BorderThickness = New-Object System.Windows.Thickness(0, 0, 0, 1)
                $rowBorder.Padding = New-Object System.Windows.Thickness(4, 6, 4, 6)

                $dp = New-Object System.Windows.Controls.DockPanel
                $btnRem = New-Object System.Windows.Controls.Button
                $btnRem.Content = "移除纳管"
                $btnRem.Padding = New-Object System.Windows.Thickness(10, 3, 10, 3)
                $btnRem.FontSize = 11.5
                $btnRem.Background = [System.Windows.Media.Brushes]::White
                $btnRem.Foreground = $bc.ConvertFromString("#DC2626")
                $btnRem.BorderBrush = $bc.ConvertFromString("#FCA5A5")
                $btnRem.BorderThickness = New-Object System.Windows.Thickness(1)
                $btnRem.Cursor = "Hand"
                [System.Windows.Controls.DockPanel]::SetDock($btnRem, "Right")
                $btnRem.Tag = $mp.id
                $btnRem.Add_Click({
                    param($sender, $e)
                    $pidKey = $sender.Tag
                    $tProf = $script:ManagedProfiles | Where-Object { $_.id -eq $pidKey } | Select-Object -First 1
                    if (-not $tProf) { return }
                    $dName = Get-ProfileDisplayName -Profile $tProf
                    $ans = [System.Windows.MessageBox]::Show(
                        "确定将【$dName ($($tProf.dir)) · 端口 :$($tProf.port)】移出纳管吗？`n`n注意：这只会将其从启动器和 Clash Verge 脚本中移除，绝不会删除 Chrome 内的任何书签、Cookie 或登录数据。",
                        "确认移除纳管",
                        "YesNo",
                        "Warning"
                    )
                    if ($ans -ne "Yes") { return }
                    try {
                        [void](Unenroll-ChromeProfile -ProfileId $pidKey)
                        $script:MgrChanged = $true
                        & $script:RefreshMgrFn
                    } catch {
                        [System.Windows.MessageBox]::Show("移除失败：$($_.Exception.Message)", "错误", "OK", "Error") | Out-Null
                    }
                })
                $dp.Children.Add($btnRem) | Out-Null

                $disp = Get-ProfileDisplayName -Profile $mp
                $mTxt = New-Object System.Windows.Controls.TextBlock
                $mTxt.Text = "$disp  ($($mp.dir))  ·  端口 :$($mp.port)  ·  策略组：$($mp.group)"
                $mTxt.FontSize = 12
                $mTxt.Foreground = $bc.ConvertFromString("#334155")
                $mTxt.VerticalAlignment = "Center"
                $dp.Children.Add($mTxt) | Out-Null

                $rowBorder.Child = $dp
                $script:MgrUi.PanelManagedList.Children.Add($rowBorder) | Out-Null
            }
        }
    }

    $btnRescan.Add_Click({ & $script:RefreshMgrFn })

    $btnPreCreate.Add_Click({
        $label = $script:MgrUi.BoxNewLabel.Text.Trim()
        if ([string]::IsNullOrWhiteSpace($label)) {
            [System.Windows.MessageBox]::Show("请先输入新配置的名称（例如：SG-NewAccount）。", "提示", "OK", "Information") | Out-Null
            $script:MgrUi.BoxNewLabel.Focus() | Out-Null
            return
        }
        $nextDir = Get-NextNewProfileDir
        try {
            $res = Enroll-ChromeProfile -ProfileDir $nextDir -Label $label -Mode "global"
            $script:MgrChanged = $true
            $script:MgrUi.BoxNewLabel.Text = ""
            [System.Windows.MessageBox]::Show(
                "空白配置预建并纳管成功！`n`n目录：$($res.Profile.dir)`n端口：127.0.0.1:$($res.Profile.port)`nClash 策略组：$($res.Profile.group)`nZeroOmega 备份：$($res.BakPath)`n`n【最安全首次使用步骤】：`n1. 先在 Clash Verge → 代理 给【$($res.Profile.group)】挑一个独立节点；`n2. 回到启动器直接启动它，Chrome 会自动初始化全新配置并从首次登录起 100% 走新节点；`n3. 启用 ZeroOmega 导入上述 .bak，并安装 WebRTC Control 防泄漏。",
                "预建配置完成",
                "OK",
                "Information"
            ) | Out-Null
            & $script:RefreshMgrFn
        } catch {
            [System.Windows.MessageBox]::Show("预建失败：$($_.Exception.Message)", "错误", "OK", "Error") | Out-Null
        }
    })

    & $script:RefreshMgrFn
    [void]$mgrDlg.ShowDialog()
    return $script:MgrChanged
}

# ----------------------------------------------------------------------------
# 弹窗 3：多机场跨订阅聚合管理
# ----------------------------------------------------------------------------
function Show-EditPrefixPrompt {
    param([string]$CurrentPrefix, [System.Windows.Window]$OwnerWindow)
    [xml]$pxXaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="修改机场节点前缀"
        Width="380" Height="175"
        ResizeMode="NoResize"
        WindowStartupLocation="CenterOwner"
        Background="#F8FAFC"
        FontFamily="Microsoft YaHei UI, Segoe UI">
    <Grid Margin="16">
        <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
        </Grid.RowDefinitions>
        <TextBlock Grid.Row="0" Text="请输入该机场节点名称前缀（例如：【Airport-B】 ）：" FontSize="12.5" Foreground="#1E293B" Margin="0,0,0,8"/>
        <TextBox x:Name="BoxPrefix" Grid.Row="1" Height="32" Padding="8,5" FontSize="13" VerticalContentAlignment="Center" BorderBrush="#CBD5E1" BorderThickness="1" Margin="0,0,0,14"/>
        <StackPanel Grid.Row="2" Orientation="Horizontal" HorizontalAlignment="Right">
            <Button x:Name="BtnPxCancel" Content="取消" Width="74" Height="30" IsCancel="True" Background="#FFFFFF" Foreground="#334155" BorderBrush="#CBD5E1" BorderThickness="1" Margin="0,0,8,0" Cursor="Hand"/>
            <Button x:Name="BtnPxOk" Content="确定" Width="78" Height="30" IsDefault="True" Background="#2563EB" Foreground="White" FontWeight="SemiBold" BorderThickness="0" Cursor="Hand"/>
        </StackPanel>
    </Grid>
</Window>
"@
    $xr = New-Object System.Xml.XmlNodeReader $pxXaml
    $pxDlg = [Windows.Markup.XamlReader]::Load($xr)
    $pxDlg.Owner = $OwnerWindow
    $boxPx = $pxDlg.FindName("BoxPrefix")
    $btnOk = $pxDlg.FindName("BtnPxOk")
    $boxPx.Text = $CurrentPrefix
    $script:PrefixPromptResult = $null
    $btnOk.Add_Click({
        $v = $boxPx.Text
        if (-not [string]::IsNullOrWhiteSpace($v)) {
            $script:PrefixPromptResult = $v
            $pxDlg.DialogResult = $true
            $pxDlg.Close()
        }
    })
    $boxPx.Focus() | Out-Null
    $boxPx.SelectAll()
    [void]$pxDlg.ShowDialog()
    return $script:PrefixPromptResult
}

function Show-ManageProvidersDialog {
    param([System.Windows.Window]$OwnerWindow)

    [xml]$provXaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="多机场跨订阅聚合管理"
        Width="720" Height="640"
        MinWidth="660" MinHeight="580"
        WindowStartupLocation="CenterOwner"
        Background="#F4F6F9"
        FontFamily="Microsoft YaHei UI, Segoe UI">
    <Grid Margin="18">
        <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="*"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="*"/>
            <RowDefinition Height="Auto"/>
        </Grid.RowDefinitions>

        <DockPanel Grid.Row="0" Margin="0,0,0,8">
            <Button x:Name="BtnRescanSubs" DockPanel.Dock="Right" Content="刷新订阅列表" Padding="10,4" FontSize="12" Background="#FFFFFF" Foreground="#334155" BorderBrush="#CBD5E1" BorderThickness="1" Cursor="Hand"/>
            <StackPanel>
                <TextBlock Text="1. Clash Verge 已导入的机场订阅（免填订阅链接，支持链式 dialer-proxy）" FontSize="14" FontWeight="Bold" Foreground="#0F172A"/>
                <TextBlock Text="当前主订阅节点默认已在所有「🌐 Chrome-*」策略组中；其余订阅点击「加入聚合」即作为副机场挂载并自动加前缀" FontSize="11.5" Foreground="#64748B" Margin="0,2,0,0"/>
            </StackPanel>
        </DockPanel>

        <Border Grid.Row="1" Background="#FFFFFF" BorderBrush="#E2E8F0" BorderThickness="1" CornerRadius="8" Padding="10" Margin="0,0,0,12">
            <ScrollViewer VerticalScrollBarVisibility="Auto">
                <StackPanel x:Name="PanelClashSubs"/>
            </ScrollViewer>
        </Border>

        <Border Grid.Row="2" Background="#EFF6FF" BorderBrush="#BFDBFE" BorderThickness="1" CornerRadius="8" Padding="12" Margin="0,0,0,12">
            <Grid>
                <Grid.RowDefinitions>
                    <RowDefinition Height="Auto"/>
                    <RowDefinition Height="Auto"/>
                    <RowDefinition Height="Auto"/>
                </Grid.RowDefinitions>
                <TextBlock Grid.Row="0" Text="2. 手动添加外部机场订阅链接（Mihomo 后台每 24 小时自动更新）" FontSize="13.5" FontWeight="Bold" Foreground="#1E3A8A"/>
                <TextBlock Grid.Row="1" Text="适用于未导入 Clash Verge 列表的外部 Clash/通用订阅链接，节点名将自动添加【机场名】前缀" FontSize="11.5" Foreground="#1D4ED8" Margin="0,2,0,8"/>
                <Grid Grid.Row="2">
                    <Grid.ColumnDefinitions>
                        <ColumnDefinition Width="135"/>
                        <ColumnDefinition Width="*"/>
                        <ColumnDefinition Width="Auto"/>
                    </Grid.ColumnDefinitions>
                    <TextBox x:Name="BoxHttpName" Grid.Column="0" Height="30" Padding="7,4" FontSize="12.5" VerticalContentAlignment="Center" BorderBrush="#93C5FD" BorderThickness="1" Margin="0,0,8,0" ToolTip="机场简称，例如：Airport-B"/>
                    <TextBox x:Name="BoxHttpUrl" Grid.Column="1" Height="30" Padding="7,4" FontSize="12.5" VerticalContentAlignment="Center" BorderBrush="#93C5FD" BorderThickness="1" Margin="0,0,8,0" ToolTip="完整订阅 URL，例如：https://..."/>
                    <Button x:Name="BtnAddHttp" Grid.Column="2" Content="添加链接" Padding="14,6" FontSize="12" FontWeight="SemiBold" Background="#2563EB" Foreground="White" BorderThickness="0" Cursor="Hand"/>
                </Grid>
            </Grid>
        </Border>

        <Border Grid.Row="3" Background="#FFFFFF" BorderBrush="#E2E8F0" BorderThickness="1" CornerRadius="8" Padding="10" Margin="0,0,0,12">
            <Grid>
                <Grid.RowDefinitions>
                    <RowDefinition Height="Auto"/>
                    <RowDefinition Height="*"/>
                </Grid.RowDefinitions>
                <TextBlock Grid.Row="0" Text="3. 当前已参与跨机场聚合的副机场（改完后点右下角「应用并重载 Clash Verge」）" FontSize="13" FontWeight="Bold" Foreground="#0F172A" Margin="0,0,0,6"/>
                <ScrollViewer Grid.Row="1" VerticalScrollBarVisibility="Auto">
                    <StackPanel x:Name="PanelActiveProvs"/>
                </ScrollViewer>
            </Grid>
        </Border>

        <DockPanel Grid.Row="4">
            <StackPanel DockPanel.Dock="Right" Orientation="Horizontal">
                <Button x:Name="BtnCloseProv" Content="关闭" Width="78" Height="32" IsCancel="True" Background="#FFFFFF" Foreground="#334155" BorderBrush="#CBD5E1" BorderThickness="1" Margin="0,0,8,0" Cursor="Hand"/>
                <Button x:Name="BtnApplyProvs" Content="应用并重载 Clash Verge" Padding="16,6" Height="32" FontWeight="SemiBold" Background="#16A34A" Foreground="White" BorderThickness="0" Cursor="Hand"/>
            </StackPanel>
            <TextBlock x:Name="TxtProvStatus" Text="提示：重载后在 Clash Verge 代理页面即可为不同 Chrome 配置挑选不同机场的节点。" FontSize="11.5" Foreground="#64748B" VerticalAlignment="Center" TextTrimming="CharacterEllipsis" Margin="0,0,12,0"/>
        </DockPanel>
    </Grid>
</Window>
"@

    $xr = New-Object System.Xml.XmlNodeReader $provXaml
    $provDlg = [Windows.Markup.XamlReader]::Load($xr)
    $provDlg.Owner = $OwnerWindow

    $btnRescanSubs = $provDlg.FindName("BtnRescanSubs")
    $panelClashSubs = $provDlg.FindName("PanelClashSubs")
    $boxHttpName = $provDlg.FindName("BoxHttpName")
    $boxHttpUrl = $provDlg.FindName("BoxHttpUrl")
    $btnAddHttp = $provDlg.FindName("BtnAddHttp")
    $panelActiveProvs = $provDlg.FindName("PanelActiveProvs")
    $btnApplyProvs = $provDlg.FindName("BtnApplyProvs")
    $txtProvStatus = $provDlg.FindName("TxtProvStatus")

    $script:ProvDirty = $false
    $script:ProvApplied = $false
    $script:ProvUi = @{
        Dialog           = $provDlg
        PanelClashSubs   = $panelClashSubs
        BoxHttpName      = $boxHttpName
        BoxHttpUrl       = $boxHttpUrl
        PanelActiveProvs = $panelActiveProvs
        TxtProvStatus    = $txtProvStatus
    }

    $script:RefreshProvFn = {
        $bc = New-Object System.Windows.Media.BrushConverter
        $subs = Scan-ClashVergeSubscriptions

        $script:ProvUi.PanelClashSubs.Children.Clear()
        $activeSubs = @($subs | Where-Object { $_.isActive -and $_.exists })
        $otherSubs = @($subs | Where-Object { -not $_.isActive -and $_.exists })
        $orderedSubs = @($activeSubs) + @($otherSubs)
        if ($orderedSubs.Count -eq 0) {
            $t = New-Object System.Windows.Controls.TextBlock
            $t.Text = "未在 Clash Verge 中发现可用的本地订阅文件。"
            $t.FontSize = 12
            $t.Foreground = $bc.ConvertFromString("#64748B")
            $t.Margin = New-Object System.Windows.Thickness(4, 10, 4, 10)
            $script:ProvUi.PanelClashSubs.Children.Add($t) | Out-Null
        } else {
            foreach ($s in $orderedSubs) {
                $isMainSub = [bool]$s.isActive
                $already = ($null -ne ($script:ExtraProviders | Where-Object { $_.type -eq "file" -and $_.sourceUid -eq $s.uid } | Select-Object -First 1))

                $row = New-Object System.Windows.Controls.Border
                if ($isMainSub) {
                    $row.Background = $bc.ConvertFromString("#EFF6FF")
                    $row.BorderBrush = $bc.ConvertFromString("#BFDBFE")
                    $row.BorderThickness = New-Object System.Windows.Thickness(1)
                    $row.CornerRadius = New-Object System.Windows.CornerRadius(5)
                    $row.Padding = New-Object System.Windows.Thickness(8, 7, 8, 7)
                    $row.Margin = New-Object System.Windows.Thickness(0, 0, 0, 4)
                } else {
                    $row.BorderBrush = $bc.ConvertFromString("#E2E8F0")
                    $row.BorderThickness = New-Object System.Windows.Thickness(0, 0, 0, 1)
                    $row.Padding = New-Object System.Windows.Thickness(4, 6, 4, 6)
                }

                $dp = New-Object System.Windows.Controls.DockPanel
                if ($isMainSub) {
                    $bd = New-Object System.Windows.Controls.Border
                    $bd.Background = $bc.ConvertFromString("#DBEAFE")
                    $bd.BorderBrush = $bc.ConvertFromString("#93C5FD")
                    $bd.BorderThickness = New-Object System.Windows.Thickness(1)
                    $bd.CornerRadius = New-Object System.Windows.CornerRadius(4)
                    $bd.Padding = New-Object System.Windows.Thickness(8, 3, 8, 3)
                    $bd.VerticalAlignment = "Center"
                    $bd.ToolTip = "当前 Clash Verge 激活的主订阅，其全部节点已默认包含在所有「🌐 Chrome-*」策略组中，无需重复加入聚合。"
                    $bt = New-Object System.Windows.Controls.TextBlock
                    $bt.Text = "当前主订阅（已默认包含）"
                    $bt.FontSize = 11.5
                    $bt.FontWeight = "SemiBold"
                    $bt.Foreground = $bc.ConvertFromString("#1D4ED8")
                    $bd.Child = $bt
                    [System.Windows.Controls.DockPanel]::SetDock($bd, "Right")
                    $dp.Children.Add($bd) | Out-Null
                } elseif ($already) {
                    $bd = New-Object System.Windows.Controls.Border
                    $bd.Background = $bc.ConvertFromString("#CCFBF1")
                    $bd.CornerRadius = New-Object System.Windows.CornerRadius(4)
                    $bd.Padding = New-Object System.Windows.Thickness(8, 3, 8, 3)
                    $bd.VerticalAlignment = "Center"
                    $bt = New-Object System.Windows.Controls.TextBlock
                    $bt.Text = "已加入聚合"
                    $bt.FontSize = 11.5
                    $bt.Foreground = $bc.ConvertFromString("#0F766E")
                    $bd.Child = $bt
                    [System.Windows.Controls.DockPanel]::SetDock($bd, "Right")
                    $dp.Children.Add($bd) | Out-Null
                } else {
                    $btnJoin = New-Object System.Windows.Controls.Button
                    $btnJoin.Content = "加入聚合"
                    $btnJoin.Padding = New-Object System.Windows.Thickness(12, 4, 12, 4)
                    $btnJoin.FontSize = 12
                    $btnJoin.FontWeight = "SemiBold"
                    $btnJoin.Background = $bc.ConvertFromString("#2563EB")
                    $btnJoin.Foreground = [System.Windows.Media.Brushes]::White
                    $btnJoin.BorderThickness = New-Object System.Windows.Thickness(0)
                    $btnJoin.Cursor = "Hand"
                    [System.Windows.Controls.DockPanel]::SetDock($btnJoin, "Right")
                    $btnJoin.Tag = @{ uid = $s.uid; name = $s.name; file = $s.file }
                    $btnJoin.Add_Click({
                        param($sender, $e)
                        $info = $sender.Tag
                        $cleanName = ($info.name -replace '\.ya?ml$', '').Trim()
                        if ([string]::IsNullOrWhiteSpace($cleanName)) { $cleanName = $info.uid }
                        $provId = "sub_" + ($info.uid.ToLower() -replace '[^a-z0-9]+', '')
                        if (-not ($script:ExtraProviders -is [System.Collections.ArrayList])) {
                            $tmp = New-Object System.Collections.ArrayList
                            foreach ($x in @($script:ExtraProviders)) { [void]$tmp.Add($x) }
                            $script:ExtraProviders = $tmp
                        }
                        $prefix = "【$cleanName】 "
                        $dupPrefix = $script:ExtraProviders | Where-Object { $_.prefix -eq $prefix } | Select-Object -First 1
                        if ($dupPrefix) {
                            $shortUid = $info.uid.Substring(0, [Math]::Min(4, $info.uid.Length))
                            $prefix = "【$cleanName-$shortUid】 "
                        }
                        [void]$script:ExtraProviders.Add([ordered]@{
                            id         = $provId
                            type       = "file"
                            sourceUid  = $info.uid
                            sourceName = $info.name
                            file       = $info.file
                            url        = ""
                            prefix     = $prefix
                            interval   = 86400
                            enabled    = $true
                        })
                        Save-ExtraProviders -ProvidersList $script:ExtraProviders
                        $script:ProvDirty = $true
                        $script:ProvUi.TxtProvStatus.Foreground = (New-Object System.Windows.Media.BrushConverter).ConvertFromString("#D97706")
                        $script:ProvUi.TxtProvStatus.Text = "有未重载的变更：请点击右下角「应用并重载 Clash Verge」生效。"
                        & $script:RefreshProvFn
                    })
                    $dp.Children.Add($btnJoin) | Out-Null
                }

                $shortId = $s.uid.Substring(0, [Math]::Min(6, $s.uid.Length))
                $txt = New-Object System.Windows.Controls.TextBlock
                $txt.Text = "$($s.name)  ·  约 $($s.proxyCount) 节点  ($($s.type) / $shortId)"
                $txt.FontSize = 12.5
                if ($isMainSub) {
                    $txt.FontWeight = "SemiBold"
                    $txt.Foreground = $bc.ConvertFromString("#1E3A8A")
                } else {
                    $txt.Foreground = $bc.ConvertFromString("#0F172A")
                }
                $txt.VerticalAlignment = "Center"
                $txt.TextTrimming = "CharacterEllipsis"
                $txt.Margin = New-Object System.Windows.Thickness(0, 0, 10, 0)
                $dp.Children.Add($txt) | Out-Null

                $row.Child = $dp
                $script:ProvUi.PanelClashSubs.Children.Add($row) | Out-Null
            }
        }

        $script:ProvUi.PanelActiveProvs.Children.Clear()
        if ($script:ExtraProviders.Count -eq 0) {
            $t2 = New-Object System.Windows.Controls.TextBlock
            $t2.Text = "当前未聚合任何副机场（仅使用 Clash Verge 当前激活的主订阅节点）。"
            $t2.FontSize = 12
            $t2.Foreground = $bc.ConvertFromString("#64748B")
            $t2.Margin = New-Object System.Windows.Thickness(4, 8, 4, 8)
            $script:ProvUi.PanelActiveProvs.Children.Add($t2) | Out-Null
        } else {
            foreach ($ep in $script:ExtraProviders) {
                $row = New-Object System.Windows.Controls.Border
                $row.BorderBrush = $bc.ConvertFromString("#F1F5F9")
                $row.BorderThickness = New-Object System.Windows.Thickness(0, 0, 0, 1)
                $row.Padding = New-Object System.Windows.Thickness(4, 6, 4, 6)

                $dp = New-Object System.Windows.Controls.DockPanel

                $btnBox = New-Object System.Windows.Controls.StackPanel
                $btnBox.Orientation = "Horizontal"
                [System.Windows.Controls.DockPanel]::SetDock($btnBox, "Right")

                $btnPx = New-Object System.Windows.Controls.Button
                $btnPx.Content = "改前缀"
                $btnPx.Padding = New-Object System.Windows.Thickness(9, 3, 9, 3)
                $btnPx.FontSize = 11.5
                $btnPx.Margin = New-Object System.Windows.Thickness(0, 0, 6, 0)
                $btnPx.Background = [System.Windows.Media.Brushes]::White
                $btnPx.Foreground = $bc.ConvertFromString("#334155")
                $btnPx.BorderBrush = $bc.ConvertFromString("#CBD5E1")
                $btnPx.BorderThickness = New-Object System.Windows.Thickness(1)
                $btnPx.Cursor = "Hand"
                $btnPx.Tag = $ep.id
                $btnPx.Add_Click({
                    param($sender, $e)
                    $target = $script:ExtraProviders | Where-Object { $_.id -eq $sender.Tag } | Select-Object -First 1
                    if (-not $target) { return }
                    $newPx = Show-EditPrefixPrompt -CurrentPrefix $target.prefix -OwnerWindow $script:ProvUi.Dialog
                    if (-not [string]::IsNullOrWhiteSpace($newPx)) {
                        $target.prefix = $newPx
                        Save-ExtraProviders -ProvidersList $script:ExtraProviders
                        $script:ProvDirty = $true
                        $script:ProvUi.TxtProvStatus.Foreground = (New-Object System.Windows.Media.BrushConverter).ConvertFromString("#D97706")
                        $script:ProvUi.TxtProvStatus.Text = "前缀已更新：请点击右下角「应用并重载 Clash Verge」生效。"
                        & $script:RefreshProvFn
                    }
                })
                $btnBox.Children.Add($btnPx) | Out-Null

                $btnDel = New-Object System.Windows.Controls.Button
                $btnDel.Content = "移除"
                $btnDel.Padding = New-Object System.Windows.Thickness(9, 3, 9, 3)
                $btnDel.FontSize = 11.5
                $btnDel.Background = [System.Windows.Media.Brushes]::White
                $btnDel.Foreground = $bc.ConvertFromString("#DC2626")
                $btnDel.BorderBrush = $bc.ConvertFromString("#FCA5A5")
                $btnDel.BorderThickness = New-Object System.Windows.Thickness(1)
                $btnDel.Cursor = "Hand"
                $btnDel.Tag = $ep.id
                $btnDel.Add_Click({
                    param($sender, $e)
                    $target = $script:ExtraProviders | Where-Object { $_.id -eq $sender.Tag } | Select-Object -First 1
                    if (-not $target) { return }
                    if (-not ($script:ExtraProviders -is [System.Collections.ArrayList])) {
                        $tmp = New-Object System.Collections.ArrayList
                        foreach ($x in @($script:ExtraProviders)) { [void]$tmp.Add($x) }
                        $script:ExtraProviders = $tmp
                    }
                    [void]$script:ExtraProviders.Remove($target)
                    Save-ExtraProviders -ProvidersList $script:ExtraProviders
                    $script:ProvDirty = $true
                    $script:ProvUi.TxtProvStatus.Foreground = (New-Object System.Windows.Media.BrushConverter).ConvertFromString("#D97706")
                    $script:ProvUi.TxtProvStatus.Text = "已移除副机场：请点击右下角「应用并重载 Clash Verge」生效。"
                    & $script:RefreshProvFn
                })
                $btnBox.Children.Add($btnDel) | Out-Null

                $dp.Children.Add($btnBox) | Out-Null

                $kindStr = if ($ep.type -eq "http") { "外部链接" } else { "本地订阅" }
                $srcStr = if ($ep.type -eq "http") { $ep.sourceName } else { "$($ep.sourceName) ($($ep.file))" }
                $mTxt = New-Object System.Windows.Controls.TextBlock
                $mTxt.Text = "[$kindStr] 前缀：$($ep.prefix)  ·  来源：$srcStr"
                $mTxt.FontSize = 12
                $mTxt.Foreground = $bc.ConvertFromString("#334155")
                $mTxt.VerticalAlignment = "Center"
                $mTxt.TextTrimming = "CharacterEllipsis"
                $dp.Children.Add($mTxt) | Out-Null

                $row.Child = $dp
                $script:ProvUi.PanelActiveProvs.Children.Add($row) | Out-Null
            }
        }
    }

    $btnRescanSubs.Add_Click({ & $script:RefreshProvFn })

    $btnAddHttp.Add_Click({
        $name = $script:ProvUi.BoxHttpName.Text.Trim()
        $url = $script:ProvUi.BoxHttpUrl.Text.Trim()
        if ([string]::IsNullOrWhiteSpace($name) -or (-not ($url -match '^https?://'))) {
            [System.Windows.MessageBox]::Show("请填写有效的机场简称（如：Airport-B）以及 http:// 或 https:// 开头的订阅链接。", "提示", "OK", "Information") | Out-Null
            return
        }
        $provId = "http_" + (Get-Date -Format "HHmmss") + "_" + (Get-Random -Minimum 10 -Maximum 99)
        if (-not ($script:ExtraProviders -is [System.Collections.ArrayList])) {
            $tmp = New-Object System.Collections.ArrayList
            foreach ($x in @($script:ExtraProviders)) { [void]$tmp.Add($x) }
            $script:ExtraProviders = $tmp
        }
        [void]$script:ExtraProviders.Add([ordered]@{
            id         = $provId
            type       = "http"
            sourceUid  = ""
            sourceName = $name
            file       = ""
            url        = $url
            prefix     = "【$name】 "
            interval   = 86400
            enabled    = $true
        })
        Save-ExtraProviders -ProvidersList $script:ExtraProviders
        $script:ProvUi.BoxHttpName.Text = ""
        $script:ProvUi.BoxHttpUrl.Text = ""
        $script:ProvDirty = $true
        $script:ProvUi.TxtProvStatus.Foreground = (New-Object System.Windows.Media.BrushConverter).ConvertFromString("#D97706")
        $script:ProvUi.TxtProvStatus.Text = "已添加外部订阅：请点击右下角「应用并重载 Clash Verge」生效。"
        & $script:RefreshProvFn
    })

    $btnApplyProvs.Add_Click({
        try {
            Sync-ClashScriptFromProfiles -ReloadClash $true
            $script:ProvDirty = $false
            $script:ProvApplied = $true
            [System.Windows.MessageBox]::Show(
                "多机场聚合已同步并重载 Clash Verge 完成！`n`n现在打开 Clash Verge → 代理 页面，在任意「🌐 Chrome-*」策略组中就能看到带【机场名】前缀的跨机场节点（含链式代理），可直接为不同配置挑选不同机场的节点。",
                "跨机场聚合已生效",
                "OK",
                "Information"
            ) | Out-Null
            $script:ProvUi.Dialog.Close()
        } catch {
            [System.Windows.MessageBox]::Show("同步失败：$($_.Exception.Message)", "错误", "OK", "Error") | Out-Null
        }
    })

    $provDlg.Add_Closing({
        if ($script:ProvDirty) {
            $ans = [System.Windows.MessageBox]::Show("你修改了多机场聚合列表但尚未重载 Clash Verge，是否立即同步并重载生效？", "应用更改", "YesNo", "Question")
            if ($ans -eq "Yes") {
                try {
                    Sync-ClashScriptFromProfiles -ReloadClash $true
                    $script:ProvDirty = $false
                    $script:ProvApplied = $true
                } catch {}
            }
        }
    })

    & $script:RefreshProvFn
    [void]$provDlg.ShowDialog()
    return $script:ProvApplied
}

# ----------------------------------------------------------------------------
# WPF 主界面布局
# ----------------------------------------------------------------------------
[xml]$xaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Chrome Clash Isolator · 单开独立节点启动器"
        Width="930" Height="720"
        MinWidth="870" MinHeight="640"
        WindowStartupLocation="CenterScreen"
        Background="#F4F6F9"
        FontFamily="Microsoft YaHei UI, Segoe UI">
    <Window.Resources>
        <Style x:Key="PrimaryBtn" TargetType="Button">
            <Setter Property="Background" Value="#2563EB"/>
            <Setter Property="Foreground" Value="White"/>
            <Setter Property="FontWeight" Value="SemiBold"/>
            <Setter Property="Padding" Value="13,7"/>
            <Setter Property="BorderThickness" Value="0"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="bd" Background="{TemplateBinding Background}" CornerRadius="6" Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="bd" Property="Background" Value="#1D4ED8"/>
                            </Trigger>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter TargetName="bd" Property="Background" Value="#CBD5E1"/>
                                <Setter Property="Foreground" Value="#64748B"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
        <Style x:Key="SecondaryBtn" TargetType="Button">
            <Setter Property="Background" Value="#FFFFFF"/>
            <Setter Property="Foreground" Value="#334155"/>
            <Setter Property="Padding" Value="10,6"/>
            <Setter Property="BorderBrush" Value="#CBD5E1"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="6" Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="bd" Property="Background" Value="#F1F5F9"/>
                            </Trigger>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter Property="Opacity" Value="0.5"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
        <Style x:Key="DangerBtn" TargetType="Button">
            <Setter Property="Background" Value="#DC2626"/>
            <Setter Property="Foreground" Value="White"/>
            <Setter Property="FontWeight" Value="SemiBold"/>
            <Setter Property="Padding" Value="12,6"/>
            <Setter Property="BorderThickness" Value="0"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="bd" Background="{TemplateBinding Background}" CornerRadius="6" Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="bd" Property="Background" Value="#B91C1C"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
    </Window.Resources>

    <Grid Margin="18">
        <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="*"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
        </Grid.RowDefinitions>

        <DockPanel Grid.Row="0" Margin="0,0,0,12">
            <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
                <Button x:Name="BtnManageProviders" Content="多机场聚合" Style="{StaticResource SecondaryBtn}" Margin="0,0,8,0"/>
                <Button x:Name="BtnManageProfiles" Content="扫描/纳管配置" Style="{StaticResource SecondaryBtn}" Margin="0,0,8,0"/>
                <Button x:Name="BtnOpenClash" Content="打开 Clash Verge 选节点" Style="{StaticResource SecondaryBtn}" Margin="0,0,8,0"/>
                <Button x:Name="BtnRefresh" Content="刷新状态" Style="{StaticResource SecondaryBtn}"/>
            </StackPanel>
            <StackPanel Margin="0,0,12,0">
                <TextBlock Text="Chrome Clash Isolator" FontSize="20" FontWeight="Bold" Foreground="#0F172A"/>
                <TextBlock x:Name="TxtSubInfo" Text="正在检测 Clash Verge 状态..." FontSize="12" Foreground="#475569" Margin="0,3,0,0" TextTrimming="CharacterEllipsis"/>
            </StackPanel>
        </DockPanel>

        <Border x:Name="BannerStatus" Grid.Row="1" Background="#DCFCE7" BorderBrush="#86EFAC" BorderThickness="1" CornerRadius="8" Padding="14,10" Margin="0,0,0,12">
            <DockPanel>
                <Button x:Name="BtnCloseChrome" DockPanel.Dock="Right" Content="安全关闭当前 Chrome" Style="{StaticResource DangerBtn}" Visibility="Collapsed" Margin="12,0,0,0"/>
                <StackPanel VerticalAlignment="Center">
                    <TextBlock x:Name="TxtChromeStatus" Text="检测中..." FontSize="13.5" FontWeight="SemiBold" Foreground="#166534"/>
                    <TextBlock x:Name="TxtChromeSubStatus" Text="严格单开保护：同一时间只允许运行 1 个 Chrome 配置文件，避免进程合并串 IP" FontSize="11.5" Foreground="#15803D" Margin="0,2,0,0"/>
                </StackPanel>
            </DockPanel>
        </Border>

        <ScrollViewer Grid.Row="2" VerticalScrollBarVisibility="Auto">
            <StackPanel x:Name="PanelProfiles"/>
        </ScrollViewer>

        <Border Grid.Row="3" Background="#FFFFFF" BorderBrush="#E2E8F0" BorderThickness="1" CornerRadius="8" Padding="14,10" Margin="0,10,0,10">
            <DockPanel>
                <Button x:Name="BtnLaunchGuest" DockPanel.Dock="Right" Content="启动访客模式" Style="{StaticResource SecondaryBtn}" Width="116" FontWeight="SemiBold" Margin="12,0,0,0"/>
                <StackPanel VerticalAlignment="Center">
                    <StackPanel Orientation="Horizontal">
                        <TextBlock Text="访客模式（国内直连）" FontSize="14" FontWeight="Bold" Foreground="#0F172A"/>
                        <Border Background="#E0F2FE" CornerRadius="4" Padding="6,1" Margin="8,0,0,0" VerticalAlignment="Center">
                            <TextBlock Text="不走代理 · 不留登录态" FontSize="11" Foreground="#0369A1"/>
                        </Border>
                    </StackPanel>
                    <TextBlock Text="用于临时浏览/登录国内网站，绕过海外节点直连宽带；同样受单开锁保护，避免与受控配置同时运行" FontSize="11.5" Foreground="#64748B" Margin="0,3,0,0"/>
                </StackPanel>
            </DockPanel>
        </Border>

        <DockPanel Grid.Row="4">
            <Button x:Name="BtnOpenZeroOmega" DockPanel.Dock="Right" Content="打开 ZeroOmega 兜底配置目录" Style="{StaticResource SecondaryBtn}" FontSize="11.5" Padding="10,5" Margin="12,0,0,0"/>
            <TextBlock Text="提示：以后换机场只需在 Clash Verge 切换订阅并重选「🌐 Chrome-*」节点；新增配置点右上角「扫描/纳管配置」。" FontSize="11.5" Foreground="#64748B" VerticalAlignment="Center" TextTrimming="CharacterEllipsis"/>
        </DockPanel>
    </Grid>
</Window>
"@

$reader = New-Object System.Xml.XmlNodeReader $xaml
$window = [Windows.Markup.XamlReader]::Load($reader)

$txtSubInfo = $window.FindName("TxtSubInfo")
$btnManageProviders = $window.FindName("BtnManageProviders")
$btnManageProfiles = $window.FindName("BtnManageProfiles")
$btnOpenClash = $window.FindName("BtnOpenClash")
$btnRefresh = $window.FindName("BtnRefresh")
$bannerStatus = $window.FindName("BannerStatus")
$txtChromeStatus = $window.FindName("TxtChromeStatus")
$txtChromeSubStatus = $window.FindName("TxtChromeSubStatus")
$btnCloseChrome = $window.FindName("BtnCloseChrome")
$panelProfiles = $window.FindName("PanelProfiles")
$btnLaunchGuest = $window.FindName("BtnLaunchGuest")
$btnOpenZeroOmega = $window.FindName("BtnOpenZeroOmega")

$script:CardControls = @{}
$script:LatestStates = @{}

function Rebuild-ProfileCards {
    $panelProfiles.Children.Clear()
    $script:CardControls = @{}
    $bc = New-Object System.Windows.Media.BrushConverter

    if ($script:ManagedProfiles.Count -eq 0) {
        $emptyBox = New-Object System.Windows.Controls.Border
        $emptyBox.Background = [System.Windows.Media.Brushes]::White
        $emptyBox.BorderBrush = $bc.ConvertFromString("#CBD5E1")
        $emptyBox.BorderThickness = New-Object System.Windows.Thickness(1)
        $emptyBox.CornerRadius = New-Object System.Windows.CornerRadius(10)
        $emptyBox.Padding = New-Object System.Windows.Thickness(24, 34, 24, 34)
        $emptyBox.Margin = New-Object System.Windows.Thickness(0, 12, 0, 12)

        $sp = New-Object System.Windows.Controls.StackPanel
        $sp.HorizontalAlignment = "Center"

        $t1 = New-Object System.Windows.Controls.TextBlock
        $t1.Text = "尚未纳管任何 Chrome 配置文件"
        $t1.FontSize = 16
        $t1.FontWeight = "Bold"
        $t1.Foreground = $bc.ConvertFromString("#0F172A")
        $t1.HorizontalAlignment = "Center"
        $sp.Children.Add($t1) | Out-Null

        $t2 = New-Object System.Windows.Controls.TextBlock
        $t2.Text = "点击下方按钮扫描本机已有的 Google Chrome 配置一键纳管，或预建全新空白防风控配置。"
        $t2.FontSize = 12.5
        $t2.Foreground = $bc.ConvertFromString("#64748B")
        $t2.Margin = New-Object System.Windows.Thickness(0, 8, 0, 18)
        $t2.HorizontalAlignment = "Center"
        $sp.Children.Add($t2) | Out-Null

        $btnStart = New-Object System.Windows.Controls.Button
        $btnStart.Content = "立即扫描 / 纳管 Chrome 配置"
        $btnStart.Style = $window.FindResource("PrimaryBtn")
        $btnStart.Padding = New-Object System.Windows.Thickness(20, 9, 20, 9)
        $btnStart.HorizontalAlignment = "Center"
        $btnStart.Add_Click({
            $changed = Show-ManageProfilesDialog -OwnerWindow $window
            if ($changed) { Rebuild-ProfileCards }
            Refresh-UIState
        })
        $sp.Children.Add($btnStart) | Out-Null

        $emptyBox.Child = $sp
        $panelProfiles.Children.Add($emptyBox) | Out-Null
        return
    }

    foreach ($prof in $script:ManagedProfiles) {
        $border = New-Object System.Windows.Controls.Border
        $border.Background = [System.Windows.Media.Brushes]::White
        $border.BorderBrush = $bc.ConvertFromString("#E2E8F0")
        $border.BorderThickness = New-Object System.Windows.Thickness(1)
        $border.CornerRadius = New-Object System.Windows.CornerRadius(8)
        $border.Padding = New-Object System.Windows.Thickness(14, 10, 14, 10)
        $border.Margin = New-Object System.Windows.Thickness(0, 0, 0, 8)

        $grid = New-Object System.Windows.Controls.Grid
        $col1 = New-Object System.Windows.Controls.ColumnDefinition
        $col1.Width = New-Object System.Windows.GridLength(1, [System.Windows.GridUnitType]::Star)
        $col2 = New-Object System.Windows.Controls.ColumnDefinition
        $col2.Width = [System.Windows.GridLength]::Auto
        $grid.ColumnDefinitions.Add($col1)
        $grid.ColumnDefinitions.Add($col2)

        $leftStack = New-Object System.Windows.Controls.StackPanel
        $leftStack.VerticalAlignment = "Center"
        [System.Windows.Controls.Grid]::SetColumn($leftStack, 0)

        $topLine = New-Object System.Windows.Controls.WrapPanel
        $topLine.Orientation = "Horizontal"
        $topLine.VerticalAlignment = "Center"

        $txtTitle = New-Object System.Windows.Controls.TextBlock
        $txtTitle.FontSize = 14.5
        $txtTitle.FontWeight = "Bold"
        $txtTitle.Foreground = $bc.ConvertFromString("#0F172A")
        $txtTitle.VerticalAlignment = "Center"
        $topLine.Children.Add($txtTitle) | Out-Null

        $txtOrigSub = New-Object System.Windows.Controls.TextBlock
        $txtOrigSub.FontSize = 11.5
        $txtOrigSub.Foreground = $bc.ConvertFromString("#64748B")
        $txtOrigSub.Margin = New-Object System.Windows.Thickness(6, 0, 0, 0)
        $txtOrigSub.VerticalAlignment = "Center"
        $topLine.Children.Add($txtOrigSub) | Out-Null

        $badgePort = New-Object System.Windows.Controls.Border
        $badgePort.CornerRadius = New-Object System.Windows.CornerRadius(4)
        $badgePort.Padding = New-Object System.Windows.Thickness(6, 1, 6, 1)
        $badgePort.Margin = New-Object System.Windows.Thickness(8, 0, 0, 0)
        $badgePort.VerticalAlignment = "Center"
        $txtPort = New-Object System.Windows.Controls.TextBlock
        $txtPort.FontSize = 11
        $badgePort.Child = $txtPort
        $topLine.Children.Add($badgePort) | Out-Null

        $badgeMode = New-Object System.Windows.Controls.Border
        $badgeMode.CornerRadius = New-Object System.Windows.CornerRadius(4)
        $badgeMode.Padding = New-Object System.Windows.Thickness(6, 1, 6, 1)
        $badgeMode.Margin = New-Object System.Windows.Thickness(6, 0, 0, 0)
        $badgeMode.VerticalAlignment = "Center"
        $txtMode = New-Object System.Windows.Controls.TextBlock
        $txtMode.FontSize = 11
        $badgeMode.Child = $txtMode
        $topLine.Children.Add($badgeMode) | Out-Null

        $badgeOmega = New-Object System.Windows.Controls.Border
        $badgeOmega.CornerRadius = New-Object System.Windows.CornerRadius(4)
        $badgeOmega.Padding = New-Object System.Windows.Thickness(6, 1, 6, 1)
        $badgeOmega.Margin = New-Object System.Windows.Thickness(6, 0, 0, 0)
        $badgeOmega.VerticalAlignment = "Center"
        $txtOmega = New-Object System.Windows.Controls.TextBlock
        $txtOmega.FontSize = 11
        $badgeOmega.Child = $txtOmega
        $topLine.Children.Add($badgeOmega) | Out-Null

        $leftStack.Children.Add($topLine) | Out-Null

        $txtNode = New-Object System.Windows.Controls.TextBlock
        $txtNode.FontSize = 12
        $txtNode.Margin = New-Object System.Windows.Thickness(0, 4, 0, 0)
        $txtNode.TextTrimming = "CharacterEllipsis"
        $leftStack.Children.Add($txtNode) | Out-Null

        $txtNote = New-Object System.Windows.Controls.TextBlock
        $txtNote.FontSize = 11.5
        $txtNote.Foreground = $bc.ConvertFromString("#475569")
        $txtNote.Margin = New-Object System.Windows.Thickness(0, 3, 0, 0)
        $txtNote.TextTrimming = "CharacterEllipsis"
        $txtNote.Visibility = "Collapsed"
        $leftStack.Children.Add($txtNote) | Out-Null

        $grid.Children.Add($leftStack) | Out-Null

        $rightStack = New-Object System.Windows.Controls.StackPanel
        $rightStack.Orientation = "Horizontal"
        $rightStack.VerticalAlignment = "Center"
        $rightStack.Margin = New-Object System.Windows.Thickness(12, 0, 0, 0)
        [System.Windows.Controls.Grid]::SetColumn($rightStack, 1)

        $btnNote = New-Object System.Windows.Controls.Button
        $btnNote.Content = "别名/备注"
        $btnNote.Style = $window.FindResource("SecondaryBtn")
        $btnNote.FontSize = 11.5
        $btnNote.Margin = New-Object System.Windows.Thickness(0, 0, 6, 0)
        $btnNote.ToolTip = "自定义该配置的显示别名和用途备注"
        $btnNote.Tag = $prof.id
        $btnNote.Add_Click({
            param($sender, $e)
            $targetProf = $script:ManagedProfiles | Where-Object { $_.id -eq $sender.Tag } | Select-Object -First 1
            if ($targetProf) {
                Show-EditNoteDialog -Profile $targetProf -OwnerWindow $window
                Refresh-UIState
            }
        })
        $rightStack.Children.Add($btnNote) | Out-Null

        $btnMode = New-Object System.Windows.Controls.Button
        $btnMode.Content = "切分流"
        $btnMode.Style = $window.FindResource("SecondaryBtn")
        $btnMode.FontSize = 11.5
        $btnMode.Margin = New-Object System.Windows.Thickness(0, 0, 6, 0)
        $btnMode.ToolTip = "在该配置的「100% 全局」与「国内直连+海外锁单节点」之间切换"
        $btnMode.Tag = $prof.id
        $btnMode.Add_Click({
            param($sender, $e)
            Toggle-ProfileMode -ProfileId $sender.Tag
            Refresh-UIState
        })
        $rightStack.Children.Add($btnMode) | Out-Null

        $btnLaunch = New-Object System.Windows.Controls.Button
        $btnLaunch.Content = "启动此配置"
        $btnLaunch.Style = $window.FindResource("PrimaryBtn")
        $btnLaunch.Width = 100
        $btnLaunch.Tag = $prof.id
        $btnLaunch.Add_Click({
            param($sender, $e)
            $pidKey = $sender.Tag
            $targetProf = $script:ManagedProfiles | Where-Object { $_.id -eq $pidKey } | Select-Object -First 1
            $targetState = $script:LatestStates[$pidKey]
            if ($targetProf -and $targetState) {
                Launch-ManagedProfile -Profile $targetProf -State $targetState
                Start-Sleep -Milliseconds 600
                Refresh-UIState
            }
        })
        $rightStack.Children.Add($btnLaunch) | Out-Null

        $grid.Children.Add($rightStack) | Out-Null
        $border.Child = $grid
        $panelProfiles.Children.Add($border) | Out-Null

        $script:CardControls[$prof.id] = @{
            Border     = $border
            TxtTitle   = $txtTitle
            TxtOrigSub = $txtOrigSub
            BadgePort  = $badgePort
            TxtPort    = $txtPort
            BadgeMode  = $badgeMode
            TxtMode    = $txtMode
            BadgeOmega = $badgeOmega
            TxtOmega   = $txtOmega
            TxtNode    = $txtNode
            TxtNote    = $txtNote
            BtnNote    = $btnNote
            BtnMode    = $btnMode
            BtnLaunch  = $btnLaunch
        }
    }
}

function Refresh-UIState {
    $bc = New-Object System.Windows.Media.BrushConverter
    $chromeInfo = Get-RunningChromeInfo
    $clashState = Read-ClashSelectedState
    $validInfo = Read-ValidProxiesFromMergedYaml
    $validProxies = $validInfo.ExactSet
    $uncachedHttpPrefixes = $validInfo.UncachedHttpPrefixes

    $clashStatusStr = if ($clashState.ClashRunning) { "Mihomo 在线" } else { "Clash 未运行！" }
    $aggCount = @($script:ExtraProviders | Where-Object { $_.enabled -ne $false }).Count
    $aggSuffix = if ($aggCount -gt 0) { " · 副机场: $aggCount" } else { "" }
    $txtSubInfo.Text = "$clashStatusStr · 主订阅: $($clashState.CurrentSubName)$aggSuffix · 配置: $($script:ManagedProfiles.Count)"

    if ($chromeInfo.Running) {
        $bannerStatus.Background = $bc.ConvertFromString("#FEF2F2")
        $bannerStatus.BorderBrush = $bc.ConvertFromString("#FCA5A5")
        $txtChromeStatus.Foreground = $bc.ConvertFromString("#991B1B")
        $txtChromeSubStatus.Foreground = $bc.ConvertFromString("#B91C1C")
        $txtChromeStatus.Text = "已锁定禁止多开：当前正在运行【$($chromeInfo.Detail)】（$($chromeInfo.Count) 个进程）"
        $txtChromeSubStatus.Text = "请先彻底关闭当前 Chrome 窗口（或点击右侧安全关闭按钮），等进程归零后再切换配置"
        $btnCloseChrome.Visibility = "Visible"
        $btnLaunchGuest.IsEnabled = $false
        $btnManageProfiles.IsEnabled = $false
        $btnManageProviders.IsEnabled = $false
    } else {
        $bannerStatus.Background = $bc.ConvertFromString("#DCFCE7")
        $bannerStatus.BorderBrush = $bc.ConvertFromString("#86EFAC")
        $txtChromeStatus.Foreground = $bc.ConvertFromString("#166534")
        $txtChromeSubStatus.Foreground = $bc.ConvertFromString("#15803D")
        $txtChromeStatus.Text = "当前无 Chrome 进程运行 — 可安全启动任意配置"
        $txtChromeSubStatus.Text = "启动后将从第 0 毫秒内核级锁死专属端口代理、WebRTC 与 DNS 出口"
        $btnCloseChrome.Visibility = "Collapsed"
        $btnLaunchGuest.IsEnabled = $true
        $btnManageProfiles.IsEnabled = $true
        $btnManageProviders.IsEnabled = $true
    }

    $nodeUsage = @{}
    $resolvedNodes = @{}
    foreach ($prof in $script:ManagedProfiles) {
        $sel = $clashState.SelectedMap[$prof.group]
        if ([string]::IsNullOrWhiteSpace($sel)) {
            $sel = "REJECT"
        } elseif ($sel -ne "REJECT" -and $validProxies.Count -gt 0 -and (-not $validProxies.ContainsKey($sel))) {
            $matchedUncachedHttp = $false
            foreach ($hp in $uncachedHttpPrefixes) {
                if ($sel.StartsWith($hp)) { $matchedUncachedHttp = $true; break }
            }
            if (-not $matchedUncachedHttp) {
                $sel = "REJECT"
            }
        }
        $resolvedNodes[$prof.id] = $sel
        if ($sel -ne "REJECT") {
            if (-not $nodeUsage.ContainsKey($sel)) { $nodeUsage[$sel] = @() }
            $nodeUsage[$sel] += (Get-ProfileDisplayName -Profile $prof)
        }
    }

    foreach ($prof in $script:ManagedProfiles) {
        $ctrl = $script:CardControls[$prof.id]
        if ($null -eq $ctrl) { continue }

        $portOnline = Test-LocalPortListening -Port $prof.port
        $mode = $prof.mode
        $nodeName = $resolvedNodes[$prof.id]
        $dispName = Get-ProfileDisplayName -Profile $prof
        $noteText = Get-ProfileNoteText -ProfileId $prof.id
        $omegaStatus = Get-ZeroOmegaStatus -ProfileDir $prof.dir -ExpectedPort $prof.port

        $dups = @()
        if ($nodeName -ne "REJECT" -and $nodeUsage.ContainsKey($nodeName) -and $nodeUsage[$nodeName].Count -gt 1) {
            $dups = @($nodeUsage[$nodeName] | Where-Object { $_ -ne $dispName })
        }

        $script:LatestStates[$prof.id] = @{
            PortOnline  = $portOnline
            Mode        = $mode
            NodeName    = $nodeName
            Duplicates  = $dups
            OmegaStatus = $omegaStatus
        }

        $meta = $script:ProfileNotes[$prof.id]
        if ($meta -and -not [string]::IsNullOrWhiteSpace($meta.alias)) {
            $ctrl.TxtTitle.Text = $meta.alias
            $ctrl.TxtOrigSub.Text = "($($prof.label) · $($prof.dir))"
        } else {
            $ctrl.TxtTitle.Text = $prof.label
            $ctrl.TxtOrigSub.Text = "($($prof.dir))"
        }

        if (-not [string]::IsNullOrWhiteSpace($noteText)) {
            $singleLineNote = ($noteText -replace '[\r\n]+', '  /  ')
            $ctrl.TxtNote.Text = "备注：$singleLineNote"
            $ctrl.TxtNote.ToolTip = $noteText
            $ctrl.TxtNote.Visibility = "Visible"
        } else {
            $ctrl.TxtNote.Visibility = "Collapsed"
        }

        if ($portOnline) {
            $ctrl.BadgePort.Background = $bc.ConvertFromString("#DCFCE7")
            $ctrl.TxtPort.Foreground = $bc.ConvertFromString("#166534")
            $ctrl.TxtPort.Text = ":$($prof.port) 在线"
        } else {
            $ctrl.BadgePort.Background = $bc.ConvertFromString("#FEE2E2")
            $ctrl.TxtPort.Foreground = $bc.ConvertFromString("#991B1B")
            $ctrl.TxtPort.Text = ":$($prof.port) 离线"
        }

        if ($mode -eq "rule") {
            $ctrl.BadgeMode.Background = $bc.ConvertFromString("#FEF3C7")
            $ctrl.TxtMode.Foreground = $bc.ConvertFromString("#92400E")
            $ctrl.TxtMode.Text = "国内直连+海外锁单"
            $ctrl.BtnMode.Content = "切全局"
        } else {
            $ctrl.BadgeMode.Background = $bc.ConvertFromString("#EDE9FE")
            $ctrl.TxtMode.Foreground = $bc.ConvertFromString("#5B21B6")
            $ctrl.TxtMode.Text = "全局锁单"
            $ctrl.BtnMode.Content = "切分流"
        }

        if ($omegaStatus -eq "locked") {
            $ctrl.BadgeOmega.Background = $bc.ConvertFromString("#CCFBF1")
            $ctrl.TxtOmega.Foreground = $bc.ConvertFromString("#0F766E")
            $ctrl.TxtOmega.Text = "兜底已锁 :$($prof.port)"
            $ctrl.BadgeOmega.ToolTip = "ZeroOmega 已启用且实际锁定在 socks5://127.0.0.1:$($prof.port)"
        } elseif ($omegaStatus -eq "unlocked") {
            $ctrl.BadgeOmega.Background = $bc.ConvertFromString("#FEF3C7")
            $ctrl.TxtOmega.Foreground = $bc.ConvertFromString("#B45309")
            $ctrl.TxtOmega.Text = "兜底端口未锁"
            $ctrl.BadgeOmega.ToolTip = "ZeroOmega 已启用，但尚未导入 .bak 或未切换到固定端口 :$($prof.port)"
        } elseif ($omegaStatus -eq "disabled") {
            $ctrl.BadgeOmega.Background = $bc.ConvertFromString("#FEF3C7")
            $ctrl.TxtOmega.Foreground = $bc.ConvertFromString("#B45309")
            $ctrl.TxtOmega.Text = "兜底待启用"
            $ctrl.BadgeOmega.ToolTip = "ZeroOmega 已下载，请在 Chrome 右上角点击「启用扩展程序」并导入 .bak"
        } else {
            $ctrl.BadgeOmega.Background = $bc.ConvertFromString("#F1F5F9")
            $ctrl.TxtOmega.Foreground = $bc.ConvertFromString("#64748B")
            $ctrl.TxtOmega.Text = "兜底待拉取"
            $ctrl.BadgeOmega.ToolTip = "下次打开此配置时 Chrome 将自动从官方商店下载 ZeroOmega（需在安装时启用推送或手动安装）"
        }

        if ($nodeName -eq "REJECT") {
            $ctrl.TxtNode.Foreground = $bc.ConvertFromString("#DC2626")
            $ctrl.TxtNode.Text = "当前节点：未分配 (REJECT 断网保护) — 请先在 Clash Verge【$($prof.group)】选节点"
        } elseif ($dups.Count -gt 0) {
            $ctrl.TxtNode.Foreground = $bc.ConvertFromString("#D97706")
            $ctrl.TxtNode.Text = "当前节点：$nodeName  [⚠ 与「$($dups -join '、')」节点重复]"
        } else {
            $ctrl.TxtNode.Foreground = $bc.ConvertFromString("#334155")
            $ctrl.TxtNode.Text = "当前节点：$nodeName"
        }

        $ctrl.BtnLaunch.IsEnabled = (-not $chromeInfo.Running)
        $ctrl.BtnMode.IsEnabled = (-not $chromeInfo.Running)
    }
}

$btnRefresh.Add_Click({ Refresh-UIState })

$btnManageProviders.Add_Click({
    [void](Show-ManageProvidersDialog -OwnerWindow $window)
    Refresh-UIState
})

$btnManageProfiles.Add_Click({
    $changed = Show-ManageProfilesDialog -OwnerWindow $window
    if ($changed) { Rebuild-ProfileCards }
    Refresh-UIState
})

$btnOpenClash.Add_Click({
    if (-not [string]::IsNullOrWhiteSpace($script:ClashVergeExe) -and (Test-Path $script:ClashVergeExe)) {
        Start-Process -FilePath $script:ClashVergeExe
    } else {
        [System.Windows.MessageBox]::Show("未能自动定位 clash-verge.exe。请手动打开 Clash Verge，或在 config/settings.json 中设置 clashVergeExe 路径。", "提示", "OK", "Warning") | Out-Null
    }
})

$btnCloseChrome.Add_Click({
    $btnCloseChrome.IsEnabled = $false
    [void](Close-RunningChromeSafely)
    $btnCloseChrome.IsEnabled = $true
    Refresh-UIState
})

$btnLaunchGuest.Add_Click({
    Launch-GuestDomestic
    Start-Sleep -Milliseconds 600
    Refresh-UIState
})

$btnOpenZeroOmega.Add_Click({
    if (-not (Test-Path $script:ZeroOmegaDir)) {
        New-Item -ItemType Directory -Force -Path $script:ZeroOmegaDir | Out-Null
    }
    Start-Process -FilePath "explorer.exe" -ArgumentList "`"$($script:ZeroOmegaDir)`""
})

$timer = New-Object System.Windows.Threading.DispatcherTimer
$timer.Interval = [TimeSpan]::FromSeconds(2)
$timer.Add_Tick({ Refresh-UIState })
$timer.Start()

$window.Add_Closed({
    $timer.Stop()
    if ($script:LauncherMutex) {
        try { $script:LauncherMutex.ReleaseMutex() } catch {}
        $script:LauncherMutex.Dispose()
    }
})

Rebuild-ProfileCards
Refresh-UIState
[void]$window.ShowDialog()
