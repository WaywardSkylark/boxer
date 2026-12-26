// SPDX-License-Identifier: GPL-2.0-or-later
// A saved world, little-endian and without gaps between the parts:
//
//	"SKYLECS\n", format u32, number of objects u32, number of kinds u32
//	each object: its ID as room u32 and number u32, the room it is in u32
//	each kind with values: length of the name u8, name, version u32, size of a value u32, number of values u32,
//	    for each value the place of its object in the list above u32, then the values
package ecs

import "base:runtime"
import "core:mem"

@(private)
MAGIC :: "SKYLECS\n"
@(private)
FORMAT :: u32(1)
@(private)
OBJECT_BYTES :: 12

// The whole world, or the objects that are in one room now, with all their saved kinds. They stay in the world: write the
// file, then remove_room. The caller frees the bytes. Same world, same bytes: gaps inside structs are written as zero.
save :: proc(w: ^World, allocator := context.allocator) -> (data: []byte, err: Error) {return save_some(w, true, 0, allocator)}
save_room :: proc(w: ^World, room: u32, allocator := context.allocator) -> (data: []byte, err: Error) {return save_some(w, false, room, allocator)}

@(private)
save_some :: proc(w: ^World, all: bool, room: u32, allocator: runtime.Allocator) -> (data: []byte, err: Error) {
	d := (^Data)(w.impl)
	if d == nil do return nil, .Not_Ready
	number, number_err := make([]u32, len(d.slots), allocator)   // by slot: the place in the file
	if number_err != nil do return nil, .Out_Of_Memory
	defer delete(number, allocator)

	count, kinds := u32(0), u32(0)
	for object in d.objects {
		number[u32(object)] = NONE
		if !all && d.slots[u32(object)].room != room do continue
		number[u32(object)] = count
		count += 1
	}
	counts: [MAX_KINDS]u32
	size := len(MAGIC) + 12 + int(count) * OBJECT_BYTES
	for k, i in d.kinds {
		if !k.saved do continue
		for object in k.owners do counts[i] += u32(number[u32(object)] != NONE)
		if counts[i] == 0 do continue
		kinds += 1
		size += 1 + len(k.name) + 12 + int(counts[i]) * (4 + k.size)
	}
	alloc_err: runtime.Allocator_Error
	data, alloc_err = make([]byte, size, allocator)
	if alloc_err != nil do return nil, .Out_Of_Memory

	out := data
	put :: proc(out: ^[]byte, from: rawptr, size: int) {
		mem.copy_non_overlapping(raw_data(out^), from, size)
		out^ = out[size:]
	}
	put_u32 :: proc(out: ^[]byte, n: u32) {
		n := n
		put(out, &n, 4)
	}
	copy(out, MAGIC)
	out = out[len(MAGIC):]
	put_u32(&out, FORMAT)
	put_u32(&out, count)
	put_u32(&out, kinds)
	for object in d.objects {
		if number[u32(object)] == NONE do continue
		s := &d.slots[u32(object)]
		put_u32(&out, s.id.room)
		put_u32(&out, s.id.number)
		put_u32(&out, s.room)
	}
	for &k, i in d.kinds {
		if counts[i] == 0 do continue
		out[0] = u8(len(k.name))
		copy(out[1:], k.name)
		out = out[1 + len(k.name):]
		put_u32(&out, k.version)
		put_u32(&out, u32(k.size))
		put_u32(&out, counts[i])
		for object in k.owners do if number[u32(object)] != NONE do put_u32(&out, number[u32(object)])
		for object, at in k.owners {
			if number[u32(object)] == NONE do continue
			value := out
			put(&out, value_at(&k, at), k.size)
			for g in k.gaps do mem.zero(&value[g.from], g.to - g.from)
		}
	}
	return
}

// Adds what was saved to the world, for a whole world an empty one with its kinds registered. Objects get new handles, and a
// world loaded into an empty one is walked in the same order as the one saved. All of it is checked first: after an
// error nothing has changed, and what was borrowed is still valid, except after .Out_Of_Memory. An ID that is in the world already is .ID_Taken. For Unknown_Kind, Other_Version and
// Bad_Value `kind` is the name in the file, borrowed from data.
load :: proc(w: ^World, data: []byte) -> (kind: string, err: Error) {
	d := (^Data)(w.impl)
	if d == nil do return "", .Not_Ready
	if len(data) < len(MAGIC) + 12 || string(data[:len(MAGIC)]) != MAGIC do return "", .Damaged
	head := data[len(MAGIC):]
	format, count, kinds := get_u32(head, 0), int(get_u32(head, 1)), int(get_u32(head, 2))
	if format > FORMAT do return "", .Newer_Format
	if format == 0 || kinds > MAX_KINDS || count > (len(head) - 12) / OBJECT_BYTES do return "", .Damaged
	people, rest := head[12:][:count * OBJECT_BYTES], head[12 + count * OBJECT_BYTES:]

	handles, handles_err := make([]Handle, count, d.allocator)
	defer delete(handles, d.allocator)
	seen, seen_err := make([]u8, count, d.allocator)   // the last kind that named the object, from 1
	defer delete(seen, d.allocator)
	if handles_err != nil || seen_err != nil do return "", .Out_Of_Memory

	// Everything is looked at, then room is made for everything. Only the last part changes the world.
	parts: [MAX_KINDS]Part
	used: Kind_Set
	for &p, n in parts[:kinds] {
		p, kind, err = read_kind(d, &rest)
		if err != .None do return
		if p.index in used do return "", .Damaged
		used += {p.index}
		for i in 0 ..< p.count {
			object := int(get_u32(p.owners, i))
			if object >= count || seen[object] == u8(n + 1) do return "", .Damaged
			seen[object] = u8(n + 1)
		}
		kind, err = check_values(d, p)
		if err != .None do return
	}
	if len(rest) != 0 do return "", .Damaged

	// The IDs before the room: making room moves what callers have borrowed, and a refused load must not.
	id_at :: proc(people: []byte, i: int) -> ID {return {get_u32(people, 3 * i), get_u32(people, 3 * i + 1)}}
	if reserve(&d.ids, len(d.ids) + count) != nil do return "", .Out_Of_Memory
	named := 0
	defer if err != .None do for i in 0 ..< named do delete_key(&d.ids, id_at(people, i))
	for i in 0 ..< count {
		id := id_at(people, i)
		if id.number == 0 do return "", .Damaged
		if other, taken := d.ids[id]; taken do return "", .Damaged if other == 0 else .ID_Taken   // 0: from this file
		if map_insert(&d.ids, id, Handle(0)) == nil do return "", .Out_Of_Memory
		named += 1
	}
	room_for_objects(d, count) or_return
	slots := len(d.slots) + max(count - len(d.free), 0)
	for p in parts[:kinds] do room_for_values(d, &d.kinds[p.index], p.count, slots) or_return

	for &h, i in handles do h = put_object(d, id_at(people, i), get_u32(people, 3 * i + 2))
	for p in parts[:kinds] {
		k := &d.kinds[p.index]
		for i in 0 ..< p.count do put_value(d, k, handles[get_u32(p.owners, i)], raw_data(p.values[i * k.size:]))
	}
	return
}

@(private)
get_u32 :: #force_inline proc(data: []byte, i: int) -> u32 {
	n: u32
	mem.copy_non_overlapping(&n, raw_data(data[i * 4:][:4]), 4)
	return n
}

// The values of one kind in the file, borrowed from it.
@(private)
Part :: struct {
	index, count: int,
	name:         string,
	owners:       []byte,
	values:       []byte,
}

@(private)
read_kind :: proc(d: ^Data, rest: ^[]byte) -> (p: Part, kind: string, err: Error) {
	if len(rest) < 1 || len(rest) < 1 + int(rest[0]) + 12 do return {}, "", .Damaged
	p.name = string(rest[1:][:rest[0]])
	rest^ = rest[1 + len(p.name):]
	version, size := get_u32(rest^, 0), int(get_u32(rest^, 1))
	p.count = int(get_u32(rest^, 2))
	rest^ = rest[12:]
	p.index = -1
	for k, i in d.kinds do if k.saved && k.name == p.name do p.index = i
	if p.index < 0 do return p, p.name, .Unknown_Kind
	k := &d.kinds[p.index]
	if k.version != version || k.size != size do return p, p.name, .Other_Version
	if p.count > len(rest) / (4 + size) do return {}, "", .Damaged
	p.owners = rest[:4 * p.count]
	p.values = rest[4 * p.count:][:size * p.count]
	rest^ = rest[(4 + size) * p.count:]
	return
}

@(private)
check_values :: proc(d: ^Data, p: Part) -> (kind: string, err: Error) {
	k := &d.kinds[p.index]
	if !k.ranged && k.check == nil do return
	value, alloc_err := mem.alloc(max(k.size, 1), k.align, d.allocator)   // in the file it may lie anywhere
	if alloc_err != nil do return "", .Out_Of_Memory
	defer mem.free(value, d.allocator)
	for i in 0 ..< p.count {
		mem.copy_non_overlapping(value, raw_data(p.values[i * k.size:]), k.size)
		if k.ranged && !in_range(type_info_of(k.type), value) do return p.name, .Bad_Value
		if k.check != nil && !k.check(value) do return p.name, .Bad_Value
	}
	return
}
