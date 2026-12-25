# Client shell

Run `sh tools/reference-shell/input.sh path/to/ioquake3` from the repository
root. The reference uses cl_keys.c for names and cl_input.c for button
transitions and command creation. The Odin driver feeds corresponding key
events through the binding and command queues. The scripts compare every
key name and reverse lookup, then all fields of 1,024 commands, with cmp
and diff. Inputs include overlapping keys, taps between frames, long
frames, movement modifiers, both acceleration styles, filtering, inverted
pitch, zoom, joystick axes and pitch limits. No display or game files are
needed.

Allocate a zeroed Shell at a stable address. Call init, submit events,
execute the console buffer, then call create_command with the input clock,
scaled frame duration and server time in milliseconds. The SDL3 adapter
in src/shell/sdl is optional. The caller owns the string returned by config
and calls destroy on shutdown.

The console stores 32,768 character and colour pairs. Pass a column count
to console_width and set realtime before printing. Draw from screen.display
backwards with line, or request the visible row numbers with notifications.
The row slices borrow console memory. Submit printable bytes and editing
controls through char_event. The console and chat fields share overstrike
mode. A connected client receives chat through its reliable queue.

After the client parses a gamestate, call system_info with the connection.
For a CS_SYSTEMINFO replacement pass false for restart. Demo playback only
updates the server ID. On a game change the shell mounts baseq3 and the
requested game from the original roots. Game names must pass both the
single-directory check and the file layer's portable path checks. Release
borrowed files before changing games or disconnecting. Call restore_settings
before destroying the connection's file system. This restores the original
mounts and fs_game, clears pure restrictions and enables local cheats.

Run `odin test src/shell` for editing, wrap and colour handling, input,
server cvar permissions, pure mode and game changes.

## Client game and UI

The module host needs a stable Modules address and an engine with a hunk.
Set Shell.connection and call attach with the same filesystem as the
connection. Start the UI with start_ui. Run system_info and start_cgame
after the gamestate. Call received_snapshot at receipt with the measured
ping, then draw_frame with server time and realtime. A frame may use older
snapshots. The initial command sequence is the last command executed by
the game, which can differ from the last one received.

Call stop_module before restoring a hunk mark, or shutdown for both VMs
before destroying the shell. Guest strings, vertex arrays and scene
records are valid only during the callback. The renderer uses api.Calls.
The host supplies sound, cinematic and update-screen callbacks, the
clipboard reader for Ctrl+V and Shift+Insert, product-key access, and
network and cache operations for the server browser. No callback needs to
translate a guest address. Server entries own their name and info strings.
The script parser uses the shared bot preprocessor with a virtual file
reader. Each module has separate script and open file handles.

### Replaying a reference demo

Use a Linux Makefiles CMake build of ioquake3 with its objects, Release
client, opengl1 renderer and an installed baseq3. The first two commands
prepare the instrumented executable and the Odin recorder.

```sh
python3 tools/reference-shell/link.py "$source" "$build"
odin build tools/reference-shell/play -thread-count:2 -out:build/shell-play
sh tools/reference-shell/record.sh "$game_root" "$build"
```

The script records a short q3dm1 demo offscreen with a temporary home.
It replays the demo in the C client, recording the UI and cgame entry
points, clocks, message sequence and key catcher. The Odin driver advances
the same demo to each recorded message number. The comparison supplies
recorded milliseconds to the modules. Live UI and cgame calls read a
monotonic clock, including between frames. Both use the installed
bytecode, a 640 by 480 virtual display, handle 1 for registrations and
empty model bounds, tags, fonts and fragment results. Neither recorder
plays audio. The C client still needs offscreen OpenGL to start.

The first comparison checks the order of all media calls, asset names,
stretch-picture arguments and local sounds. The second compares scene
entities, refdefs, colour changes, tag requests, model bounds requests,
mark polygons, sound positions, listener axes and track names. Each word
is printed as hexadecimal bits. Both use cmp with diff on failure. The
reference run produced 3,212 matching records in each stream across 18
game frames, UI loading and shutdown. Counts vary with the recording.

This exercises the VM interfaces with fixed renderer results. It does
not compare pixels, audio samples, host clipboard contents, network
queries, credentials or the live packet clock. Console command entry
points need the interactive command buffer and are skipped during replay.
