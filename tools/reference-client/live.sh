#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
set -eu
mkdir -p build/client
odin build tools/reference-client/live -thread-count:2 -out:build/client/live
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
HOME="$tmp" build/Release/ioq3ded +set fs_basepath "$1" +set fs_homepath "$tmp" \
  +set net_ip 127.0.0.1 +set net_port 28971 +set net_enabled 1 +set dedicated 1 \
  +set sv_pure 1 +set bot_enable 0 +map q3dm1 >"$tmp/server.log" 2>&1 </dev/null &
pid=$!
trap 'kill "$pid" 2>/dev/null || true; wait "$pid" || true; rm -rf "$tmp"' EXIT
sleep 2
kill -0 "$pid"
root=$1
shift
build/client/live "$root" "$tmp" "$@"
