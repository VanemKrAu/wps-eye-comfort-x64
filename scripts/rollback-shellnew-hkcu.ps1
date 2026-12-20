<#
.SYNOPSIS
    回滚 fix-icons-and-shellnew-hkcu.ps1 写入的 HKCU DefaultIcon、显示名、ShellNew 与缓存列表。

.DESCRIPTION
    - 读取 icons-shellnew-hkcu-backup-*.json 备份，精确还原被修改的显示名（默认值 +
      FriendlyTypeName）、DefaultIcon、ShellNew 值与 Discardable\PostSetup\ShellNew\Classes 列表。
    - 仅删除备份中记录为“改前不存在”的值和键；删除键前确认键为空，逐级向上且不使用通配符或 -Recurse。
    - 刷新资源管理器 ShellNew 缓存并发送 SHChangeNotify；支持 -WhatIf 仅预览。

.PARAMETER BackupFile
    指定 fix-icons-and-shellnew-hkcu.ps1 生成的 JSON 备份路径。

.PARAMETER BackupDir
    备份目录，默认 .\backups。未指定 BackupFile 时在该目录查找最新备份。

.PARAMETER WhatIf
    只打印计划操作，不修改注册表。

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\scripts\rollback-shellnew-hkcu.ps1

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\scripts\rollback-shellnew-hkcu.ps1 -BackupFile .\backups\icons-shellnew-hkcu-backup-20261220-120000.json
#>
[CmdletBinding()]
param(
    [string]$BackupFile,
    [string]$BackupDir = '.\backups',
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

function Format-ValueName {
    param([string]$Name)
    if ($Name -eq '') { return '(Default)' }
    return $Name
}

if (-not $BackupFile) {
    $searchDir = $BackupDir
    if (-not [System.IO.Path]::IsPathRooted($searchDir)) {
        $searchDir = Join-Path (Get-Location).Path $searchDir
    }
    if (Test-Path -LiteralPath $searchDir) {
        $latest = @(Get-ChildItem -LiteralPath $searchDir -File |
            Where-Object { $_.Name -like 'icons-shellnew-hkcu-backup-*.json' } |
            Sort-Object LastWriteTime -Descending) | Select-Object -First 1
        if ($null -ne $latest) {
            $BackupFile = $latest.FullName
        }
    }
}
if (-not $BackupFile) {
    throw '未找到 icons-shellnew-hkcu-backup-*.json 备份文件。请使用 -BackupFile 指定备份路径。'
}
if (-not (Test-Path -LiteralPath $BackupFile -PathType Leaf)) {
    throw "备份文件不存在：$BackupFile"
}

Write-Host "读取备份: $BackupFile"
$raw = Get-Content -LiteralPath $BackupFile -Raw -Encoding UTF8
$backup = $raw | ConvertFrom-Json
if ($backup.kind -and $backup.kind -ne 'icons-shellnew-hkcu') {
    throw "备份文件类型不匹配：$($backup.kind)（需要 icons-shellnew-hkcu）。"
}
$records = @($backup.records)
if ($records.Count -eq 0) {
    Write-Host '备份中没有任何记录，无需回滚。'
    return
}

$hkcu = Open-Hkcu64
$okCount = 0
$failCount = 0
try {
    foreach ($rec in $records) {
        $subKey = [string]$rec.subkey
        $keyExisted = [bool]$rec.key_existed
        $missingAncestors = @()
        if ($null -ne $rec.missing_ancestors) {
            $missingAncestors = @($rec.missing_ancestors)
        }
        $values = @($rec.values)

        try {
            foreach ($valueRec in $values) {
                $valueName = [string]$valueRec.name
                $existed = [bool]$valueRec.existed
                if ($existed) {
                    $kindName = [string]$valueRec.kind
                    if (-not $kindName) { $kindName = 'String' }
                    $kind = ConvertTo-RegKind $kindName
                    $oldValue = $valueRec.value
                    if ($kind -eq [Microsoft.Win32.RegistryValueKind]::MultiString) {
                        $oldValue = [string[]]@($oldValue)
                    }
                    if ($WhatIf) {
                        Write-Host ("WhatIf: RESTORE HKCU\{0} [{1}]" -f $subKey, (Format-ValueName $valueName))
                    } else {
                        $key = $hkcu.OpenSubKey($subKey, $true)
                        if ($null -eq $key) { $key = $hkcu.CreateSubKey($subKey) }
                        try {
                            $key.SetValue($valueName, $oldValue, $kind)
                        } finally {
                            $key.Close()
                        }
                        $okCount++
                        Write-Host ("OK RESTORE HKCU\{0} [{1}]" -f $subKey, (Format-ValueName $valueName))
                    }
                } else {
                    if ($WhatIf) {
                        Write-Host ("WhatIf: REMOVE VALUE HKCU\{0} [{1}]" -f $subKey, (Format-ValueName $valueName))
                    } else {
                        $key = $hkcu.OpenSubKey($subKey, $true)
                        if ($null -ne $key) {
                            try {
                                if ($key.GetValueNames() -contains $valueName) {
                                    $key.DeleteValue($valueName, $false)
                                    Write-Host ("OK REMOVE VALUE HKCU\{0} [{1}]" -f $subKey, (Format-ValueName $valueName))
                                }
                            } finally {
                                $key.Close()
                            }
                        }
                        $okCount++
                    }
                }
            }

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

    if (-not $WhatIf) {
        if (-not ('WpsEyeComfortShellRefreshRollback' -as [type])) {
            Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public static class WpsEyeComfortShellRefreshRollback {
    [DllImport("shell32.dll", CharSet = CharSet.Auto)]
    public static extern void SHChangeNotify(int wEventId, int uFlags, IntPtr dwItem1, IntPtr dwItem2);
}
"@
        }
        [WpsEyeComfortShellRefreshRollback]::SHChangeNotify(0x08000000, 0x0000, [IntPtr]::Zero, [IntPtr]::Zero)
        Write-Host '已发送 SHChangeNotify(SHCNE_ASSOCCHANGED, SHCNF_IDLIST)。'
        try {
            Start-Process -FilePath 'ie4uinit.exe' -ArgumentList '-show' -Wait -ErrorAction Stop
            Write-Host '已执行 ie4uinit.exe -show。'
        } catch {
            Write-Host "提示：ie4uinit.exe -show 未执行（$($_.Exception.Message)）。"
        }
    } else {
        Write-Host ''
        Write-Host 'WhatIf: 回滚后将发送 SHChangeNotify 并执行 ie4uinit.exe -show。'
    }

    Write-Host ''
    Write-Host ("回滚完成：成功 {0} / 失败 {1} / 记录 {2}" -f $okCount, $failCount, $records.Count)
    if ($failCount -gt 0) { exit 1 }
} finally {
    $hkcu.Close()
}
