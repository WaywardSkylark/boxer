# SPDX-License-Identifier: GPL-2.0-or-later
# Build a release and write build\iodinquake3-VERSION-windows-x64.zip.
# SDL is the folder with the matching x64 SDL3.dll. tools\build-opus.ps1 makes
# build\opus.dll.
param([Parameter(Mandatory)] [string]$SDL)
$ErrorActionPreference = 'Stop'
Push-Location (Split-Path -Parent $PSScriptRoot)
try {
    if (!(Test-Path build\opus.dll)) { throw 'build\opus.dll is missing. Run tools\build-opus.ps1 first.' }
    $found = Select-String -LiteralPath 'src\core\version.odin' -Pattern '^VERSION :: "([^"]+)"'
    if (!$found) { throw 'VERSION was not found' }
    $name = "iodinquake3-$($found.Matches[0].Groups[1].Value)-windows-x64"
    & .\build.ps1
    $stage = "build\package\$name"
    if (Test-Path build\package) { Remove-Item build\package -Recurse -Force }
    New-Item -ItemType Directory -Force -Path $stage | Out-Null
    Copy-Item build\iodinquake3.exe, (Join-Path $SDL 'SDL3.dll'), build\opus.dll, README.md, LICENSE, NOTICE.md $stage
    Copy-Item docs $stage -Recurse
    # Windows PowerShell's own archive command writes \ into entry names.
    & "$env:SystemRoot\System32\tar.exe" -a -c -f "build\$name.zip" -C build\package $name
    if ($LASTEXITCODE -ne 0) { throw 'Packing failed' }
    Remove-Item build\package -Recurse -Force
    "wrote build\$name.zip"
} finally {
    Pop-Location
}
