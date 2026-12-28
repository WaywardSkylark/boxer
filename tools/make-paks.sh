#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Makes base/boxer-base.pk3 and base/boxer-testmaps.pk3 from assets/. Linux.
#   ODINRAY=/path/to/odinray tools/make-paks.sh
# OdinRay needs its level compilers in tools/bin beside it (its tools/get-tools.sh).
set -eu
cd "$(dirname "$0")/.."
: "${ODINRAY:?Set ODINRAY to the odinray program}"
odinray=$(realpath "$ODINRAY")
q3map2=$(dirname "$odinray")/tools/bin/q3map2
[ -x "$q3map2" ] || { echo "make-paks: no $q3map2 (run OdinRay's tools/get-tools.sh)" >&2; exit 1; }

# The same files give the same bytes: sorted names, no dates.
pack() {
    python3 -I - "$1" "$2" <<'END'
import os, sys, zipfile
target, folder = sys.argv[1:]
names = sorted(os.path.relpath(os.path.join(at, name), folder) for at, _, files in os.walk(folder) for name in files)
with zipfile.ZipFile(target, "w", zipfile.ZIP_DEFLATED) as pack:
    for name in names:
        with open(os.path.join(folder, name), "rb") as file:
            pack.writestr(zipfile.ZipInfo(name), file.read(), zipfile.ZIP_DEFLATED)
END
}

out=$PWD/build/assets
rm -rf build/assets
mkdir -p "$out/base" "$out/maps/maps" "$out/scenes" "$out/game/baseq3" "$out/tools/bin" "$out/home" base
odin build assets/make -thread-count:2 -out:build/make-assets
build/make-assets files "$out/base" "$out/maps"
cp -R assets/base/. "$out/base"
cp -R assets/testmaps/. "$out/maps"
cp -R assets/bodies "$out/maps/"
odin build tools/valley -thread-count:2 -out:build/valley-models
build/valley-models models "$out/maps"

# OdinRay names a game's own textures instead of copying them into each level: our textures are that game.
pack "$out/game/baseq3/textures.pk3" "$out/maps"
# It takes the compilers from the folder it runs in first. On more threads q3map2 gives another file each time.
printf '#!/bin/sh\nexec "%s" -threads 1 "$@"\n' "$q3map2" >"$out/tools/bin/q3map2"
chmod +x "$out/tools/bin/q3map2"
# A home of its own, so that no installed game's folder is used.
export HOME="$out/home" XDG_CONFIG_HOME="$out/home" XDG_DATA_HOME="$out/home" XDG_CACHE_HOME="$out/home"
cd "$out"
for scene in ../../assets/maps/*.odinray; do
    name=$(basename "$scene" .odinray)
    sed -e 's#picture "../../build/assets/maps/#picture "data:image/x-game;q3,#' \
        -e 's#"../../build/assets/maps/#"../maps/#' "$scene" >"scenes/$name.odinray"
    mkdir -p "levels/$name"
    "$odinray" "scenes/$name.odinray" --game-dir game --level q3 "levels/$name/$name.bsp" --bake
    ../make-assets undate "levels/$name/$name.bsp"
    cp "levels/$name/$name.bsp" maps/maps/
    for part in textures scripts env; do cp -R "levels/$name/$part" maps/; done
    "$odinray" "$scene" --shot "$name.png" --trace --size 512x384
    ../make-assets levelshot "$name.png" "maps/levelshots/$name.tga"
done
cd ../..
build/make-assets check "$out/base" "$out/maps"
rm -f base/boxer-base.pk3 base/boxer-testmaps.pk3
pack base/boxer-base.pk3 "$out/base"
pack base/boxer-testmaps.pk3 "$out/maps"
