param(
    [string]$Zig = 'zig',
    [ValidateSet('auto', 'msvc', 'zig')][string]$Compiler = 'auto'
)
$ErrorActionPreference = 'Stop'
$taskNativeRoot = (Resolve-Path -LiteralPath $PSScriptRoot).Path
$taskProjectRoot = Split-Path -Parent $taskNativeRoot
$taskOutput = Join-Path $taskNativeRoot 'v3'
New-Item -ItemType Directory -Force -Path $taskOutput | Out-Null

$vcvars = @(
    'D:\Program Files\Microsoft Visual Studio\2022\BuildTools\VC\Auxiliary\Build\vcvarsall.bat',
    'C:\Program Files (x86)\Microsoft Visual Studio\18\BuildTools\VC\Auxiliary\Build\vcvarsall.bat',
    'C:\Program Files (x86)\Microsoft Visual Studio\2022\BuildTools\VC\Auxiliary\Build\vcvarsall.bat',
    'C:\Program Files\Microsoft Visual Studio\2022\Community\VC\Auxiliary\Build\vcvarsall.bat'
) | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1

if (-not $vcvars) { throw 'MSVC vcvarsall.bat not found.' }
$objDir = Join-Path $taskOutput 'obj-x64'
New-Item -ItemType Directory -Force -Path $objDir | Out-Null
$cmd = "`"$vcvars`" x64 && cl /nologo /LD /O2 /MT /EHs-c- /GR- " +
       "/Fe:`"$taskOutput\WpsNativeEyeV3.dll`" /Fo:`"$objDir\\`" " +
       "`"$taskNativeRoot\v3-src\agent.cpp`" " +
       "`"$taskNativeRoot\vendor\minhook\src\buffer.c`" " +
       "`"$taskNativeRoot\vendor\minhook\src\hook.c`" " +
       "`"$taskNativeRoot\vendor\minhook\src\trampoline.c`" " +
       "`"$taskNativeRoot\vendor\minhook\src\hde\hde64.c`" user32.lib gdi32.lib"
cmd /c $cmd
if ($LASTEXITCODE -ne 0) { throw 'Native component MSVC x64 compilation failed.' }
Remove-Item -ErrorAction SilentlyContinue "$taskOutput\WpsNativeEyeV3.exp","$taskOutput\WpsNativeEyeV3.lib"

python "$taskProjectRoot\build_native_manifest.py"
if ($LASTEXITCODE -ne 0) { throw 'Native manifest generation failed.' }
