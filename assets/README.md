# Test packages

`tools/make-paks.sh` makes two packages in `base/` from what is here. Everything in them is made for this project
and has its licence, GPL-2.0-or-later. Nothing comes from a game.

| Package | From |
|---|---|
| boxer-base.pk3 | `base/` as it is, and the font, menu pictures, sounds and player's figure that `make/` draws |
| boxer-testmaps.pk3 | `testmaps/` as it is, the textures that `make/` draws, and `maps/`, compiled by OdinRay |

    ODINRAY=/path/to/odinray tools/make-paks.sh

It needs Python 3 and [OdinRay](https://github.com/WaywardSkylark/odinray), built from source, with its level
compilers (`tools/get-tools.sh` there). It runs on Linux and takes about a minute and a half on eight cores. The same sources give the same bytes. At the end it checks that every
picture and shader the maps and scripts name is there.

- **Font:** `make/font.txt`, 8 x 16 dots a character. The engine uses characters 32 to 126, 10 (cursor) and 11
  (cursor when typing over).
- **Maps:** open `maps/*.odinray` in OdinRay after one run of the script, which makes their textures. One OdinRay
  unit is 32 in the game. Each map needs `testmaps/scripts/NAME.arena` with its name for the menu.

## test_move

A green sign can be walked, a red one can't. For the gaps that means a jump at running speed, 320, straight ahead:
it reaches about 265, with the player's width and the step up at landing. Jumps that gain speed sideways go further.

| Place | Signs |
|---|---|
| Steps of 8, 16, 18 and 19 | green, green, green, red |
| Slopes of 30, 44, 46 and 60 degrees | green, green, red, red |
| Gaps of 64, 128, 192 and 320 | green, green, green, red |
| Passage 48 high | yellow |
| Drop of 256 | orange |
| Pool 184 deep, with a way out | blue |
| Round wall, see-through pane | purple, light blue |
| Corridor of 3040, a line every 64 | white |

## room_a and room_b

Two closed rooms for joining later, on the 64 grid. Each has one opening, 128 wide and 128 high with its floor at
height 0, in a wall 64 thick. An orange seal, 8 thick at the wall's outer face, closes it.

| Map | Inside | Opening |
|---|---|---|
| room_a | 512 x 512 x 256 | east wall, outer face at x 576, y 192 to 320 |
| room_b | 768 x 512 x 320 | west wall, outer face at x -64, y 192 to 320 |

Room B moved by 640 along x puts the two openings face to face.
