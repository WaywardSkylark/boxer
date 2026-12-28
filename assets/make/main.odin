// SPDX-License-Identifier: GPL-2.0-or-later
// Makes what goes into the two test packages. Run by tools/make-paks.sh.
//   make files BASE MAPS            the font, pictures, sounds and the player's figure, into two folders
//   make levelshot IN.png OUT.tga   a map's picture for the menu
//   make undate MAP.bsp             take the compiler's date out, so that equal sources give equal files
//   make check BASE MAPS            everything the maps and scripts name is there
package main

import "core:fmt"
import "core:image/png"
import "core:os"
import "core:path/filepath"
import "core:strings"

fail :: proc(args: ..any) -> ! {
	fmt.eprintln(..args)
	os.exit(1)
}

write :: proc(folder, name: string, data: []byte) {
	path := fmt.tprintf("%s/%s", folder, name)
	dir := filepath.dir(path)
	if err := os.make_directory_all(dir); err != nil && !os.is_dir(dir) do fail("cannot make", dir)
	if os.write_entire_file(path, data) != nil do fail("cannot write", path)
}

read :: proc(path: string) -> []byte {
	data, err := os.read_entire_file(path, context.allocator)
	if err != nil do fail("cannot read", path)
	return data
}

main :: proc() {
	args := os.args[1:]
	switch {
	case len(args) == 3 && args[0] == "files":
		font(args[1])
		pictures(args[1], args[2])
		hand_pictures(args[1])
		sounds(args[1])
		figure(args[1])
	case len(args) == 3 && args[0] == "levelshot":
		img, err := png.load_from_file(args[1], {.alpha_add_if_missing})
		if err != nil || img.depth != 8 || img.channels != 4 do fail("cannot use", args[1])
		p := picture(img.width, img.height)
		copy(p.rgba, img.pixels[:])
		save(filepath.dir(args[2]), filepath.base(args[2]), p, false)
	case len(args) == 2 && args[0] == "undate":
		// q3map2 writes "I LOVE MY Q3MAP2 VERSION on DATE" between the header and the first part
		data := read(args[1])
		text := string(data[144:min(len(data), 300)])
		at, end := strings.index(text, " on "), strings.index_byte(text, '\n')
		if !strings.contains(text, "Q3MAP2") || at < 0 || end < at do fail("no compiler's date in", args[1])
		for &b in data[144 + at:144 + end] do b = ' '
		if os.write_entire_file(args[1], data) != nil do fail("cannot write", args[1])
	case len(args) == 3 && args[0] == "check":
		check(args[1:])
	case:
		fail("usage: make files BASE MAPS | levelshot IN.png OUT.tga | undate MAP.bsp | check BASE MAPS")
	}
}
