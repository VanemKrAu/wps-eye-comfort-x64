<#
.SYNOPSIS
    修复 WPS 文件关联的 DefaultIcon 与中文「新建」菜单（ShellNew），仅写 HKCU。

.DESCRIPTION
    - 自动探测 WPS office6 目录、wpsicon.dll / eticon.dll / wppicon.dll 图标库与
      mui\zh_CN\templates\newfile.* 模板（.docx 使用仓库自带 assets\shellnew\newfile.docx）。
    - 为 Office/WPS 常见 ProgID 写入 HKCU DefaultIcon，修复卸载 Office 后的蓝白窗口/白纸图标。
    - 为 .docx/.doc/.xlsx/.xls/.pptx/.ppt/.rtf/.pdf 写入带后缀中文类型名，并按可用模板补齐
      ShellNew（.pdf 无内置模板时使用 NullFile 创建空文件；.rtf 若系统已有 ShellNew 则保持不变）。
    - 更新 HKCU\Software\Microsoft\Windows\CurrentVersion\Explorer\Discardable\PostSetup\ShellNew
      的 Classes 列表并发送 SHChangeNotify 刷新资源管理器。
    - 写入前自动导出 JSON 备份，供 rollback-shellnew-hkcu.ps1 精确还原；
      支持 -WhatIf 只预览，不修改注册表、不生成备份。

.PARAMETER WpsOffice6
    手动指定 WPS 的 office6 目录。

.PARAMETER ShellNewDocx
    手动指定 .docx 的 ShellNew 模板路径（默认使用仓库内 assets\shellnew\newfile.docx）。

.PARAMETER BackupDir
    备份目录，默认 .\backups（相对当前目录）。

.PARAMETER WhatIf
    只打印计划写入的键和值，不实际修改注册表，也不生成备份。

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\scripts\fix-icons-and-shellnew-hkcu.ps1 -WhatIf

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\scripts\fix-icons-and-shellnew-hkcu.ps1
#>
[CmdletBinding()]
param(
    [string]$WpsOffice6,
    [string]$ShellNewDocx,
    [string]$BackupDir = '.\backups',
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
        if ($null -eq $key) { return $info }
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

function Test-ProgIdExists {
    param(
        [Microsoft.Win32.RegistryKey]$Hkcu64,
        [Microsoft.Win32.RegistryKey]$Hkcr64,
        [string]$ProgId
    )
    $key = $null
    try {
        $key = $Hkcu64.OpenSubKey('Software\Classes\' + $ProgId, $false)
        if ($null -ne $key) { return $true }
    } catch {
    } finally {
        if ($null -ne $key) { $key.Close(); $key = $null }
    }
    try {
        $key = $Hkcr64.OpenSubKey($ProgId, $false)
        if ($null -ne $key) { return $true }
    } catch {
    } finally {
        if ($null -ne $key) { $key.Close() }
    }
    return $false
}

function Test-AnyShellNew {
    param(
        [Microsoft.Win32.RegistryKey]$Hkcu64,
        [Microsoft.Win32.RegistryKey]$Hkcr64,
        [string]$Extension
    )
    $candidates = @(
        @{ Hive = $Hkcu64; SubKey = 'Software\Classes\' + $Extension + '\ShellNew' },
        @{ Hive = $Hkcr64; SubKey = $Extension + '\ShellNew' }
    )
    foreach ($candidate in $candidates) {
        $key = $null
        try {
            $key = $candidate.Hive.OpenSubKey($candidate.SubKey, $false)
            if ($null -ne $key) {
                if ($key.GetValueNames().Count -gt 0 -or $key.SubKeyCount -gt 0) { return $true }
            }
        } catch {
        } finally {
            if ($null -ne $key) { $key.Close() }
        }
    }
    return $false
}

function Format-ValueName {
    param([string]$Name)
    if ($Name -eq '') { return '(Default)' }
    return $Name
}

function Format-ModValue {
    param($Mod)
    if ($Mod.Kind -eq 'MultiString') {
        return (@($Mod.Value) -join ', ')
    }
    if ($null -eq $Mod.Value) { return '<null>' }
    if ([string]$Mod.Value -eq '') { return "''" }
    return [string]$Mod.Value
}

$IconMap = [ordered]@{
    'Word.Document.12' = @('wpsicon.dll', 1)
    'Word.Document.8' = @('wpsicon.dll', 3)
    'Word.RTF.8' = @('wpsicon.dll', 3)
    'PowerPoint.Show.12' = @('wppicon.dll', 1)
    'PowerPoint.Show.8' = @('wppicon.dll', 3)
    'Excel.Sheet.12' = @('eticon.dll', 1)
    'Excel.Sheet.8' = @('eticon.dll', 3)
    'PowerPoint.Slide.12' = @('wppicon.dll', 3)
    'PowerPoint.SlideMacroEnabled.12' = @('wppicon.dll', 3)
    'WPP.SLDM.6' = @('wppicon.dll', 3)
    'WPP.SLDX.6' = @('wppicon.dll', 3)
    'Applications\et.exe' = @('eticon.dll', 1)
    'Applications\wpp.exe' = @('wppicon.dll', 1)
    'Applications\wps.exe' = @('wpsicon.dll', 1)
    'Applications\wpspdf.exe' = @('wpsicon.dll', 5)
    'Applications\wpsofd.exe' = @('wpsicon.dll', 20)
    'Excel.AddInMacroEnabled' = @('eticon.dll', 6)
    'Excel.Addin' = @('eticon.dll', 6)
    'Excel.Backup' = @('eticon.dll', 3)
    'Excel.CSV' = @('eticon.dll', 1)
    'Excel.SLK' = @('eticon.dll', 1)
    'Excel.SheetBinaryMacroEnabled.12' = @('eticon.dll', 3)
    'Excel.SheetMacroEnabled.12' = @('eticon.dll', 3)
    'Excel.Template' = @('eticon.dll', 2)
    'Excel.Template.8' = @('eticon.dll', 2)
    'Excel.TemplateMacroEnabled' = @('eticon.dll', 2)
    'PowerPoint.Addin.12' = @('wppicon.dll', 7)
    'PowerPoint.Addin.8' = @('wppicon.dll', 8)
    'PowerPoint.ShowMacroEnabled.12' = @('wppicon.dll', 3)
    'PowerPoint.SlideShow.12' = @('wppicon.dll', 3)
    'PowerPoint.SlideShow.8' = @('wppicon.dll', 3)
    'PowerPoint.SlideShowMacroEnabled.12' = @('wppicon.dll', 3)
    'PowerPoint.Template.12' = @('wppicon.dll', 2)
    'PowerPoint.Template.8' = @('wppicon.dll', 2)
    'PowerPoint.TemplateMacroEnabled.12' = @('wppicon.dll', 2)
    'Word.DocumentMacroEnabled.12' = @('wpsicon.dll', 3)
    'Word.Template.12' = @('wpsicon.dll', 4)
    'Word.Template.8' = @('wpsicon.dll', 4)
    'Word.TemplateMacroEnabled.12' = @('wpsicon.dll', 4)
    'iqyfile' = @('eticon.dll', 7)
    'ksopdf' = @('wpsicon.dll', 5)
    'ksowps' = @('wpsicon.dll', 1)
    'ksoet' = @('eticon.dll', 1)
    'ksowpp' = @('wppicon.dll', 1)
    'KsoWebStartupWPS' = @('wpsicon.dll', 1)
    'KsoWebStartupET' = @('eticon.dll', 1)
    'KsoWebStartupWPP' = @('wppicon.dll', 1)
}

$DisplayNameMap = [ordered]@{
    'Word.Document.12' = 'WPS 文字文档 (.docx)'
    'Word.Document.8' = 'WPS 文字文档 (.doc)'
    'Excel.Sheet.12' = 'WPS 表格 (.xlsx)'
    'Excel.Sheet.8' = 'WPS 表格 (.xls)'
    'PowerPoint.Show.12' = 'WPS 演示 (.pptx)'
    'PowerPoint.Show.8' = 'WPS 演示 (.ppt)'
    'Word.RTF.8' = 'RTF 富文本文档 (.rtf)'
    'KWPS.PDF.9' = 'WPS PDF 文档 (.pdf)'
}

$hkcu = $null
$hklm = $null
$hkcr = $null
try {
    $hkcu = Open-Hive64 'CurrentUser'
    $hklm = Open-Hive64 'LocalMachine'
    $hkcr = Open-Hive64 'ClassesRoot'

    $office6 = Resolve-WpsOffice6 -Override $WpsOffice6 -Hkcu64 $hkcu -Hklm64 $hklm
    if (-not $office6) {
        throw '未探测到 WPS office6 目录。请安装 WPS Office，或使用 -WpsOffice6 指定包含 wps.exe 的 office6 目录。'
    }
    Write-Host "WPS office6: $office6"

    foreach ($iconDll in @('wpsicon.dll', 'eticon.dll', 'wppicon.dll')) {
        $dllPath = Join-Path $office6 $iconDll
        if (-not (Test-Path -LiteralPath $dllPath -PathType Leaf)) {
            throw "缺少 WPS 图标库：$dllPath"
        }
    }
    $templatesDir = Join-Path $office6 'mui\zh_CN\templates'
    if (-not (Test-Path -LiteralPath $templatesDir -PathType Container)) {
        throw "缺少 WPS 中文模板目录：$templatesDir"
    }

    if ($ShellNewDocx) {
        $docxTemplate = [System.IO.Path]::GetFullPath($ShellNewDocx)
    } else {
        $docxTemplate = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\assets\shellnew\newfile.docx'))
    }
    if (-not (Test-Path -LiteralPath $docxTemplate -PathType Leaf)) {
        throw "缺少 .docx ShellNew 模板：$docxTemplate"
    }

    $mods = New-Object System.Collections.Generic.List[object]
    $skipped = New-Object System.Collections.Generic.List[string]

    foreach ($progId in $IconMap.Keys) {
        if (-not (Test-ProgIdExists -Hkcu64 $hkcu -Hkcr64 $hkcr -ProgId $progId)) {
            $skipped.Add("DefaultIcon：注册表中不存在 ProgID $progId，跳过")
            continue
        }
        $iconInfo = $IconMap[$progId]
        $iconDllPath = Join-Path $office6 ([string]$iconInfo[0])
        $iconValue = $iconDllPath + ',' + [string]$iconInfo[1]
        $mods.Add([pscustomobject]@{
            Category  = 'DefaultIcon'
            SubKey    = 'Software\Classes\' + $progId + '\DefaultIcon'
            ValueName = ''
            Kind      = 'String'
            Value     = $iconValue
        })
    }

    foreach ($progId in $DisplayNameMap.Keys) {
        $displayName = $DisplayNameMap[$progId]
        $baseKey = 'Software\Classes\' + $progId
        $mods.Add([pscustomobject]@{
            Category  = 'DisplayName'
            SubKey    = $baseKey
            ValueName = ''
            Kind      = 'String'
            Value     = $displayName
        })
        $mods.Add([pscustomobject]@{
            Category  = 'DisplayName'
            SubKey    = $baseKey
            ValueName = 'FriendlyTypeName'
            Kind      = 'String'
            Value     = $displayName
        })
    }

    $shellNewSpecs = @(
        [pscustomobject]@{ Ext = '.docx'; ProgId = 'Word.Document.12'; File = $docxTemplate },
        [pscustomobject]@{ Ext = '.doc'; ProgId = 'Word.Document.8'; File = (Join-Path $templatesDir 'newfile.doc') },
        [pscustomobject]@{ Ext = '.xlsx'; ProgId = 'Excel.Sheet.12'; File = (Join-Path $templatesDir 'newfile.xlsx') },
        [pscustomobject]@{ Ext = '.xls'; ProgId = 'Excel.Sheet.8'; File = (Join-Path $templatesDir 'newfile.xls') },
        [pscustomobject]@{ Ext = '.pptx'; ProgId = 'PowerPoint.Show.12'; File = (Join-Path $templatesDir 'newfile.pptx') },
        [pscustomobject]@{ Ext = '.ppt'; ProgId = 'PowerPoint.Show.8'; File = (Join-Path $templatesDir 'newfile.ppt') }
    )
    foreach ($spec in $shellNewSpecs) {
        if (-not (Test-Path -LiteralPath $spec.File -PathType Leaf)) {
            $skipped.Add("ShellNew：模板不存在，跳过 $($spec.Ext)（$($spec.File)）")
            continue
        }
        $mods.Add([pscustomobject]@{
            Category  = 'ShellNew'
            SubKey    = 'Software\Classes\' + $spec.Ext + '\' + $spec.ProgId + '\ShellNew'
            ValueName = 'FileName'
            Kind      = 'String'
            Value     = [System.IO.Path]::GetFullPath($spec.File)
        })
    }

    if (Test-AnyShellNew -Hkcu64 $hkcu -Hkcr64 $hkcr -Extension '.rtf') {
        $skipped.Add('ShellNew：.rtf 已存在 ShellNew（例如 HKCR\.rtf\ShellNew\Data），保持不动')
    } else {
        $mods.Add([pscustomobject]@{
            Category  = 'ShellNew'
            SubKey    = 'Software\Classes\.rtf\ShellNew'
            ValueName = 'Data'
            Kind      = 'String'
            Value     = '{\rtf1}'
        })
    }

    if (Test-AnyShellNew -Hkcu64 $hkcu -Hkcr64 $hkcr -Extension '.pdf') {
        $skipped.Add('ShellNew：.pdf 已存在 ShellNew，保持不动')
    } else {
        $pdfTemplate = Join-Path $templatesDir 'newfile.pdf'
        if (Test-Path -LiteralPath $pdfTemplate -PathType Leaf) {
            $mods.Add([pscustomobject]@{
                Category  = 'ShellNew'
                SubKey    = 'Software\Classes\.pdf\ShellNew'
                ValueName = 'FileName'
                Kind      = 'String'
                Value     = [System.IO.Path]::GetFullPath($pdfTemplate)
            })
        } else {
            $mods.Add([pscustomobject]@{
                Category  = 'ShellNew'
                SubKey    = 'Software\Classes\.pdf\ShellNew'
                ValueName = 'NullFile'
                Kind      = 'String'
                Value     = ''
            })
        }
    }

    $cacheSubKey = 'Software\Microsoft\Windows\CurrentVersion\Explorer\Discardable\PostSetup\ShellNew'
    $cacheInfo = Get-RegValueInfo -Hive $hkcu -SubKey $cacheSubKey -ValueName 'Classes'
    if ($cacheInfo.value_existed) {
        $merged = @()
        foreach ($entry in @($cacheInfo.value)) {
            if ($null -eq $entry) { continue }
            $text = [string]$entry
            if ($text -and ($merged -notcontains $text)) { $merged += $text }
        }
        foreach ($ext in @('.docx', '.doc', '.xlsx', '.xls', '.pptx', '.ppt', '.rtf', '.pdf')) {
            if ($merged -notcontains $ext) { $merged += $ext }
        }
        $hasFolder = ($merged -contains 'Folder')
        $newList = @($merged | Where-Object { $_ -ne 'Folder' } | Sort-Object)
        if ($hasFolder) { $newList += 'Folder' }
        $mods.Add([pscustomobject]@{
            Category  = 'ShellNewCache'
            SubKey    = $cacheSubKey
            ValueName = 'Classes'
            Kind      = 'MultiString'
            Value     = [string[]]$newList
        })
    } else {
        $skipped.Add('ShellNewCache：HKCU Discardable\PostSetup\ShellNew\Classes 不存在，交由资源管理器自动重建')
    }

    Write-Host "计划写入 $($mods.Count) 条 HKCU 注册表项。"
    if ($skipped.Count -gt 0) {
        Write-Host "跳过 $($skipped.Count) 条："
        foreach ($note in $skipped) { Write-Host "  - $note" }
    }

    $now = Get-Date
    if (-not [System.IO.Path]::IsPathRooted($BackupDir)) {
        $BackupDir = Join-Path (Get-Location).Path $BackupDir
    }
    $backupDirPath = [System.IO.Path]::GetFullPath($BackupDir)
    $backupFile = Join-Path $backupDirPath ('icons-shellnew-hkcu-backup-' + $now.ToString('yyyyMMdd-HHmmss') + '.json')

    if ($WhatIf) {
        Write-Host ''
        foreach ($mod in $mods) {
            Write-Host ("WhatIf: HKCU\{0} [{1}] = {2}" -f $mod.SubKey, (Format-ValueName $mod.ValueName), (Format-ModValue $mod))
        }
        Write-Host ''
        Write-Host "WhatIf: 备份文件将保存到 $backupFile"
        Write-Host 'WhatIf: 未写入任何注册表项，也未发送 Shell 刷新通知。'
        return
    }

    $uniqueSubKeys = New-Object System.Collections.Generic.List[string]
    foreach ($mod in $mods) {
        if ($uniqueSubKeys -notcontains $mod.SubKey) { $uniqueSubKeys.Add($mod.SubKey) }
    }
    $records = New-Object System.Collections.Generic.List[object]
    foreach ($subKey in $uniqueSubKeys) {
        $keyInfo = Get-RegValueInfo -Hive $hkcu -SubKey $subKey -ValueName '__wps_eye_probe__'
        $missingAncestors = @(Get-MissingAncestors -Hive $hkcu -SubKey $subKey)
        $valueNames = New-Object System.Collections.Generic.List[string]
        foreach ($mod in $mods) {
            if ($mod.SubKey -eq $subKey -and ($valueNames -notcontains $mod.ValueName)) {
                $valueNames.Add($mod.ValueName)
            }
        }
        $values = New-Object System.Collections.Generic.List[object]
        foreach ($valueName in $valueNames) {
            $snap = Get-RegValueInfo -Hive $hkcu -SubKey $subKey -ValueName $valueName
            $values.Add([pscustomobject][ordered]@{
                name    = $valueName
                existed = $snap.value_existed
                kind    = $snap.kind
                value   = $snap.value
            })
        }
        $records.Add([pscustomobject][ordered]@{
            subkey            = $subKey
            key_existed       = $keyInfo.key_existed
            missing_ancestors = $missingAncestors
            values            = $values.ToArray()
        })
    }

    New-Item -ItemType Directory -Force -Path $backupDirPath | Out-Null
    $payload = [pscustomobject][ordered]@{
        kind        = 'icons-shellnew-hkcu'
        created_at  = $now.ToString('yyyy-MM-dd HH:mm:ss')
        wps_office6 = $office6
        templates   = $templatesDir
        total_mods  = $mods.Count
        records     = $records.ToArray()
        skipped     = $skipped.ToArray()
    }
    $json = $payload | ConvertTo-Json -Depth 12
    [System.IO.File]::WriteAllText($backupFile, $json, (New-Object System.Text.UTF8Encoding($false)))
    Write-Host "备份已写入: $backupFile"

    $okByCategory = @{ DefaultIcon = 0; DisplayName = 0; ShellNew = 0; ShellNewCache = 0 }
    $failByCategory = @{ DefaultIcon = 0; DisplayName = 0; ShellNew = 0; ShellNewCache = 0 }
    Write-Host ''
    foreach ($mod in $mods) {
        try {
            $key = $hkcu.CreateSubKey($mod.SubKey)
            try {
                $kind = ConvertTo-RegKind $mod.Kind
                $key.SetValue($mod.ValueName, $mod.Value, $kind)
            } finally {
                $key.Close()
            }
            $snap = Get-RegValueInfo -Hive $hkcu -SubKey $mod.SubKey -ValueName $mod.ValueName
            $matched = $false
            if ($mod.Kind -eq 'MultiString') {
                $actualText = (@($snap.value) -join "`n")
                $expectedText = (@($mod.Value) -join "`n")
                $matched = ($actualText -eq $expectedText)
            } else {
                $matched = (([string]$snap.value) -eq ([string]$mod.Value))
            }
            if ($matched) {
                $okByCategory[$mod.Category] = $okByCategory[$mod.Category] + 1
                Write-Host ("OK   [{0}] HKCU\{1} [{2}] = {3}" -f $mod.Category, $mod.SubKey, (Format-ValueName $mod.ValueName), (Format-ModValue $mod))
            } else {
                $failByCategory[$mod.Category] = $failByCategory[$mod.Category] + 1
                Write-Host ("FAIL [{0}] HKCU\{1} [{2}] readback={3}" -f $mod.Category, $mod.SubKey, (Format-ValueName $mod.ValueName), (Format-ModValue $mod))
            }
        } catch {
            $failByCategory[$mod.Category] = $failByCategory[$mod.Category] + 1
            Write-Host ("FAIL [{0}] HKCU\{1}: {2}" -f $mod.Category, $mod.SubKey, $_.Exception.Message)
        }
    }

    if (-not ('WpsEyeComfortShellRefresh' -as [type])) {
        Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public static class WpsEyeComfortShellRefresh {
    [DllImport("shell32.dll", CharSet = CharSet.Auto)]
    public static extern void SHChangeNotify(int wEventId, int uFlags, IntPtr dwItem1, IntPtr dwItem2);
}
"@
    }
    [WpsEyeComfortShellRefresh]::SHChangeNotify(0x08000000, 0x0000, [IntPtr]::Zero, [IntPtr]::Zero)
    Write-Host '已发送 SHChangeNotify(SHCNE_ASSOCCHANGED, SHCNF_IDLIST)。'
    try {
        Start-Process -FilePath 'ie4uinit.exe' -ArgumentList '-show' -Wait -ErrorAction Stop
        Write-Host '已执行 ie4uinit.exe -show。'
    } catch {
        Write-Host "提示：ie4uinit.exe -show 未执行（$($_.Exception.Message)）。"
    }

    $okTotal = 0
    $failTotal = 0
    foreach ($cat in @('DefaultIcon', 'DisplayName', 'ShellNew', 'ShellNewCache')) {
        $okTotal += $okByCategory[$cat]
        $failTotal += $failByCategory[$cat]
    }
    Write-Host ''
    Write-Host ("完成：成功 {0} / 失败 {1} / 计划 {2} / 跳过 {3}" -f $okTotal, $failTotal, $mods.Count, $skipped.Count)
    Write-Host ("  DefaultIcon {0}/{1}，DisplayName {2}/{3}，ShellNew {4}/{5}，ShellNewCache {6}/{7}" -f `
        $okByCategory['DefaultIcon'], ($okByCategory['DefaultIcon'] + $failByCategory['DefaultIcon']),
        $okByCategory['DisplayName'], ($okByCategory['DisplayName'] + $failByCategory['DisplayName']),
        $okByCategory['ShellNew'], ($okByCategory['ShellNew'] + $failByCategory['ShellNew']),
        $okByCategory['ShellNewCache'], ($okByCategory['ShellNewCache'] + $failByCategory['ShellNewCache']))
    Write-Host "回滚命令：powershell -ExecutionPolicy Bypass -File `"$PSScriptRoot\rollback-shellnew-hkcu.ps1`" -BackupFile `"$backupFile`""
    if ($failTotal -gt 0) { exit 1 }
} finally {
    if ($null -ne $hkcu) { $hkcu.Close() }
    if ($null -ne $hklm) { $hklm.Close() }
    if ($null -ne $hkcr) { $hkcr.Close() }
}
