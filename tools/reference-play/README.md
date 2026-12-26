# Client program comparison

From the repository root, with an unmodified ioquake3 source directory and an installed game directory containing baseq3:

```sh
odin build tools/reference-play -thread-count:2 -o:speed -out:build/play-test
sh tools/reference-play/check.sh "$REFERENCE" "$GAME"
```

The test opens a temporary home, runs the menu and local q3dm1 with a recording renderer, moves forward, restarts the level during 300 active frames, plays the recording through the end marker and quits. The tracking allocator panics on invalid frees and the test fails on outstanding allocations. The fixture uses 16 ms frames and 50 ms timedemo steps.

The harness checks that the first snapshot runs and clears `activeAction`,
that the demo file contains data before `stoprecord` and that a failed
writer stops a second recording while the player stays in the match.
It forces the writer's error state through the queue limit, without
filling a disk. It freezes normal playback with `cl_freezeDemo`, then
checks that timed playback reaches the end and prints its timing summary.
The summary includes elapsed time, frames per second and frame time
minimum, average, maximum and standard deviation in milliseconds.

Each sequenced datagram through frame 300 gets two records, the client state and the bytes. The harness supplies C with the observed server IDs, feed, acknowledgments, command ring, reliable strings, qport, snapshot flags and message numbers. C runs CL_FirstSnapshot for the active transition and CL_WritePacket with its own outgoing history and network channel. The connected and primed transitions are inferred from the first packet and gamestate message number. This checks serialization and state at send time. It excludes the connectionless handshake and teardown and does not independently measure real-time input or server scheduling. The state file is a local, native-layout test fixture for this run only.

## Frame order

The host waits for com_maxfps, pumps input and packets, executes commands, scales elapsed time, steps the server, pumps events and executes commands again. Loopback drains client-bound messages before server-bound messages in each pass. The client advances realtime, queues changed userinfo, checks timeout before sending movement, retries pending connections, sets snapshot time and draws. Unlike C, the server has a separate console, filesystem and hunk. Map commands copy server settings into it. This lets the UI survive a server hunk reset. Client teardown releases the game module before restoring the UI mark and clears the hunk after UI shutdown. UDP polling is bounded per pass. The connection parser identifies an active snapshot at receive time and the client clock adopts it after sending the frame's command. The missing-media test injects a Need_CD error and checks for the stock dialog on the next frame.

Pass a third argument `scene` to check.sh to send the same module calls through the CPU renderer, including late resource registration and video slots. Neither variant creates a window or a graphics device. Both use SDL's dummy audio output, require submitted audio, restart sound and play the installed logo through the video decoder.

## Window and dedicated modes

```sh
odin build src -thread-count:2 -o:speed -out:build/iodinquake3
build/iodinquake3 +set fs_basepath "$GAME" +set fs_homepath "$TEST_HOME" +set r_validation 1
build/iodinquake3 +set fs_basepath "$GAME" +set fs_homepath "$TEST_HOME" +set r_validation 1 +map q3dm1
build/iodinquake3 +set dedicated 1 +set fs_basepath "$GAME" +set net_port 0 +set g_log "" +map q3dm1
```

Use a fresh writable directory for TEST_HOME. Without an override, the client uses its own iodinquake3 directory under the per-user local data directory on Linux or APPDATA on Windows. It writes q3config.cfg on changes to archived variables or key bindings. The browser uses the native servercache.dat layout for IPv4 global and favourite entries. The browser requests the master list on globalservers. The default IPv4 socket also carries LAN broadcasts, ping and status requests.

The client restarts the renderer on level registration, including transitions to the menu. The window survives, with resize events coalesced before restarting so the modules receive updated dimensions. Loading is synchronous. The console slides at scr_conspeed after the cinematic update and uses the fixed-width character atlas. The mixer uses installed WAV assets and PCM from RoQ files. Cinematic frames are uploaded by slot, with wall video names supplied by the scene.

## UDP reference server

```sh
python3 tools/reference-play/remote.py "$GAME" "$IOQ3DED"
```

The optional check starts the reference dedicated server on 127.0.0.1 and uses temporary homes. It checks the favourite cache on disk, info and status replies, archived settings, two pure client sessions with vid_restart, disconnect and reconnect, and recovery to the menu after a missing demo. Dual-protocol servers can advertise 68 in the browser while accepting protocol 71 connections. The test never queries a public master.

## Interactive checks

Set GAME to the directory containing baseq3. Keep the same TEST_HOME for each launch to check repeated startup, saved bindings and demo playback. In Bash:

```sh
TEST_HOME=$(mktemp -d)
client=(build/iodinquake3 +set fs_basepath "$GAME" +set fs_homepath "$TEST_HOME" +set net_port 0)
"${client[@]}" +set r_fullscreen 0 +map q3dm1
"${client[@]}" +set r_fullscreen 1 +map q3dm1
"${client[@]}" +cinematic intro.RoQ
"${client[@]}" +set in_joystick 1 +set in_joystickUseAnalog 1 +map q3dm1
```

Run `modelist` for the built-in sizes. Test `+set r_fullscreen 0 +set r_mode 4` for 800x600, or `+set r_mode -1 +set r_customwidth 1200 +set r_customheight 800 +set r_customPixelAspect 1.5` for a custom mode with a 1.0 window aspect. The default `r_mode -2` uses desktop dimensions. Change modes from Video Options, apply, then drag the window and check that the new size survives the deferred restart.

The stock Graphics menu has no label for desktop or custom sizes. Its Video Mode field stays blank for those modes. Click to cycle from 320x240 or use the left arrow to start at the other end of the list. Accepting unrelated changes keeps the current size. Run `sh tools/reference-play/modes.sh "$GAME"` to exercise the installed menu and check the saved mode for desktop, custom, explicit 640x480 and all four presets.

Use Alt+Enter twice to switch between fullscreen and windowed mode. A held Enter should switch only once. With `in_nograb 1`, fullscreen is disabled. Check the loading screen against the whole window, including when the desktop supplies a different size at startup.

For speakers, leave the SDL audio driver unset and enter `play sound/weapons/machinegun/machgf1b.wav` in the game console. On a live map, use `record walk`, move for several seconds, then `stoprecord`. Play the recording with `demo walk` or launch again with `"${client[@]}" +demo walk`.

For a mapped SDL gamepad, enter these bindings in the game console:

```text
bind PAD0_A +moveup
bind PAD0_RIGHTTRIGGER +attack
bind PAD0_LEFTSTICK_UP +forward
bind PAD0_LEFTSTICK_DOWN +back
bind PAD0_LEFTSTICK_LEFT +moveleft
bind PAD0_LEFTSTICK_RIGHT +moveright
bind PAD0_RIGHTSTICK_LEFT +left
bind PAD0_RIGHTSTICK_RIGHT +right
bind PAD0_RIGHTSTICK_UP +lookup
bind PAD0_RIGHTSTICK_DOWN +lookdown
```

Use `in_availableJoysticks` to list gamepads. Set `in_joystickNo` to the zero-based index and run `in_restart` to change devices. Set `in_joystickUseAnalog 0` for digital directions. The default dead zone is `joy_threshold 0.15`.

For a browser join, start a loopback server in a separate terminal, then launch the client with a favourite:

```sh
build/iodinquake3 +set dedicated 1 +set fs_basepath "$GAME" +set net_ip 127.0.0.1 +set net_port 27961 +set g_log "" +map q3dm1
"${client[@]}" +set server1 127.0.0.1:27961 +set ui_browserShowEmpty 1 +set ui_browserMaster 7
```

Choose Multiplayer, select Favorites, refresh, select the local server and join.

## Protected settings in the stock menus

Run `build/play-test "$GAME" "$home" "$home/trace" options` with a fresh temporary home. It clicks Automatic Downloading in the stock Game Options menu and checks the saved value, then chooses Defaults. The stock keys and settings must return while protected settings keep the player's choice.

## Startup playback

Run `sh tools/reference-play/startup.sh "$GAME"` with the same test binary. It uses a single temporary home. The explicit intro must reach the renderer on the first frame and leave the first-run flag untouched. A launch with only settings plays the logo, chains the intro via nextmap and archives com_introplayed. The next launch plays just the logo. A non-video startup command suppresses both. The check decodes the logo to completion and skips the longer intro after verifying its first draw.

Run `build/play-test "$GAME" "$home" "$home/trace" bots` with a fresh temporary home. The headless test clicks Add Bots and Go in the stock in-game UI, adds a second bot by console, clicks Skirmish, Next and Fight from level selection, then runs spmap. Each path must produce active server bot slots.

The startup check keeps a pending resize from the logo through the first intro draw. Both movies must advance and cover the live viewport. The UI sets ui_cdkeychecked when it opens the prompt. An early menu activation followed by vid_restart could therefore dismiss the prompt on the old startup path. The host reads the first 16 bytes of a loose q3key under baseq3 or the unique mod directory, checking home before the installation. Valid UI entries are saved immediately in the home directory. Tests shadow installed keys with empty fixtures and exercise storage using synthetic data.

Each configuration file executes separately. Both `+safe` and `+cvar_restart` skip the saved settings and autoexec on initial startup. They disable automatic profile writes for the session. The startup test compares each saved profile byte for byte after shutdown. Explicit `writeconfig` still works. The check changes games with game_restart, writes a named .cfg, rejects another extension and returns through the original UI's fs_game and vid_restart sequence.

Separate temporary profiles select sound on and off before the first
device open. The dummy driver check exercises the mute policy and focus
across a sound restart. Both `s_muteWhenUnfocused` and
`s_muteWhenMinimized` default to zero. Actual window events and audible
output require an interactive check.

An independent 2048-byte qkey lives at the root of the client home. The remote test checks cl_guid with the server address prefix and with cl_guidServerUniq disabled. com_protocol defaults to 71 and com_legacyprotocol to 68. The latter controls the compatibility value exposed to mods and browser filtering. Set it to zero to expose the modern protocol alone. These settings do not implement the older network packet format.

## Single-player campaign

Run `sh tools/reference-play/campaign.sh "$GAME"` with the same binary. The script creates a fresh home and opens the stock level selection menu with `+levelselect`. Mouse clicks select Fight, skill 1, Fight and the postgame Next button. Training, the six four-map tiers and the final duel run in sequence. The test checks for UI draw calls while the snapshot contains the podium model and player entities, then checks each new first-place rank and the cumulative Perfect award count. At tier boundaries it checks the unlocked movie name and first decoded frame, skips the rest of the movie and continues through the newly opened level selection menu. A second process checks the saved scores, awards and video unlocks.

Every match uses a one-minute timelimit and no fraglimit after the game loads its arena defaults. The test sets sv_fps to 5, pauses bot AI, disables forced respawns and sends the normal kill command once per bot after its delayed spawn. The game calculates the results and the UI updates the progress variables. This tests progression and persistence. It does not measure bot difficulty or verify rendered pixels.

## Client commands

Use `s_info` for the output state and mix rate, `s_list` for loaded effects
and `s_stop` to silence current playback. Use `condump logs/session` to
save visible text and scrollback as `logs/session.txt` under the current
game in the home directory. Only relative text file names are accepted.

Use `clientinfo`, `configstrings`, `showip`, `fs_openedList` and `fs_referencedList` to inspect the client. The userinfo display omits passwords, keys and the GUID. `model` sets both body and head. Tab completes player names after `sayto` and commands and variables after `rcon`. The rcon test uses a synthetic credential on loopback and checks that a quoted argument reaches the server parser intact. The original rcon protocol sends its password in cleartext.

See [version 1 scope](../../docs/scope.md) for remaining differences in startup, recording, downloads and voice support.

## Door visibility and restarts

Run `sh tools/reference-play/doors.sh "$GAME"` with the headless test binary.
The harness positions a player on q3dm8. The installed game module operates
the two doors, and the installed client module submits the world to the CPU
renderer. Neither door state nor the area mask is injected.

At each door the test checks the server's reference count, the snapshot and
scene masks, and the draw lists for triangles linked only to area 1. The
player steps back into area 3 and holds still through closure so that a
cached visibility cluster cannot hide a stale area mask. A fast restart
while a door is open must leave no portal references from the old entities.
Replaying the recording must show the same four visibility transitions.
The test needs the stock game files and a fresh temporary home. It opens
no window and checks scene submission before GPU rasterization.

## Package transfer

`downloads.py GAME SERVER CLIENT MODE` uses a generated PK3, isolated home
directories and loopback sockets. Build the dedicated executable from
`src` and the headless client from `tools/reference-play`. Use `udp` to
transfer, compare the installed bytes and join a pure match. Use `cancel`
to press Escape during the transfer or `http` to follow a local redirect.
Use `version` for two versions of the same package and `https` or `invalid`
for UDP fallback when a mirror cannot be used.
The UDP test can use ioq3ded as SERVER. Use `reference` with ioquake3 as
CLIENT to test reception by that engine with offscreen software rendering.

Run `python3 tools/reference-play/legacy.py GAME SERVER CLIENT REF_BIN`
with the same game path and Odin executables as the download test. REF_BIN
contains ioq3ded and ioquake3. Each client joins the other engine's
protocol 68 server, records a demo and checks playback through the Odin
client. The reference client uses offscreen software rendering.

## Team Arena skirmish

Use an installation containing both `baseq3` and `missionpack`. After
building the game and the runner, run the following in a fresh profile.

```sh
home=$(mktemp -d)
trap 'rm -rf "$home"' EXIT
build/play-test "$GAME" "$home" "$home/trace" mission
```

The stock menu plays its preview movie and starts the first CTF skirmish.
The test checks that the local player joins red before warmup ends. It sets
a one-capture limit and a one-minute time limit, then lets the bots play,
including overtime. It checks the intermission camera, server shutdown,
the UI key catcher and the elapsed time on the result page. It runs without
a graphics device and does not compare pixels.

## Developer commands

For the developer tools, run `build/play-test GAME HOME TRACE developer`
with a fresh test home. This headless q3dm1 run uses the stock VM modules
and CPU renderer scene. It checks the loaded asset lists, profiling and
memory reports, filesystem lookup, channel traffic, timings and trace
counts. The log commands append to HOME/baseq3/qconsole.log.

## Local host settings

Run `sh tools/reference-play/host.sh "$GAME" "$IOQUAKE3"` with a built
`build/play-test` and a reference client supporting offscreen SDL. It compares
q3dm1 console output with cheats off and on, including the default, latched
and protected values. The Odin run also checks command-line settings, a
mod variable, completion, set/reset/toggle/vstr, a server-side change across
a map load, and the saved q3config.cfg.
