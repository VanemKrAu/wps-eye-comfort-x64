<#
.SYNOPSIS
    回滚 apply-nosplash-hkcu.ps1 写入的 HKCU shell\open\command 覆盖。

.DESCRIPTION
    - 默认读取最近一次 nosplash-hkcu-backup-*.json 备份，精确还原各 ProgID 的
      HKCU\Software\Classes\<ProgID>\shell\open\command 默认值，并逐键删除本次创建的空键。
    - 支持 -ScanHkcu：在找不到备份时，精确扫描 HKCU\Software\Classes 下当前默认值为
      wps-launch.exe 的 ProgID 覆盖并逐键移除（无通配、无 -Recurse）。
    - 绝不修改 HKLM；删除键前先确认键为空，不使用通配符或递归删除。
    - 支持 -WhatIf 只预览操作。

.PARAMETER BackupFile
    指定 apply-nosplash-hkcu.ps1 生成的 JSON 备份文件路径。

.PARAMETER BackupDir
    备份目录，默认 .\backups。未指定 BackupFile 时在该目录查找最新备份。

.PARAMETER ScanHkcu
    不使用备份，精确扫描当前 HKCU 中指向 wps-launch.exe 的覆盖并移除。

.PARAMETER WhatIf
    只打印计划操作，不修改注册表。

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\scripts\rollback-nosplash-hkcu.ps1

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\scripts\rollback-nosplash-hkcu.ps1 -BackupFile .\backups\nosplash-hkcu-backup-20261220-120000.json

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\scripts\rollback-nosplash-hkcu.ps1 -ScanHkcu
#>
[CmdletBinding()]
param(
    [string]$BackupFile,
    [string]$BackupDir = '.\backups',
    [switch]$ScanHkcu,
    [switch]$WhatIf
)

$ErrorActionPreference = 'Stop'

function Open-Hkcu64 {
    return [Microsoft.Win32.RegistryKey]::OpenBaseKey(
        [Microsoft.Win32.RegistryHive]::CurrentUser,
        [Microsoft.Win32.RegistryView]::Registry64)
}

function ConvertTo-RegKind {
    param([string]$KindName)
    switch ($KindName) {
        'String'       { return [Microsoft.Win32.RegistryValueKind]::String }
        'ExpandString' { return [Microsoft.Win32.RegistryValueKind]::ExpandString }
        'MultiString'  { return [Microsoft.Win32.RegistryValueKind]::MultiString }
        'Binary'       { return [Microsoft.Win32.RegistryValueKind]::Binary }
        'DWord'        { return [Microsoft.Win32.RegistryValueKind]::DWord }
        'QWord'        { return [Microsoft.Win32.RegistryValueKind]::QWord }
        default        { return [Microsoft.Win32.RegistryValueKind]::String }
    }
}

function Remove-HkcuKeyIfEmpty {
    param(
        [Microsoft.Win32.RegistryKey]$Hive,
        [string]$SubKey
    )
    $key = $null
    try {
        $key = $Hive.OpenSubKey($SubKey, $true)
        if ($null -eq $key) { return $false }
        $isEmpty = ($key.ValueCount -eq 0 -and $key.SubKeyCount -eq 0)
        $key.Close()
        $key = $null
        if (-not $isEmpty) { return $false }
        $Hive.DeleteSubKey($SubKey, $false)
        return $true
    } catch {
        return $false
    } finally {
        if ($null -ne $key) { $key.Close() }
    }
}

function Get-HkcuStringValue {
    param(
        [Microsoft.Win32.RegistryKey]$Hive,
        [string]$SubKey,
        [string]$ValueName
    )
    $key = $null
    try {
        $key = $Hive.OpenSubKey($SubKey, $false)
        if ($null -eq $key) { return $null }
        if ($key.GetValueNames() -notcontains $ValueName) { return $null }
        $value = $key.GetValue(
            $ValueName,
            $null,
            [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
        if ($null -eq $value) { return $null }
        return [string]$value
    } catch {
        return $null
    } finally {
        if ($null -ne $key) { $key.Close() }
    }
}

function Get-CandidateProgIds {
    param([Microsoft.Win32.RegistryKey]$Hkcu64)
    $prefixPattern = '^(Word|Excel|PowerPoint|WPS|WPP|ET|KWPS|KWPP|KET)\.'
    $special = @(
        'iqyfile', 'ksopdf', 'ksowps', 'ksoet', 'ksowpp',
        'KsoWebStartupWPS', 'KsoWebStartupET', 'KsoWebStartupWPP'
    )
    $ids = New-Object System.Collections.Generic.List[string]
    $classes = $Hkcu64.OpenSubKey('Software\Classes', $false)
    if ($null -eq $classes) { return $ids.ToArray() }
    try {
        $names = @($classes.GetSubKeyNames())
        foreach ($name in $names) {
            if ($name -like '*.ksobak') { continue }
            if (($name -match $prefixPattern) -or ($special -contains $name)) {
                $ids.Add($name)
            }
        }
        $apps = $classes.OpenSubKey('Applications', $false)
        if ($null -ne $apps) {
            try {
                $appNames = @($apps.GetSubKeyNames())
                foreach ($exeName in @('wps.exe', 'wpp.exe', 'et.exe', 'wpspdf.exe', 'wpsofd.exe')) {
                    if ($appNames -contains $exeName) { $ids.Add('Applications\' + $exeName) }
                }
            } finally {
                $apps.Close()
            }
        }
    } finally {
        $classes.Close()
    }
    return $ids.ToArray()
}

function Remove-ScanRecord {
    param(
        [Microsoft.Win32.RegistryKey]$Hive,
        [string]$ProgId
    )
    $subKey = 'Software\Classes\' + $ProgId + '\shell\open\command'
    $key = $null
    try {
        $key = $Hive.OpenSubKey($subKey, $true)
        if ($null -eq $key) { return $false }
        if ($WhatIf) {
            Write-Host ("WhatIf: HKCU\{0} 删除值 (Default)" -f $subKey)
        } else {
            if ($key.GetValueNames() -contains '') {
                $key.DeleteValue('', $false)
                Write-Host ("OK REMOVE VALUE HKCU\{0} (Default)" -f $subKey)
            }
            $key.Close()
            $key = $null
            $chain = @(
                $subKey,
                'Software\Classes\' + $ProgId + '\shell\open',
                'Software\Classes\' + $ProgId + '\shell',
                'Software\Classes\' + $ProgId
            )
            foreach ($candidate in $chain) {
                $removed = Remove-HkcuKeyIfEmpty -Hive $Hive -SubKey $candidate
                if ($removed) {
                    Write-Host ("OK REMOVE KEY HKCU\{0}" -f $candidate)
                } else {
                    $probe = $Hive.OpenSubKey($candidate, $false)
                    if ($null -ne $probe) {
                        $probe.Close()
                        Write-Host ("KEEP non-empty key HKCU\{0}" -f $candidate)
                    }
                }
            }
        }
        return $true
    } catch {
        Write-Host ("FAIL HKCU\{0}: {1}" -f $subKey, $_.Exception.Message)
        return $false
    } finally {
        if ($null -ne $key) { $key.Close() }
    }
}

if (-not $ScanHkcu) {
    if (-not $BackupFile) {
        $searchDir = $BackupDir
        if (-not [System.IO.Path]::IsPathRooted($searchDir)) {
            $searchDir = Join-Path (Get-Location).Path $searchDir
        }
        if (Test-Path -LiteralPath $searchDir) {
            $latest = @(Get-ChildItem -LiteralPath $searchDir -File |
                Where-Object { $_.Name -like 'nosplash-hkcu-backup-*.json' } |
                Sort-Object LastWriteTime -Descending) | Select-Object -First 1
            if ($null -ne $latest) {
                $BackupFile = $latest.FullName
            }
        }
    }
    if (-not $BackupFile) {
        throw '未找到 nosplash-hkcu-backup-*.json 备份文件。请使用 -BackupFile 指定，或加 -ScanHkcu 精确扫描 HKCU 覆盖。'
    }
    if (-not (Test-Path -LiteralPath $BackupFile -PathType Leaf)) {
        throw "备份文件不存在：$BackupFile"
    }
}

$hkcu = Open-Hkcu64
try {
    if ($ScanHkcu) {
        Write-Host '模式：精确扫描 HKCU 中指向 wps-launch.exe 的覆盖（不使用备份）。'
        $progIds = @(Get-CandidateProgIds -Hkcu64 $hkcu)
        $matched = 0
        $okCount = 0
        foreach ($progId in $progIds) {
            $subKey = 'Software\Classes\' + $progId + '\shell\open\command'
            $value = Get-HkcuStringValue -Hive $hkcu -SubKey $subKey -ValueName ''
            if (-not $value) { continue }
            if ($value -notmatch '(?i)wps-launch\.exe') { continue }
            $matched++
            Write-Host ("发现覆盖: HKCU\{0} = {1}" -f $subKey, $value)
            $done = Remove-ScanRecord -Hive $hkcu -ProgId $progId
            if ($done) { $okCount++ }
        }
        Write-Host ''
        Write-Host ("完成：匹配 {0} 项，处理成功 {1} 项。" -f $matched, $okCount)
        if ($matched -eq 0) {
            Write-Host '当前 HKCU 中没有发现指向 wps-launch.exe 的覆盖。'
        }
        return
    }

    Write-Host "读取备份: $BackupFile"
    $raw = Get-Content -LiteralPath $BackupFile -Raw -Encoding UTF8
    $backup = $raw | ConvertFrom-Json
    if ($backup.kind -and $backup.kind -ne 'nosplash-hkcu') {
        throw "备份文件类型不匹配：$($backup.kind)（需要 nosplash-hkcu）。"
    }
    $records = @($backup.records)
    if ($records.Count -eq 0) {
        Write-Host '备份中没有任何记录，无需回滚。'
        return
    }

    $okCount = 0
    $failCount = 0
    foreach ($rec in $records) {
        $subKey = [string]$rec.subkey
        $valueName = [string]$rec.value_name
        $keyExisted = [bool]$rec.key_existed
        $valueExistedBefore = [bool]$rec.value_before_existed
        $missingAncestors = @()
        if ($null -ne $rec.missing_ancestors) {
            $missingAncestors = @($rec.missing_ancestors)
        }

        try {
            $key = $null
            if ($valueExistedBefore) {
                $oldKind = ConvertTo-RegKind ([string]$rec.value_kind)
                $oldValue = $rec.value_before
                if ($oldKind -eq [Microsoft.Win32.RegistryValueKind]::MultiString) {
                    $oldValue = [string[]]@($oldValue)
                }
                if ($WhatIf) {
                    Write-Host ("WhatIf: RESTORE HKCU\{0} [{1}] = {2}" -f $subKey, $valueName, $oldValue)
                } else {
                    $key = $hkcu.OpenSubKey($subKey, $true)
                    if ($null -eq $key) { $key = $hkcu.CreateSubKey($subKey) }
                    $key.SetValue($valueName, $oldValue, $oldKind)
                    $key.Close()
                    $key = $null
                    Write-Host ("OK RESTORE HKCU\{0} [{1}]" -f $subKey, $valueName)
                    $okCount++
                }
            } else {
                if ($WhatIf) {
                    Write-Host ("WhatIf: REMOVE VALUE HKCU\{0} [{1}]" -f $subKey, $valueName)
                } else {
                    $key = $hkcu.OpenSubKey($subKey, $true)
                    if ($null -ne $key) {
                        if ($key.GetValueNames() -contains $valueName) {
                            $key.DeleteValue($valueName, $false)
                            Write-Host ("OK REMOVE VALUE HKCU\{0} [{1}]" -f $subKey, $valueName)
                        }
                        $key.Close()
                        $key = $null
                    }
                    $okCount++
                }
            }
            if ($null -ne $key) { $key.Close(); $key = $null }

            if (-not $keyExisted) {
                $cleanupTargets = @($subKey)
                foreach ($ancestor in ($missingAncestors | Sort-Object { $_.Length } -Descending)) {
                    $cleanupTargets += [string]$ancestor
                }
                foreach ($candidate in $cleanupTargets) {
                    if ($WhatIf) {
                        Write-Host ("WhatIf: REMOVE KEY IF EMPTY HKCU\{0}" -f $candidate)
                    } else {
                        $removed = Remove-HkcuKeyIfEmpty -Hive $hkcu -SubKey $candidate
                        if ($removed) {
                            Write-Host ("OK REMOVE KEY HKCU\{0}" -f $candidate)
                        } else {
                            $probe = $hkcu.OpenSubKey($candidate, $false)
                            if ($null -ne $probe) {
                                $probe.Close()
                                Write-Host ("KEEP non-empty key HKCU\{0}" -f $candidate)
                            }
                        }
                    }
                }
            }
        } catch {
            $failCount++
            Write-Host ("FAIL HKCU\{0}: {1}" -f $subKey, $_.Exception.Message)
        }
    }

    Write-Host ''
    Write-Host ("回滚完成：成功 {0} / 失败 {1} / 记录 {2}" -f $okCount, $failCount, $records.Count)
    if ($failCount -gt 0) { exit 1 }
} finally {
    $hkcu.Close()
}
