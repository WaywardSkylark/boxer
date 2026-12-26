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

**The test.** Skylark's tests run without Boxer. Boxer builds and plays its test maps without a file of the game.

## Still on the wrong side

| Now in Boxer | Goes to |
|---|---|
| `walker/hare.odin`, `own/ride*`, `own/gauges*`, the player figure in `own/figure.odin` | Game |
| The list of crates, barrels, lifts and trees in `things/catalogue.odin` | The list to the game, the way it works stays |
| `tools/valley`: the Hare's course and trial | Game. The test valley stays |
| `own/valley*`, `cells`, `moment`, `walk`, `things`, `menu` | Stay, under names that say what they are |
