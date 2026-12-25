#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Build a release and write build/iodinquake3-VERSION-linux-x86_64.tar.gz
set -eu
cd "$(dirname "$0")/.."
version=$(sed -n 's/^VERSION :: "\([^"]*\)".*/\1/p' src/core/version.odin)
[ -n "$version" ]
name=iodinquake3-$version-linux-x86_64
./build.sh
stage=build/package
rm -rf "$stage"
mkdir -p "$stage/$name"
cp build/iodinquake3 README.md LICENSE NOTICE.md "$stage/$name/"
cp -R docs "$stage/$name/"
tar --owner=0 --group=0 --numeric-owner -C "$stage" -czf "build/$name.tar.gz" "$name"
rm -rf "$stage"
echo "wrote build/$name.tar.gz"
