# Test packages

`tools/make-paks.sh` makes two packages in `base/` from what is here. Everything in them is made for this project
and has its licence, GPL-2.0-or-later. Nothing comes from a game.

| Package | From |
|---|---|
| boxer-base.pk3 | `base/` as it is, and the font, menu pictures and sounds that `make/` draws |
| boxer-testmaps.pk3 | `testmaps/` as it is, the textures that `make/` draws, and `maps/`, compiled by OdinRay |

    ODINRAY=/path/to/odinray PAKMANAGER=/path/to/pakmanager tools/make-paks.sh

It runs on Linux and takes under a minute. The same sources give the same bytes. At the end it checks that every
picture and shader the maps and scripts name is there.

- **Font:** `make/font.txt`, 8 x 16 dots a character. The engine uses characters 32 to 126, 10 (cursor) and 11
  (cursor when typing over).
- **Maps:** open `maps/*.odinray` in OdinRay after one run of the script, which makes their textures. One OdinRay
  unit is 32 in the game. Each map needs `testmaps/scripts/NAME.arena` with its name for the menu.

## test_move

A green sign can be walked, a red one can't.

| Place | Signs |
|---|---|
| Steps of 8, 16, 18 and 19 | green, green, green, red |
| Slopes of 30, 44, 46 and 60 degrees | green, green, red, red |
| Gaps of 64, 128, 192 and 256 | green, green, green, red |
| Passage 48 high | yellow |
| Drop of 256 | orange |
| Pool 184 deep, with a way out | blue |
| Round wall, see-through pane | purple, light blue |
| Corridor of 3040, a line every 64 | white |
