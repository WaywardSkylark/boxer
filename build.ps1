# SPDX-License-Identifier: GPL-2.0-or-later
param([ValidateSet('build','test')] [string]$Action = 'build')
$ErrorActionPreference = 'Stop'
Push-Location $PSScriptRoot
try {
    New-Item -ItemType Directory -Force -Path build | Out-Null
    Copy-Item (Join-Path (odin root) 'vendor\stb\lib\stb_vorbis.lib') build
    if ($Action -eq 'build') {
        odin build src -o:speed -source-code-locations:filename -out:build/boxer.exe -thread-count:2
        if ($LASTEXITCODE -ne 0) { throw 'Engine build failed' }
    } else {
        $oldAudio = $env:SDL_AUDIO_DRIVER
        $oldLegacy = $env:SDL_AUDIODRIVER
        try {
            $env:SDL_AUDIO_DRIVER = 'dummy'
            $env:SDL_AUDIODRIVER = 'dummy'
            $packages = @(
                'core','protocol','console','files','vm','net','server','render',
                'render/md3','render/script','render/mapscene','world','client',
                'sound','sound/output','sound/vorbis','video','bots','shell','shell/sdl','play','own','own/move','things','walker','machine_sound','bodies','../tools/bodies'
            )
            foreach ($package in $packages) {
                $name = $package.Split('/')[-1]
                odin test "src/$package" -define:ODIN_TEST_FAIL_ON_BAD_MEMORY=true -define:ODIN_TEST_ALWAYS_REPORT_MEMORY=true -define:ODIN_TEST_THREADS=2 -thread-count:2 "-out:build/$name-tests.exe"
                if ($LASTEXITCODE -ne 0) { throw "Tests failed in $package" }
            }
        } finally {
            $env:SDL_AUDIO_DRIVER = $oldAudio
            $env:SDL_AUDIODRIVER = $oldLegacy
        }
    }
} finally {
    Pop-Location
}
