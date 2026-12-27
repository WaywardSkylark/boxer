// SPDX-License-Identifier: GPL-2.0-or-later
#+private
package physics

// Whether a hit is the one to give, of those found so far.
@(private = "file")
better :: proc(s: ^State, new, old: ^Hit, found: bool) -> bool {
	if !found do return true
	if new.part != old.part do return new.part < old.part
	if new.depth != old.depth do return new.depth > old.depth
	a, b := s.slots[u32(new.body)].number, s.slots[u32(old.body)].number
	if a != b do return a < b
	if new.shape != old.shape do return new.shape < old.shape
	return new.triangle < old.triangle
}

@(private = "file")
handle_of :: proc(s: ^State, slot: i32) -> Handle {return Handle(u64(s.slots[slot].generation) << 32 | u64(slot))}

ask_ray :: proc(s: ^State, from, move: V3, skip: Handle, group: [2]u64) -> (hit: Hit, found: bool) {
	if s == nil || !fine_v(from) || !fine_v(move) || move == 0 do return
	for tree in ([2]^Tree{&s.fixed, &s.loose}) {
		w := walk(tree, from, from, move)
		w.part = hit.part if found else 1
		for leaf in next(&w) {
			new := Hit{body = handle_of(s, leaf.a), shape = int(leaf.b), triangle = -1}
			if new.body == skip do continue
			b := &s.slots[leaf.a]
			if b.number >= group[0] && b.number < group[1] do continue
			p := &b.pieces[leaf.b]
			place := p.world
			o, d := unrotate(place.turn, from - place.at), unrotate(place.turn, move)
			if mesh, is := p.solid.(Mesh); is {
				m := s.meshes[mesh.number]
				in_mesh := walk(&m.tree, o, o, d)
				in_mesh.part = w.part
				for t in next(&in_mesh) {
					c := m.triangles[t.a]
					n := m.normals[t.a]
					part, ok := ray_triangle({m.points[c[0]], m.points[c[1]], m.points[c[2]]}, n, o, d)
					if !ok do continue
					new.part, new.triangle, new.normal = part, int(t.a), rotate(place.turn, n)
					new.at = from + move * part
					if better(s, &new, &hit, found) do hit, found = new, true
					in_mesh.part = hit.part
				}
			} else {
				buffer: Buffer = ---
				c := convex_of(s, p.solid, HERE, &buffer)
				part, depth, n, ok := ray_convex(&c, o, d)
				if !ok do continue
				new.part, new.depth, new.normal = part, depth, rotate(place.turn, n)
				new.at = from + move * part
				if better(s, &new, &hit, found) do hit, found = new, true
			}
			if found do w.part = hit.part
		}
	}
	return
}

// b goes along `move` towards a, seen from a's axes. Each time it goes as far as the distance allows, until that is `short`.
@(private = "file")
approach :: proc(a, b: ^Convex, move: V3, short: f32) -> (part, depth: f32, at, normal: V3, ok: bool) {
	for turn in 0 ..< 64 {
		distance, x, _, away := nearest(a, b, move * part)
		gap := distance - a.radius - b.radius
		if distance > 0 do normal = away
		if gap < 0 || distance == 0 {
			if turn > 0 do return part, 0, x + normal * a.radius, normal, true   // rounding, at the end of the way
			return begun_inside(a, b, distance, x, normal)
		}
		closing := -dot(move, normal)
		if closing <= 1e-6 * length(move) do return
		at = x + normal * a.radius
		if gap <= short * 1.5 || turn == 63 do return part, 0, at, normal, true
		part += (gap - short) / closing
		if part > 1 do return
	}
	return
}

@(private = "file")
begun_inside :: proc(a, b: ^Convex, distance: f32, x, n: V3) -> (part, depth: f32, at, normal: V3, ok: bool) {
	if distance > 0 {
		return 0, a.radius + b.radius - distance, x + n * a.radius, n, true
	}
	m := convex_touches(a, b, 0)
	if m.n == 0 do return     // they only seemed to meet, by rounding
	deepest := m.touches[0]
	for t in m.touches[1:m.n] do if t.gap < deepest.gap do deepest = t
	return 0, max(-deepest.gap, 0), deepest.at, m.normal, true
}

ask_sweep :: proc(s: ^State, solid: Solid, place: Place, move: V3, skip: Handle, only_fixed := false) -> (hit: Hit, found: bool) {
	if s == nil || !fine_v(move) || check_solid(s, solid) != .None do return
	if _, mesh := solid.(Mesh); mesh do return
	from, straight := fine_place(place)
	if !straight do return
	short := s.def.metre * SHORT
	lo, hi := box_around(s, solid, from)
	for tree in ([2]^Tree{&s.fixed, &s.loose}) {
		if only_fixed && tree != &s.fixed do break
		w := walk(tree, lo - short, hi + short, move)
		w.part = hit.part if found else 1
		for leaf in next(&w) {
			new := Hit{body = handle_of(s, leaf.a), shape = int(leaf.b), triangle = -1}
			if new.body == skip do continue
			b := &s.slots[leaf.a]
			p := &b.pieces[leaf.b]
			target := p.world
			r := relative(target, from)
			way := unrotate(target.turn, move)
			ba, bb: Buffer = ---, ---
			// Around the moving solid, for the sake of digits.
			c := convex_of(s, solid, {0, r.turn}, &bb)
			if mesh, is := p.solid.(Mesh); is {
				m := s.meshes[mesh.number]
				box_lo, box_hi := box_around(s, solid, r)
				in_mesh := walk(&m.tree, box_lo - short, box_hi + short, way)
				in_mesh.part = w.part
				middle: V3
				for x in c.points do middle += x
				middle /= f32(len(c.points))
				for t in next(&in_mesh) {
					tri := triangle_of(m, int(t.a), &ba)
					for &x in ba.points[:3] do x -= r.at
					if dot(tri.normals[0], middle - tri.points[0]) < 0 do continue
					part, depth, at, n, ok := approach(&tri, &c, way, short)
					if !ok do continue
					if depth > 0 && dot(n, tri.normals[0]) <= 0 {
						// Out to the front.
						n = tri.normals[0]
						far := c.points[furthest_along(c.points, -n)]
						depth = dot(n, tri.points[0] - far) + c.radius
					}
					new.part, new.depth, new.triangle = part, depth, int(t.a)
					new.normal, new.at = rotate(target.turn, n), from.at + rotate(target.turn, at)
					if better(s, &new, &hit, found) do hit, found = new, true
					in_mesh.part = hit.part
				}
			} else {
				a := convex_of(s, p.solid, {-r.at, 1}, &ba)
				part, depth, at, n, ok := approach(&a, &c, way, short)
				if !ok do continue
				new.part, new.depth = part, depth
				new.normal, new.at = rotate(target.turn, n), from.at + rotate(target.turn, at)
				if better(s, &new, &hit, found) do hit, found = new, true
			}
			if found do w.part = hit.part
		}
	}
	return
}

// Calls for every body in the way would name a body once for each of its shapes. So the lowest numbers are gathered first,
// and only when `out` is too short does it go on, one body at a time.
ask_overlap :: proc(s: ^State, solid: Solid, place: Place, out: []Handle, skip: Handle) -> (count: int) {
	if s == nil || check_solid(s, solid) != .None do return
	if _, mesh := solid.(Mesh); mesh do return
	from, straight := fine_place(place)
	if !straight do return
	number :: proc(s: ^State, h: Handle) -> u64 {return s.slots[u32(h)].number}

	more := false
	lo, hi := box_around(s, solid, from)
	for tree in ([2]^Tree{&s.fixed, &s.loose}) {
		w := walk(tree, lo, hi)
		for leaf in next(&w) {
			h := handle_of(s, leaf.a)
			if h == skip do continue
			at := count
			for at > 0 && number(s, out[at - 1]) > number(s, h) do at -= 1
			if at > 0 && out[at - 1] == h do continue
			if at == len(out) && more do continue
			if !meets(s, solid, from, leaf) do continue
			if count == len(out) {
				more = true
				if at == count do continue
			} else do count += 1
			copy(out[at + 1:count], out[at:count - 1])
			out[at] = h
		}
	}
	if !more do return
	last := number(s, out[count - 1]) if count > 0 else 0
	for {
		lowest := max(u64)
		found := false
		for tree in ([2]^Tree{&s.fixed, &s.loose}) {
			w := walk(tree, lo, hi)
			for leaf in next(&w) {
				n := s.slots[leaf.a].number
				if n <= last || (found && n >= lowest) || handle_of(s, leaf.a) == skip do continue
				if meets(s, solid, from, leaf) do lowest, found = n, true
			}
		}
		if !found do return
		last = lowest
		count += 1
	}
}

@(private = "file")
meets :: proc(s: ^State, solid: Solid, from: Place, leaf: ^Node) -> bool {
	b := &s.slots[leaf.a]
	p := &b.pieces[leaf.b]
	target := p.world
	r := relative(target, from)
	ba, bb: Buffer = ---, ---
	c := convex_of(s, solid, {0, r.turn}, &bb)
	if mesh, is := p.solid.(Mesh); is {
		m := s.meshes[mesh.number]
		lo, hi := box_around(s, solid, r)
		w := walk(&m.tree, lo, hi)
		for t in next(&w) {
			tri := triangle_of(m, int(t.a), &ba)
			for &x in ba.points[:3] do x -= r.at
			if d, _, _, _ := nearest(&tri, &c, 0); d <= c.radius do return true
		}
		return false
	}
	a := convex_of(s, p.solid, {-r.at, 1}, &ba)
	d, _, _, _ := nearest(&a, &c, 0)
	return d <= a.radius + c.radius
}

ask_touching :: proc(s: ^State, body: Handle, out: []Touching) -> (count: int) {
	b, slot, err := body_of(s, body)
	if err != .None do return
	margin := s.def.metre * NEAR
	put :: proc(s: ^State, out: []Touching, count: ^int, t: Touching, m: Manifold) {
		t, m := t, m
		for x in m.touches[:m.n] {
			t.at, t.gap = x.at, x.gap
			if count^ < len(out) do out[count^] = t
			count^ += 1
		}
	}
	for i in 0 ..< len(b.pieces) {
		p := &b.pieces[i]
		here := p.world
		lo, hi := box_around(s, p.solid, here)
		_, mesh := p.solid.(Mesh)
		for tree in ([2]^Tree{&s.fixed, &s.loose}) {
			if b.kind == .Fixed && tree == &s.fixed do continue
			w := walk(tree, lo - margin, hi + margin)
			for leaf in next(&w) {
				if leaf.a == i32(slot) do continue
				other := &s.slots[leaf.a]
				q := &other.pieces[leaf.b]
				there := q.world
				t := Touching{other = handle_of(s, leaf.a), shape = int(leaf.b), on_shape = i, triangle = -1}
				_, onto_mesh := q.solid.(Mesh)
				if mesh || onto_mesh {
					ground, thing := p if mesh else q, q if mesh else p
					at, from := here if mesh else there, there if mesh else here
					data := s.meshes[ground.solid.(Mesh).number]
					box_lo, box_hi := box_around(s, thing.solid, relative(at, from))
					in_mesh := walk(&data.tree, box_lo - margin, box_hi + margin)
					for x in next(&in_mesh) {
						m := collide(s, ground, at, thing, from, int(x.a), margin) or_continue
						t.triangle, t.normal = int(x.a), -m.normal if mesh else m.normal
						put(s, out, &count, t, m)
					}
				} else {
					// Always the lower number first, as in a step: the two orders may give slightly different points.
					if other.number < b.number {
						m := collide(s, q, there, p, here, -1, margin) or_continue
						t.normal = m.normal
						put(s, out, &count, t, m)
					} else {
						m := collide(s, p, here, q, there, -1, margin) or_continue
						t.normal = -m.normal
						put(s, out, &count, t, m)
					}
				}
			}
		}
	}
	sort_by(out[:min(count, len(out))], s, proc(s: ^State, a, b: ^Touching) -> bool {
		x, y := s.slots[u32(a.other)].number, s.slots[u32(b.other)].number
		if x != y do return x < y
		if a.shape != b.shape do return a.shape < b.shape
		if a.triangle != b.triangle do return a.triangle < b.triangle
		if a.on_shape != b.on_shape do return a.on_shape < b.on_shape
		if a.at.x != b.at.x do return a.at.x < b.at.x
		if a.at.y != b.at.y do return a.at.y < b.at.y
		return a.at.z < b.at.z
	})
	return
}

ask_pressing :: proc(s: ^State, body: Handle, out: []Pressing) -> (count: int) {
	_, slot, err := body_of(s, body)
	if err != .None do return
	per_second := f32(s.def.sub_steps) / s.dt
	for list in ([2][]Kept{s.kept[:], s.resting[:]}) do for &k in list {
		if k.owner != slot && k.other != slot do continue
		mine := k.owner == slot
		for i in 0 ..< k.n {
			if k.push[i] == 0 do continue
			if count < len(out) do out[count] = {
				other = handle_of(s, i32(k.other if mine else k.owner)), shape = int(k.on if mine else k.piece), on_shape = int(k.piece if mine else k.on),
				triangle = int(k.triangle), at = s.slots[k.owner].centre + k.at[i], push = k.push[i] * per_second, rub = k.rub[i] * (-per_second if mine else per_second),
			}
			count += 1
		}
	}
	sort_by(out[:min(count, len(out))], s, proc(s: ^State, a, b: ^Pressing) -> bool {
		if a.other != b.other do return s.slots[u32(a.other)].number < s.slots[u32(b.other)].number
		if a.shape != b.shape do return a.shape < b.shape
		if a.triangle != b.triangle do return a.triangle < b.triangle
		if a.on_shape != b.on_shape do return a.on_shape < b.on_shape
		if a.at.x != b.at.x do return a.at.x < b.at.x
		if a.at.y != b.at.y do return a.at.y < b.at.y
		return a.at.z < b.at.z
	})
	return
}
