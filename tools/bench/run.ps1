# SPDX-License-Identifier: GPL-2.0-or-later
$ErrorActionPreference = 'Stop'
if (Get-Command py -ErrorAction SilentlyContinue) {
    py -3 "$PSScriptRoot/bench.py" @args
} else {
    python "$PSScriptRoot/bench.py" @args
}
exit $LASTEXITCODE
