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
