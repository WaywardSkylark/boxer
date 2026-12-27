// SPDX-License-Identifier: GPL-2.0-or-later

// Rigid bodies: solid shapes that fall, collide, stack and come to rest, on ground that doesn't move.
//
//	w: physics.World
//	if err := physics.init(&w, {gravity = {0, 0, -9.8}}); err != .None do return err
//	defer physics.destroy(&w)
//
//	ground := [?]physics.Shape{{solid = physics.Box{{50, 50, 1}}, place = {at = {0, 0, -1}, turn = 1}, friction = 0.6}}
//	crate  := [?]physics.Shape{{solid = physics.Box{{0.5, 0.5, 0.5}}, place = physics.HERE, density = 200, friction = 0.6}}
//	physics.create(&w, {number = 1, kind = .Fixed, place = physics.HERE, shapes = ground[:]})
//	body, err := physics.create(&w, {number = 2, kind = .Free, place = {at = {0, 0, 5}, turn = 1}, gravity = 1, shapes = crate[:]})
//
//	for _ in 0 ..< 120 do physics.step(&w, 1.0 / 60)
//	place, _ := physics.place_of(&w, body)
//
// Units are the caller's, any axis may be up. World_Def.metre says how many of them make a metre, because some limits
// are lengths: contacts keep about 5 mm of overlap, up to 1 cm under a stack, and a body slower than 5 cm/s on average
// for half a second or more may fall asleep. Meant for moving shapes of 0.1 to 10 metres, on ground of any size, within
// 2 km of the centre: further out 32-bit places are too coarse. That centre is wherever the caller put it: all places
// are relative to it. A larger world would need a call that takes the same whole number of cells from every place and
// tree box, which rounds nothing if the cells' size is a power of two. Not made, as nobody needs it yet.
// Steps of 1/120 to 1/30 second. The mass of touching bodies should differ by less than about 10 to 1 when the heavy one
// is on top.
// Nothing slows a rolling ball down on level ground, and it keeps awake what it touches.
//
// Same calls, same bytes: the result depends on the bodies' numbers and values, the calls and the steps. Not on the order
// in which bodies were created between two steps, nor on handles, addresses, or Linux or Windows. It holds between
// programs made from the same source with the same compiler for the same processor features.
//
// Threads: one at a time changes a world. The queries and everything else that only reads may run on several threads
// together between changes.
package physics

import "base:runtime"

// A copy is the same world.
World :: struct {
	// Private.
	impl: ^State,
}

Error :: enum {
	None,
	Not_Ready,         // no init, or after destroy
	Gone,              // the handle is stale: its body was removed. Or no joint has that number
	No_Number,         // number 0
	Number_Taken,      // a body, a joint, or a solid of the same type, has this number
	Bad_Value,         // not finite, a size or step that isn't above 0, a turn that isn't of length 1, a negative factor
	Bad_Shape,         // no shapes, points that enclose nothing, too many corners, a mesh on a body that isn't .Fixed
	Unknown_Solid,     // a hull or mesh number that isn't in the world
	In_Use,            // a hull or mesh that a body still has
	Wrong_Kind,        // a speed for a .Fixed body, a push on one that isn't .Free
	Too_Many,
	Damaged,           // load: not a saved world, cut short, or its numbers contradict each other
	Newer_Format,      // load: written by a later version of this package
	Out_Of_Memory,
	Torn,              // save_part: a joint with only one of its bodies in the list
}

World_Def :: struct {
	gravity:   [3]f32,   // units per second, per second
	metre:     f32,      // units in a metre, 0 is 1. Quake III's scale is 32
	sub_steps: int,      // parts each step is solved in, 0 is 4. More is stiffer and slower
}

init :: proc(w: ^World, def: World_Def, allocator := context.allocator) -> Error {
	def := def
	if def.metre == 0 do def.metre = 1
	if def.sub_steps == 0 do def.sub_steps = 4
	if !fine_def(def) do return .Bad_Value
	s, oops := new(State, allocator)
	if oops != nil do return .Out_Of_Memory
	s.allocator, s.def = allocator, def
	s.hulls.allocator, s.meshes.allocator = allocator, allocator
	prepare_state(s)
	w.impl = s
	return .None
}

// Frees everything. A second call does nothing.
destroy :: proc(w: ^World) {
	s := w.impl
	if s == nil do return
	for _, h in s.hulls do hull_free(h, s.allocator)
	for _, m in s.meshes do give_back(m, s.allocator)
	delete(s.hulls)
	delete(s.meshes)
	empty_state(s)
	free(s, s.allocator)
	w.impl = nil
}

// Wakes all bodies.
set_gravity :: proc(w: ^World, gravity: [3]f32) -> Error {
	if w.impl == nil do return .Not_Ready
	if !fine_v(gravity) do return .Bad_Value
	s := w.impl
	s.def.gravity = gravity
	for h in s.order do wake(s, u32(h))
	by_number(s)
	for slot in s.awake do refresh(s, &s.slots[slot])
	return .None
}

// ---- Shapes

Place :: struct {
	at:   [3]f32,
	turn: quaternion128,   // of length 1. Zeroes are refused: HERE is the place without a move or turn
}
HERE :: Place{turn = 1}

Sphere :: struct {radius: f32}
Capsule :: struct {a, b: [3]f32, radius: f32}   // the line from a to b, thickened
Box :: struct {half: [3]f32}                    // half of each side
Hull :: struct {number: u32}                    // from add_hull
Mesh :: struct {number: u32}                    // from add_mesh

Solid :: union #no_nil {Sphere, Capsule, Box, Hull, Mesh}

// Two touching shapes rub with sqrt(a.friction * b.friction) and bounce with the larger bounce.
Shape :: struct {
	solid:    Solid,
	place:    Place,   // in the body
	density:  f32,     // mass for each cubic unit. Above 0 in at least one shape of a .Free body, unused in others
	friction: f32,     // 0 is ice. A body stays on a slope up to the angle whose tangent this is
	bounce:   f32,     // 0 to 1: the part of the speed it comes back with. Below 1 metre a second nothing bounces
}

// Hulls and meshes are kept once in the world, however many bodies use them. The caller numbers them, because a save
// holds the number and not the points. The points are copied.
MAX_HULL_CORNERS :: 64

// The smallest convex solid around the points. Points inside it don't matter.
add_hull :: proc(w: ^World, number: u32, points: [][3]f32) -> Error {
	s := w.impl
	if s == nil do return .Not_Ready
	if number == 0 do return .No_Number
	if number in s.hulls do return .Number_Taken
	if reserve(&s.hulls, len(s.hulls) + 1) != nil do return .Out_Of_Memory
	s.hulls[number] = hull_make(points, s.def.metre * THIN, s.allocator) or_return
	return .None
}

// Triangles for the ground, solid from the side where their corners run counter-clockwise. A thing that slides over the
// edge between two triangles that lie flat doesn't catch on it, if they share their corners by index. Triangles
// without area are skipped. Hit.triangle is the place in this list.
// Where two meshes meet, things that cross the border at speed get a hard knock: use make_ground for ground in pieces.
add_mesh :: proc(w: ^World, number: u32, points: [][3]f32, triangles: [][3]u32) -> Error {
	s := w.impl
	if s == nil do return .Not_Ready
	if number == 0 do return .No_Number
	if number in s.meshes do return .Number_Taken
	if reserve(&s.meshes, len(s.meshes) + 1) != nil do return .Out_Of_Memory
	s.meshes[number] = mesh_make(points, triangles, len(triangles), s.allocator, s.allocator) or_return
	return .None
}

// A mesh made outside a world: that takes 2 microseconds for each triangle, and any thread may do it.
Ground :: struct {
	// Private.
	impl: ^Mesh_Data,
}

// Only the first `solid` triangles are ground. Those after them tell how it goes on beyond the rim, where another mesh lies,
// so that nothing catches on the border: each triangle there that shares an edge with this mesh, and the other mesh has to
// have the same corners along the border. The points are copied. All of it is in `allocator`, so with an arena freeing that is enough.
make_ground :: proc(points: [][3]f32, triangles: [][3]u32, solid: int, allocator := context.allocator) -> (ground: Ground, err: Error) {
	ground.impl, err = mesh_make(points, triangles, solid, allocator, context.temp_allocator)
	return
}

// .In_Use while a world has it, and then nothing is freed.
delete_ground :: proc(ground: Ground, allocator := context.allocator) -> Error {
	if ground.impl == nil do return .None
	if ground.impl.lent do return .In_Use
	mesh_free(ground.impl, allocator)
	return .None
}

// Like add_mesh, but the world only borrows it, until remove_mesh or destroy. One world at a time, or it is .In_Use.
lend_mesh :: proc(w: ^World, number: u32, ground: Ground) -> Error {
	s := w.impl
	if s == nil do return .Not_Ready
	if number == 0 do return .No_Number
	if ground.impl == nil do return .Bad_Shape
	if ground.impl.lent do return .In_Use
	if number in s.meshes do return .Number_Taken
	if reserve(&s.meshes, len(s.meshes) + 1) != nil do return .Out_Of_Memory
	s.meshes[number] = ground.impl
	ground.impl.lent = true
	return .None
}

remove_hull :: proc(w: ^World, number: u32) -> Error {
	if w.impl == nil do return .Not_Ready
	h, ok := w.impl.hulls[number]
	if !ok do return .Unknown_Solid
	if h.users > 0 do return .In_Use
	hull_free(h, w.impl.allocator)
	delete_key(&w.impl.hulls, number)
	return .None
}
remove_mesh :: proc(w: ^World, number: u32) -> Error {
	if w.impl == nil do return .Not_Ready
	m, ok := w.impl.meshes[number]
	if !ok do return .Unknown_Solid
	if m.users > 0 do return .In_Use
	give_back(m, w.impl.allocator)
	delete_key(&w.impl.meshes, number)
	return .None
}

// ---- Bodies

// A body while the program runs: slot in the low half, generation in the high half. 0 is none. Never saved.
Handle :: distinct u64

Kind :: enum u8 {
	Fixed,    // never moves
	Driven,   // moves at the speed the caller gives, and nothing stops it: a lift, a door
	Free,     // moves by gravity, pushes and contacts
}

Body_Def :: struct {
	number:  u64,       // the body for good, in saves and on the network. An ecs.ID fits
	kind:    Kind,
	place:   Place,
	speed:   [3]f32,    // of the centre of mass, or of the place of a body without mass. Units a second
	spin:    [3]f32,    // radians a second, around this axis
	gravity: f32,       // factor on the world's gravity: 1 is normal, 0 floats
	asleep:  bool,      // a .Free body that rests here until something touches it
	shapes:  []Shape,   // one or more, copied. They stay the same as long as the body lives
}

create :: proc(w: ^World, def: Body_Def) -> (body: Handle, err: Error) {
	s := w.impl
	if s == nil do return 0, .Not_Ready
	if def.number == 0 do return 0, .No_Number
	if def.number in s.numbers do return 0, .Number_Taken
	place, straight := fine_place(def.place)
	if !straight || !fine_v(def.speed) || !fine_v(def.spin) || !fine(def.gravity) do return 0, .Bad_Value
	if def.kind == .Fixed && (def.speed != 0 || def.spin != 0) do return 0, .Wrong_Kind
	if len(def.shapes) == 0 do return 0, .Bad_Shape
	if len(def.shapes) > 1 << 30 || len(s.slots) > 1 << 30 do return 0, .Too_Many

	b := Body{number = def.number, kind = def.kind, place = place, speed = def.speed, spin = def.spin, factor = def.gravity, asleep = def.asleep && def.kind == .Free}
	if b.asleep do b.speed, b.spin = 0, 0
	return enter(s, b, def.shapes)
}

// Wakes what touched it or was joined to it. Its joints go too.
remove :: proc(w: ^World, body: Handle) -> Error {return remove_part(w, {body})}

// Many at once, those of a room for instance. Far sooner than one after another. If one of them is .Gone, none is removed.
remove_part :: proc(w: ^World, list: []Handle) -> Error {
	s := w.impl
	if s == nil do return .Not_Ready
	for body in list do body_of(s, body) or_return
	for body in list {
		s.slots[u32(body)].leaving = true
		wake(s, u32(body))
	}
	for k in s.resting do if s.slots[k.other].leaving do wake(s, k.owner)
	for l in s.links do if s.slots[l.a].leaving || s.slots[l.b].leaving {
		wake(s, l.a)
		wake(s, l.b)
	}
	by_number(s)

	forget_leaving(s)
	kept := 0
	for body in s.order do if !s.slots[u32(body)].leaving {
		s.order[kept] = body
		kept += 1
	}
	resize(&s.order, kept)
	for body in list {
		slot := u32(body)
		b := &s.slots[slot]
		if !b.leaving do continue               // twice in the list
		tree := &s.fixed if b.kind == .Fixed else &s.loose
		for p in b.pieces {
			users(s, p.solid, -1)
			tree_remove(tree, p.leaf)
		}
		delete(b.pieces, s.allocator)
		delete_key(&s.numbers, b.number)
		b^ = {generation = b.generation + 1}
		if b.generation != 0 do append(&s.vacant, slot)   // after its last generation a slot is not used again
	}
	return .None
}

alive :: proc(w: ^World, body: Handle) -> bool {
	_, _, err := body_of(w.impl, body)
	return err == .None
}
find :: proc(w: ^World, number: u64) -> (body: Handle, ok: bool) {
	if w.impl == nil do return 0, false
	slot := w.impl.numbers[number] or_return
	return Handle(u64(w.impl.slots[slot].generation) << 32 | u64(slot)), true
}
number_of :: proc(w: ^World, body: Handle) -> (number: u64, ok: bool) {
	b, _, err := body_of(w.impl, body)
	if err != .None do return
	return b.number, true
}

// Every body, by number, lowest first. Borrowed until a body is created, removed or loaded.
bodies :: proc(w: ^World) -> []Handle {
	return w.impl.order[:] if w.impl != nil else nil
}

place_of :: proc(w: ^World, body: Handle) -> (place: Place, ok: bool) {
	b, _, err := body_of(w.impl, body)
	if err != .None do return
	return b.place, true
}
motion_of :: proc(w: ^World, body: Handle) -> (speed, spin: [3]f32, ok: bool) {
	b, _, err := body_of(w.impl, body)
	if err != .None do return
	return b.speed, b.spin, true
}
// The bodies that moved in the last step, by number. Borrowed until the next step, removal or load.
moved :: proc(w: ^World) -> []Handle {return w.impl.moved[:] if w.impl != nil else nil}

// The centre of mass in the world. Only a .Free body has a mass.
mass_of :: proc(w: ^World, body: Handle) -> (mass: f32, centre: [3]f32, ok: bool) {
	b, _, err := body_of(w.impl, body)
	if err != .None do return
	return b.mass, b.centre, true
}
asleep :: proc(w: ^World, body: Handle) -> bool {
	b, _, err := body_of(w.impl, body)
	return err == .None && b.asleep
}

// Fills `out` with the bodies that fell asleep together with this one, itself included, and returns how many there are. Is `out`
// too short, it gets some of them. When awake: itself and the .Free bodies it is joined to, over other joints too. Save and remove a group as a whole, or the rest falls.
group_of :: proc(w: ^World, body: Handle, out: []Handle) -> (count: int) {
	s := w.impl
	_, slot, err := body_of(s, body)
	if err != .None do return 0
	at := slot
	for {
		if count < len(out) do out[count] = Handle(u64(s.slots[at].generation) << 32 | u64(at))
		count += 1
		at = s.slots[at].ring if s.slots[slot].asleep else s.slots[at].mate
		if at == slot do break
	}
	sort_by(out[:min(count, len(out))], s, proc(s: ^State, a, b: ^Handle) -> bool {return s.slots[u32(a^)].number < s.slots[u32(b^)].number})
	return
}

// These wake the body, and what it touches.
// set_place jumps: nothing between is hit, and the body may end up inside another, which pushes them apart.
set_place :: proc(w: ^World, body: Handle, place: Place) -> Error {
	b, slot := body_of(w.impl, body) or_return
	fixed, ok := fine_place(place)
	if !ok do return .Bad_Value
	s := w.impl
	wake(s, slot)
	wake_on(s, slot)
	by_number(s)
	b.place, b.centre = fixed, to_world(fixed, b.middle)
	refresh(s, b, force = true)
	return .None
}
set_motion :: proc(w: ^World, body: Handle, speed, spin: [3]f32) -> Error {
	b, slot := body_of(w.impl, body) or_return
	if b.kind == .Fixed do return .Wrong_Kind
	if !fine_v(speed) || !fine_v(spin) do return .Bad_Value
	b.speed, b.spin = speed, spin
	return roused(w.impl, slot)
}
set_gravity_factor :: proc(w: ^World, body: Handle, factor: f32) -> Error {
	b, slot := body_of(w.impl, body) or_return
	if b.kind != .Free do return .Wrong_Kind
	if !fine(factor) do return .Bad_Value
	b.factor = factor
	return roused(w.impl, slot)
}

// A blow at a point in the world: mass times change of speed. For a force that lasts, push each step with force * dt.
push :: proc(w: ^World, body: Handle, blow, at: [3]f32) -> Error {
	b, slot := body_of(w.impl, body) or_return
	if b.kind != .Free do return .Wrong_Kind
	speed := b.speed + blow / b.mass
	spin := b.spin + rotate(b.place.turn, times(b.loosening, unrotate(b.place.turn, cross(at - b.centre, blow))))
	if !fine_v(blow) || !fine_v(at) || !fine_v(speed) || !fine_v(spin) do return .Bad_Value
	b.speed, b.spin = speed, spin
	return roused(w.impl, slot)
}

// ---- Time

// Moves the world on by dt seconds, up to 1, the same dt each time. Memory is asked for before anything moves, so after
// .Out_Of_Memory everything is where it was. Nothing moves faster than 500 metres a second, or turns by more than half a
// radian in a sub-step.
step :: proc(w: ^World, dt: f32) -> Error {return take_step(w.impl, dt)}

// ---- Questions
//
// None of them changes anything or allocates. `skip` is a body to leave out, 0 for none. Of two hits at the same distance
// the body with the lower number is given, and of several it began inside, the deepest. What can't be asked, such as a
// size of 0 or a mesh to sweep, finds nothing.
//
// The triangles of a mesh count from their front only, and only for what has its middle in front of them.

Hit :: struct {
	body:     Handle,
	shape:    int,      // place in the body's shapes
	triangle: int,      // place in the mesh's triangles, -1 for other solids
	at:       [3]f32,   // where they touch, in the world
	normal:   [3]f32,   // out of the body that was hit
	part:     f32,      // of the move that was free, 0 to 1. A sweep stops half a millimetre before it touches
	depth:    f32,      // above 0 when it already began inside: this far along the normal gets it out
}

// `group`: also leaves out the bodies with numbers from its first up to, but not with, its second. For a machine of many bodies.
ray :: proc(w: ^World, from, move: [3]f32, skip: Handle = 0, group: [2]u64 = 0) -> (hit: Hit, found: bool) {
	return ask_ray(w.impl, from, move, skip, group)
}

// The shape goes along the line without turning. It may be any solid but a mesh.
sweep :: proc(w: ^World, solid: Solid, place: Place, move: [3]f32, skip: Handle = 0) -> (hit: Hit, found: bool) {
	return ask_sweep(w.impl, solid, place, move, skip)
}

// Fills `out` with the bodies the solid touches, by number, and returns how many there are, also when `out` is shorter.
overlap :: proc(w: ^World, solid: Solid, place: Place, out: []Handle, skip: Handle = 0) -> (count: int) {
	return ask_overlap(w.impl, solid, place, out, skip)
}

// Where a body touches others now, or will within a few centimetres. For tests, and for drawing them. Sorted by the other
// body's number, its shape, its triangle and this body's shape. Fills `out` and returns how many there are. When there are
// more than `out` holds, it gives any of them.
Touching :: struct {
	other:           Handle,
	shape, on_shape: int,      // the other's, and this body's
	triangle:        int,
	at, normal:      [3]f32,   // out of the other
	gap:             f32,      // below 0 when they overlap
}
touching :: proc(w: ^World, body: Handle, out: []Touching) -> (count: int) {
	return ask_touching(w.impl, body, out)
}

// What pushed on a body at the end of the last step, point by point: whether a foot carries weight, or slips. A sleeping body
// is still pushed. Forces in the last sub-step, so at an impact not the average of the step. Sorted like Touching when all fit.
// A save has the pushes but not how long a step was: between a load and the first step after it they are given as if this
// world's last step had made them, or one of 1/60 second in a world that hasn't had any.
Pressing :: struct {
	other:           Handle,
	shape, on_shape: int,      // the other's, and this body's
	triangle:        int,
	at:              [3]f32,
	push:            f32,      // straight away from the other
	rub:             [3]f32,   // along its surface, on this body. It slips where this is as long as friction allows
}
pressing :: proc(w: ^World, body: Handle, out: []Pressing) -> (count: int) {
	return ask_pressing(w.impl, body, out)
}

// How fast the body moves at that point of the world, its spin included.
//
// For a player that isn't a body: sweep down to find what is underfoot, add speed_at(hit.body, hit.at) to the player's
// own speed, and push(hit.body, ...) with the player's weight if the body should feel it.
speed_at :: proc(w: ^World, body: Handle, at: [3]f32) -> (speed: [3]f32, ok: bool) {
	b, _, err := body_of(w.impl, body)
	if err != .None do return
	return b.speed + cross(b.spin, at - b.centre), true
}

// ---- Saving

// All bodies with their shapes, motion, sleep, contacts and joints, and the world's settings. Hulls and meshes only by number
// and checksum. The caller frees the bytes. Same world, same bytes.
save :: proc(w: ^World, allocator := context.allocator) -> (data: []byte, err: Error) {
	return do_save(w.impl, nil, true, allocator)
}

// The same for some bodies, those of a room for instance, in any order. Contacts with bodies that aren't in the list
// are left out: a thing that rested on one of those may settle a little when it wakes. A joint with one is .Torn.
// Loaded again, what slept on something that was left out sleeps on if it touches anything there, and wakes when that goes. If
// it touches nothing it wakes at once, and falls. So load the ground first.
save_part :: proc(w: ^World, list: []Handle, allocator := context.allocator) -> (data: []byte, err: Error) {
	return do_save(w.impl, list, false, allocator)
}

// Replaces all bodies and settings, and leaves hulls and meshes as they are: those the save names have to be there, made
// from the same points, or it is .Unknown_Solid and `solid` is the number. All of it is checked first: after an error
// nothing has changed. Old handles are stale afterwards. A world loaded goes on byte for byte like the one that was saved.
load :: proc(w: ^World, data: []byte) -> (solid: u32, err: Error) {return do_load(w.impl, data, true)}

// Adds the bodies of a save to those in the world, whose settings stay. A number that is there already is
// .Number_Taken. After an error nothing has changed.
load_part :: proc(w: ^World, data: []byte) -> (solid: u32, err: Error) {return do_load(w.impl, data, false)}

// ---- Inside

@(private)
State :: struct {
	allocator:    runtime.Allocator,
	def:          World_Def,
	hulls:        map[u32]^Hull_Data,
	meshes:       map[u32]^Mesh_Data,
	using bodies: Bodies,
}

// What load replaces.
@(private)
Bodies :: struct {
	slots:           [dynamic]Body,
	vacant:          [dynamic]u32,
	order:           [dynamic]Handle,       // by number
	numbers:         map[u64]u32,
	fixed, loose:    Tree,                  // leaves: a is the slot, b the piece
	first:           u32,                   // the generation of new slots
	dt:              f32,                   // the last step's

	// Slots by number: .Free ones that are awake, and all .Driven ones.
	awake, driven:   [dynamic]u32,
	unsorted:        bool,                  // awake has got new ones, and their contacts are still in resting
	moved:           [dynamic]Handle,
	// The contacts of the last step, in order, and those of sleeping owners, in any order. Both lists have room for all.
	kept, next_kept: [dynamic]Kept,
	resting:         [dynamic]Kept,
	links:           [dynamic]Link,         // the joints, by number

	// Only used within a step.
	energy:          Counter,
	pairs:           [dynamic]Pair,
	contacts:        [dynamic]Contact,
	nearby:          [dynamic]i32,          // these four for one solid on one mesh
	facets:          [dynamic]Facet,
	corners:         [dynamic]Touch,
	queue:           [dynamic]i32,
	movers:          [dynamic]Mover,
	sorted:          [dynamic]u32,
	batch:           [dynamic]u8,
	turns:           [dynamic]Turn_Of,
	wides:           [dynamic]Wide,
	softness:        Softness,
	rows:            [dynamic]Row,
	again:           [dynamic]u32,
}

@(private)
Body :: struct {
	number:        u64,          // 0 in a vacant slot
	generation:    u32,
	kind:          Kind,
	asleep:        bool,
	place:         Place,
	centre:        V3,           // of mass, in the world. A .Free body's place follows from it
	middle:        V3,           // the same in the body
	speed, spin:   V3,
	factor:        f32,
	mass:          f32,          // this and the two below only for .Free
	inertia:       M3,           // in the body's axes
	loosening:     M3,           // its inverse
	reach, thin:   f32,          // the furthest point from the centre, and the smallest radius of a shape
	still:         f32,          // seconds at rest, less what it moved
	leaving:       bool,         // only inside remove_part
	ring:          u32,          // the next of the sleeping group
	mate:          u32,          // and of the free bodies joined together
	link:          i32,          // its first joint, from 1
	mover:         i32,          // within a step: its place there
	busy:          u64,          // and the batches it is in
	pieces:        []Piece,
}

@(private)
Piece :: struct {
	using shape: Shape,
	leaf:        i32,
	world:       Place,
	lo, hi:      V3,             // where it can touch something in the next step
}

@(private)
prepare_state :: proc(s: ^State) {
	a := s.allocator
	s.bodies = {dt = 1.0 / 60}
	s.slots.allocator, s.vacant.allocator, s.order.allocator, s.numbers.allocator = a, a, a, a
	s.awake.allocator, s.driven.allocator, s.moved.allocator = a, a, a
	s.kept.allocator, s.next_kept.allocator, s.resting.allocator = a, a, a
	s.pairs.allocator, s.contacts.allocator, s.movers.allocator, s.sorted.allocator, s.batch.allocator = a, a, a, a, a
	s.turns.allocator, s.wides.allocator = a, a
	s.links.allocator, s.rows.allocator, s.again.allocator = a, a, a
	s.nearby.allocator, s.facets.allocator, s.corners.allocator, s.queue.allocator = a, a, a, a
	tree_init(&s.fixed, a)
	tree_init(&s.loose, a)
}

@(private)
empty_state :: proc(s: ^State) {
	for &b in s.slots do delete(b.pieces, s.allocator)
	delete(s.slots)
	delete(s.vacant)
	delete(s.order)
	delete(s.numbers)
	delete(s.fixed.nodes)
	delete(s.loose.nodes)
	delete(s.awake)
	delete(s.driven)
	delete(s.moved)
	delete(s.kept)
	delete(s.next_kept)
	delete(s.resting)
	delete(s.pairs)
	delete(s.contacts)
	delete(s.nearby)
	delete(s.facets)
	delete(s.corners)
	delete(s.queue)
	delete(s.movers)
	delete(s.sorted)
	delete(s.batch)
	delete(s.turns)
	delete(s.wides)
	delete(s.links)
	delete(s.rows)
	delete(s.again)
}

// Puts a body into the world, from the caller or from a save. Its own values have been checked, its shapes have not. If
// this fails nothing has changed.
@(private)
enter :: proc(s: ^State, body: Body, shapes: []Shape, exact := false) -> (handle: Handle, err: Error) {
	b := body
	if len(shapes) == 0 do return 0, .Bad_Shape
	if len(shapes) > 1 << 30 || len(s.slots) > 1 << 30 do return 0, .Too_Many
	oops: runtime.Allocator_Error
	b.pieces, oops = make([]Piece, len(shapes), s.allocator)
	if oops != nil do return 0, .Out_Of_Memory
	made := false
	defer if !made do delete(b.pieces, s.allocator)
	b.thin = max(f32)
	for shape, i in shapes {
		p := &b.pieces[i]
		p.shape = shape
		place, straight := fine_place(shape.place)
		if !straight || !fine(shape.density, shape.friction) || shape.density < 0 || shape.friction < 0 || !(shape.bounce >= 0 && shape.bounce <= 1) do return 0, .Bad_Value
		if !exact do p.place = place
		check_solid(s, shape.solid) or_return
		if _, mesh := shape.solid.(Mesh); mesh && b.kind != .Fixed do return 0, .Bad_Shape
		b.thin = min(b.thin, thin_of(s, shape.solid))
	}
	mass, centre, inertia := bulk_together(s, b.pieces)
	b.middle = centre
	if !exact do b.centre = to_world(b.place, centre)
	if b.kind == .Free {
		if !(mass > 0) || !fine(mass) do return 0, .Bad_Value
		b.mass, b.inertia, b.loosening = mass, inertia, inverse(inertia)
		for column in b.loosening do if !fine_v(column) do return 0, .Bad_Value
	}
	for &p in b.pieces {
		lo, hi := box_around(s, p.solid, p.place)
		lo, hi = lo - centre, hi - centre
		b.reach = max(b.reach, length({max(-lo.x, hi.x), max(-lo.y, hi.y), max(-lo.z, hi.z)}))
	}

	tree := &s.fixed if b.kind == .Fixed else &s.loose
	if len(s.vacant) == 0 {
		// Slot 0 stays empty, so no handle is 0. The list of vacant slots always has room for all of them.
		if len(s.slots) == 0 do if _, e := append(&s.slots, Body{}); e != nil do return 0, .Out_Of_Memory
		if _, e := append(&s.slots, Body{generation = s.first}); e != nil do return 0, .Out_Of_Memory
		if room(&s.vacant, len(s.slots)) != nil {
			pop(&s.slots)
			return 0, .Out_Of_Memory
		}
		append(&s.vacant, u32(len(s.slots) - 1))
	}
	all := len(s.numbers) + 1
	if reserve(&s.numbers, all) != nil || !tree_reserve(tree, len(b.pieces)) || room(&s.awake, all) != nil || room(&s.driven, all) != nil do return 0, .Out_Of_Memory
	slot := s.vacant[len(s.vacant) - 1]
	at := first_not_below(s, s.order[:], b.number)
	b.generation = s.slots[slot].generation
	handle = Handle(u64(b.generation) << 32 | u64(slot))
	if ok, e := inject_at(&s.order, at, handle); !ok || e != nil do return 0, .Out_Of_Memory

	// Nothing below can fail.
	made = true
	pop(&s.vacant)
	s.numbers[b.number] = slot
	b.ring, b.mate = slot, slot
	s.slots[slot] = b
	for &p, i in b.pieces {
		users(s, p.solid, 1)
		p.leaf = tree_add(tree, 0, 0, i32(slot), i32(i))
	}
	refresh(s, &s.slots[slot], force = true)
	if b.kind == .Driven || (b.kind == .Free && !b.asleep) {
		list := &s.driven if b.kind == .Driven else &s.awake
		i := len(list)
		for i > 0 && s.slots[list[i - 1]].number > b.number do i -= 1
		inject_at(list, i, slot)
	}
	return handle, .None
}

@(private)
first_not_below :: proc(s: ^State, list: []Handle, number: u64) -> int {
	low, high := 0, len(list)
	for low < high {
		m := (low + high) / 2
		if s.slots[u32(list[m])].number < number do low = m + 1
		else do high = m
	}
	return low
}

// Reserves for `n`, and more than that when it has to grow.
@(private)
room :: proc(list: ^[dynamic]$T, n: int) -> runtime.Allocator_Error {
	return nil if cap(list) >= n else reserve(list, max(n, 2 * cap(list), 16))
}

@(private)
roused :: proc(s: ^State, slot: u32) -> Error {
	wake(s, slot)
	if s.slots[slot].kind == .Driven do wake_on(s, slot)
	by_number(s)
	refresh(s, &s.slots[slot])
	return .None
}

// In metres.
@(private) THIN :: 0.001        // the least size of anything
@(private) PADDING :: 0.05      // how far a loose body goes beyond what it could reach before the tree has to know
@(private) NEAR :: 0.02         // contacts are made this far ahead, and as far as the two can go in the step
@(private) SHORT :: 0.0005      // a sweep stops this far before

@(private)
body_of :: proc(s: ^State, body: Handle) -> (b: ^Body, slot: u32, err: Error) {
	if s == nil do return nil, 0, .Not_Ready
	slot = u32(body)
	if int(slot) >= len(s.slots) || s.slots[slot].number == 0 || s.slots[slot].generation != u32(body >> 32) do return nil, 0, .Gone
	return &s.slots[slot], slot, .None
}

@(private)
fine_def :: proc(def: World_Def) -> bool {
	return fine_v(def.gravity) && fine(def.metre) && def.metre >= 1e-3 && def.metre <= 1e4 && def.sub_steps >= 1 && def.sub_steps <= 64
}

@(private)
check_solid :: proc(s: ^State, solid: Solid) -> Error {
	thin := s.def.metre * THIN
	switch v in solid {
	case Sphere:
		if !fine(v.radius) || v.radius < thin do return .Bad_Value
	case Capsule:
		if !fine_v(v.a) || !fine_v(v.b) || !fine(v.radius) || v.radius < thin do return .Bad_Value
	case Box:
		if !fine_v(v.half) || min(v.half.x, v.half.y, v.half.z) < thin / 2 do return .Bad_Value
	case Hull:
		if v.number not_in s.hulls do return .Unknown_Solid
	case Mesh:
		if v.number not_in s.meshes do return .Unknown_Solid
	}
	return .None
}

@(private)
users :: proc(s: ^State, solid: Solid, change: int) {
	#partial switch v in solid {
	case Hull: s.hulls[v.number].users += change
	case Mesh: s.meshes[v.number].users += change
	}
}

// The radius of a ball that fits inside.
@(private)
thin_of :: proc(s: ^State, solid: Solid) -> f32 {
	switch v in solid {
	case Sphere: return v.radius
	case Capsule: return v.radius
	case Box: return min(v.half.x, v.half.y, v.half.z)
	case Hull:
		h := s.hulls[v.number]
		least := max(f32)
		for f, i in h.faces do least = min(least, dot(h.normals[i], h.points[h.loops[f.first]] - h.bulk.centre))
		return least
	case Mesh:
	}
	return max(f32)
}
