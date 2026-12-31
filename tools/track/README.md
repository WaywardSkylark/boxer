# Track

Lets a machine run on a plane without a map and counts what comes of it: does it reach a speed, hold it for 20 seconds, stay on its feet,
and come back to a stand; with what power, load on the legs and stopping distance.

```sh
mkdir -p build
odin build tools/track -o:speed -out:build/track
build/track hare                            # 2 km straight, 13.5 m/s, 12 starts
build/track mule all target=2 threads=4     # and bends of 150 to 40 m, slopes of 3 and 6 degrees up and down
build/track finch bend=70 trace             # one start, a line for every twentieth of a second
```

| Word | |
|---|---|
| `straight` `bend=METRES` `slope=DEGREES` `all` | the course. A bend is half a circle to the left after a straight of 0.8 x target² metres, at least 10. A slope goes up, below 0 down |
| `target=13.5` | metres a second to hold |
| `stick=1` | up to 0.6 it walks, from there on it runs |
| `starts=12` | each stands a little longer before it goes, so that they lie over more than one step |
| `hz=60` `sub=4` | steps a second, for control and world, and in how many parts the world solves each |
| `grip=0.8` `gear=N` `threads=2` `whole` | friction; the rider's gear, 1 is the slowest; the whole straight, not only until it held the speed |

- **held**: it kept the target for 20 s, in a bend from its beginning to its end (at most 60 s) as a mean, and stood at the end. **slow**: it stayed up, but was never that fast
  for that long. It gives up after 60 s. **wide**: in the bend it came more than 5 m off the way. **fell**, also while stopping.
- **Speed** is along the ground, the mean of a second. **Pace** and **kW mean** belong to the time it held the target; when it never did,
  to the time from the 30th second on. Power is what leaves its stores: battery, air, fuel at the shaft.
- In a bend only what happens in the bend counts, except for the worst values. For a slow machine lower `target=`, or it never gets there.
- The columns give the middle start; load, most power and metres beside the way the worst of all.
- A new machine, or a trial of one, is one line in `pick` in main.odin.

## The course

```sh
build/track course hare target=3         # ten kinds of awkward ground, 4 starts each
build/track course assets/bodies/spider.json5 target=5 hz=240  # a body from a file, asked for 5 m/s
build/track course hare only=4 starts=20 # the steps alone; 0 to 9 as in the table it prints
```

Level, 15 degrees up, down and across, 30 cm steps (three up, three down, 3 m apart), 1 m gaps (1 m deep, 5 m between), loose stones up to 20 cm, wet,
a bend, and shoves from the side (0.5 m/s of its whole weight within 0.2 s, every 2.5 s). Each has a world of its own and is entered at speed from the level.

- `target=` sets the lengths, up to 80 m/s. For a JSON5 body the requested speed is also `target × stick` in m/s. For a machine the rider uses the stick directly. In both cases the run-up is 0.2 x target² metres, at least 10 (2.5 m/s more each second), the level 20 s long, the bend 12 s
  or half a circle with a third of the weight to the side (1.5 km radius at 70), the others 6 s, 20 m at least. How fast it really was is in the table: **m/s** is the mean, **top** the fastest moment.
- After the level the rider lets go; how far the worst start rolls on is in the line below. A fall there counts too.
- **wide**: more than 12 m beside the way.
- **falls a km** is over all metres in the section. A machine that falls at its beginning gets a huge number: it can't do it. **stuck**: 12 s without getting 2 m
  further. **before**: it failed on the run-up. Each such start gives seconds and forward metres since setting off, and what stopped it. These stay out of the section totals. As far as its feet reach ahead (`front`) counts to the section already.
- The judge reads only what is in `Seen`: place, speed, energy left, fallen; how many legs a body has is not its business. Another way of walking is one more `Judged`, as
  `ready` in course.odin makes one for today's machines. More steps a second: `hz=240`.
- The corners of the ground are sharp and nothing leads round them. The rider holds the stick ahead and steers along the line, it doesn't slow down.

## Practice

```sh
build/track spread assets/bodies/human.json5 target=1.4 rounds=6     # today's walk from six sets of starts: how much nothing differs
build/track practice assets/bodies/human.json5 target=1.4 rounds=30  # writes build/human-practised.json5 and build/human-practice.csv
build/track practice build/human-practised.json5 out=build/human-practised.json5 seed=2   # goes on from there
```

A body from a file changes one or two of its habits (docs/bodies.md) by `step=0.05` of their size, walks four grounds (level, 15 degrees up, wet, shoves) from
the same eight starts (`starts=8`) with and without the change. What was better walks once more from eight other starts and is kept only if it is no worse
there: luck adds up otherwise. What was kept is tried once more the same way.

- **Better**: more starts through at no worse a price, or more metres a second for each joule a metre by more than `margin=0.01`; never fewer starts through
  on any of the four grounds; and no more than 5 % of the drives' work gained from nowhere (as tools/bodies/walk_test.odin counts it). A fall is never paid
  for by speed.
- **The curve** is on all ten grounds from starts 50 on: before, after and every `judge=10` rounds. Practice uses starts 0 to 39 in sets, a new set after each
  change kept or six rounds without one, and never sees six of the grounds; the table says which.
- **The last word** is `build/track judge FILE.json5 target=1.4 starts=8`: the same table from starts 60 on. Run it once on the body as it was and once on
  the practised one, at the end. Whoever stops or goes on because of the curve has used the curve's starts; these stay unseen.
- A habit stays between 0.6 and 1.5 of what every body starts with. No habit touches a drive, a mass or the grip.
- The file is written after each round, so it can be stopped at any time. The csv has a line a round: what was changed, whether it was kept, speed, cost and the part of
  the work that came from nowhere. If that part climbs with the speed, the gain is a fault in the physics.
- At the end: which joints were short on the level, and each start of the judging that did not get through, with how it ended.
- `target=` is the speed asked for. Ask for more than it does today and practice is about speed; ask for what it does and it is about energy.

- `ground=7 grip=0.05 aim=grip` practises on one ground (numbered as the course prints them), with the wet part this slippery, for a **careful walk**: one
  whose feet ask less along the ground than it holds, at no less than nine tenths of the speed.

## Remembering

```sh
build/track remember assets/bodies/human.json5 careful=build/human-careful.json5 grip=0.05
```

A body crosses a slippery stretch nobody told it about, several times, beside a fresh one each time. What its feet asked along the ground and did not get,
in seconds of its own weight for ten metres, is its slip; more than 0.05, or a fall, is one event "it happened" for its memory (docs/memory.md), a clean
crossing one "it did not". At each approach the memory is asked first and its line is printed. Warned, it takes the stretch with the habits of
`careful=` (a body practised with `aim=grip`) and no faster than `slow=` times the speed asked. The fresh one has no memory of the place and walks as always.

The feet of such a body don't slide: the ground only gives less than was asked. So a slip here costs speed and balance, and no foot ends up elsewhere.

## A new body

`build/track try FILE.json5 speed=1` lets a body from a file stand and walk on the flat, says what is too weak and draws it. See docs/bodies.md.
