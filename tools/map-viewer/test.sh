#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
mkdir -p tools/map-viewer/build
odin test src/render/md3 -thread-count:2 -define:ODIN_TEST_THREADS=2 -define:ODIN_TEST_FAIL_ON_BAD_MEMORY=true -define:ODIN_TEST_ALWAYS_REPORT_MEMORY=true -out:tools/map-viewer/build/md3-tests
odin test src/render/script -thread-count:2 -define:ODIN_TEST_THREADS=2 -define:ODIN_TEST_FAIL_ON_BAD_MEMORY=true -define:ODIN_TEST_ALWAYS_REPORT_MEMORY=true -out:tools/map-viewer/build/script-tests
odin test src/render/mapscene -thread-count:2 -define:ODIN_TEST_THREADS=2 -define:ODIN_TEST_FAIL_ON_BAD_MEMORY=true -define:ODIN_TEST_ALWAYS_REPORT_MEMORY=true -out:tools/map-viewer/build/map-tests
