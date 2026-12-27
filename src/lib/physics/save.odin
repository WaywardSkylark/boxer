// SPDX-License-Identifier: GPL-2.0-or-later
#+private
package physics

import "base:intrinsics"
import "base:runtime"
import "core:slice"

// A saved world: 8 bytes of name and version, the settings, the hulls and meshes it needs, the bodies by number, and the
// contacts between them. Version 2 has the joints after those, and is only written when there are any. Version 3 also has
// sleepers that touched something which isn't in the save: `asleep` is 2 for them. Version 4 adds one rate per joint when any motor sets one.
// All little endian, floats by their bits.

MAGIC :: "SkyPhys"
FORMAT :: 4

// ---- Writing

Writer :: struct {
	out:  [dynamic]byte,
	full: bool,              // out of memory
}

write :: proc(w: ^Writer, v: $T) where intrinsics.type_is_numeric(T) {
	v := v
	bytes := ([^]byte)(&v)[:size_of(T)]
	when ODIN_ENDIAN == .Big do slice.reverse(bytes)
	if _, e := append(&w.out, ..bytes); e != nil do w.full = true
}
write_v :: proc(w: ^Writer, v: V3) {for x in ([3]f32)(v) do write(w, x)}
write_place :: proc(w: ^Writer, p: Place) {
	write_v(w, p.at)
	for x in ([4]f32{p.turn.x, p.turn.y, p.turn.z, p.turn.w}) do write(w, x)
}

// What a hull or mesh was made of, as one number.
checksum :: proc(points: []V3, triangles: [][3]u32 = nil) -> (sum: u64) {
	sum = 14695981039346656037
	mix :: proc(sum: ^u64, v: u32) {sum^ = (sum^ ~ u64(v)) * 1099511628211}
	for p in points do for x in ([3]f32)(p) do mix(&sum, transmute(u32)x)
	for t in triangles do for x in t do mix(&sum, x)
	return
}

// `list` nil is everybody.
do_save :: proc(s: ^State, list: []Handle, all: bool, allocator: runtime.Allocator) -> (data: []byte, err: Error) {
	if s == nil do return nil, .Not_Ready
	w: Writer
	w.out.allocator = allocator
	defer if err != .None do delete(w.out)

	// The place of each slot's body in the save, from 1.
	places, e1 := make([]u32, len(s.slots), allocator)
	defer delete(places, allocator)
	if e1 != nil do return nil, .Out_Of_Memory
	for h in (s.order[:] if all else list) {
		_, slot := body_of(s, h) or_return
		places[slot] = 1
	}
	count := u32(0)
	hulls, meshes: [dynamic]u32
	hulls.allocator, meshes.allocator = allocator, allocator
	defer delete(hulls)
	defer delete(meshes)
	if reserve(&hulls, len(s.hulls)) != nil || reserve(&meshes, len(s.meshes)) != nil do return nil, .Out_Of_Memory
	for h in s.order do if places[u32(h)] != 0 {
		count += 1
		places[u32(h)] = count
		for p in s.slots[u32(h)].pieces do #partial switch v in p.solid {
		case Hull: if !slice.contains(hulls[:], v.number) do append(&hulls, v.number)
		case Mesh: if !slice.contains(meshes[:], v.number) do append(&meshes, v.number)
		}
	}
	rates := false
	links := 0
	for l in s.links {
		if (places[l.a] != 0) != (places[l.b] != 0) do return nil, .Torn
		if places[l.a] != 0 {
			links += 1
			rates |= l.drive.motor.rate != 0
		}
	}
	// Who touched something that isn't saved.
	lost, e2 := make([]bool, len(s.slots), allocator)
	defer delete(lost, allocator)
	if e2 != nil do return nil, .Out_Of_Memory
	torn := false
	for k in s.resting do if (places[k.owner] != 0) != (places[k.other] != 0) {
		slot := k.owner if places[k.owner] != 0 else k.other
		if !s.slots[slot].asleep do continue
		lost[slot], torn = true, true
	}
	upwards :: proc(s: ^State, a, b: ^u32) -> bool {return a^ < b^}
	sort_by(hulls[:], s, upwards)
	sort_by(meshes[:], s, upwards)

	for c in transmute([]byte)string(MAGIC) do write(&w, c)
	version := u8(4 if rates else 3 if torn else 2 if links > 0 else 1)
	write(&w, version)
	write_v(&w, s.def.gravity)
	write(&w, s.def.metre)
	write(&w, u32(s.def.sub_steps))
	write(&w, u32(len(hulls)))
	for n in hulls {
		write(&w, n)
		write(&w, s.hulls[n].sum)
	}
	write(&w, u32(len(meshes)))
	for n in meshes {
		write(&w, n)
		write(&w, s.meshes[n].sum)
	}

	write(&w, count)
	for h in s.order {
		slot := u32(h)
		if places[slot] == 0 do continue
		b := &s.slots[slot]
		write(&w, b.number)
		write(&w, u8(b.kind))
		write(&w, u8(2) if lost[slot] else u8(b.asleep))
		write_place(&w, b.place)
		write_v(&w, b.centre)
		write_v(&w, b.speed)
		write_v(&w, b.spin)
		write(&w, b.factor)
		write(&w, b.still)
		group := places[slot]                   // the first of its sleeping group that is saved
		if b.asleep do for at := b.ring; at != slot; at = s.slots[at].ring do if places[at] != 0 do group = min(group, places[at])
		write(&w, group - 1)
		write(&w, u32(len(b.pieces)))
		for p in b.pieces {
			switch v in p.solid {
			case Sphere:
				write(&w, u8(0))
				write(&w, v.radius)
			case Capsule:
				write(&w, u8(1))
				write_v(&w, v.a)
				write_v(&w, v.b)
				write(&w, v.radius)
			case Box:
				write(&w, u8(2))
				write_v(&w, v.half)
			case Hull:
				write(&w, u8(3))
				write(&w, v.number)
			case Mesh:
				write(&w, u8(4))
				write(&w, v.number)
			}
			write_place(&w, p.place)
			write(&w, p.density)
			write(&w, p.friction)
			write(&w, p.bounce)
		}
	}

	contacts: [dynamic]Kept
	contacts.allocator = allocator
	defer delete(contacts)
	if reserve(&contacts, len(s.kept) + len(s.resting)) != nil do return nil, .Out_Of_Memory
	for from in ([2][]Kept{s.kept[:], s.resting[:]}) do for k in from do if places[k.owner] != 0 && places[k.other] != 0 do append(&contacts, k)
	sort_kept(s, contacts[:])
	write(&w, u32(len(contacts)))
	for k in contacts {
		write(&w, places[k.owner] - 1)
		write(&w, places[k.other] - 1)
		write(&w, k.piece)
		write(&w, k.on)
		write(&w, k.triangle)
		write(&w, k.n)
		for i in 0 ..< k.n {
			write_v(&w, k.at[i])
			write(&w, k.push[i])
			write_v(&w, k.rub[i])
		}
	}
	if version >= 2 do write(&w, u32(links))
	for &l in s.links do if places[l.a] != 0 {
		write(&w, l.number)
		write(&w, u8(l.kind))
		write(&w, u8(l.touch))
		write(&w, u8(l.drive.limited))
		write(&w, u8(l.drive.motor.mode))
		write(&w, u8(l.state.low))
		write(&w, u8(l.state.high))
		write(&w, places[l.a] - 1)
		write(&w, places[l.b] - 1)
		for v in link_values(&l) do write(&w, v^)
		if version >= 4 do write(&w, l.drive.motor.rate)
	}
	if w.full do return nil, .Out_Of_Memory
	shrink(&w.out)
	return w.out[:], .None
}

// All numbers of a joint that are saved.
link_values :: proc(l: ^Link) -> [39]^f32 {
	d, p, e, f := &l.drive, &l.along, &l.state.force, &l.state.work
	return {
		&l.on_a.x, &l.on_a.y, &l.on_a.z, &l.on_b.x, &l.on_b.y, &l.on_b.z, &l.axis.x, &l.axis.y, &l.axis.z,
		&d.low, &d.high, &d.stiffness, &d.rest, &d.damping, &d.force, &d.motor.wish, &d.motor.fastest, &d.motor.most,
		&l.pull.x, &l.pull.y, &l.pull.z, &l.twist.x, &l.twist.y, &l.twist.z, &p.motor, &p.damper, &p.low, &p.high,
		&e.motor, &e.spring, &e.damper, &e.steady, &e.limit, &f.motor, &f.spring, &f.damper, &f.steady, &f.limit,
		&l.state.stiffness,
	}
}

// ---- Reading

Reader :: struct {
	data: []byte,
	bad:  bool,         // went over the end, or a number that isn't one
}

read :: proc(r: ^Reader, $T: typeid) -> (v: T) {
	if len(r.data) < size_of(T) {
		r.bad, r.data = true, nil
		return
	}
	bytes := ([^]byte)(&v)[:size_of(T)]
	copy(bytes, r.data)
	when ODIN_ENDIAN == .Big do slice.reverse(bytes)
	r.data = r.data[size_of(T):]
	when T == f32 do if !fine(v) {
		r.bad = true
		return 0
	}
	return
}
read_v :: proc(r: ^Reader) -> (v: V3) {
	for axis in 0 ..< 3 do v[axis] = read(r, f32)
	return
}
read_place :: proc(r: ^Reader) -> (p: Place) {
	p.at = read_v(r)
	x, y, z, w := read(r, f32), read(r, f32), read(r, f32), read(r, f32)
	p.turn = quaternion(x = x, y = y, z = z, w = w)
	if _, ok := fine_place(p); !ok do r.bad = true
	return
}

// Replaces the bodies and settings, or adds to them.
do_load :: proc(s: ^State, data: []byte, replace: bool) -> (solid: u32, err: Error) {
	if s == nil do return 0, .Not_Ready
	r := Reader{data = data}
	for c in transmute([]byte)string(MAGIC) do if read(&r, u8) != c do return 0, .Damaged
	version := read(&r, u8)
	if version > FORMAT do return 0, .Newer_Format
	if version == 0 do return 0, .Damaged
	def: World_Def
	def.gravity = read_v(&r)
	def.metre = read(&r, f32)
	def.sub_steps = int(read(&r, u32))
	if r.bad || !fine_def(def) do return 0, .Damaged
	hulls := read(&r, u32)
	for _ in 0 ..< hulls {
		n, sum := read(&r, u32), read(&r, u64)
		if r.bad do return 0, .Damaged
		if h, ok := s.hulls[n]; !ok || h.sum != sum do return n, .Unknown_Solid
	}
	meshes := read(&r, u32)
	for _ in 0 ..< meshes {
		n, sum := read(&r, u32), read(&r, u64)
		if r.bad do return 0, .Damaged
		if m, ok := s.meshes[n]; !ok || m.sum != sum do return n, .Unknown_Solid
	}

	old := s.bodies
	if replace {
		newest := s.first
		for b in s.slots do newest = max(newest, b.generation)
		if newest == max(u32) do return 0, .Too_Many
		prepare_state(s)
		s.first, s.dt = newest + 1, old.dt
	}
	old_def := s.def
	if replace do s.def = def       // it says how small a shape may be
	news: [dynamic]Handle
	news.allocator = s.allocator
	defer delete(news)
	lost: [dynamic]u32
	lost.allocator = s.allocator
	defer delete(lost)
	err = read_bodies(s, &r, &news, &lost, version)
	if err == .None && version >= 2 do err = read_links(s, &r, news[:], version)
	if err == .None && (r.bad || len(r.data) > 0) do err = .Damaged
	if err == .None && len(lost) > 0 do err = find_support(s, news[:], lost[:])

	if err != .None {
		w := World{s}
		for h in news do remove(&w, h)
		if replace {
			empty_state(s)
			s.bodies, s.def = old, old_def
		}
		return 0, err
	}
	if replace {
		new := s.bodies
		s.bodies = old
		for b in s.slots do for p in b.pieces do users(s, p.solid, -1)
		empty_state(s)
		s.bodies = new
	}
	return 0, .None
}

// Of the new bodies those in `lost` slept on something that isn't in the save. What they touch in this world holds them
// now, and wakes them when it goes. Where there is nothing the group wakes. Only the last part can't fail, so it comes last.
@(private = "file")
find_support :: proc(s: ^State, news: []Handle, lost: []u32) -> Error {
	for h in news do s.slots[u32(h)].leaving = true         // to tell them from the others
	defer for h in news do s.slots[u32(h)].leaving = false
	near := s.def.metre * NEAR
	falls := 0
	for slot in lost {
		b := &s.slots[slot]
		held := false
		for &p, i in b.pieces do for tree in ([2]^Tree{&s.fixed, &s.loose}) {
			w := walk(tree, p.lo, p.hi)
			for leaf in next(&w) {
				o := &s.slots[leaf.a]
				if o.leaving || !boxes_meet(&p, &o.pieces[leaf.b]) do continue
				pair := Pair{slot, u32(leaf.a), i32(i), leaf.b}
				if o.kind == .Free && o.number < b.number do pair = {u32(leaf.a), slot, leaf.b, i32(i)}
				m: Meeting = ---
				meeting(&m, s, pair, near)
				for found, triangle in meeting_next(&m) {
					found := found
					k := Kept{owner = pair.owner, other = pair.other, piece = pair.piece, on = pair.on, triangle = triangle, n = i32(found.n)}
					pressed := false
					for t, j in found.touches[:found.n] {
						k.at[j] = t.at - s.slots[pair.owner].centre
						pressed |= t.gap <= 0
					}
					if !pressed do continue
					held = true
					if o.kind == .Free && !o.asleep do continue        // the next step sees to these
					total := len(s.kept) + len(s.resting) + 1
					if room(&s.kept, total) != nil || room(&s.next_kept, total) != nil || room(&s.resting, total) != nil do return .Out_Of_Memory
					append(&s.resting, k)
				}
			}
		}
		if held do continue
		lost[falls] = slot
		falls += 1
	}
	if falls == 0 do return .None
	for slot in lost[:falls] do wake(s, slot)
	by_number(s)
	for slot in s.awake do refresh(s, &s.slots[slot])
	return .None
}

// `lost` gets the slots of sleepers that touched something which isn't in the save.
@(private = "file")
read_bodies :: proc(s: ^State, r: ^Reader, news: ^[dynamic]Handle, lost: ^[dynamic]u32, version: u8) -> Error {
	shapes: [dynamic]Shape
	shapes.allocator = s.allocator
	defer delete(shapes)
	last := u64(0)
	bodies := read(r, u32)
	for i in 0 ..< bodies {
		b: Body
		b.number = read(r, u64)
		kind, asleep := read(r, u8), read(r, u8)
		if r.bad || b.number <= last || kind > u8(max(Kind)) || asleep > (2 if version >= 3 else 1) || (asleep > 0 && Kind(kind) != .Free) do return .Damaged
		last = b.number
		if b.number in s.numbers do return .Number_Taken
		b.kind, b.asleep = Kind(kind), asleep > 0
		b.place, b.centre, b.speed, b.spin = read_place(r), read_v(r), read_v(r), read_v(r)
		b.factor, b.still = read(r, f32), read(r, f32)
		if b.still < 0 || ((b.asleep || b.kind == .Fixed) && (b.speed != 0 || b.spin != 0)) do return .Damaged
		group := read(r, u32)
		if r.bad || group > i do return .Damaged
		clear(&shapes)
		pieces := read(r, u32)
		for _ in 0 ..< pieces {
			shape: Shape
			switch read(r, u8) {
			case 0: shape.solid = Sphere{read(r, f32)}
			case 1:
				from := read_v(r)
				to := read_v(r)
				shape.solid = Capsule{from, to, read(r, f32)}
			case 2: shape.solid = Box{read_v(r)}
			case 3: shape.solid = Hull{read(r, u32)}
			case 4: shape.solid = Mesh{read(r, u32)}
			case: return .Damaged
			}
			shape.place = read_place(r)
			shape.density, shape.friction, shape.bounce = read(r, f32), read(r, f32), read(r, f32)
			if r.bad do return .Damaged
			if _, e := append(&shapes, shape); e != nil do return .Out_Of_Memory
		}
		if room(news, len(news) + 1) != nil do return .Out_Of_Memory
		h, err := enter(s, b, shapes[:], exact = true)
		if err == .Out_Of_Memory || err == .Too_Many do return err
		if err != .None do return .Damaged
		append(news, h)
		if asleep == 2 do if _, e := append(lost, u32(h)); e != nil do return .Out_Of_Memory
		if group != i {
			slot, first := u32(h), u32(news[group])
			if !b.asleep || !s.slots[first].asleep do return .Damaged
			s.slots[slot].ring, s.slots[first].ring = s.slots[first].ring, slot
		}
	}

	previous: Kept
	contacts := read(r, u32)
	for i in 0 ..< contacts {
		k: Kept
		owner, other := read(r, u32), read(r, u32)
		k.piece, k.on, k.triangle, k.n = read(r, i32), read(r, i32), read(r, i32), read(r, i32)
		if r.bad || int(owner) >= len(news) || int(other) >= len(news) || owner == other || k.n < 1 || k.n > 4 do return .Damaged
		k.owner, k.other = u32(news[owner]), u32(news[other])
		a, b := &s.slots[k.owner], &s.slots[k.other]
		if a.kind != .Free || k.piece < 0 || int(k.piece) >= len(a.pieces) || k.on < 0 || int(k.on) >= len(b.pieces) do return .Damaged
		if mesh, is := b.pieces[k.on].solid.(Mesh); is {
			if k.triangle < 0 || int(k.triangle) >= len(s.meshes[mesh.number].triangles) do return .Damaged
		} else if k.triangle != -1 do return .Damaged
		for j in 0 ..< k.n {
			k.at[j], k.push[j], k.rub[j] = read_v(r), read(r, f32), read_v(r)
			if k.push[j] < 0 do return .Damaged
		}
		if r.bad do return .Damaged
		if i > 0 && !before(s, previous.owner, previous.other, previous.piece, previous.on, previous.triangle, k.owner, k.other, k.piece, k.on, k.triangle) do return .Damaged
		previous = k
		// Both lists always have room for all contacts.
		total := len(s.kept) + len(s.resting) + 1
		if room(&s.kept, total) != nil || room(&s.next_kept, total) != nil || room(&s.resting, total) != nil do return .Out_Of_Memory
		append(&s.resting if a.asleep else &s.kept, k)
	}
	sort_kept(s, s.kept[:])
	return .None
}

@(private = "file")
read_links :: proc(s: ^State, r: ^Reader, news: []Handle, version: u8) -> Error {
	last := u64(0)
	count := read(r, u32)
	for _ in 0 ..< count {
		l: Link
		l.number = read(r, u64)
		flags: [6]u8
		for &f in flags do f = read(r, u8)
		a, b := read(r, u32), read(r, u32)
		for v in link_values(&l) do v^ = read(r, f32)
		if version >= 4 do l.drive.motor.rate = read(r, f32)
		if r.bad || l.number <= last || int(a) >= len(news) || int(b) >= len(news) || flags[0] > u8(max(Joint_Kind)) || flags[3] > 2 do return .Damaged
		if max(flags[1], flags[2], flags[4], flags[5]) > 1 || !(abs(dot(l.axis, l.axis) - 1) < 1e-3) do return .Damaged
		last = l.number
		l.kind, l.touch, l.drive.limited = Joint_Kind(flags[0]), flags[1] == 1, flags[2] == 1
		l.drive.motor.mode = type_of(l.drive.motor.mode)(flags[3])
		l.state.low, l.state.high = flags[4] == 1, flags[5] == 1
		l.a, l.b = u32(news[a]), u32(news[b])
		// Two free ones sleep together or not at all.
		x, y := &s.slots[l.a], &s.slots[l.b]
		if x.kind == .Free && y.kind == .Free {
			if x.asleep != y.asleep do return .Damaged
			at := l.a
			if x.asleep do for at = x.ring; at != l.a && at != l.b; do at = s.slots[at].ring
			if x.asleep && at != l.b do return .Damaged
		}
		#partial switch err := enter_link(s, l); err {
		case .None:
		case .Out_Of_Memory, .Too_Many, .Number_Taken: return err
		case: return .Damaged
		}
	}
	return .None
}
