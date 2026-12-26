// SPDX-License-Identifier: GPL-2.0-or-later
#+private
package physics

// How a solid lies on a mesh. What lies flat over several triangles would get points of its own on each of them, most in
// the middle, and the solver may put the weight there: then the body turns as if on a pivot. So triangles that are
// joined and level with each other are one patch, and it gets what one large face would: two ends for a line, four
// corners at most for a face. A gap, a crease, a wall and another mesh each begin a patch of their own.

// One triangle of the mesh that is touched.
Facet :: struct {
	triangle:     i32,
	first, count: i32,        // in corners
	normal:       V3,
	flat:         bool,       // touched straight on, not at an edge
	seen:         bool,
	n:            i32,        // the points that stay
	keep:         [4]i32,
}

// Normals of length 1, a thousandth of a radian apart at most, as in `allowed`.
@(private = "file")
level :: #force_inline proc "contextless" (a, b: V3) -> bool {
	d := cross(a, b)
	return dot(a, b) > 0 && dot(d, d) <= 1e-6
}

@(private = "file")
facet_of :: proc "contextless" (s: ^State, triangle: i32) -> int {
	low, high := 0, len(s.facets)
	for low < high {
		m := (low + high) / 2
		if s.facets[m].triangle < triangle do low = m + 1
		else do high = m
	}
	return low if low < len(s.facets) && s.facets[low].triangle == triangle else -1
}

// Adds the contacts of a pair whose other is a mesh, by triangle. False when there is no memory.
mesh_contacts :: proc(s: ^State, pair: Pair, margin: f32) -> bool {
	a, b := &s.slots[pair.owner], &s.slots[pair.other]
	p, q := &a.pieces[pair.piece], &b.pieces[pair.on]
	mesh := s.meshes[q.solid.(Mesh).number]
	clear(&s.nearby)
	clear(&s.facets)
	clear(&s.corners)

	// Seen from the mesh's axes, but around the solid: a level is large and the gap is small.
	r := relative(q.world, p.world)
	lo, hi := box_around(s, p.solid, r)
	w := walk(&mesh.tree, lo - margin, hi + margin)
	for leaf in next(&w) do if _, e := append(&s.nearby, leaf.a); e != nil do return false
	sort_by(s.nearby[:], s, proc(s: ^State, a, b: ^i32) -> bool {return a^ < b^})

	ba, bb: Buffer = ---, ---
	c := convex_of(s, p.solid, {0, r.turn}, &bb)
	lanes: Edge_Lanes = ---
	edges := Edges{lanes = &lanes}
	for triangle in s.nearby {
		if room(&s.corners, len(s.corners) + 2 * MAX_HULL_CORNERS) != nil do return false
		t := triangle_of(mesh, int(triangle), &ba)
		for &x in ba.points[:3] do x -= r.at
		first := len(s.corners)
		m := triangle_touches(mesh, int(triangle), &t, &c, margin, &s.corners, &edges)
		append(&s.corners, ..m.touches[:m.n])
		if len(s.corners) == first do continue
		f := Facet{triangle = triangle, first = i32(first), count = i32(len(s.corners) - first), normal = m.normal, flat = level(m.normal, mesh.normals[triangle])}
		if _, e := append(&s.facets, f); e != nil do return false
	}

	all := len(s.corners)
	if room(&s.corners, 2 * all) != nil || room(&s.queue, len(s.facets)) != nil do return false
	for &begin, i in s.facets {
		if begin.seen do continue
		begin.seen = true
		clear(&s.queue)
		append(&s.queue, i32(i))
		for at := 0; at < len(s.queue); at += 1 {
			f := &s.facets[s.queue[at]]
			append(&s.corners, ..s.corners[f.first:][:f.count])
			if !f.flat do continue
			for other in mesh.neighbours[f.triangle] {
				if other == NONE do continue
				j := facet_of(s, other)
				if j < 0 do continue
				g := &s.facets[j]
				if g.seen || !g.flat || !level(mesh.normals[begin.triangle], mesh.normals[other]) do continue
				g.seen = true
				append(&s.queue, i32(j))
			}
		}
		points := s.corners[all:]
		for k in pick_four(points, begin.normal, len(s.queue) > 1 || len(points) > 4) {
			if k < 0 do continue
			k := i32(k)
			for j in s.queue {
				f := &s.facets[j]
				if k < f.count {
					f.keep[f.n] = f.first + k
					f.n += 1
					break
				}
				k -= f.count
			}
		}
		resize(&s.corners, all)
	}

	friction, bounce := root(p.friction * q.friction), max(p.bounce, q.bounce)
	for &f in s.facets {
		if f.n == 0 do continue
		n := -rotate(q.world.turn, f.normal)
		c := Contact{owner = pair.owner, other = pair.other, piece = pair.piece, on = pair.on, triangle = f.triangle, n = f.n, normal = n, friction = friction, bounce = bounce}
		for k, i in f.keep[:f.n] {
			at := p.world.at + rotate(q.world.turn, s.corners[k].at)
			c.points[i] = {ra = at - a.centre, rb = at - b.centre, gap = s.corners[k].gap}
		}
		if _, e := append(&s.contacts, c); e != nil do return false
	}
	return true
}

// Whether a push on one triangle may go on on another: a corner that slides over a joint keeps its push.
goes_on :: proc(s: ^State, k: ^Kept, c: ^Contact) -> bool {
	if k.triangle == c.triangle do return true
	mesh := s.meshes[s.slots[c.other].pieces[c.on].solid.(Mesh).number]
	return level(mesh.normals[k.triangle], mesh.normals[c.triangle])
}
