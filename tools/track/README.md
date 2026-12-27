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
