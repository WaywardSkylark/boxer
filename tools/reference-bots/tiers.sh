#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
set -eu
home=$(mktemp -d)
trap 'rm -rf "$home"' EXIT
root=$1
shift
build/finish/tiers "$root" "$home" "$@"
