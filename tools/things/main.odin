// SPDX-License-Identifier: GPL-2.0-or-later

// How long the objects of a large world take: 10,000 in 100 loaded cells. No window. See README.md.
package main

import "core:fmt"
import "core:hash"
import "core:math"
import "core:os"
import "core:slice"
import "core:strconv"
import "core:time"
import "../../src/lib/cells"
import "../../src/lib/ecs"
import "../../src/lib/physics"
import "../../src/own"
import "../../src/things"
import "../../src/things/flat"

SIDE :: 32               // squares of a cell's ground: 4 metres each
ROW :: 10                // cells
STEPS :: 1800

Game :: struct {
	w:        things.World,
	check:    bool,
	in_, out: [dynamic]f64,        // milliseconds for one cell
}

// What a cell has in its block.
Loaded :: struct {
	ground: physics.Ground,
	starts: []things.Start,
}

measure :: proc(data: rawptr, cell: cells.Cell) -> cells.Need {
	w := &(^Game)(data).w
	inside := cell.x >= w.def.low.x && cell.y >= w.def.low.y && cell.x <= w.def.high.x && cell.y <= w.def.high.y
	return {block = 1 << 20} if inside else {}
}
load :: proc(data: rawptr, work: ^cells.Work) -> cells.Answer {
	l := new(Loaded, work.memory)
	work.user = l
	l.ground = flat.ground(work.cell, SIDE, work.memory)
	err: things.Error
	l.starts, _, err = things.parse(flat.text(work.cell, context.temp_allocator), work.cell, flat.SIZE, work.memory)
	return .Done if err == .None else .Failed
}
finish :: proc(data: rawptr, work: ^cells.Work) -> cells.Answer {
	g, l := (^Game)(data), (^Loaded)(work.user)
	start := time.tick_now()
	err := things.enter(&g.w, work.cell, l.ground, l.starts)
	append(&g.in_, since(start))
	if g.check do audit(&g.w)
	return .Done if err == .None else .Failed
}
free_cell :: proc(data: rawptr, work: ^cells.Work, reached: cells.Reached) -> cells.Answer {
	g := (^Game)(data)
	if reached != .Ready do return .Done
	start := time.tick_now()
	err := things.leave(&g.w, work.cell)
	append(&g.out, since(start))
	if g.check do audit(&g.w)
	return .Done if err == .None else .Failed
}

since :: proc(start: time.Tick) -> f64 {return time.duration_milliseconds(time.tick_since(start))}
fail :: proc(text: string, more: ..any) -> ! {
	fmt.eprintln("things:", text, more)
	os.exit(1)
}
show :: proc(name: string, t: []f64, more := "") {
	slice.sort(t)
	fmt.printf("%-34s %8.3f %8.3f %8.3f   %s\n", name, t[len(t) / 2], t[len(t) * 99 / 100], t[len(t) - 1], more)
}

main :: proc() {
	want := 50
	if len(os.args) > 1 && (os.args[1] == "drive" || os.args[1] == "memory") {
		drive(os.args[1] == "memory")
		return
	}
	if len(os.args) > 1 && os.args[1] != "full" {
		n, ok := strconv.parse_int(os.args[1])
		if !ok || n < 0 || n > 2000 do fail("usage: things [full|drive|memory|BODIES AWAKE]")
		want = n
	}

	g: Game
	defer delete(g.in_)
	defer delete(g.out)
	start := time.tick_now()
	if err := things.init(&g.w, {size = flat.SIZE, low = {-ROW / 2, -ROW / 2}, high = {ROW / 2 - 1, ROW / 2 - 1}, floor = -2048, room = ROW * ROW * (flat.OBJECTS + 1)}); err != .None do fail("init", err)
	ready := since(start)
	// All hundred cells stay loaded, but only those near the player are active.
	METRE :: things.METRE
	def := cells.Def{size = flat.SIZE, must = 32 * METRE, active = 96 * METRE, load = 2000 * METRE, free = 2128 * METRE, budget = 256 << 20, no_loader = true, temp = 4 << 20}
	grid: cells.Grid
	if err := cells.init(&grid, def, {&g, measure, load, finish, free_cell}); err != .None do fail("cells", err)

	// The player goes round at 30 metres a second, through whatever is in the way.
	RADIUS :: 1200
	SPEED :: 30 * METRE
	at_time :: proc(step: int) -> [3]f32 {
		a := f64(step) * SPEED / 60 / RADIUS
		return {f32(math.cos(a) * RADIUS), f32(math.sin(a) * RADIUS), 32}
	}
	active: [dynamic]cells.Cell
	defer delete(active)
	look :: proc(g: ^Game, grid: ^cells.Grid, active: ^[dynamic]cells.Cell, at: [3]f32) -> (report: cells.Report) {
		err: cells.Error
		report, err = cells.update(grid, cells.from_world({}, at, flat.SIZE), 0, 0)
		if err != .None do fail("update", err)
		for c in report.changes {
			if c.now == .Failed || c.now == .No_Room do fail("cell", c.cell, c.now)
			if c.now != .Active && c.now != .Slow || measure(g, c.cell) == {} do continue
			if e := things.set_active(&g.w, c.cell, c.now == .Active); e != .None do fail("active", e)
			if i, found := slice.linear_search(active[:], c.cell); found do ordered_remove(active, i)
			if c.now == .Active do append(active, c.cell)
		}
		return
	}
	for look(&g, &grid, &active, at_time(0)).waiting > 0 {}
	if n := len(ecs.objects(&g.w.objects)); n != ROW * ROW * flat.OBJECTS do fail("objects", n)

	fmt.printf("%v objects, %v cells, %v lifts; milliseconds. Memory from the start: %.1f\n", ROW * ROW * flat.OBJECTS, ROW * ROW, len(ecs.values(&g.w.objects, g.w.mover)), ready)
	fmt.printf("%-34s %8s %8s %8s\n", "", "middle", "99th", "worst")
	times: [STEPS]f64
	for &x in times {
		start := time.tick_now()
		err := things.step(&g.w)
		x = since(start)
		if err != .None do fail("step", err)
	}
	show("a step, all crates at rest", times[:])

	shapes := [1]physics.Shape{{solid = physics.Box{{15, 15, 28}}, place = physics.HERE, friction = 0.2}}
	body, oops := physics.create(&g.w.bodies, {number = 1, kind = .Driven, place = {at = at_time(0), turn = 1}, shapes = shapes[:]})
	if oops != .None do fail("player", oops)
	awake, most, near := 0, 0, 0
	look_list: own.Things_Look
	defer delete(look_list.places)
	defer delete(look_list.groups)
	for &model, i in look_list.models do model = i32(i+1)
	view := own.Things{world = &g.w, left = 500}
	picture, counts: [STEPS]f64
	next := u32(0)
	for &x, i in times {
		report := look(&g, &grid, &active, at_time(i))
		if report.missing > 0 do fail("missing")
		near = max(near, len(active))
		place, _ := physics.place_of(&g.w.bodies, body)
		physics.set_motion(&g.w.bodies, body, (at_time(i + 1) - place.at) * 60, 0)
		// As many bodies awake as asked for: heaps in active cells are pushed in turn.
		awake = 0
		for loose in ecs.owners(&g.w.objects, g.w.loose) {
			b, _ := ecs.get(&g.w.objects, loose, g.w.body)
			awake += int(!physics.asleep(&g.w.bodies, b.handle))
		}
		for tries := 0; awake < want && tries < 20; tries += 1 {
			next += 1
			cell := active[int(next) % len(active)]
			crate, found := ecs.find(&g.w.objects, {cells.number_of(cell), 51 + next * 7 % 50})
			if !found do continue
			b, _ := ecs.get(&g.w.objects, crate, g.w.body)
			if !physics.asleep(&g.w.bodies, b.handle) do continue
			physics.set_motion(&g.w.bodies, b.handle, {f32(next % 5) * 40 - 80, f32(next % 3) * 60 - 60, 60}, 0)
			break                       // one heap in a step, or all of them come down together
		}
		start := time.tick_now()
		err := things.step(&g.w)
		x = since(start)
		if err != .None do fail("step", err)
		start = time.tick_now()
		own.list_things(&view, &look_list)
		picture[i] = since(start)
		if len(look_list.places) != ROW*ROW*flat.OBJECTS do fail("picture")
		counts[i] = f64(awake)
		most = max(most, awake)
	}
	slice.sort(counts[:])
	show(fmt.tprintf("a step, %v awake", want), times[:], fmt.tprintf("awake: middle %v, most %v. Up to %v cells active", counts[STEPS / 2], most, near))

	show("picture list", picture[:])
	data, save_err := ecs.save(&g.w.objects)
	if save_err != .None do fail("save", save_err)
	defer delete(data)
	total := hash.fnv64a(data)
	lost := g.w.lost
	cells.destroy(&grid)
	bytes := 0
	for _, c in g.w.cells do for r in c.records do bytes += len(r)
	show("a cell in", g.in_[:])
	show("a cell out", g.out[:], fmt.tprintf("records: %v bytes for each object", bytes / (ROW * ROW * flat.OBJECTS)))
	fmt.printf("lost %v, checksum %016x\n", lost, total)
	physics.remove(&g.w.bodies, body)
	things.destroy(&g.w)
	if lost > 0 do os.exit(1)
}
