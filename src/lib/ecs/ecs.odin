// SPDX-License-Identifier: GPL-2.0-or-later

// Objects made of components: one packed array for each kind of component, and an index from object to
// place in it. For a game's own objects, thousands of them, in rooms that come and go.
//
//	Position :: struct {at: [3]f32}
//	Speed    :: struct {by: [3]f32}
//
//	w: ecs.World
//	if err := ecs.init(&w); err != .None do return err
//	defer ecs.destroy(&w)
//	POSITION, _ := ecs.register(&w, Position, "position", 1)
//	SPEED, _    := ecs.register(&w, Speed, "speed", 1)
//
//	ball, err := ecs.create(&w, {room = 3, number = 17})
//	ecs.add(&w, ball, POSITION, Position{{0, 0, 1}})
//	ecs.add(&w, ball, SPEED, Speed{{1, 0, 0}})
//
//	it := ecs.walk(&w, POSITION, SPEED)
//	for position, speed in ecs.next(&it) do position.at += speed.by * dt   // it.object is its handle
//
// Same calls, same result: the order of a walk, and every byte saved, depend only on the calls made on
// the world and their order. Never on threads, addresses, handles or the machine.
//
// Threads: ecs starts none and locks nothing. While several systems run, each may write the values of the
// kinds it declared, and nobody may create, destroy, add, remove, load or register. They record that in
// Commands, one for each system, and the caller applies those afterwards.
//
// Limits: MAX_KINDS kinds, 4 billion objects at once. A kind takes 4 bytes for every slot up to the highest
// object that ever had it, besides its values. Values that own memory are not freed by ecs. Little-endian machines only,
// and so are the saves.
package ecs

import "base:runtime"
import "core:mem"
import "core:slice"
import "core:strings"

#assert(ODIN_ENDIAN == .Little)

MAX_KINDS :: 128

// Only holds a pointer: a copy is the same world, so destroy one of them.
World :: struct {
	// Private.
	impl: rawptr,
}

Error :: enum {
	None,
	Not_Ready,       // no init, or after destroy
	Gone,            // the handle is stale: its object was destroyed
	No_Number,       // an ID with number 0
	ID_Taken,        // an object with this ID is in the world
	Already_There,   // the object has this kind
	Not_There,       // the object doesn't have this kind
	Bad_Kind,        // not registered here; a kind of another world with the same place and type is not noticed
	Bad_Name,        // empty, over 255 bytes, or taken
	Not_Plain,       // the type can't be saved: see register
	Too_Many,        // kinds or objects
	Damaged,         // load: not a saved world, cut short, or its numbers contradict each other
	Newer_Format,    // load: written by a later version of this package
	Unknown_Kind,    // load: a kind that is not registered
	Other_Version,   // load: a kind registered with another version or size
	Bad_Value,       // load: a boolean, enum or bit set outside its range, or refused by the check of its kind
	Out_Of_Memory,
}

init :: proc(w: ^World, allocator := context.allocator) -> Error {
	d, err := new(Data, allocator)
	if err != nil do return .Out_Of_Memory
	d.allocator = allocator
	d.slots.allocator, d.free.allocator, d.objects.allocator, d.kinds.allocator, d.ids.allocator = allocator, allocator, allocator, allocator, allocator
	w.impl = d
	return .None
}

// Frees everything. A second call does nothing.
destroy :: proc(w: ^World) {
	d := (^Data)(w.impl)
	if d == nil do return
	for &k in d.kinds {
		delete(k.name, d.allocator)
		delete(k.gaps, d.allocator)
		delete(k.owners)
		delete(k.place)
		mem.free(k.values, d.allocator)
	}
	delete(d.kinds)
	delete(d.slots)
	delete(d.free)
	delete(d.objects)
	delete(d.ids)
	free(d, d.allocator)
	w.impl = nil
}

@(private)
NONE :: max(u32)

@(private)
Data :: struct {
	slots:     [dynamic]Slot,
	free:      [dynamic]u32,   // the last one freed is used first
	objects:   [dynamic]Handle,
	ids:       map[ID]Handle,   // looked up in, never walked: its order is not fixed
	kinds:     [dynamic]Store,
	changes:   int,   // grows with every change and whenever an array moves, so that a walk notices
	allocator: runtime.Allocator,
}

@(private)
Slot :: struct {
	generation: u32,   // of the object in it, or of the next one
	at:         u32,   // the place in objects, NONE when no object is here
	id:         ID,
	room:       u32,
}

@(private)
Store :: struct {
	values:  rawptr,   // as many as owners, in the same places
	room:    int,      // how many values fit
	owners:  [dynamic]Handle,
	place:   [dynamic]u32,   // by slot: the place in values, NONE without; as long as the highest slot asked for

	type:    typeid,
	size:    int,
	align:   int,
	name:    string,
	version: u32,
	saved:   bool,
	ranged:  bool,   // has booleans, enums or bit sets inside
	gaps:    []Gap,
	check:   proc(value: rawptr) -> bool,
}

// ---- Objects

// An object while the program runs: slot in the low half, generation in the high half. 0 is none. Never
// saved. A slot gets a new generation each time it is used again, so an old handle is refused by every call.
// After its last generation, 4 billion uses, a slot is retired: generations never start over.
Handle :: distinct u64

// An object for good, in saves and on the network. The game gives the numbers, from 1 up. `room` is the room it was
// made in: the ID stays the same when the object goes to another room.
//
// So a room that was visited has to come back from its save, never be made again from its seed or map: an object that was
// carried out of it would exist twice, or be refused as .ID_Taken while the carried one is in the world.
ID :: struct {
	room, number: u32,
}

@(private)
make_handle :: proc(slot, generation: u32) -> Handle {return Handle(u64(generation) << 32 | u64(slot))}

@(private)
slot_of :: #force_inline proc(d: ^Data, object: Handle) -> ^Slot {
	i := u32(object)
	if d == nil || int(i) >= len(d.slots) do return nil
	s := &d.slots[i]
	return s if s.at != NONE && s.generation == u32(object >> 32) else nil
}

// Room for so many more, twice as much as there was or more, so that adding one by one stays cheap.
@(private)
room_for :: proc(a: ^[dynamic]$E, more: int) -> bool {
	if len(a) + more <= cap(a) do return true
	return reserve(a, max(len(a) + more, 2 * cap(a), 8)) == nil
}

// The object begins in the room of its ID.
create :: proc(w: ^World, id: ID) -> (object: Handle, err: Error) {
	d := (^Data)(w.impl)
	if d == nil do return 0, .Not_Ready
	if id.number == 0 do return 0, .No_Number
	if id in d.ids do return 0, .ID_Taken
	room_for_objects(d, 1) or_return
	if map_insert(&d.ids, id, Handle(0)) == nil do return 0, .Out_Of_Memory
	return put_object(d, id, id.room), .None
}

@(private)
room_for_objects :: proc(d: ^Data, more: int) -> Error {
	fresh := max(more - len(d.free), 0)
	if len(d.slots) + fresh >= int(NONE) do return .Too_Many
	was := raw_data(d.objects)
	defer if raw_data(d.objects) != was do d.changes += 1
	// free gets room for all slots, so that removing never needs memory.
	if !room_for(&d.slots, fresh) || !room_for(&d.objects, more) || reserve(&d.free, cap(d.slots)) != nil do return .Out_Of_Memory
	return .None
}

// The room is there, and the ID is in ids.
@(private)
put_object :: proc(d: ^Data, id: ID, room: u32) -> Handle {
	i: u32
	if len(d.free) > 0 {
		i = pop(&d.free)
	} else {
		i = u32(len(d.slots))
		append(&d.slots, Slot{generation = 1})
	}
	s := &d.slots[i]
	s.at, s.id, s.room = u32(len(d.objects)), id, room
	object := make_handle(i, s.generation)
	append(&d.objects, object)
	d.ids[id] = object
	d.changes += 1
	return object
}

// The last object of each array takes the place of the one removed.
remove_object :: proc(w: ^World, object: Handle) -> Error {
	d := (^Data)(w.impl)
	if d == nil do return .Not_Ready
	s := slot_of(d, object)
	if s == nil do return .Gone
	for &k in d.kinds do take_value(d, &k, object)
	last := d.objects[len(d.objects) - 1]
	d.objects[s.at] = last
	d.slots[u32(last)].at = s.at
	pop(&d.objects)
	delete_key(&d.ids, s.id)
	s.at = NONE
	if s.generation < max(u32) {
		s.generation += 1
		append(&d.free, u32(object))
	}
	d.changes += 1
	return .None
}

alive :: proc(w: ^World, object: Handle) -> bool {return slot_of((^Data)(w.impl), object) != nil}

find :: proc(w: ^World, id: ID) -> (Handle, bool) {
	d := (^Data)(w.impl)
	if d == nil do return 0, false
	return d.ids[id]
}

id_of :: proc(w: ^World, object: Handle) -> (ID, bool) {
	s := slot_of((^Data)(w.impl), object)
	if s == nil do return {}, false
	return s.id, true
}

// All objects. Borrowed from the world until something is created, removed or loaded.
objects :: proc(w: ^World) -> []Handle {
	d := (^Data)(w.impl)
	return d.objects[:] if d != nil else nil
}

// ---- Rooms

room_of :: proc(w: ^World, object: Handle) -> (room: u32, ok: bool) {
	s := slot_of((^Data)(w.impl), object)
	if s == nil do return 0, false
	return s.room, true
}

move_to_room :: proc(w: ^World, object: Handle, room: u32) -> Error {
	if w.impl == nil do return .Not_Ready
	s := slot_of((^Data)(w.impl), object)
	if s == nil do return .Gone
	s.room = room
	return .None
}

// Removes every object that is in the room now, also one that was made elsewhere. Looks through all objects.
remove_room :: proc(w: ^World, room: u32) -> (removed: int, err: Error) {
	d := (^Data)(w.impl)
	if d == nil do return 0, .Not_Ready
	for i := len(d.objects) - 1; i >= 0; i -= 1 {   // from the end: what moves into a gap was looked at already
		object := d.objects[i]
		if d.slots[u32(object)].room != room do continue
		remove_object(w, object)
		removed += 1
	}
	return
}

// ---- Kinds of component

// `index` is for Kind_Set.
Kind :: struct($T: typeid) {
	index: int,
}

// `name` and `version` stand for the kind in saves: change the version when T changes. To still read old saves, register
// the old type too, with its own version under its old name, and convert after loading; the new type needs a new name.
// A saved kind has to be plain data: numbers, booleans, enums, bit sets and arrays and structs of those. No pointers,
// strings, slices, unions, bit fields, Handles, or big-endian enums and bit sets; refer to another object by ID.
// saved = false allows any type and leaves the kind out of saves. An empty struct is a mark without a value.
//
// Saves can come from elsewhere: load calls `check` for each value of this kind before it changes anything, and refuses
// the whole save when it says false. For numbers that must stay in a range or may not be NaN.
register :: proc(w: ^World, $T: typeid, name: string, version: u32, saved := true, check: proc(value: ^T) -> bool = nil) -> (kind: Kind(T), err: Error) {
	kind.index, err = register_type(w, T, name, version, saved, transmute(proc(value: rawptr) -> bool)check)
	return
}

@(private)
register_type :: proc(w: ^World, type: typeid, name: string, version: u32, saved: bool, check: proc(value: rawptr) -> bool) -> (index: int, err: Error) {
	index = -1
	d := (^Data)(w.impl)
	if d == nil do return index, .Not_Ready
	if name == "" || len(name) > 255 do return index, .Bad_Name
	for k in d.kinds do if k.name == name do return index, .Bad_Name
	if len(d.kinds) == MAX_KINDS do return index, .Too_Many
	info := type_info_of(type)
	k := Store{type = type, size = info.size, align = info.align, version = version, saved = saved, check = check}
	if saved {
		if !is_plain(info, &k.ranged) do return index, .Not_Plain
		k.gaps = find_gaps(info, d.allocator) or_return
	}
	k.owners.allocator, k.place.allocator = d.allocator, d.allocator
	alloc_err: runtime.Allocator_Error
	k.name, alloc_err = strings.clone(name, d.allocator)
	if alloc_err != nil || !room_for(&d.kinds, 1) {
		delete(k.name, d.allocator)
		delete(k.gaps, d.allocator)
		return index, .Out_Of_Memory
	}
	append(&d.kinds, k)
	return len(d.kinds) - 1, .None
}

@(private)
store_of :: #force_inline proc(d: ^Data, index: int, type: typeid) -> ^Store {
	if d == nil || index < 0 || index >= len(d.kinds) || d.kinds[index].type != type do return nil
	return &d.kinds[index]
}

@(private)
place_of :: #force_inline proc(k: ^Store, object: Handle) -> u32 {
	i := int(u32(object))
	return k.place[i] if i < len(k.place) else NONE
}

@(private)
value_at :: #force_inline proc(k: ^Store, at: int) -> rawptr {return rawptr(uintptr(k.values) + uintptr(at * k.size))}

add :: proc(w: ^World, object: Handle, kind: Kind($T), value: T) -> Error {
	value := value
	return add_value(w, object, kind.index, T, &value)
}

@(private)
add_value :: proc(w: ^World, object: Handle, index: int, type: typeid, value: rawptr) -> Error {
	d := (^Data)(w.impl)
	if d == nil do return .Not_Ready
	k := store_of(d, index, type)
	if k == nil do return .Bad_Kind
	if slot_of(d, object) == nil do return .Gone
	if place_of(k, object) != NONE do return .Already_There
	room_for_values(d, k, 1, int(u32(object)) + 1) or_return
	put_value(d, k, object, value)
	return .None
}

@(private)
room_for_values :: proc(d: ^Data, k: ^Store, more, slots: int) -> Error {
	// What moved has moved, also when there is no memory for the rest: a walk must not go on in the old arrays.
	owners, place := raw_data(k.owners), raw_data(k.place)
	defer if raw_data(k.owners) != owners || raw_data(k.place) != place do d.changes += 1
	if !room_for(&k.owners, more) || !room_for(&k.place, max(slots - len(k.place), 0)) do return .Out_Of_Memory
	need := len(k.owners) + more
	if need <= k.room || k.size == 0 do return .None
	room := max(need, 2 * k.room, 8)
	values, err := mem.alloc(room * k.size, k.align, d.allocator)
	if err != nil do return .Out_Of_Memory
	mem.copy_non_overlapping(values, k.values, len(k.owners) * k.size)
	mem.free(k.values, d.allocator)
	k.values, k.room = values, room
	d.changes += 1
	return .None
}

// The room is there, and the object doesn't have the kind.
@(private)
put_value :: proc(d: ^Data, k: ^Store, object: Handle, value: rawptr) {
	i, was := int(u32(object)), len(k.place)
	if i >= was {
		resize(&k.place, i + 1)
		slice.fill(k.place[was:], NONE)
	}
	k.place[i] = u32(len(k.owners))
	mem.copy_non_overlapping(value_at(k, len(k.owners)), value, k.size)
	append(&k.owners, object)
	d.changes += 1
}

remove :: proc(w: ^World, object: Handle, kind: Kind($T)) -> Error {return remove_value(w, object, kind.index, T)}

@(private)
remove_value :: proc(w: ^World, object: Handle, index: int, type: typeid) -> Error {
	d := (^Data)(w.impl)
	if d == nil do return .Not_Ready
	k := store_of(d, index, type)
	if k == nil do return .Bad_Kind
	if slot_of(d, object) == nil do return .Gone
	return .None if take_value(d, k, object) else .Not_There
}

@(private)
take_value :: proc(d: ^Data, k: ^Store, object: Handle) -> bool {
	at := place_of(k, object)
	if at == NONE do return false
	last := len(k.owners) - 1
	if int(at) != last {
		mem.copy_non_overlapping(value_at(k, int(at)), value_at(k, last), k.size)
		k.owners[at] = k.owners[last]
		k.place[u32(k.owners[at])] = at
	}
	k.place[u32(object)] = NONE
	pop(&k.owners)
	d.changes += 1
	return true
}

// Borrowed from the world until something is created, added, removed, lined up or loaded. A refused call leaves it valid,
// except for .Out_Of_Memory. False when the handle is stale or the object doesn't have the kind.
get :: proc(w: ^World, object: Handle, kind: Kind($T)) -> (value: ^T, ok: bool) {
	d := (^Data)(w.impl)
	k := store_of(d, kind.index, T)
	if k == nil || slot_of(d, object) == nil do return nil, false
	at := place_of(k, object)
	if at == NONE do return nil, false
	return (^T)(value_at(k, int(at))), true
}
