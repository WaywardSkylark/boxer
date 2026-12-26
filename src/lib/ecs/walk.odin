// SPDX-License-Identifier: GPL-2.0-or-later
package ecs

import "core:slice"

// One kind: all its values, and the objects they belong to in the same places. Borrowed like get's.
values :: proc(w: ^World, kind: Kind($T)) -> []T {
	k := store_of((^Data)(w.impl), kind.index, T)
	return ([^]T)(k.values)[:len(k.owners)] if k != nil else nil
}

owners :: proc(w: ^World, kind: Kind($T)) -> []Handle {
	k := store_of((^Data)(w.impl), kind.index, T)
	return k.owners[:] if k != nil else nil
}

// Several kinds, two to four: every object that has them all, in the order of the kind with the fewest values, the first
// named if equal. The array of a kind is in the order of adding, except that a removal puts the last value in the gap.
// Further kinds of an object: get, with it.object. A kind that is not of this world gives an empty walk.
walk :: proc {
	walk2,
	walk3,
	walk4,
}

// A walk ends when the world was changed under it, and `changed` tells that. Record the change in Commands instead.
next :: proc {
	next2,
	next3,
	next4,
}

Walk2 :: struct($A, $B: typeid) {
	object:  Handle,   // the one next gave last
	changed: bool,
	// Private.
	steps:   Steps_Of_Walk(2),
	a:       [^]A,
	b:       [^]B,
}

walk2 :: proc(w: ^World, a: Kind($A), b: Kind($B)) -> (it: Walk2(A, B)) {
	stores := [2]^Store{store_of((^Data)(w.impl), a.index, A), store_of((^Data)(w.impl), b.index, B)}
	if !begin(&it.steps, (^Data)(w.impl), stores) do return
	it.a, it.b = ([^]A)(stores[0].values), ([^]B)(stores[1].values)
	return
}

next2 :: #force_inline proc(it: ^Walk2($A, $B)) -> (a: ^A, b: ^B, ok: bool) {
	at := step(&it.steps, &it.object, &it.changed) or_return
	return &it.a[at[0]], &it.b[at[1]], true
}

Walk3 :: struct($A, $B, $C: typeid) {
	object:  Handle,   // the one next gave last
	changed: bool,
	// Private.
	steps:   Steps_Of_Walk(3),
	a:       [^]A,
	b:       [^]B,
	c:       [^]C,
}

walk3 :: proc(w: ^World, a: Kind($A), b: Kind($B), c: Kind($C)) -> (it: Walk3(A, B, C)) {
	stores := [3]^Store{store_of((^Data)(w.impl), a.index, A), store_of((^Data)(w.impl), b.index, B), store_of((^Data)(w.impl), c.index, C)}
	if !begin(&it.steps, (^Data)(w.impl), stores) do return
	it.a, it.b, it.c = ([^]A)(stores[0].values), ([^]B)(stores[1].values), ([^]C)(stores[2].values)
	return
}

next3 :: #force_inline proc(it: ^Walk3($A, $B, $C)) -> (a: ^A, b: ^B, c: ^C, ok: bool) {
	at := step(&it.steps, &it.object, &it.changed) or_return
	return &it.a[at[0]], &it.b[at[1]], &it.c[at[2]], true
}

Walk4 :: struct($A, $B, $C, $D: typeid) {
	object:  Handle,   // the one next gave last
	changed: bool,
	// Private.
	steps:   Steps_Of_Walk(4),
	a:       [^]A,
	b:       [^]B,
	c:       [^]C,
	d:       [^]D,
}

walk4 :: proc(w: ^World, a: Kind($A), b: Kind($B), c: Kind($C), d: Kind($D)) -> (it: Walk4(A, B, C, D)) {
	stores := [4]^Store{store_of((^Data)(w.impl), a.index, A), store_of((^Data)(w.impl), b.index, B), store_of((^Data)(w.impl), c.index, C), store_of((^Data)(w.impl), d.index, D)}
	if !begin(&it.steps, (^Data)(w.impl), stores) do return
	it.a, it.b, it.c, it.d = ([^]A)(stores[0].values), ([^]B)(stores[1].values), ([^]C)(stores[2].values), ([^]D)(stores[3].values)
	return
}

next4 :: #force_inline proc(it: ^Walk4($A, $B, $C, $D)) -> (a: ^A, b: ^B, c: ^C, d: ^D, ok: bool) {
	at := step(&it.steps, &it.object, &it.changed) or_return
	return &it.a[at[0]], &it.b[at[1]], &it.c[at[2]], &it.d[at[3]], true
}

@(private)
Steps_Of_Walk :: struct($N: int) {
	data:    ^Data,
	changes: int,
	i:       int,
	owners:  []Handle,   // of the kind with the fewest
	place:   [N][^]u32,
	slots:   int,   // from here on one of the kinds has no places
}

@(private)
begin :: proc(s: ^Steps_Of_Walk($N), d: ^Data, stores: [N]^Store) -> bool {
	for k in stores do if k == nil do return false
	s.data, s.changes, s.owners, s.slots = d, d.changes, stores[0].owners[:], len(stores[0].place)
	for k, i in stores {
		if len(k.owners) < len(s.owners) do s.owners = k.owners[:]
		s.place[i] = raw_data(k.place)
		s.slots = min(s.slots, len(k.place))
	}
	return true
}

@(private)
step :: #force_inline proc(s: ^Steps_Of_Walk($N), object: ^Handle, changed: ^bool) -> (at: [N]u32, ok: bool) #no_bounds_check {
	if s.data == nil do return
	if s.changes != s.data.changes {
		changed^ = true
		return
	}
	for s.i < len(s.owners) {
		h := s.owners[s.i]
		s.i += 1
		slot := u32(h)
		if int(slot) >= s.slots do continue
		most := u32(0)
		#unroll for i in 0 ..< N {
			at[i] = s.place[i][slot]
			most = max(most, at[i])
		}
		if most == NONE do continue
		object^ = h
		return at, true
	}
	return
}

// Puts the values of `other` in the order of `first`, those of objects without `first` after them. Arrays that lie in
// different orders make walking many objects slow: call this at a quiet moment, such as after loading a room, once for
// each further kind of the walk. It changes the order of walks, the same way on every machine.
line_up :: proc(w: ^World, first: Kind($A), other: Kind($B)) -> Error {
	d := (^Data)(w.impl)
	if d == nil do return .Not_Ready
	a, b := store_of(d, first.index, A), store_of(d, other.index, B)
	if a == nil || b == nil do return .Bad_Kind
	if a != b do line_up_stores(d, a, b)
	return .None
}

@(private)
line_up_stores :: proc(d: ^Data, a, b: ^Store) {
	to := u32(0)
	for object in a.owners {
		from := place_of(b, object)
		if from == NONE do continue
		if from != to {
			slice.ptr_swap_non_overlapping(value_at(b, int(from)), value_at(b, int(to)), b.size)
			slice.swap(b.owners[:], int(from), int(to))
			b.place[u32(b.owners[from])] = from
			b.place[u32(object)] = to
		}
		to += 1
	}
	d.changes += 1
}
