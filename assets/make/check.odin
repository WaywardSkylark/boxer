// SPDX-License-Identifier: GPL-2.0-or-later
package main

import "../../src/lib/bsp/q3bsp"
import "../../src/lib/material/q3shader"
import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"

// Follows every map and shader script to the pictures they name, with the engine's own readers, and says
// what is missing. A level needs its .arena and levelshot too: the menu shows them.
check :: proc(folders: []string) {
	missing := 0
	have :: proc(folders: []string, name: string) -> bool {
		for f in folders do if os.is_file(fmt.tprintf("%s/%s", f, name)) do return true
		return false
	}
	need :: proc(folders: []string, name, by: string, missing: ^int) {
		if have(folders, name) do return
		missing^ += 1
		fmt.eprintfln("missing: %s, named by %s", name, by)
	}
	image :: proc(name: string) -> string { return name if strings.has_suffix(name, ".tga") else fmt.tprintf("%s.tga", name) }

	lib: q3shader.Library
	scripts, bsps: [dynamic]string
	for f in folders {
		found, _ := filepath.glob(fmt.tprintf("%s/scripts/*.shader", f))
		append(&scripts, ..found)
		found, _ = filepath.glob(fmt.tprintf("%s/maps/*.bsp", f))
		append(&bsps, ..found)
	}
	for s in scripts do q3shader.add(&lib, string(read(s)))
	if q3shader.index_files(&lib) != 0 do fail("a shader script is broken")
	for d in lib.definitions {
		s: q3shader.Shader
		if !d.winner do fail("shader made twice:", d.name)
		if !q3shader.parse(d.body, &s) && s.count > 0 do fail("shader can't be read:", d.name)
		for &stage in s.stages[:s.count] do for name in stage.images do if name != "" && name[0] != '$' && name[0] != '*' {
			need(folders, image(name), d.name, &missing)
		}
		if s.outer != "" do for side in ([]string{"rt", "bk", "lf", "ft", "up", "dn"}) do need(folders, fmt.tprintf("%s_%s.tga", s.outer, side), d.name, &missing)
	}
	for path in bsps {
		level, err := q3bsp.read(read(path))
		if err != "" do fail(path, err)
		stem := filepath.stem(path)
		for &s in level.shaders {
			name := q3bsp.name(s.name[:])
			if name == "noshader" do continue
			if _, scripted := q3shader.lookup(&lib, name); !scripted do need(folders, image(name), stem, &missing)
		}
		if !strings.contains(level.entities, "info_player_") do fail(stem, "has no start")
		need(folders, fmt.tprintf("levelshots/%s.tga", stem), stem, &missing)
		need(folders, fmt.tprintf("scripts/%s.arena", stem), stem, &missing)
	}
	for name in ([]string{"default.cfg", "gfx/2d/bigchars.tga", "menu/background.tga", "menu/cursor.tga", "menu/select.wav", "menu/move.wav", "models/players/rabbit/lower.md3", "models/players/rabbit/upper.md3", "models/players/rabbit/head.md3", "models/players/rabbit/rabbit.tga", "models/players/rabbit/rabbit_part2.tga"}) do need(folders, name, "the program", &missing)
	for name in ([]string{"gfx/2d/bigchars", "console", "white"}) do if _, ok := q3shader.lookup(&lib, name); !ok do fail("no shader", name)
	if missing > 0 do os.exit(1)
	fmt.printfln("%d maps and %d shaders: nothing is missing", len(bsps), len(lib.definitions))
}
