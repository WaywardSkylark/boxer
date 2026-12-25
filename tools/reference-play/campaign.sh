#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
set -eu
home=$(mktemp -d)
trap 'rm -rf "$home"' EXIT
runner=${2:-build/play-test}
"$runner" "$1" "$home" "$home/trace" campaign
"$runner" "$1" "$home" "$home/trace" campaign resume
