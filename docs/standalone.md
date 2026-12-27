# Standalone play

Place the two packages in `base` next to the program. `boxer-base.pk3`
contains menu assets and `boxer-testmaps.pk3` contains the maps. The
client also checks `base` under `fs_basepath`. Without either directory
it selects `baseq3`. Use `+set com_basegame baseq3` or
`+set com_basegame base` to choose explicitly at startup. A mounted
`vm/ui.qvm` supplies its own menu.

Without a UI module, select **Maps** and choose a preview. Use the
mouse, arrow keys or a controller D-pad. Enter or A selects a row.
Escape or B goes back. Settings adjust mouse speed, horizontal field
of view, volume, full screen and vertical sync. **Vertical sync** defaults
to **On** to prevent tearing. Changes take effect on the next frame and
are saved automatically. A saved value overrides the default. Use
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

In a map in cells a machine that walks stands near the start. **X** on a controller or **E** (`ride`) gets on it when you are
near, and off beside it. The left stick asks for its speed, the view for where it looks: it turns after you, slowly.
When it has fallen you are put beside it, and the same button sets it up again. It goes back to where it was
last upright. **Y** or **R** (`callride`) is for testing: it brings the machine, new and upright, in front of you from
wherever it is. `cg_rideRange` is the camera's distance in metres, `cg_gauges` is 0 off, 1 simple or 2 full. `cg_ridePace` lets the machine go slower where it can't hold its speed: 0 off, 1 only says so, 2 on.

On foot, press **D-pad up** or **T** (`nextride`) to call the next machine in order, Hare, Loader, Finch, Mule, then Hare again.
You can also type `callride hare`, `callride loader`, `callride finch` or `callride mule`. Get off before switching.

- **Loader** carries a 200 kg pallet. Walk with the left stick or movement keys. Hold **A** or **Space** at rest to crouch.
  Release to rise. Hold **B**, **C** or **Ctrl** to raise the pallet, including while walking. Release to lower it.
  The legs and lift share one pump, so the stride shortens while lifting.
- **Finch** stands in place. Hold **A** or **Space** to crouch and release to leap.
  Hold one trigger or mouse button to lift that foot, then turn the view to pivot on the other foot.
- **Mule** walks with the left stick or movement keys. Turn the view to steer. It starts in second gear. Press **D-pad down** or **G** (`shiftgear`) while riding to switch between first and second, even while walking.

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
There are no moving doors, bots, weapons, pickups or other players.

A future server needs a validated spawn and authoritative clock for
each player. It must order and bound command intervals, pass the same
collision mask and transforms to the trace and point-contents callbacks,
and publish a state with the last processed command number. Prediction
can replay newer commands from that state. Include crouch, the jump latch,
landing and water-jump timers, position and velocity. Moving solids
would need consistent per-tick transforms on both sides. Permission for
noclip belongs to the server.
