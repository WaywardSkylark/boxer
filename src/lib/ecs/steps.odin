// SPDX-License-Identifier: GPL-2.0-or-later
package ecs

import "base:runtime"

// The indexes of kinds: {POSITION.index, SPEED.index}
Kind_Set :: distinct bit_set[0 ..< MAX_KINDS]

System :: struct {
	name:          string,   // for the caller's own messages
	reads, writes: Kind_Set,
}

// Places in the same list that must be finished first: the field jobs.Step has too.
Step :: struct {
	after: []int,
}

// One step for each system, in the same places. Two systems wait for each other when one writes what the other reads or
// writes, and then the earlier in the list goes first. So `after` only names earlier places, and a cycle can't happen.
// ecs can't see what a system really touches: a wrong declaration is a race. The caller frees it with steps_destroy.
steps :: proc(systems: []System, allocator := context.allocator) -> (list: []Step, err: Error) {
	alloc_err: runtime.Allocator_Error
	list, alloc_err = make([]Step, len(systems), allocator)
	if alloc_err != nil do return nil, .Out_Of_Memory
	for s, i in systems {
		n := 0
		for t in systems[:i] do n += int(clash(s, t))
		if n == 0 do continue
		list[i].after, alloc_err = make([]int, n, allocator)
		if alloc_err != nil {
			steps_destroy(list, allocator)
			return nil, .Out_Of_Memory
		}
		n = 0
		for t, j in systems[:i] do if clash(s, t) {
			list[i].after[n] = j
			n += 1
		}
	}
	return
}

@(private)
clash :: proc(a, b: System) -> bool {return a.writes & (b.reads | b.writes) != {} || b.writes & a.reads != {}}

steps_destroy :: proc(list: []Step, allocator := context.allocator) {
	for s in list do delete(s.after, allocator)
	delete(list, allocator)
}
