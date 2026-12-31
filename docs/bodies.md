# Bodies: one file, one body

A person, an animal or a machine is one text file (JSON5: comments, and no quotes around names). `src/bodies` reads it and works out
the rest. Metres, kilograms, newtons, watts, joules, degrees. **x is ahead, y left, z up.**

The optional `pace` sets full forward speed in m/s (default 1.4). Reverse is limited to half that speed.

**Write the body as it stands at ease.** That drawing is where every joint is at 0 degrees. A person has straight legs in it, a dog
has bent ones. All places and directions are written in the same three axes, as drawn, never turned with the part.

```
{ name: "human", mass: 75,
  source: {kind: "food", energy: 900000, power: 2000},
  parts: [
    {name: "trunk", box: [0.20, 0.32, 0.55], share: 0.678},
    {name: "thigh", of: "trunk", at: [0, 0.09, -0.27], to: [0, 0, -0.44], thick: 0.14, share: 0.10, mirror: true,
      joint: {name: "hip", forward: [-20, 120], sideways: [-30, 45], turn: [-40, 40]}},
    {name: "shin", of: "thigh", to: [0, 0, -0.44], thick: 0.10, share: 0.047, joint: {name: "knee", forward: [-140, 0]}},
    {name: "foot", of: "shin", to: [0.18, 0, -0.07], box: [0.26, 0.09, 0.05], share: 0.014,
      joint: {name: "ankle", forward: [-50, 25]}, touches: [[-0.06, 0, -0.07], [0.14, 0.03, -0.07], [0.14, -0.03, -0.07]], grip: 1.0} ],
  drives: [
    {name: "calf", kind: "muscle", over: ["knee", "ankle"], lever: [-0.02, -0.05], force: 6000, speed: 0.8,
      tendon: {stretch: 0.06, back: 0.93}} ] }
```

## Parts
The first is the trunk. Every other hangs on one written before it.

| Field | |
|---|---|
| `name` `of` | its name, and the part it hangs on |
| `at` | its joint, from the joint of the part it hangs on; on the trunk from the trunk's middle. Left out: at that part's end |
| `to` | from its joint to its end |
| `share` | of the whole mass, **one** copy. All copies together have to make 1 |
| `box` or `thick` | whole sizes of a box around its middle, or the thickness of a rod from joint to end |
| `joint` | `name`, and from-to in degrees for the ways it turns. Left out: fixed that way. 0 has to be in it. No way at all: it is fixed |
| `mirror` | also on the right side, with all that hangs on it. Only on a part that hangs on the trunk. Write the left one |
| `copies` | the same limb in several places: `[{name: "1", at: [0.4, 0, 0], turn: -45}, ...]`. `at` is added, `turn` turns the whole limb to the left, seen from above. With `mirror` each is there twice |
| `touches` `grip` | points that stand on the ground, from its joint, and their friction |
| `claws` | newtons along the ground beyond friction, where it gives in |

**Which way is more:** `forward`, what hangs goes ahead (knee bent is below 0, toes up above 0). `sideways`, what hangs goes out, and further up. `turn`, its front goes out. The right side is mirrored, so the numbers are the same.

## A leg that is bent at rest

Draw the bones first. In [the dog](../assets/bodies/dog.json5) the left shoulder is at
`[0.30, 0.085, -0.025]`. The upper arm goes back and down by `[-0.112, 0, -0.153]`,
then the forearm goes ahead and down by `[0.068, 0, -0.220]`. Both vectors use the
trunk axes. Add the last 0.117 m down from the wrist and the pad is 0.515 m below
the trunk centre. The hind pads must reach the same ground.

Every joint reads zero in that drawing. Count the degrees it can still go each way.
Positive `forward` swings a hanging part ahead. Check whether that opens or closes
the angle before you subtract.

| Joint | Measured range | At rest | What forward does | Write |
|---|---|---|---|---|
| Elbow | 36–166° | 127° | closes | `[127 − 166, 127 − 36]` gives `[-39, 91]` |
| Knee | 41–162° | 110° | opens | `[41 − 110, 162 − 110]` gives `[-69, 52]` |
| Hock | 38–165° | 128° | closes | `[128 − 165, 128 − 38]` gives `[-37, 90]` |

One muscle can pull across two joints. The dog's calf has `over: ["knee", "hock"]`
and `lever: [-0.016, -0.031]`. A 100 N pull gives −1.6 Nm at the knee and −3.1 Nm
at the hock. It bends the knee while it straightens the hock.

Leave every joint room to stretch and to bend. The dog could stand but fell as it
sped up. Lowering its trunk by 35 mm and bending its legs gave it room to reach
and catch its weight. With only 15° of hock extension instead of 37° it fell again
at 1.4 m/s. The first overload showed at the **front wrist**. Check the opposite
leg's reach too.

## Drives
`over` names the joints: `"knee"` is its forward axis, else `"hip.sideways"`, `"hip.turn"`. A drive counts for every copy.

| Kind | |
|---|---|
| `muscle` | only pulls. `lever` in metres for each joint, above 0 turns it to more degrees. `force`, and `speed` in m/s, where nothing is left. A `tendon` lies in line with it: `stretch` in metres at full force, `back` the part that returns |
| `fluid` | the same by pressure, only pushes |
| `motor` | one joint, both ways: `torque`, `speed` in radians a second |
| `spring` | one joint: `torque` after `wind` degrees from `rest`. `clutch: true`: it is hooked in only while the leg has to go forward about as fast as the spring throws it, and let go when it is loose |

`cost`: watts that holding the most takes. `source`: `battery`, `food` or `engine`, `energy` when full, `power` at most, `back` the part of braking it takes back.

A joint driven by pressure one way and by a motor the other is two drives over the same joint. A misspelt field, a joint that isn't there or shares that don't add up are told with the part's name.

A limb that touches nowhere and whose joints all have drives, such as an arm, swings against the leg on its side while the body walks, with its own drives. One with a joint nothing drives stays as drawn.

## Balance
Shoved out of its walk a two-legged body catches itself: the foot in the air comes down sooner, further out or across the other leg. The mover's `balance` is `.On`, `.Warn` (it only tells, in `catch`) or `.Off`. The plan may have a `balance` with other sizes, `balance: {late: 0.1}`. What is left out stays as it is here:

| Field | | |
|---|---|---|
| `late` | 0.05 | seconds from knowing to doing |
| `minds` | 0.12 | how far aside the falling point may come to lie at the next landing, in body heights |
| `across` | 0.35 | how far a foot may go across the other leg, in body heights |
| `beside` | 1.2 | how far a foot keeps beside the leg that stands on its way past it, in thicknesses of a shin |
| `before` | 2.5 | and how far in front of it or behind it when it goes across |
| `quick` | 0.9 | the shortest way of a foot through the air, in the time a leg this long takes for a swing |

`tools/balance` measures it: the hardest shove survived from each side at five moments of the step. A catch with one leg through the other doesn't count.

## Habits
How a body steps, as far as that is habit and not build. The plan may have `habits: {stays: [2.0, 0.7]}`; what is left out stays as it is here. No habit makes a drive stronger: they change how much of the body is used.

| Field | | |
|---|---|---|
| `stays` | 1.9, 0.7 | how long a foot stands, walking and running, in the time a leg of its length takes for everything |
| `swings` | 1.25, 0.85 | that and twice its time in the air: from a foot's coming down to the other's leaving |
| `keeps` | 0.5 | the part of a wrong speed that one step takes away |
| `gathers` | 0.35 | how fast it gets faster, of a g |
| `rolls` | 0.8 | how much of the sole's length and width the carrying spot uses |
| `straight` | 0.985 | how far a leg stretches, of its reach |
| `rises` | 0.55 | the part of a foot's way through the air after which it has been up and comes down |
| `clears` | 0.06 | how high a walker lifts its feet, in hip heights |

Every habit is a positive number; `straight` and `rolls` are at most 1, `rises` is below 1. `build/track practice FILE.json5` finds better ones by trying (tools/track/README.md).

## Slippery ground
The mover's `grip` is the ground's, said by the caller. `skids` adds up what the feet asked along the ground beyond what it held, in newton seconds: a body
knows by it that it slipped. `trusts` is the grip it plans its turns with; left at 0 it is the ground's own, as if the body always knew what it walks on.

## Try it
```sh
mkdir -p build && odin build tools/track -o:speed -out:build/track
build/track try assets/bodies/human.json5            # does it stand? 2 s on the flat
build/track try assets/bodies/human.json5 speed=1    # and walk at 1 m/s for 5 s? seconds=20 for longer
```
It says whether the body stands and walks or how it falls, the weight on each foot, how much of its strength each joint is asked for, and which gives out first. It draws the plan and the last
second of the walk into `build/NAME-plan.svg` and `build/NAME-walk.svg` (`-stand` without speed). When it walks: `build/track course FILE target=1 hz=240`, ten kinds of awkward ground (tools/track/README.md).

- **Standing:** what a joint is asked for, against the most it can hold. **Walking:** the mean while its foot stands, and the most over about 20 ms. Above 100 it is too weak.
- When it falls, the most is often from the fall itself. What counts is what **gives out first**, and even that is where to look, not always the cause.
