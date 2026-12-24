# ioquake3 reference build

## Scope and prerequisites

Linux x86-64, ioquake3 commit `2d3151f65e23f5959020ba030d68db546b6729f5`.
This is the upstream C engine. The build uses GCC 16.2.1 (20261122) as
`cc`, CMake 4.5.1, GNU Make 4.4.1, Git 2.56.1 and system SDL2 2.32.74.
Use a C99 toolchain, CMake 3.25 or newer, Make and SDL2 development
files. Only the C compiler is required. The server check also uses GNU
`timeout` and an existing Quake III Arena installation with
`baseq3/pak0.pk3` through `pak8.pk3`.

## Fetch

Run from a clean project root. The upstream tree, build and runtime home
are separate ignored directories. Leave the reference sources untouched.

```sh
rev=2d3151f65e23f5959020ba030d68db546b6729f5
git init -q reference
git -C reference fetch --depth=1 "${IOQ3_SOURCE:-https://github.com/ioquake/ioq3.git}" "$rev"
git -C reference checkout -q --detach FETCH_HEAD
test "$(git -C reference rev-parse HEAD)" = "$rev"
```

## Compile

Run the following as one shell command. Release builds both binaries
and a dynamically loaded OpenGL 1 renderer. Native game libraries and
replacement game bytecode are disabled so the installed game supplies
its QVM. The build excludes GL2, Ogg Vorbis, Opus, voice and HTTP.

```sh
cmake -S reference -B build -G "Unix Makefiles" -DCMAKE_BUILD_TYPE=Release -DBUILD_CLIENT=ON -DBUILD_SERVER=ON -DBUILD_RENDERER_GL1=ON -DBUILD_RENDERER_GL2=OFF -DBUILD_GAME_LIBRARIES=OFF -DBUILD_GAME_QVMS=OFF -DUSE_CODEC_VORBIS=OFF -DUSE_CODEC_OPUS=OFF -DUSE_VOIP=OFF -DUSE_HTTP=OFF && cmake --build build --parallel 2
```

Expect `build/Release/ioquake3`, `build/Release/ioq3ded` and
`build/Release/renderer_opengl1.so`.

## Headless smoke check

Set `Q3_ROOT` to the absolute directory containing `baseq3`. No game
files are copied. Disable networking and bots for the check. The local
home receives any generated settings. Run from the same root.

```sh
: "${Q3_ROOT:?Set Q3_ROOT to the game installation directory}"
mkdir -p home
HOME="$PWD/home" timeout 45s ./build/Release/ioq3ded +set fs_basepath "$Q3_ROOT" +set fs_homepath "$PWD/home" +set net_enabled 0 +set dedicated 1 +set bot_enable 0 +map q3dm1 +status +quit
```

## Observed results

The Release build produced all three targets. GCC emitted
`-Wstringop-overflow` warnings in the upstream bot library during link-time
optimization. They did not prevent linking. The server identified itself
as ioq3 1.36_g2d3151f, protocol 71. It loaded the installed qagame QVM,
initialized the game, reported `map: q3dm1` on status and shut down with
exit code 0. Missing optional server configuration and autoexec files
are expected in an empty home. No client window was opened.

## Clean repeat

From a committed project root, create a fresh working copy of just the
tracked files and use the existing reference as a local Git source.
The destination must be new. The second checkout and build share no
build directory or runtime home with the first.

```sh
export IOQ3_SOURCE="$PWD/reference"
mkdir recheck
git archive HEAD | tar -x -C recheck
cd recheck
```

Repeat Fetch, Compile and Headless smoke check there. To fetch directly
from upstream instead, unset `IOQ3_SOURCE` before Fetch.

The clean repeat passed on Linux x86-64. It fetched the pinned commit
from the original local checkout and built all three targets again.
Both builds used a two-job limit and each emitted four warnings in
`code/botlib/l_memory.c` at lines 373 and 415. Both server checks
loaded q3dm1 and exited normally. Both source checkouts stayed clean.
The public fetch URL, interactive client and Windows build were not tested.
