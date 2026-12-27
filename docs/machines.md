# Walking machines

Four two-legged machines you can ride. Each one stores and moves its power in
its own way. A leg moves because a motor, a crank, oil or air pushes it, and
every joule comes out of a battery, a tank or fuel. Nothing outside holds a
machine up: when it loses its footing, it falls.

| Machine | Power | Weight with rider | Top speed today | Leap while moving |
| --- | --- | ---: | ---: | --- |
| Hare | Battery, electric hips, compressed air and springs in the legs | 600 kg | about 3 m/s, it runs | yes, off loaded air springs |
| Mule | Engine, two clutches, gears, cranks and springs at the knees | 600 kg | 1.2 m/s, 0.8 in first gear | 7 to 10 cm |
| Loader | Engine, one oil pump and a pressure store | 600 kg, and a 200 kg pallet | 0.4 m/s | no, it heaves itself up |
| Finch | Battery and a motor at each joint, tiptoe legs | 321 kg | 0.8 m/s | 4 to 9 cm |

## Riding

They stand in maps made of cells, such as the
[proving ground](../tools/valley/README.md#proving-ground). One waits near the start.

| Action | Controller | Keyboard and mouse |
| --- | --- | --- |
| Get on or off | X | E |
| Walk | Left stick | W, A, S, D |
| Steer | Look with the right stick | Look with the mouse |
| Push harder with one side | Left or right trigger | Left or right mouse button |
| Load the legs, let go to leap | A | Space |
| Raise the Loader's pallet | B | C or Ctrl |
| Change the Mule's gear | D-pad down | G |
| First or third person | Back | `toggle cg_thirdPerson` |
| Bring a new, full machine | Y | R |
| Bring the next kind, on foot | D-pad up | T |

- **The machine turns after your view**, slowly.
- **Both triggers** lengthen the stride. **One trigger** pushes that leg, so
  the machine turns to the other side.
- **A while walking:** hold it for about half a second at a normal pace, then
  let go. After a short tap, or when it is slow, the Mule and the Finch only
  push off a little.
- **After a fall** you are put beside it. Get on again to set it up where it
  last stood upright.
- **Bringing a machine** is for testing. It arrives upright with everything
  full. `callride hare`, `callride loader`, `callride finch` and
  `callride mule` choose one.

`cg_ridePace` watches for a speed the machine can't hold, on a slope, on slippery
ground or with hot motors: 0 off, 1 only says so (the default), 2 goes slower by
itself. It says so with SLOWER over the gauges.

- With motors too hot for its weight the Finch falls in 12 of 12 tries without
  it, and in none with 2.
- For the Hare at full stick, on 142 ways each time, 2 made 32 falls into 20, 27
  into 24 and 28 into 22, for about 5 % of its speed. Not proven in a single
  count but the first, which was on older soles.
`cg_gauges` shows the gauges: 0 off, 1 simple, 2 full. `cg_rideRange` is the
camera's distance in metres.

## Known limits

- The Loader and the Mule are tested on slopes of up to 5 degrees, leaps of
  the Mule and the Finch on 3. Leaps on wet ground, steps and gaps are not tested.
- At full stick the Hare falls on some steep, rough or wet ways.
- An empty Loader slips on wet, level ground, and a trigger can tip it over.
- The Finch's battery is empty after about 14 minutes of walking at full speed, and then it falls over.
- The Mule stops and stands when its tank is nearly empty.
- A hard shove from the side can throw any of them.

## In the source

`src/walker` holds the legs, drives and walks, with one file of sizes for each
machine. It has no window and its tests run without one. `src/own/ride.odin`
is the riding, `src/machine_sound` makes the sound from the machine's own
movement, and `src/lib/physics` is the physics library.
