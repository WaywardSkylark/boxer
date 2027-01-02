# Boxer without Quake III

Place the two packages in `base` next to the program. `boxer-base.pk3`
contains menu assets and `boxer-testmaps.pk3` contains the maps. The
client also checks `base` under `fs_basepath`. Without either directory
it selects `baseq3`. Use `+set com_basegame baseq3` or
`+set com_basegame base` to choose explicitly at startup. A mounted
`vm/ui.qvm` supplies its own menu.

Without a UI module, select **Maps** and choose a preview. Use the
mouse, arrow keys or a controller D-pad. Enter or A selects a row.
Escape or B goes back. Settings has pages for video, sound, keys and
mouse, controller and game. Resolution and full screen change with
**Apply changes** and go back unless you keep them. Edge smoothing, glow
and mist change on the next map. **Vertical sync** defaults to **On** to
prevent tearing. Settings are saved, and a saved value overrides the
default. Use
`+set r_swapInterval 0` to start with it off or `+set r_swapInterval 1`
to start with it on. The profile is saved under the active
game directory in the home path. The standalone menu enables controller
input by default. A saved `in_joystick 0` keeps it off.

With neither game module installed, `map test_move` and
`devmap test_move` start a local walk. Move with WASD or the left
stick. Walking uses your bindings and analog stick deflection.
Look with the mouse or right stick. Hold Shift to change
between running and walking. Space or A jumps or swims up. Ctrl or B
crouches or swims down. Escape or Start pauses the walk. The console
accepts `noclip`, `showmove 1` for position, speed and frame time,
`showmove 0`, `map_restart 0` and `disconnect`.
Back on a controller changes between first and third person; the setting is
`cg_thirdPerson`, and `bind v "toggle cg_thirdPerson"` puts it on a key.

In a map made of cells a [walking machine](machines.md) stands near the start. **X** on a controller or **E** gets on it.

A map can have several starts: `info_player_start` with a `targetname`. `+set startplace NAME` before `+devmap` begins there, else at the
map's first. The console says when a map has no start of that name.

A map in cells can have things: crates and barrels to push, and lifts. They run in steps of 1/60 s
after the walk (src/own/things.odin). With none near, the walk is the same to the bit.

F5 or left on the d-pad saves the moment, F9 or right goes back to it, as often as you like
(`savemoment` and `gotomoment` in the console). You, what you look at and all things are as they were, and the same input
gives the same result. The moment is gone when you leave the map. More than 128 m away from it going back can be refused,
because its ground is no longer loaded. Things over 512 m away lie at rest where they were.

As in Quake III, you can start with a circle jump and gain speed in the air by strafe jumping.

## Movement boundary

The client owns the map, view, menu and clock. `own/move.advance`
takes the preceding state, a timed command and a caller-owned collision
interface. It returns the next state without consulting a window, file,
server, clock or global player. Inline brushes use fixed transforms.
There are no moving doors, bots, pickups or other players.
[Blast Hall](playing.md#blast-hall) adds a rocket launcher and a grab tool.

A future server needs a validated spawn and authoritative clock for
each player. It must order and bound command intervals, pass the same
collision mask and transforms to the trace and point-contents callbacks,
and publish a state with the last processed command number. Prediction
can replay newer commands from that state. Include crouch, the jump latch,
landing and water-jump timers, position and velocity. Moving solids
would need consistent per-tick transforms on both sides. Permission for
noclip belongs to the server.
