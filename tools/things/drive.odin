// SPDX-License-Identifier: GPL-2.0-or-later
package main

import "core:fmt"
import "core:hash"
import "core:mem"
import "../../src/lib/cells"
import "../../src/lib/ecs"
import "../../src/lib/physics"
import "../../src/own"
import "../../src/things"
import "../../src/things/flat"

WIDTH :: 16
TOTAL :: WIDTH * WIDTH * flat.OBJECTS

// Check the immutable birth ID, even when its owner has changed cells.
Inventory :: struct {
	seen: [TOTAL]bool,
	count: int,
}

mark :: proc(a: ^Inventory, room, number: u32) {
	x, y := int(room >> 16) - 32768, int(room & 65535) - 32768
	if x >= WIDTH || x < 0 || y >= WIDTH || y < 0 || number < 1 || number > flat.OBJECTS do fail("bad ID", room, number)
	i := (y * WIDTH + x) * flat.OBJECTS + int(number) - 1
	if a.seen[i] do fail("duplicate", room, number)
	a.seen[i] = true
	a.count += 1
}

// Read only the fixed ID table of each SKYLECS record (lib/ecs/save.odin).
audit :: proc(w: ^things.World) {
	a: Inventory
	for object in ecs.objects(&w.objects) {
		id, ok := ecs.id_of(&w.objects, object)
		if !ok do fail("missing ID")
		mark(&a, id.room, id.number)
	}
	for _, c in w.cells do for r in c.records {
		if len(r) < 20 || string(r[:8]) != "SKYLECS\n" do fail("record")
		get :: proc(b: []byte) -> u32 {
			return u32(b[0]) | u32(b[1])<<8 | u32(b[2])<<16 | u32(b[3])<<24
		}
		n := int(get(r[12:]))
		if n > (len(r)-20)/12 do fail("record length")
		for i in 0 ..< n do mark(&a, get(r[20+12*i:]), get(r[24+12*i:]))
	}
	if a.count != TOTAL || w.lost != 0 do fail("inventory", a.count, w.lost)
}

drive :: proc(tracked: bool) {
	original := context.allocator
	tracker: mem.Tracking_Allocator
	if tracked {
		mem.tracking_allocator_init(&tracker, original)
	}
	context.allocator = mem.tracking_allocator(&tracker) if tracked else original
	defer if tracked {
		context.allocator = original
		if len(tracker.allocation_map) != 0 do fail("outstanding allocations", len(tracker.allocation_map))
		mem.tracking_allocator_destroy(&tracker)
	}

	g: Game
	w := &g.w
	if e := things.init(w, {size = flat.SIZE, high = {WIDTH-1, WIDTH-1}, floor = -2048, room = 10100}); e != .None do fail("init", e)
	defer things.destroy(w)
	defer delete(g.in_)
	defer delete(g.out)
	// Give even the unvisited cells real saved records before starting the clock.
	for y in i32(0) ..< WIDTH do for x in i32(0) ..< WIDTH {
		cell := cells.Cell{x,y}
		ground := flat.ground(cell, SIDE)
		starts, _, e := things.parse(flat.text(cell, context.temp_allocator), cell, flat.SIZE, context.temp_allocator)
		if e != .None || things.enter(w, cell, ground, starts) != .None || things.leave(w, cell) != .None do fail("seed", cell)
		physics.delete_ground(ground)
		free_all(context.temp_allocator)
	}
	audit(w)
	g.check = true
	def := cells.Def{size = flat.SIZE, must = own.NEEDED, active = own.ACTIVE, load = own.LOADED, free = own.KEPT,
	                 ahead = own.AHEAD, budget = own.MEMORY, no_loader = true, temp = 4 << 20}
	first := 0
	for round in 1 ..= 5 {
		grid: cells.Grid
		if e := cells.init(&grid, def, {&g, measure, load, finish, free_cell}); e != .None do fail("grid", e)
		// Four traversals. Settle the loader at each stop, then advance the lifts.
		for lane in 0 ..< 4 do for i in 0 ..< WIDTH {
			sign := 1 - 2 * (lane % 2)
			x := i if sign > 0 else WIDTH-1-i
			at := [3]f32{f32(x)+0.5, f32(4*lane)+2.5, 0} * flat.SIZE
			for {
				r, e := cells.update(&grid, cells.from_world({}, at, flat.SIZE), {f32(sign)*30*things.METRE,0,0}, 0)
				if e != .None do fail("update", e)
				for c in r.changes {
					if c.now == .Failed || c.now == .No_Room do fail("cell", c.cell, c.now)
					if c.now != .Active && c.now != .Slow || measure(&g, c.cell) == {} do continue
					if err := things.set_active(w, c.cell, c.now == .Active); err != .None do fail("activate", err)
				}
				if r.waiting == 0 do break
			}
			if e := things.step(w); e != .None do fail("step", e)
			free_all(context.temp_allocator)
		}
		cells.destroy(&grid)
		audit(w)
		if len(ecs.objects(&w.objects)) != 0 do fail("still loaded")
		sum := u64(14695981039346656037)
		for y in i32(0) ..< WIDTH do for x in i32(0) ..< WIDTH {
			for r in w.cells[cells.number_of({x,y})].records do sum = (sum ~ hash.fnv64a(r)) * 1099511628211
		}
		fmt.printf("round %d, %d objects, %d in / %d out, checksum %016x\n", round, TOTAL, len(g.in_), len(g.out), sum)
		if !tracked {
			show("drive in", g.in_[:])
			show("drive out", g.out[:])
		}
		delete(g.in_)
		delete(g.out)
		g.in_, g.out = nil, nil
		if tracked {
			live := 0
			for _, a in tracker.allocation_map do live += a.size
			if live < TOTAL * 12 do fail("records missing from tracker")
			fmt.println("live bytes", live)
			if round == 1 do first = live
			if round == 5 && live != first do fail("memory changed", first, live)
		}
	}
}
