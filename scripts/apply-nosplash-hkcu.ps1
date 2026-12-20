<#
.SYNOPSIS
    为当前用户的 WPS Writer / ET / WPP / PDF / OFD / Applications / WebStartup ProgID
    写入 HKCU 的 shell\open\command 覆盖，使双击文档时先经 wps-launch.exe 启动（无闪屏）。

.DESCRIPTION
    - 只写 HKCU（HKEY_CURRENT_USER），不修改 HKLM。
    - 自动探测 WPS office6 安装目录与符合规则的 ProgID 列表。
    - 自动探测 wps-launch.exe（可用 -LauncherPath 显式指定）。
    - 写入前自动把 HKCU 改动前状态导出为 JSON 备份文件，供 rollback-nosplash-hkcu.ps1 精确还原。
    - 支持 -WhatIf 只预览计划，不写注册表、不生成备份。

.PARAMETER LauncherPath
    指定 wps-launch.exe 的完整路径。未指定时自动探测。

.PARAMETER BackupDir
    备份目录，默认 .\backups（相对当前目录）。

.PARAMETER WpsOffice6
    手动指定 WPS 的 office6 目录（包含 wps.exe / kshell.dll）。

.PARAMETER WhatIf
    只打印计划写入的键和值，不实际修改注册表。

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\scripts\apply-nosplash-hkcu.ps1

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\scripts\apply-nosplash-hkcu.ps1 -LauncherPath "D:\Tools\wps-launch.exe" -WhatIf
#>
[CmdletBinding()]
param(
    [string]$LauncherPath,
    [string]$BackupDir = '.\backups',
    [string]$WpsOffice6,
    [switch]$WhatIf
)

$ErrorActionPreference = 'Stop'

function Open-Hive64 {
    param([ValidateSet('CurrentUser', 'LocalMachine', 'ClassesRoot')][string]$HiveName)
    switch ($HiveName) {
        'CurrentUser' {
            return [Microsoft.Win32.RegistryKey]::OpenBaseKey(
                [Microsoft.Win32.RegistryHive]::CurrentUser,
                [Microsoft.Win32.RegistryView]::Registry64)
        }
        'LocalMachine' {
            return [Microsoft.Win32.RegistryKey]::OpenBaseKey(
                [Microsoft.Win32.RegistryHive]::LocalMachine,
                [Microsoft.Win32.RegistryView]::Registry64)
        }
        'ClassesRoot' {
            return [Microsoft.Win32.RegistryKey]::OpenBaseKey(
                [Microsoft.Win32.RegistryHive]::ClassesRoot,
                [Microsoft.Win32.RegistryView]::Registry64)
        }
    }
}

function Get-RegValueInfo {
    param(
        [Microsoft.Win32.RegistryKey]$Hive,
        [string]$SubKey,
        [string]$ValueName
    )
    $info = [pscustomobject]@{
        key_existed   = $false
        value_existed = $false
        value         = $null
        kind          = $null
    }
    $key = $null
    try {
        $key = $Hive.OpenSubKey($SubKey, $false)
        if ($null -eq $key) {
            return $info
        }
        $info.key_existed = $true
        if ($key.GetValueNames() -contains $ValueName) {
            $info.value_existed = $true
            $info.kind = $key.GetValueKind($ValueName).ToString()
            $info.value = $key.GetValue(
                $ValueName,
                $null,
                [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
        }
    } catch {
        return $info
    } finally {
        if ($null -ne $key) { $key.Close() }
    }
    return $info
}

function Get-MissingAncestors {
    param(
        [Microsoft.Win32.RegistryKey]$Hive,
        [string]$SubKey
    )
    $parts = $SubKey -split '\\'
    $missing = New-Object System.Collections.Generic.List[string]
    $current = ''
    for ($i = 0; $i -lt ($parts.Length - 1); $i++) {
        if ($current.Length -gt 0) {
            $current = $current + '\' + $parts[$i]
        } else {
            $current = $parts[$i]
        }
        $key = $Hive.OpenSubKey($current, $false)
        if ($null -eq $key) {
            $missing.Add($current)
        } else {
            $key.Close()
        }
    }
    return $missing.ToArray()
}

function Get-RegStringValue {
    param(
        [Microsoft.Win32.RegistryKey]$Base,
        [string]$SubKey,
        [string]$ValueName
    )
    $key = $null
    try {
        $key = $Base.OpenSubKey($SubKey, $false)
        if ($null -eq $key) {
            return $null
        }
        if ($key.GetValueNames() -notcontains $ValueName) {
            return $null
        }
        $value = $key.GetValue(
            $ValueName,
            $null,
            [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
        if ($null -eq $value) {
            return $null
        }
        return [string]$value
    } catch {
        return $null
    } finally {
        if ($null -ne $key) { $key.Close() }
    }
}

function Test-IsWpsOffice6 {
    param([string]$Directory)
    if (-not $Directory) { return $false }
    if (-not (Test-Path -LiteralPath (Join-Path $Directory 'wps.exe') -PathType Leaf)) { return $false }
    if (-not (Test-Path -LiteralPath (Join-Path $Directory 'kshell.dll') -PathType Leaf)) { return $false }
    return $true
}

function Resolve-WpsOffice6 {
    param(
        [string]$Override,
        [Microsoft.Win32.RegistryKey]$Hkcu64,
        [Microsoft.Win32.RegistryKey]$Hklm64
    )
    $bases = New-Object System.Collections.Generic.List[string]
    if ($Override) { $bases.Add($Override) }
    if ($env:WPS_OFFICE6_ROOT) { $bases.Add($env:WPS_OFFICE6_ROOT) }

    $probes = @(
        [pscustomobject]@{ Hive = $Hkcu64; SubKey = 'Software\Microsoft\Windows\CurrentVersion\App Paths\wps.exe'; ValueName = '' },
        [pscustomobject]@{ Hive = $Hklm64; SubKey = 'SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\wps.exe'; ValueName = '' },
        [pscustomobject]@{ Hive = $Hkcu64; SubKey = 'Software\Kingsoft\Office\6.0\Common\InstallRoot'; ValueName = 'Path' },
        [pscustomobject]@{ Hive = $Hklm64; SubKey = 'SOFTWARE\Kingsoft\Office\6.0\Common\InstallRoot'; ValueName = 'Path' }
    )
    foreach ($probe in $probes) {
        $raw = Get-RegStringValue -Base $probe.Hive -SubKey $probe.SubKey -ValueName $probe.ValueName
        if ($raw) { $bases.Add($raw) }
    }
    foreach ($common in @(
        'C:\Program Files\WPS Office',
        'C:\Program Files (x86)\WPS Office',
        'D:\WPS Office',
        'D:\Program Files\WPS Office'
    )) {
        $bases.Add($common)
    }

    foreach ($candidate in $bases) {
        if (-not $candidate) { continue }
        $expanded = [Environment]::ExpandEnvironmentVariables($candidate.Trim().Trim('"'))
        if (-not $expanded) { continue }
        $full = $null
        try { $full = [System.IO.Path]::GetFullPath($expanded) } catch { continue }
        if (-not (Test-Path -LiteralPath $full)) { continue }
        $dir = $full
        if (Test-Path -LiteralPath $full -PathType Leaf) { $dir = Split-Path -Parent $full }
        foreach ($probeDir in @(
            $dir,
            (Join-Path $dir 'office6'),
            (Join-Path (Join-Path $dir '12.1.0.26885') 'office6')
        )) {
            if (Test-IsWpsOffice6 -Directory $probeDir) {
                return [System.IO.Path]::GetFullPath($probeDir)
            }
        }
        $children = @()
        try {
            $children = @(Get-ChildItem -LiteralPath $dir -Directory -ErrorAction Stop)
        } catch {
            $children = @()
        }
        foreach ($child in ($children | Sort-Object Name -Descending)) {
            foreach ($probeDir in @((Join-Path $child.FullName 'office6'), $child.FullName)) {
                if (Test-IsWpsOffice6 -Directory $probeDir) {
                    return [System.IO.Path]::GetFullPath($probeDir)
                }
            }
        }
    }
    return $null
}

function Resolve-LauncherPath {
    param([string]$Override)
    if ($Override) {
        if (Test-Path -LiteralPath $Override -PathType Leaf) {
            return [System.IO.Path]::GetFullPath($Override)
        }
        throw "LauncherPath 不存在：$Override"
    }
    $candidates = New-Object System.Collections.Generic.List[string]
    $scriptDir = $PSScriptRoot
    $parentDir = Split-Path -Parent $scriptDir
    $candidates.Add((Join-Path $scriptDir 'wps-launch.exe'))
    $candidates.Add((Join-Path $parentDir 'wps-launch.exe'))
    $candidates.Add((Join-Path $parentDir 'release\wps-launch.exe'))
    $candidates.Add((Join-Path $parentDir 'wps-eye-rust\target\release\wps-launch.exe'))
    $candidates.Add((Join-Path (Get-Location).Path 'wps-launch.exe'))
    if ($env:LOCALAPPDATA) {
        $candidates.Add((Join-Path $env:LOCALAPPDATA 'WpsNativeEye\wps-launch.exe'))
    }
    foreach ($name in @('wps-launch.exe', 'wps-launch')) {
        $cmd = Get-Command $name -ErrorAction SilentlyContinue
        if ($cmd -and $cmd.Source) { $candidates.Add($cmd.Source) }
    }
    foreach ($candidate in $candidates) {
        if ($candidate -and (Test-Path -LiteralPath $candidate -PathType Leaf)) {
            return [System.IO.Path]::GetFullPath($candidate)
        }
    }
    throw '未找到 wps-launch.exe。请先编译 wps-eye-rust，或使用 -LauncherPath 指定其完整路径。'
}

function Get-SplashMode {
    param([string]$ProgId)
    if ($ProgId -eq 'Applications\wps.exe' -or $ProgId -eq 'Applications\wpspdf.exe' -or $ProgId -eq 'Applications\wpsofd.exe') {
        return ''
    }
    if ($ProgId -match '^KWPS\.(PDF|FDF)' -or $ProgId -eq 'ksopdf') { return '/pdf' }
    if ($ProgId -match '^KWPS\.(OFD|OPG)') { return '/ofd' }
    if ($ProgId -match '^(ET|Excel|KET)\.' -or $ProgId -eq 'iqyfile' -or $ProgId -eq 'ksoet' -or $ProgId -eq 'KsoWebStartupET' -or $ProgId -eq 'Applications\et.exe') {
        return '/et'
    }
    if ($ProgId -match '^(WPP|PowerPoint|KWPP)\.' -or $ProgId -eq 'ksowpp' -or $ProgId -eq 'KsoWebStartupWPP' -or $ProgId -eq 'Applications\wpp.exe') {
        return '/wpp'
    }
    if ($ProgId -match '^(Word|WPS|KWPS)\.' -or $ProgId -eq 'ksowps' -or $ProgId -eq 'KsoWebStartupWPS') {
        return '/wps'
    }
    return $null
}

function Get-SplashTargets {
    param([Microsoft.Win32.RegistryKey]$Hkcr64)
    $prefixPattern = '^(Word|Excel|PowerPoint|WPS|WPP|ET|KWPS|KWPP|KET)\.'
    $special = @(
        'iqyfile', 'ksopdf', 'ksowps', 'ksoet', 'ksowpp',
        'KsoWebStartupWPS', 'KsoWebStartupET', 'KsoWebStartupWPP'
    )
    $candidates = New-Object System.Collections.Generic.List[string]
    foreach ($name in $Hkcr64.GetSubKeyNames()) {
        if ($name -like '*.ksobak') { continue }
        if (($name -match $prefixPattern) -or ($special -contains $name)) {
            $candidates.Add($name)
        }
    }
    $appsKey = $Hkcr64.OpenSubKey('Applications', $false)
    if ($null -ne $appsKey) {
        try {
            $appNames = @($appsKey.GetSubKeyNames())
            foreach ($exeName in @('wps.exe', 'wpp.exe', 'et.exe', 'wpspdf.exe', 'wpsofd.exe')) {
                if ($appNames -contains $exeName) {
                    $candidates.Add('Applications\' + $exeName)
                }
            }
        } finally {
            $appsKey.Close()
        }
    }

    $results = New-Object System.Collections.Generic.List[object]
    foreach ($progid in $candidates) {
        $command = Get-RegStringValue -Base $Hkcr64 -SubKey ($progid + '\shell\open\command') -ValueName ''
        if (-not $command) { continue }
        if ($command -notmatch '(?i)(wps-launch\.exe|wps\.exe|ksolaunch\.exe)') { continue }
        if ($command -match '(?i)wpscloudsvrimp\.dll') { continue }
        $mode = Get-SplashMode -ProgId $progid
        if ($null -eq $mode) { continue }
        $results.Add([pscustomobject]@{
            ProgId            = $progid
            Mode              = $mode
            HkcrCommandBefore = $command
        })
    }
    return $results.ToArray()
}

$hkcu = $null
$hklm = $null
$hkcr = $null
try {
    $hkcu = Open-Hive64 'CurrentUser'
    $hklm = Open-Hive64 'LocalMachine'
    $hkcr = Open-Hive64 'ClassesRoot'

    $office6 = Resolve-WpsOffice6 -Override $WpsOffice6 -Hkcu64 $hkcu -Hklm64 $hklm
    if ($office6) {
        Write-Host "WPS office6: $office6"
    } else {
        Write-Host 'WARN: 未探测到 WPS office6 目录（可用 -WpsOffice6 指定）。'
    }

    $launcher = Resolve-LauncherPath -Override $LauncherPath
    Write-Host "Launcher: $launcher"

    $targets = @(Get-SplashTargets -Hkcr64 $hkcr)
    if ($targets.Count -eq 0) {
        throw '未找到可覆盖的 WPS shell\open\command ProgID。请确认已安装 WPS Office。'
    }

    $quotedLauncher = '"' + $launcher + '"'
    $now = Get-Date
    $records = New-Object System.Collections.Generic.List[object]
    foreach ($target in $targets) {
        $newValue = ''
        if ($target.Mode) {
            $newValue = $quotedLauncher + ' ' + $target.Mode + ' "%1"'
        } else {
            $newValue = $quotedLauncher + ' "%1"'
        }
        $subkey = 'Software\Classes\' + $target.ProgId + '\shell\open\command'
        $before = Get-RegValueInfo -Hive $hkcu -SubKey $subkey -ValueName ''
        $missingAncestors = @(Get-MissingAncestors -Hive $hkcu -SubKey $subkey)
        $records.Add([pscustomobject][ordered]@{
            progid                 = $target.ProgId
            mode                   = $target.Mode
            subkey                 = $subkey
            value_name             = ''
            new_value              = $newValue
            key_existed            = $before.key_existed
            value_before_existed   = $before.value_existed
            value_before           = $before.value
            value_kind             = $before.kind
            missing_ancestors      = $missingAncestors
            hkcr_command_before    = $target.HkcrCommandBefore
        })
    }

    if (-not [System.IO.Path]::IsPathRooted($BackupDir)) {
        $BackupDir = Join-Path (Get-Location).Path $BackupDir
    }
    $backupDirPath = [System.IO.Path]::GetFullPath($BackupDir)
    $backupFile = Join-Path $backupDirPath ('nosplash-hkcu-backup-' + $now.ToString('yyyyMMdd-HHmmss') + '.json')

    if ($WhatIf) {
        Write-Host ''
        Write-Host "WhatIf: 共 $($records.Count) 个 ProgID 将写入 HKCU\Software\Classes\<ProgID>\shell\open\command："
        foreach ($rec in $records) {
            Write-Host ("  HKCU\{0}  (Default) = {1}" -f $rec.subkey, $rec.new_value)
        }
        Write-Host ''
        Write-Host "WhatIf: 备份文件将保存到 $backupFile"
        Write-Host 'WhatIf: 未写入任何注册表项，也未生成备份文件。'
        return
    }

    New-Item -ItemType Directory -Force -Path $backupDirPath | Out-Null
    $payload = [pscustomobject][ordered]@{
        kind        = 'nosplash-hkcu'
        created_at  = $now.ToString('yyyy-MM-dd HH:mm:ss')
        launcher    = $launcher
        wps_office6 = $office6
        total       = $records.Count
        records     = $records.ToArray()
    }
    $json = $payload | ConvertTo-Json -Depth 10
    [System.IO.File]::WriteAllText($backupFile, $json, (New-Object System.Text.UTF8Encoding($false)))
    Write-Host "备份已写入: $backupFile"

    $okCount = 0
    $failCount = 0
    Write-Host ''
    Write-Host '写入 HKCU shell\open\command：'
    foreach ($rec in $records) {
        try {
            $key = $hkcu.CreateSubKey($rec.subkey)
            try {
                $key.SetValue('', $rec.new_value, [Microsoft.Win32.RegistryValueKind]::String)
            } finally {
                $key.Close()
            }
            $readback = Get-RegStringValue -Base $hkcr -SubKey ($rec.progid + '\shell\open\command') -ValueName ''
            if ($readback -eq $rec.new_value) {
                $okCount++
                Write-Host ("OK   {0,-42} {1}" -f $rec.progid, $rec.new_value)
            } else {
                $failCount++
                Write-Host ("FAIL {0,-42} readback={1}" -f $rec.progid, $readback)
            }
        } catch {
            $failCount++
            Write-Host ("FAIL {0,-42} {1}" -f $rec.progid, $_.Exception.Message)
        }
    }

    Write-Host ''
    Write-Host ("完成：成功 {0} / 失败 {1} / 总计 {2}" -f $okCount, $failCount, $records.Count)
    Write-Host "回滚命令：powershell -ExecutionPolicy Bypass -File `"$PSScriptRoot\rollback-nosplash-hkcu.ps1`" -BackupFile `"$backupFile`""
    if ($failCount -gt 0) {
        exit 1
    }
} finally {
    if ($null -ne $hkcu) { $hkcu.Close() }
    if ($null -ne $hklm) { $hklm.Close() }
    if ($null -ne $hkcr) { $hkcr.Close() }
}
