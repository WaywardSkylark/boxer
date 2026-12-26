// SPDX-License-Identifier: GPL-2.0-or-later
package things

import "core:slice"
import "../lib/cells"
import "../lib/ecs"
import "../lib/physics"

// A moment to go back to, as often as wanted. What the same steps do afterwards is the same, bit for bit, as after the moment
// itself. All bodies are in it, the caller's own too. All handles are stale after going back: find bodies and objects by number.
Moment :: struct {
	objects, bodies: []byte,
	cells:           []Cell_Then,
	extras:          []Extra,       // in the order of the bodies' kind
	clock:           u64,
	lost:            int,
}

@(private)
Cell_Then :: struct {
	number:                  u32,
	loaded, active, visited: bool,
	far:                     bool,       // it was loaded, but may have gone since: only its things count
	records:                 [][]byte,
}
// What the objects' save leaves out.
@(private)
Extra :: struct {
	id:             ecs.ID,
	loaded, asleep: bool,
}

// A loaded cell, with what `enter` was given for it.
Here :: struct {
	cell:     cells.Cell,
	ground:   physics.Ground,
	starts:   []Start,
	friction: f32,
}

forget_moment :: proc(m: ^Moment) {
	delete(m.objects)
	delete(m.bodies)
	for c in m.cells {
		for r in c.records do delete(r)
		delete(c.records)
	}
	delete(m.cells)
	delete(m.extras)
	m^ = {}
}

// Cells further than `reach` from `at` may be gone when the moment comes back. Their things will lie where they are now, at rest. The
// old moment stays when there is no memory for the new one.
save_moment :: proc(w: ^World, m: ^Moment, at: [3]f32, reach: f32) -> (err: Error) {
	if w.bodies.impl == nil do return .Not_Ready
	new := Moment{clock = w.clock, lost = w.lost}
	defer if err != .None do forget_moment(&new)
	oops: ecs.Error
	new.objects, oops = ecs.save(&w.objects)
	if oops != .None do return .Out_Of_Memory

	numbers, no_numbers := slice.map_keys(w.cells, context.allocator)
	defer delete(numbers)
	if no_numbers != nil do return .Out_Of_Memory
	slice.sort(numbers)
	made, no_cells := make([]Cell_Then, len(numbers))
	if no_cells != nil do return .Out_Of_Memory
	new.cells = made
	for number, i in numbers {
		c := &w.cells[number]
		then := &new.cells[i]
		then^ = {number = number, loaded = c.loaded, active = c.active, visited = c.visited}
		then.far = c.loaded && away(w, cells.cell_of(number), at) > reach
		then.records = copy_records(c.records[:]) or_return
	}

	owners := ecs.owners(&w.objects, w.body)
	extras, no_extras := make([]Extra, len(owners))
	if no_extras != nil do return .Out_Of_Memory
	new.extras = extras
	for object, i in owners {
		body, _ := ecs.get(&w.objects, object, w.body)
		id, _ := ecs.id_of(&w.objects, object)
		new.extras[i] = {id, body.loaded, physics.asleep(&w.bodies, body.handle)}
	}

	list, no_list := make([dynamic]physics.Handle, 0, len(physics.bodies(&w.bodies)))
	defer delete(list)
	if no_list != nil do return .Out_Of_Memory
	for h in physics.bodies(&w.bodies) {
		number, _ := physics.number_of(&w.bodies, h)
		room := u32(number >> 32)
		if object, ok := ecs.find(&w.objects, {room, u32(number)}); ok do room, _ = ecs.room_of(&w.objects, object)
		else if h != w.cells[room].ground do room = 0          // the caller's own
		if room == 0 || !then_of(&new, room).far do append(&list, h)
	}
	bad: physics.Error
	new.bodies, bad = physics.save_part(&w.bodies, list[:])
	if bad != .None do return .Out_Of_Memory
	forget_moment(m)
	m^ = new
	return .None
}

// `here` is every cell that is loaded now. All or nothing: after an error the world is as it was, but handles are stale as well. .Not_Ready:
// a cell the moment needs isn't here. Only after .Damaged is the world not to be used any more.
// shortcut: the memory for `Def.room` objects is lost, so later cells may take milliseconds, make room again when that is seen.
go_back :: proc(w: ^World, m: ^Moment, here: []Here) -> (err: Error) {
	if w.bodies.impl == nil || m.objects == nil do return .Not_Ready
	is_here :: proc(here: []Here, number: u32) -> bool {
		for h in here do if cells.number_of(h.cell) == number do return true
		return false
	}
	for c in m.cells do if c.loaded && !c.far && !is_here(here, c.number) do return .Not_Ready
	for h in here do if !w.cells[cells.number_of(h.cell)].loaded do return .Not_Ready

	// First all that needs memory, beside the world as it is.
	next := World{def = w.def, clock = m.clock, lost = m.lost}
	defer {
		ecs.destroy(&next.objects)
		for _, &c in next.cells do forget_records(&c)
		delete(next.cells)
	}
	add_kinds(&next) or_return
	if _, e := ecs.load(&next.objects, m.objects); e != .None do return .Out_Of_Memory if e == .Out_Of_Memory else .Bad_Value
	for x in m.extras {
		object, _ := ecs.find(&next.objects, x.id)
		if ecs.add(&next.objects, object, next.body, Body{loaded = x.loaded}) != .None do return .Out_Of_Memory
		if x.asleep do continue
		if room, _ := ecs.room_of(&next.objects, object); !then_of(m, room).far do continue
		if loose, ok := ecs.get(&next.objects, object, next.loose); ok do loose.settle = true
	}
	if reserve(&next.cells, len(m.cells) + len(here)) != nil do return .Out_Of_Memory
	for c in m.cells {
		next.cells[c.number] = {loaded = c.loaded && !c.far, active = c.active && !c.far, visited = c.visited}
		for r in c.records {
			copied, e := slice.clone(r)
			if e != nil do return .Out_Of_Memory
			keep(&next, c.number, copied) or_return
		}
		if !c.far do continue
		record := record_of(&next, c.number) or_return
		keep(&next, c.number, record) or_return
		ecs.remove_room(&next.objects, c.number)
	}
	present, unsaved := physics.save(&w.bodies)
	defer delete(present)
	if unsaved != .None do return .Out_Of_Memory
	if _, e := physics.load(&w.bodies, m.bodies); e != .None do return .Out_Of_Memory if e == .Out_Of_Memory else .Bad_Value

	change_places(w, &next)
	find_bodies(w)
	err = come_again(w, here)
	if err == .None do return .None
	// Back again, into the memory that has just become free.
	change_places(w, &next)
	if _, e := physics.load(&w.bodies, present); e != .None do return .Damaged
	find_bodies(w)
	return err
}

// ---- Inside

// Cells that have come since the moment, and those that were far.
@(private = "file")
come_again :: proc(w: ^World, here: []Here) -> Error {
	for h in here {
		number := cells.number_of(h.cell)
		if w.cells[number].loaded do continue
		physics.remove_mesh(&w.bodies, number)
		if err := enter(w, h.cell, h.ground, h.starts, h.friction); err != .None {
			// Lent as before. The list had room for it.
			physics.lend_mesh(&w.bodies, number, h.ground)
			return err
		}
	}
	return .None
}

@(private = "file")
change_places :: proc(a, b: ^World) {
	a.objects, b.objects = b.objects, a.objects
	a.cells, b.cells = b.cells, a.cells
	a.clock, b.clock = b.clock, a.clock
	a.lost, b.lost = b.lost, a.lost
}

// The handles, after all bodies have got new ones. Needs no memory.
@(private = "file")
find_bodies :: proc(w: ^World) {
	for object in ecs.owners(&w.objects, w.body) {
		body, _ := ecs.get(&w.objects, object, w.body)
		id, _ := ecs.id_of(&w.objects, object)
		body.handle, _ = physics.find(&w.bodies, number_of(id))
	}
	for number, &c in w.cells do if c.loaded do c.ground, _ = physics.find(&w.bodies, number_of({room = number}))
}

@(private = "file")
then_of :: proc(m: ^Moment, number: u32) -> ^Cell_Then {
	i, _ := slice.binary_search_by(m.cells, number, proc(c: Cell_Then, number: u32) -> slice.Ordering {
		return slice.cmp(c.number, number)
	})
	return &m.cells[i]       // every object is in a cell of the list
}

// Along the ground, to the nearest point of the cell.
@(private = "file")
away :: proc(w: ^World, cell: cells.Cell, at: [3]f32) -> f32 {
	d: [2]f32
	for &v, axis in d {
		low := f32(cell[axis]) * w.def.size
		v = max(low - at[axis], at[axis] - low - w.def.size, 0)
	}
	return max(d.x, d.y)
}

@(private = "file")
copy_records :: proc(from: [][]byte) -> (to: [][]byte, err: Error) {
	made, e := make([][]byte, len(from))
	if e != nil do return nil, .Out_Of_Memory
	for r, i in from {
		made[i], e = slice.clone(r)
		if e == nil do continue
		for old in made[:i] do delete(old)
		delete(made)
		return nil, .Out_Of_Memory
	}
	return made, .None
}
