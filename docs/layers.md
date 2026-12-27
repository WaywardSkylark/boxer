# Library, engine, game

Every part belongs to one of three projects. Each knows only those above it in this table.

| Project | What belongs there | What it must not know |
|---|---|---|
| **Skylark**, libraries | What a program that is no game could use as well: physics, objects, cells, file formats. At least two users | Boxer, any game, a window |
| **Boxer**, engine | What another game on Boxer would use unchanged: drawing, sound, input, files, loading a valley, moments, legs and motors as such | A certain machine, person, place or rule of a game |
| **Wild Lines**, game | What makes it this game: the Hare's numbers, riding, gauges, cargo, jobs, characters, its maps and looks | Nothing is hidden from it, but it changes neither engine nor libraries |

**Two questions decide.** Would a program that is no game use it? Then it is a library. Would a different game on Boxer use it as it is?
Then it is the engine. Otherwise it is the game. A part that is both is cut in two: the way legs walk is engine, the lengths and masses of
the Hare are game.

**When a lower layer lacks something**, it is added there on its own, in general words, with its own test. The game then uses it. No
layer reaches down by name, by a flag for one game, or by an import.

**Fixed versions.** Boxer holds copies of Skylark's packages, the game holds a copy of Boxer. Each copy names its commit and is not edited.
A project moves to a newer version when it chooses to.

**One copy of each library.** What Boxer uses of Skylark the game takes from its copy of Boxer. A second copy would be other types to the
compiler. Only packages Boxer doesn't have get a copy of their own.

**The test.** `tools/check-layers.sh` finds imports and names that don't belong. Skylark's tests run without Boxer.
Boxer builds and plays its test maps without a file of the game.

## Still on the wrong side

By file, for the check: `tools/layers-left.txt`.

| Now in Boxer | Goes to |
|---|---|
| `walker/hare.odin`, `loader.odin`, `finch.odin` and `mule.odin`, `own/ride*`, `own/gauges*`, the keys and settings of the ride in `play/own.odin` | Game |
| `own/figure.odin` | The model, its folder and its clips to the game. How a figure of three parts moves and is drawn stays |
| `walker/walk.odin` | Stays. Its limits for slopes and speed go into `Design`, and with that to the game |
| `play/machine_sound.odin` | `ride_sound` to the game, the sound of legs and motors stays |
| The list of crates, barrels, lifts and trees in `things/catalogue.odin`, and which ground slips in `own/things.odin` | The game brings its own lists. Boxer keeps these for its test valley |
| `tools/valley`: the Hare's course and trial | Game. The test valley stays |
| `docs/machines.md` | Game, with the machines |
| `own/valley*`, `cells`, `moment`, `walk`, `things`, `menu` | Stay, under names that say what they are |
