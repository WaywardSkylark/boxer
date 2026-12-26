# SPDX-License-Identifier: GPL-2.0-or-later
# Build build\opus.dll from the Opus source of the pinned reference with the
# Visual Studio C compiler. Voice chat loads it from beside the program.
param([string]$Source = 'reference\code\thirdparty\opus-1.5.2')
$ErrorActionPreference = 'Stop'
Push-Location (Split-Path -Parent $PSScriptRoot)
try {
    $opus = (Resolve-Path -LiteralPath $Source).ProviderPath
    $where = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
    $vs = & $where -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
    if (!$vs) { throw 'The Visual Studio C++ build tools were not found' }
    New-Item -ItemType Directory -Force -Path build\opus | Out-Null
    $files = Get-ChildItem -LiteralPath $opus -Recurse -Filter *.c | ForEach-Object { '"' + $_.FullName.Replace('\', '/') + '"' }
    $includes = 'include', 'celt', 'silk', 'silk\float', 'src' | ForEach-Object { '/I"' + "$opus\$_".Replace('\', '/') + '"' }
    @('/nologo /O2 /MT /W0 /LD /MP2 /DOPUS_BUILD /DDLL_EXPORT /DUSE_ALLOCA /DFLOATING_POINT /DFLOAT_APPROX /DHAVE_LRINTF /DHAVE_LRINT /D_CRT_SECURE_NO_WARNINGS') + $includes + $files |
        Set-Content -Encoding Ascii build\opus\files.rsp
    & cmd.exe /c "`"$vs\VC\Auxiliary\Build\vcvars64.bat`" >nul && cl.exe @build\opus\files.rsp /Fobuild\opus\ /Febuild\opus.dll /link /IMPLIB:build\opus\opus.lib" | Out-Null
    if ($LASTEXITCODE -ne 0) { throw 'Opus did not build' }
    'wrote build\opus.dll'
} finally {
    Pop-Location
}
