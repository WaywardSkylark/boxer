// SPDX-License-Identifier: GPL-2.0-or-later

// The objects of a large world: crates, posts, lifts. All objects of the loaded cells are in one ecs world, with the cell's
// number as their room, and in one physics world. A cell that leaves becomes a record, saved bytes, and comes back from that,
// never again from its text. No window, no renderer, no files.
//
//	w: things.World
//	things.init(&w, {size = 4096, low = {-8, -8}, high = {7, 7}, floor = -2048}) or_return
//	defer things.destroy(&w)
//
//	starts := things.parse(text, cell, 4096) or_return     // any thread
//	things.enter(&w, cell, ground, starts) or_return       // the cell is loaded
//	things.set_active(&w, cell, true)                      // it is near
//	for ... do things.step(&w) or_return                   // 60 a second
//	things.leave(&w, cell) or_return                       // before the ground is freed
//
// Two sorts of rules. Those by the clock, such as a Mover, take any length of time, a sixtieth or three hours, and give the same either
// way. They run in each step in active cells, every SLOW steps in the others, and not at all for a cell that isn't
// loaded. Those for each step may only look at active cells. Physics is neither: it runs for all loaded cells, and
// what is at rest costs next to nothing.
//
// Same calls, same bytes. All calls but parse from one thread.
package things

import "core:math"
import "core:math/linalg"
import "core:slice"
import "../lib/cells"
import "../lib/ecs"
import "../lib/physics"

STEP :: f32(1.0) / 60      // seconds
STEPS_A_SECOND :: 60
SLOW :: 15                 // steps between two turns of a cell that isn't active
METRE :: 32                // units

// ---- Parts of an object

// Place in the list of things.
Thing :: struct {number: u32}

// In the world's units, so good for about 2 km: 32-bit numbers have steps of 0.1 mm there.
Place :: physics.Place

// It can be pushed and falls. All of them come into the world at rest.
Loose :: struct {
	home:   Place,     // where it last lay at rest
	settle: bool,      // it was stopped while it moved: wake it when its cell is active, when there is ground on all sides
}

// Goes from one end to the other on its own, by the clock.
Mover :: struct {
	from, to: [3]f32,
	begun:    u64,     // the clock when it left `from`
	travel:   u32,     // steps from end to end
	loops:    bool,    // back and forth for ever, else it stays at `to`
}

Body :: struct {
	handle: physics.Handle,
	still:  bool,          // picture cache: a loose body last seen asleep, never saved
	loaded: bool,          // a mover far away with a loose thing on it
}

// ---- The world

Error :: enum {
	None,
	Not_Ready,       // no init, or the cell isn't loaded
	Already_There,   // the cell is loaded
	Bad_Value,
	Bad_Text,
	No_Number,       // an object without a number
	Number_Twice,
	Unknown_Thing,   // not in the lists
	Outside,         // an object that isn't in the cell it is listed in
	Damaged,         // a record that isn't one, or doesn't fit this world
	Out_Of_Memory,
}

Def :: struct {
	size:      f32,          // of a cell's side
	low, high: cells.Cell,   // the cells there are, both included
	floor:     f32,          // what falls below this has left the world
	room:      int,          // objects in loaded cells to have memory for from the start. More may come, but then a cell takes
	                         // milliseconds now and then, while lists are copied to a larger place
	lists:     ^Lists,       // only read, and there as long as the world. Nil: Boxer's own
}

World :: struct {
	def:     Def,
	clock:   u64,            // steps since the game began
	objects: ecs.World,
	bodies:  physics.World,
	thing:   ecs.Kind(Thing),
	place:   ecs.Kind(Place),
	loose:   ecs.Kind(Loose),
	mover:   ecs.Kind(Mover),
	body:    ecs.Kind(Body),
	cells:   map[u32]Cell,   // by number: loaded ones, and those with a record
	lost:    int,            // things that left the world and were put back. Should stay 0
	list:    [dynamic]ecs.Handle,
	near:    [dynamic]physics.Handle,
	shapes:  [dynamic]physics.Shape,
}

Cell :: struct {
	loaded, active: bool,
	visited:        bool,    // its text was used: from now on only records count
	ground:         physics.Handle,
	records:        [dynamic][]byte,      // of a cell that isn't loaded: its own, and one for each thing that came later
}

init :: proc(w: ^World, def: Def) -> Error {
	if !(def.size > 0) || def.low.x > def.high.x || def.low.y > def.high.y do return .Bad_Value
	lists := or_boxer(def.lists)
	if len(lists.things) == 0 || len(lists.things) > MOST do return .Bad_Value
	for e in lists.things do if e.count < 1 || e.count > len(e.shapes) do return .Bad_Value
	w^ = {def = def}
	w.def.lists = lists
	ready := false
	defer if !ready do destroy(w)
	add_kinds(w) or_return
	if physics.init(&w.bodies, {gravity = {0, 0, -9.8 * METRE}, metre = METRE}) != .None do return .Out_Of_Memory
	if lists.solids != nil && lists.solids(&w.bodies) != .None do return .Out_Of_Memory
	make_room(w, def.room) or_return
	ready = true
	return .None
}

// An empty list of objects with every part one can have.
@(private)
add_kinds :: proc(w: ^World) -> Error {
	if ecs.init(&w.objects) != .None do return .Out_Of_Memory
	fine :: proc(p: Place) -> bool {
		for v in p.at do if v - v != 0 do return false
		l := p.turn.x * p.turn.x + p.turn.y * p.turn.y + p.turn.z * p.turn.z + p.turn.w * p.turn.w
		return abs(l - 1) < 1e-3
	}
	oops: [5]ecs.Error
	w.thing, oops[0] = ecs.register(&w.objects, Thing, "thing", 1)      // add_body checks the number
	w.place, oops[1] = ecs.register(&w.objects, Place, "place", 1, check = proc(v: ^Place) -> bool {return fine(v^)})
	w.loose, oops[2] = ecs.register(&w.objects, Loose, "loose", 1, check = proc(v: ^Loose) -> bool {return fine(v.home)})
	w.mover, oops[3] = ecs.register(&w.objects, Mover, "mover", 1, check = proc(v: ^Mover) -> bool {
		return v.travel > 0 && fine({v.from, 1}) && fine({v.to, 1})
	})
	w.body, oops[4] = ecs.register(&w.objects, Body, "body", 1, saved = false)
	for e in oops do if e != .None do return .Out_Of_Memory
	return .None
}

// The packages have no call for it, but what they have grown to they keep: so many objects come and go once.
@(private)
make_room :: proc(w: ^World, count: int) -> Error {
	// Of its own, because a game's first thing may be one that can't be loose.
	shapes := [1]physics.Shape{{solid = physics.Box{{16, 16, 16}}, place = {turn = 1}, density = WOOD, friction = 0.6}}
	for i in 0 ..< count {
		object, err := ecs.create(&w.objects, {0, u32(i + 1)})
		if err != .None do return .Out_Of_Memory
		kind := physics.Kind.Free if i % 2 == 0 else .Fixed
		at := [3]f32{f32(i % 256), f32(i / 256), 0} * 2 * METRE
		body, oops := physics.create(&w.bodies, {number = u64(i + 1), kind = kind, place = {at, 1}, asleep = true, shapes = shapes[:]})
		if oops != .None do return .Out_Of_Memory
		append(&w.near, body)
		if ecs.add(&w.objects, object, w.thing, Thing{}) != .None do return .Out_Of_Memory
		if ecs.add(&w.objects, object, w.place, physics.HERE) != .None do return .Out_Of_Memory
		if ecs.add(&w.objects, object, w.loose, Loose{}) != .None do return .Out_Of_Memory
		if ecs.add(&w.objects, object, w.mover, Mover{}) != .None do return .Out_Of_Memory
		if ecs.add(&w.objects, object, w.body, Body{}) != .None do return .Out_Of_Memory
	}
	physics.remove_part(&w.bodies, w.near[:])
	ecs.remove_room(&w.objects, 0)
	return .None
}

// The grounds that were lent are the caller's again.
destroy :: proc(w: ^World) {
	ecs.destroy(&w.objects)
	physics.destroy(&w.bodies)
	for _, &c in w.cells do forget_records(&c)
	delete(w.cells)
	delete(w.list)
	delete(w.near)
	delete(w.shapes)
	w^ = {}
}

// The body's number for good. The ground of a cell has the number 0 of its room, which no object can have.
number_of :: proc(id: ecs.ID) -> u64 {return u64(id.room) << 32 | u64(id.number)}

// ---- Time

// Call after a direct impulse between steps. Normal movement is handled by step.
pushed :: proc(w: ^World, h: physics.Handle) {
	n, ok := physics.number_of(&w.bodies, h)
	if !ok do return
	object, found := ecs.find(&w.objects, {u32(n >> 32), u32(n)})
	if !found do return
	if body, yes := ecs.get(&w.objects, object, w.body); yes do body.still = false
}

// One step of 1/60 second.
step :: proc(w: ^World) -> Error {
	if w.bodies.impl == nil do return .Not_Ready
	movers := ecs.walk(&w.objects, w.mover, w.body)
	// Lifts usually arrive in cell order. A cell cannot change state during a step.
	last, active := u32(0), false
	for m, body in ecs.next(&movers) {
		room, _ := ecs.room_of(&w.objects, movers.object)
		if room != last do last, active = room, w.cells[room].active
		if !active && (w.clock + u64(room)) % SLOW == 0 do move_slow(w, movers.object)
		if active || body.loaded do drive(w, m, body.handle)
	}
	if physics.step(&w.bodies, STEP) != .None do return .Out_Of_Memory
	w.clock += 1

	// Only what moved is looked at. What has to change cells or be put back waits until the list isn't borrowed any more.
	clear(&w.list)
	for h in physics.moved(&w.bodies) {
		number, _ := physics.number_of(&w.bodies, h)
		object := ecs.find(&w.objects, {u32(number >> 32), u32(number)}) or_continue      // else a body of the caller's
		place, _ := ecs.get(&w.objects, object, w.place)
		place^, _ = physics.place_of(&w.bodies, h)
		loose := ecs.get(&w.objects, object, w.loose) or_continue
		body, _ := ecs.get(&w.objects, object, w.body)
		body.still = physics.asleep(&w.bodies, h)
		if body.still do loose.home = place^
		room, _ := ecs.room_of(&w.objects, object)
		if under(w, place.at) != room || place.at.z < w.def.floor do append(&w.list, object)
	}
	for object in w.list do change_cell(w, object) or_return
	return .None
}

// Where it is at that time.
place_at :: proc(m: Mover, clock: u64) -> [3]f32 {
	gone := clock - min(m.begun, clock)
	travel := u64(m.travel)
	if m.loops {
		gone %= 2 * travel
		if gone > travel do gone = 2 * travel - gone
	}
	return m.from + (m.to - m.from) * (f32(min(gone, travel)) / f32(travel))
}

// Gives it the speed that brings it to its place in the next step. One that is behind, because its cell was far away, catches up
// at twice its own speed at most, or it would throw off what stands on it. A speed that is right already stays: to set one means to look
// through everything that rests.
drive :: proc(w: ^World, m: ^Mover, body: physics.Handle) {
	place, _ := physics.place_of(&w.bodies, body)
	speed, _, _ := physics.motion_of(&w.bodies, body)
	way := place_at(m^, w.clock + 1) - place.at
	wish := way / STEP
	most := 2 * linalg.length(m.to - m.from) / (f32(m.travel) * STEP)
	if fast := linalg.length(wish); fast > most do wish *= most / fast
	if max(abs(way.x), abs(way.y), abs(way.z)) < 0.02 do wish = 0
	if wish == 0 && speed == 0 do return
	off := wish - speed
	if wish != 0 && max(abs(off.x), abs(off.y), abs(off.z)) < 0.5 do return
	physics.set_motion(&w.bodies, body, wish, 0)
}

// A mover far away jumps from turn to turn, which costs physics nothing between them. Not when a loose thing is on it: then it
// goes on evenly in every step, or it would lose its load.
move_slow :: proc(w: ^World, object: ecs.Handle) {
	m, _ := ecs.get(&w.objects, object, w.mover)
	place, _ := ecs.get(&w.objects, object, w.place)
	body, _ := ecs.get(&w.objects, object, w.body)
	thing, _ := ecs.get(&w.objects, object, w.thing)
	body.loaded = false
	above := place^
	above.at.z += METRE / 4        // also what hops
	found: [64]physics.Handle
	d := &w.def.lists.things[thing.number]
	for i in 0 ..< d.count {
		count := physics.overlap(&w.bodies, d.shapes[i].solid, above, found[:], body.handle)
		for h in found[:min(count, len(found))] {
			number, _ := physics.number_of(&w.bodies, h)
			other := ecs.find(&w.objects, {u32(number >> 32), u32(number)}) or_continue
			if _, loose := ecs.get(&w.objects, other, w.loose); loose do body.loaded = true
		}
	}
	if body.loaded do return
	if speed, _, _ := physics.motion_of(&w.bodies, body.handle); speed != 0 do physics.set_motion(&w.bodies, body.handle, 0, 0)
	at := place_at(m^, w.clock + 1)
	if at == place.at do return
	place.at = at
	physics.set_place(&w.bodies, body.handle, place^)
}

// The number of the cell there, 0 outside the world.
under :: proc(w: ^World, at: [3]f32) -> u32 {
	c := cells.from_world({}, at, w.def.size).cell
	if c.x < w.def.low.x || c.y < w.def.low.y || c.x > w.def.high.x || c.y > w.def.high.y do return 0
	return cells.number_of(c)
}

change_cell :: proc(w: ^World, object: ecs.Handle) -> Error {
	place, _ := ecs.get(&w.objects, object, w.place)
	loose, _ := ecs.get(&w.objects, object, w.loose)
	body, _ := ecs.get(&w.objects, object, w.body)
	room := under(w, place.at)
	if room == 0 || place.at.z < w.def.floor {
		w.lost += 1
		place^ = loose.home
		loose.settle = false
		room = under(w, place.at)
		if room == 0 do return .Damaged                       // can't be: things come from a cell
		put_to_rest(w, object) or_return
	}
	if ecs.move_to_room(&w.objects, object, room) != .None do return .Out_Of_Memory
	if w.cells[room].loaded do return .None

	// The cell isn't there. The thing waits in its record, just behind the border, where both cells have the same height.
	loose.settle = true
	record := record_of(w, room) or_return      // the only one in that room
	physics.remove(&w.bodies, body.handle)
	ecs.remove_object(&w.objects, object)
	return keep(w, room, record)
}

// ---- Cells

// `ground` is lent until leave, the starts are only read. After an error nothing has changed. A visited cell comes from its records, whatever
// the starts say, except what is rooted: that is ground and comes from them each time.
enter :: proc(w: ^World, cell: cells.Cell, ground: physics.Ground, starts: []Start, friction: f32 = 0.8) -> (err: Error) {
	if w.bodies.impl == nil do return .Not_Ready
	number := cells.number_of(cell)
	if number == 0 || cell.x < w.def.low.x || cell.y < w.def.low.y || cell.x > w.def.high.x || cell.y > w.def.high.y do return .Bad_Value
	if number not_in w.cells {
		w.cells[number] = {}
		if number not_in w.cells do return .Out_Of_Memory
	}
	c := &w.cells[number]
	if c.loaded do return .Already_There

	if physics.lend_mesh(&w.bodies, number, ground) != .None do return .Bad_Value
	defer if err != .None do physics.remove_mesh(&w.bodies, number)
	clear(&w.shapes)
	if _, e := append(&w.shapes, physics.Shape{solid = physics.Mesh{number}, place = physics.HERE, friction = friction}); e != nil do return .Out_Of_Memory
	for s in starts do if s.rooted {
		if int(s.what) >= len(w.def.lists.rooted) do return .Unknown_Thing
		shape := w.def.lists.rooted[s.what].shape
		shape.place = {s.place.at + linalg.quaternion128_mul_vector3(s.place.turn, shape.place.at), s.place.turn}
		if _, e := append(&w.shapes, shape); e != nil do return .Out_Of_Memory
	}
	oops: physics.Error
	c.ground, oops = physics.create(&w.bodies, {number = number_of({room = number}), kind = .Fixed, place = physics.HERE, shapes = w.shapes[:]})
	if oops != .None do return .Out_Of_Memory
	defer if err != .None do physics.remove(&w.bodies, c.ground)

	before := len(ecs.objects(&w.objects))
	defer if err != .None do take_back(w, before)
	if !c.visited do for s in starts do if !s.rooted do create(w, number, s) or_return
	for record in c.records {
		if _, e := ecs.load(&w.objects, record); e != .None do return .Out_Of_Memory if e == .Out_Of_Memory else .Damaged
	}
	c.loaded, c.active = true, false
	defer if err != .None do c.loaded = false
	clear(&w.list)
	append(&w.list, ..ecs.objects(&w.objects)[before:])
	for object in w.list {
		if room, _ := ecs.room_of(&w.objects, object); room != number do return .Damaged
		add_body(w, object) or_return
	}
	c.visited = true
	forget_records(c)
	return .None
}

// Everything in the cell becomes its record, and its ground is the caller's again. All in one call. After .Out_Of_Memory the world is not to be used any more.
leave :: proc(w: ^World, cell: cells.Cell) -> Error {
	number := cells.number_of(cell)
	if !w.cells[number].loaded do return .Not_Ready
	c := &w.cells[number]

	clear(&w.near)
	append(&w.near, c.ground)
	for object in ecs.objects(&w.objects) {
		if room, _ := ecs.room_of(&w.objects, object); room != number do continue
		body, _ := ecs.get(&w.objects, object, w.body)
		append(&w.near, body.handle)
		if loose, ok := ecs.get(&w.objects, object, w.loose); ok do loose.settle |= !physics.asleep(&w.bodies, body.handle)
	}
	record := record_of(w, number) or_return
	keep(w, number, record) or_return

	leaning(w, cell)
	for object in w.list {
		body, _ := ecs.get(&w.objects, object, w.body)
		loose, _ := ecs.get(&w.objects, object, w.loose)
		loose.settle |= !physics.asleep(&w.bodies, body.handle)
		append(&w.near, body.handle)
	}
	physics.remove_part(&w.bodies, w.near[:])
	physics.remove_mesh(&w.bodies, number)
	ecs.remove_room(&w.objects, number)
	c.loaded, c.active, c.ground = false, false, 0
	for object in w.list do add_body(w, object) or_return
	return .None
}

// Into w.list: things of other cells that touch the ground or a thing of this one, and everything they fell asleep with.
// They would wake and fall when it goes, so they are put to rest where they are.
leaning :: proc(w: ^World, cell: cells.Cell) {
	clear(&w.list)
	number := cells.number_of(cell)
	MARGIN :: 10 * METRE         // no thing is larger
	lo := [2]f32{f32(cell.x), f32(cell.y)} * w.def.size - MARGIN
	hi := lo + w.def.size + 2 * MARGIN
	add :: proc(w: ^World, number: u32, h: physics.Handle) {
		n, _ := physics.number_of(&w.bodies, h)
		object, ok := ecs.find(&w.objects, {u32(n >> 32), u32(n)})
		if !ok || slice.contains(w.list[:], object) do return
		if _, ok = ecs.get(&w.objects, object, w.loose); !ok do return
		if room, _ := ecs.room_of(&w.objects, object); room != number do append(&w.list, object)
	}
	// Keep loose-object order, but fetch a body only near the departing cell.
	for object in ecs.owners(&w.objects, w.loose) {
		place, _ := ecs.get(&w.objects, object, w.place)
		if place.at.x < lo.x || place.at.y < lo.y || place.at.x > hi.x || place.at.y > hi.y do continue
		if room, _ := ecs.room_of(&w.objects, object); room == number do continue
		body, _ := ecs.get(&w.objects, object, w.body)
		touches: [256]physics.Touching
		count := physics.touching(&w.bodies, body.handle, touches[:])
		for t in touches[:min(count, len(touches))] {
			n, _ := physics.number_of(&w.bodies, t.other)
			other, found := ecs.find(&w.objects, {u32(n >> 32), u32(n)})
			room, _ := ecs.room_of(&w.objects, other)
			if t.other != w.cells[number].ground && (!found || room != number) do continue
			group: [256]physics.Handle      // shortcut: of a larger heap the rest wakes and falls, over 500 m away. Larger when there are such heaps
			n_group := physics.group_of(&w.bodies, body.handle, group[:])
			for h in group[:min(n_group, len(group))] do add(w, number, h)
			break
		}
	}
}

// Of a loaded cell. What was stopped in its movement goes on now.
set_active :: proc(w: ^World, cell: cells.Cell, active: bool) -> Error {
	number := cells.number_of(cell)
	if !w.cells[number].loaded do return .Not_Ready
	c := &w.cells[number]
	if c.active == active do return .None
	c.active = active
	if active {
		it := ecs.walk(&w.objects, w.loose, w.body)
		for loose, body in ecs.next(&it) do if loose.settle {
			if room, _ := ecs.room_of(&w.objects, it.object); room != number do continue
			loose.settle = false
			physics.set_motion(&w.bodies, body.handle, 0, 0)
		}
	} else {
		for object in ecs.owners(&w.objects, w.mover) {
			if room, _ := ecs.room_of(&w.objects, object); room == number do move_slow(w, object)
		}
	}
	return .None
}

// ---- Inside

@(private)
create :: proc(w: ^World, room: u32, s: Start) -> Error {
	object, err := ecs.create(&w.objects, {room, s.number})
	if err != .None do return .Out_Of_Memory if err == .Out_Of_Memory else .Number_Twice
	oops: [3]ecs.Error
	oops[0] = ecs.add(&w.objects, object, w.thing, Thing{s.what})
	oops[1] = ecs.add(&w.objects, object, w.place, s.place)
	#partial switch w.def.lists.things[s.what].kind {
	case .Free:   oops[2] = ecs.add(&w.objects, object, w.loose, Loose{home = s.place, settle = s.settle})
	case .Driven: oops[2] = ecs.add(&w.objects, object, w.mover, s.mover)
	}
	for e in oops do if e != .None do return .Out_Of_Memory
	return .None
}

// For an object that has none. A loose one is at rest until something touches it.
@(private)
add_body :: proc(w: ^World, object: ecs.Handle) -> Error {
	thing, has_thing := ecs.get(&w.objects, object, w.thing)
	place, has_place := ecs.get(&w.objects, object, w.place)
	if !has_thing || !has_place || int(thing.number) >= len(w.def.lists.things) do return .Damaged
	d := &w.def.lists.things[thing.number]
	_, loose := ecs.get(&w.objects, object, w.loose)
	mover, moves := ecs.get(&w.objects, object, w.mover)
	if loose != (d.kind == .Free) || moves != (d.kind == .Driven) do return .Damaged
	if moves do place.at = place_at(mover^, w.clock)
	id, _ := ecs.id_of(&w.objects, object)
	shapes := d.shapes
	h, err := physics.create(&w.bodies, {number = number_of(id), kind = d.kind, place = place^, gravity = 1, asleep = true, shapes = shapes[:d.count]})
	if err != .None do return .Out_Of_Memory if err == .Out_Of_Memory else .Damaged
	if old, ok := ecs.get(&w.objects, object, w.body); ok do old.handle, old.still = h, false
	else if ecs.add(&w.objects, object, w.body, Body{handle = h}) != .None {
		physics.remove(&w.bodies, h)
		return .Out_Of_Memory
	}
	return .None
}

@(private)
put_to_rest :: proc(w: ^World, object: ecs.Handle) -> Error {
	body, _ := ecs.get(&w.objects, object, w.body)
	physics.remove(&w.bodies, body.handle)
	return add_body(w, object)
}

// Undoes a half entered cell: every object from this place in the list on.
@(private)
take_back :: proc(w: ^World, from: int) {
	for len(ecs.objects(&w.objects)) > from {
		object := ecs.objects(&w.objects)[len(ecs.objects(&w.objects)) - 1]
		if body, ok := ecs.get(&w.objects, object, w.body); ok do physics.remove(&w.bodies, body.handle)
		ecs.remove_object(&w.objects, object)
	}
}

@(private)
record_of :: proc(w: ^World, room: u32) -> (data: []byte, err: Error) {
	e: ecs.Error
	data, e = ecs.save_room(&w.objects, room)
	return data, .None if e == .None else .Out_Of_Memory
}

@(private)
keep :: proc(w: ^World, room: u32, record: []byte) -> Error {
	if room not_in w.cells do w.cells[room] = {}
	c := room in w.cells ? &w.cells[room] : nil
	if c != nil {
		if _, e := append(&c.records, record); e == nil do return .None
	}
	delete(record)
	return .Out_Of_Memory
}

@(private)
forget_records :: proc(c: ^Cell) {
	for r in c.records do delete(r)
	delete(c.records)
	c.records = nil
}

@(private)
turn_of :: proc(angles: [3]f32) -> quaternion128 {
	// Pitch about y, yaw about z, roll about x, as a map writes them.
	half := angles * (math.PI / 360)
	about :: proc(axis: int, half: f32) -> quaternion128 {
		v: [3]f32
		v[axis] = math.sin(half)
		return quaternion(x = v.x, y = v.y, z = v.z, w = math.cos(half))
	}
	return about(2, half.y) * about(1, half.x) * about(0, half.z)
}
