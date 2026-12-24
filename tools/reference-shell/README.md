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
