// SPDX-License-Identifier: GPL-2.0-or-later
package ecs

import "core:mem"

// Changes recorded while walking, or while systems run together. One for each system, used by one thread at a time.
Commands :: struct {
	// Private.
	bytes: [dynamic]byte,   // each a Command and then its value
	made:  [dynamic]Handle,   // what later_create gave out, filled in by apply
	lost:  int,   // no memory to record them
}

commands_init :: proc(c: ^Commands, allocator := context.allocator) {
	c^ = {}
	c.bytes.allocator, c.made.allocator = allocator, allocator
}

commands_destroy :: proc(c: ^Commands) {
	delete(c.bytes)
	delete(c.made)
	c^ = {}
}

@(private)
Op :: enum {Create, Remove_Object, Add, Remove, Move_To_Room}

@(private)
Command :: struct {
	op:         Op,
	object:     Handle,
	id:         ID,
	room:       u32,
	index:      int,
	type:       typeid,
	value_size: int,
}

@(private)
record :: proc(c: ^Commands, command: Command, value: rawptr = nil) -> bool {
	command := command
	at := len(c.bytes)
	if !room_for(&c.bytes, size_of(Command) + command.value_size) {
		c.lost += 1
		return false
	}
	resize(&c.bytes, at + size_of(Command) + command.value_size)
	mem.copy_non_overlapping(&c.bytes[at], &command, size_of(Command))
	if command.value_size > 0 do mem.copy_non_overlapping(&c.bytes[at + size_of(Command)], value, command.value_size)
	return true
}

// The handle of later_create is only for the later_ calls on the same Commands, until apply: everything else refuses it.
later_create :: proc(c: ^Commands, id: ID) -> Handle {
	if !room_for(&c.made, 1) {
		c.lost += 1
		return 0
	}
	if !record(c, {op = .Create, id = id}) do return 0
	append(&c.made, Handle(0))
	return make_handle(u32(len(c.made)), 0)   // no object has generation 0
}

later_remove_object :: proc(c: ^Commands, object: Handle) {record(c, {op = .Remove_Object, object = object})}

later_add :: proc(c: ^Commands, object: Handle, kind: Kind($T), value: T) {
	value := value
	record(c, {op = .Add, object = object, index = kind.index, type = T, value_size = size_of(T)}, &value)
}

later_remove :: proc(c: ^Commands, object: Handle, kind: Kind($T)) {record(c, {op = .Remove, object = object, index = kind.index, type = T})}
later_move_to_room :: proc(c: ^Commands, object: Handle, room: u32) {record(c, {op = .Move_To_Room, object = object, room = room})}

// The marked point. Does everything recorded, list by list as given here and in each list in the order of recording, then
// empties the lists. So the caller fixes the order, whichever thread was done first. A change that can't be made, such as
// adding to an object that an earlier change removed, is skipped and counted; `first` is the error of the first one.
// Out of memory while recording or applying also ends up there, and the world stays sound.
apply :: proc(w: ^World, lists: []^Commands) -> (skipped: int, first: Error) {
	if w.impl == nil do return 0, .Not_Ready
	for c in lists {
		made := 0
		for at := 0; at < len(c.bytes); {
			command: Command
			mem.copy_non_overlapping(&command, &c.bytes[at], size_of(Command))
			at += size_of(Command)
			value := raw_data(c.bytes[at:])
			at += command.value_size

			object := command.object
			if n := int(u32(object)); object >> 32 == 0 && n > 0 && n <= made do object = c.made[n - 1]
			err: Error
			switch command.op {
			case .Create:
				c.made[made], err = create(w, command.id)
				made += 1
			case .Remove_Object: err = remove_object(w, object)
			case .Add:           err = add_value(w, object, command.index, command.type, value)
			case .Remove:        err = remove_value(w, object, command.index, command.type)
			case .Move_To_Room:  err = move_to_room(w, object, command.room)
			}
			if err != .None {
				skipped += 1
				if first == .None do first = err
			}
		}
		if c.lost > 0 {
			skipped += c.lost
			if first == .None do first = .Out_Of_Memory
		}
		clear(&c.bytes)
		clear(&c.made)
		c.lost = 0
	}
	return
}
