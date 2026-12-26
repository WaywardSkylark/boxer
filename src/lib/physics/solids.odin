// SPDX-License-Identifier: GPL-2.0-or-later
#+private
package physics

import "base:runtime"
import "core:math"
import "core:slice"

// What the contact and distance code sees of every solid but a mesh: a point, a line, a triangle or a solid with
// faces, thickened by radius. Borrows everything.
Convex :: struct {
	points:  []V3,
	faces:   []Face,   // none for a point or a line
	normals: []V3,     // one for each face, and for a triangle also its back
	loops:   []u8,
	edges:   []Edge,
	radius:  f32,
}
Face :: struct {first, count: u16}            // corners in loops, counter-clockwise from outside
Edge :: struct {a, b, left, right: u8}        // left's loop runs from a to b, right's from b to a

MAX_FACES :: 2 * MAX_HULL_CORNERS - 4
MAX_EDGES :: 192     // corners + faces - 2, up to a multiple of 4

// Room for a solid's points and normals after a turn.
Buffer :: struct {
	points:  [MAX_HULL_CORNERS]V3,
	normals: [MAX_FACES]V3,
}

@(rodata) box_faces := [6]Face{{0, 4}, {4, 4}, {8, 4}, {12, 4}, {16, 4}, {20, 4}}
@(rodata) box_loops := [24]u8{0, 4, 6, 2, 1, 3, 7, 5, 0, 1, 5, 4, 2, 6, 7, 3, 0, 2, 3, 1, 4, 5, 7, 6}
@(rodata) box_edges := [12]Edge{
	{0, 4, 0, 2}, {4, 6, 0, 5}, {6, 2, 0, 3}, {2, 0, 0, 4}, {1, 3, 1, 4}, {3, 7, 1, 3},
	{7, 5, 1, 5}, {5, 1, 1, 2}, {0, 1, 2, 4}, {5, 4, 2, 5}, {6, 7, 3, 5}, {3, 2, 3, 4},
}
@(rodata) line_edges := [1]Edge{{0, 1, 0, 0}}
@(rodata) triangle_faces := [1]Face{{0, 3}}
@(rodata) triangle_loops := [3]u8{0, 1, 2}
@(rodata) triangle_edges := [3]Edge{{0, 1, 0, 1}, {1, 2, 0, 1}, {2, 0, 0, 1}}

// A piece's solid seen from a place, for all but meshes.
convex_of :: proc(s: ^State, solid: Solid, place: Place, buffer: ^Buffer) -> (c: Convex) {
	switch v in solid {
	case Sphere:
		buffer.points[0] = place.at
		c = {points = buffer.points[:1], radius = v.radius}
	case Capsule:
		buffer.points[0], buffer.points[1] = to_world(place, v.a), to_world(place, v.b)
		c = {points = buffer.points[:2], edges = line_edges[:], radius = v.radius}
	case Box:
		for axis in 0 ..< 3 {
			e: V3
			e[axis] = 1
			e = rotate(place.turn, e)
			buffer.normals[2 * axis], buffer.normals[2 * axis + 1] = -e, e
		}
		x, y, z := buffer.normals[1] * v.half.x, buffer.normals[3] * v.half.y, buffer.normals[5] * v.half.z
		for &p, i in buffer.points[:8] {
			p = place.at + (x if i & 1 != 0 else -x) + (y if i & 2 != 0 else -y) + (z if i & 4 != 0 else -z)
		}
		c = {buffer.points[:8], box_faces[:], buffer.normals[:6], box_loops[:], box_edges[:], 0}
	case Hull:
		h := s.hulls[v.number]
		for p, i in h.points do buffer.points[i] = to_world(place, p)
		for n, i in h.normals do buffer.normals[i] = rotate(place.turn, n)
		c = {buffer.points[:len(h.points)], h.faces, buffer.normals[:len(h.normals)], h.loops, h.edges, 0}
	case Mesh:
	}
	return
}

triangle_of :: proc(m: ^Mesh_Data, triangle: int, buffer: ^Buffer) -> Convex {
	for corner, i in m.triangles[triangle] do buffer.points[i] = m.points[corner]
	n := m.normals[triangle]
	buffer.normals[0], buffer.normals[1] = n, -n
	return {buffer.points[:3], triangle_faces[:], buffer.normals[:2], triangle_loops[:], triangle_edges[:], 0}
}

box_around :: proc(s: ^State, solid: Solid, place: Place) -> (lo, hi: V3) {
	if mesh, is := solid.(Mesh); is {
		return turned_box(place, s.meshes[mesh.number].lo, s.meshes[mesh.number].hi)
	}
	buffer: Buffer = ---
	c := convex_of(s, solid, place, &buffer)
	lo, hi = c.points[0], c.points[0]
	for p in c.points[1:] do lo, hi = low(lo, p), high(hi, p)
	return lo - c.radius, hi + c.radius
}

turned_box :: proc(place: Place, lo, hi: V3) -> (V3, V3) {
	arm: V3
	half := (hi - lo) / 2
	for axis in 0 ..< 3 {
		e: V3
		e[axis] = half[axis]
		e = rotate(place.turn, e)
		arm += {abs(e.x), abs(e.y), abs(e.z)}
	}
	middle := to_world(place, (lo + hi) / 2)
	return middle - arm, middle + arm
}

// ---- Mass

// Volume, centre and inertia around the centre at a density of 1, on the solid's own axes.
Bulk :: struct {
	volume:  f32,
	centre:  V3,
	inertia: M3,
}

bulk_of :: proc(s: ^State, solid: Solid) -> (b: Bulk) {
	diagonal :: proc(d: V3) -> M3 {return {{d.x, 0, 0}, {0, d.y, 0}, {0, 0, d.z}}}
	switch v in solid {
	case Sphere:
		r2 := v.radius * v.radius
		b.volume = 4.0 / 3 * math.PI * r2 * v.radius
		b.inertia = diagonal(b.volume * 0.4 * r2)
	case Capsule:
		r2 := v.radius * v.radius
		h := length(v.b - v.a)
		rod, ends := math.PI * r2 * h, 4.0 / 3 * math.PI * r2 * v.radius
		b.volume, b.centre = rod + ends, (v.a + v.b) / 2
		along := rod * r2 / 2 + ends * 0.4 * r2
		across := rod * (h * h / 12 + r2 / 4) + ends * (0.4 * r2 + h * h / 4 + 3 * h * v.radius / 8)
		b.inertia = diagonal(across)
		if u, ok := direction(v.b - v.a); ok do for axis in 0 ..< 3 do b.inertia[axis] += u * (u[axis] * (along - across))
	case Box:
		q := v.half * v.half
		b.volume = 8 * v.half.x * v.half.y * v.half.z
		b.inertia = diagonal(V3{q.y + q.z, q.z + q.x, q.x + q.y} * (b.volume / 3))
	case Hull:
		b = s.hulls[v.number].bulk
	case Mesh:
	}
	return
}

// All pieces together, in the body.
bulk_together :: proc(s: ^State, pieces: []Piece) -> (mass: f32, centre: V3, inertia: M3) {
	for p in pieces {
		b := bulk_of(s, p.solid)
		m := b.volume * p.density
		mass += m
		centre += to_world(p.place, b.centre) * m
	}
	if !(mass > 0) do return 0, 0, {}
	centre /= mass
	for p in pieces {
		b := bulk_of(s, p.solid)
		m := b.volume * p.density
		own := turned(b.inertia, p.place.turn)
		d := to_world(p.place, b.centre) - centre
		for axis in 0 ..< 3 {
			inertia[axis] += own[axis] * p.density - d * (m * d[axis])
			inertia[axis][axis] += m * dot(d, d)
		}
	}
	return
}

// ---- Hulls

Hull_Data :: struct {
	points, normals: []V3,
	faces:           []Face,
	loops:           []u8,
	edges:           []Edge,
	bulk:            Bulk,
	users:           int,
	sum:             u64,          // of the points it was made from
}

hull_free :: proc(h: ^Hull_Data, allocator := context.allocator) {
	delete(h.points, allocator)
	delete(h.normals, allocator)
	delete(h.faces, allocator)
	delete(h.loops, allocator)
	delete(h.edges, allocator)
	free(h, allocator)
}

@(private = "file") D3 :: [3]f64
@(private = "file") dcross :: proc(a, b: D3) -> D3 {return {a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x}}
@(private = "file") ddot :: proc(a, b: D3) -> f64 {return a.x * b.x + a.y * b.y + a.z * b.z}
@(private = "file") dlength :: proc(a: D3) -> f64 {return math.sqrt(ddot(a, a))}

@(private = "file")
Side :: struct {
	v:      [3]i32,
	normal: D3,
	offset: f64,
	area:   f64,
	face:   i32,    // which face of the hull it is part of, once that is known
}

@(private = "file")
side :: proc(p: [][3]f32, a, b, c: i32) -> (s: Side) {
	pa, pb, pc := lift(p[a]), lift(p[b]), lift(p[c])
	n := dcross(pb - pa, pc - pa)
	s.v, s.area, s.face = {a, b, c}, dlength(n), NONE
	if s.area > 0 do s.normal = n / s.area
	s.offset = ddot(s.normal, pa)
	return
}

@(private = "file") lift :: proc(p: V3) -> D3 {return {f64(p.x), f64(p.y), f64(p.z)}}
@(private = "file") above :: proc(s: Side, p: V3) -> f64 {return ddot(s.normal, lift(p)) - s.offset}

// The side that has the edge from a to b.
@(private = "file")
with_edge :: proc(sides: []Side, a, b: i32) -> int {
	for s, i in sides do for k in 0 ..< 3 do if s.v[k] == a && s.v[(k + 1) % 3] == b do return i
	return -1
}

// Begins with four points and adds the one that is furthest outside until none is. Then sides that lie in one plane
// become one face. `thin` is the least thickness.
hull_make :: proc(points: []V3, thin: f32, allocator := context.allocator) -> (hull: ^Hull_Data, err: Error) {
	if len(points) < 4 do return nil, .Bad_Shape
	for p in points do if !fine_v(p) do return nil, .Bad_Value

	open, oops := make([dynamic]i32, 0, len(points), allocator)   // points that may still be outside
	if oops != nil do return nil, .Out_Of_Memory
	defer delete(open)
	sides, oops2 := make([dynamic]Side, 0, 4 * MAX_HULL_CORNERS, allocator)
	if oops2 != nil do return nil, .Out_Of_Memory
	defer delete(sides)

	// Four corners that enclose something.
	c: [4]i32
	for p, i in points do if p.x < points[c[0]].x do c[0] = i32(i)
	first := lift(points[c[0]])
	best := 0.0
	for p, i in points do if d := dlength(lift(p) - first); d > best do best, c[1] = d, i32(i)
	size := best
	if size < f64(thin) do return nil, .Bad_Shape
	along := (lift(points[c[1]]) - first) / size
	best = 0
	for p, i in points do if d := dlength(dcross(lift(p) - first, along)); d > best do best, c[2] = d, i32(i)
	if best < f64(thin) do return nil, .Bad_Shape
	base := side(points, c[0], c[1], c[2])
	best = 0
	for p, i in points do if d := abs(above(base, p)); d > best do best, c[3] = d, i32(i)
	if best < f64(thin) do return nil, .Bad_Shape
	if above(base, points[c[3]]) > 0 do c[1], c[2] = c[2], c[1]
	append(&sides, side(points, c[0], c[1], c[2]), side(points, c[0], c[3], c[1]), side(points, c[1], c[3], c[2]), side(points, c[2], c[3], c[0]))
	middle := (lift(points[c[0]]) + lift(points[c[1]]) + lift(points[c[2]]) + lift(points[c[3]])) / 4

	most_far := 0.0
	for p in points do most_far = max(most_far, abs(f64(p.x)), abs(f64(p.y)), abs(f64(p.z)))
	same := max(size * 2e-6, most_far * 4e-7)      // about the rounding of the points themselves
	for _, i in points do append(&open, i32(i))
	for {
		// Of points equally far out, the one furthest from the middle is a corner; the others may lie on an edge.
		pick, out, away := i32(NONE), 0.0, 0.0
		kept := 0
		for i in open {
			most := min(f64)
			for s in sides do most = max(most, above(s, points[i]))
			if most <= same do continue
			open[kept] = i
			kept += 1
			d := dlength(lift(points[i]) - middle)
			if most > out + same || (most > out - same && d > away) do pick, out, away = i, most, d
		}
		resize(&open, kept)
		if pick == NONE do break
		if len(sides) > 8 * MAX_HULL_CORNERS do return nil, .Bad_Shape

		// Sides it can see go, and it is joined to the rim they leave. They are found from the one it sees best outwards,
		// so they are always one patch.
		old := len(sides)
		seen := 0
		for s, i in sides do if above(s, points[pick]) > above(sides[seen], points[pick]) do seen = i
		SEEN :: 1
		sides[seen].face = SEEN
		for grown := true; grown; {
			grown = false
			for &s in sides {
				if s.face == SEEN || above(s, points[pick]) <= -same / 4 do continue
				for k in 0 ..< 3 {
					twin := with_edge(sides[:], s.v[(k + 1) % 3], s.v[k])
					if twin < 0 do return nil, .Bad_Shape
					if sides[twin].face == SEEN do s.face, grown = SEEN, true
				}
			}
		}
		for i in 0 ..< old {
			if sides[i].face != SEEN do continue
			for k in 0 ..< 3 {
				a, b := sides[i].v[k], sides[i].v[(k + 1) % 3]
				twin := with_edge(sides[:old], b, a)
				if twin < 0 do return nil, .Bad_Shape
				if sides[twin].face == SEEN do continue
				if _, e := append(&sides, side(points, a, b, pick)); e != nil do return nil, .Out_Of_Memory
			}
		}
		keep := 0
		for i in 0 ..< len(sides) {
			if i < old && sides[i].face == SEEN do continue
			sides[keep] = sides[i]
			keep += 1
		}
		resize(&sides, keep)
		if keep < 4 do return nil, .Bad_Shape
	}

	// Faces: from the largest side outwards over sides whose corners lie in its plane.
	faces := 0
	flat := max(4 * same, f64(thin) / 100)
	for {
		seed := -1
		for s, i in sides do if s.face == NONE && (seed < 0 || s.area > sides[seed].area) do seed = i
		if seed < 0 do break
		plane := sides[seed]
		sides[seed].face = i32(faces)
		for grown := true; grown; {
			grown = false
			for &s, i in sides {
				if s.face != NONE do continue
				if abs(above(plane, points[s.v[0]])) > flat || abs(above(plane, points[s.v[1]])) > flat || abs(above(plane, points[s.v[2]])) > flat do continue
				if s.area > same * size && ddot(s.normal, plane.normal) < 0.99 do continue
				for k in 0 ..< 3 {
					twin := with_edge(sides[:], s.v[(k + 1) % 3], s.v[k])
					if twin < 0 do return nil, .Bad_Shape
					if sides[twin].face != i32(faces) do continue
					sides[i].face = i32(faces)
					grown = true
					break
				}
			}
		}
		faces += 1
	}
	if faces < 4 || faces > MAX_FACES do return nil, .Bad_Shape
	hull, err = hull_finish(points, sides[:], faces, allocator)
	if err == .None do hull.sum = checksum(points)
	return
}

// Walks around each face, and leaves out corners that only two faces have: they lie on a straight edge.
@(private = "file")
hull_finish :: proc(points: []V3, sides: []Side, faces: int, allocator := context.allocator) -> (hull: ^Hull_Data, err: Error) {
	Rim :: struct {a, b, face: i32}
	rims, oops := make([dynamic]Rim, 0, 3 * len(sides), allocator)
	if oops != nil do return nil, .Out_Of_Memory
	defer delete(rims)
	for s in sides do for k in 0 ..< 3 {
		a, b := s.v[k], s.v[(k + 1) % 3]
		twin := with_edge(sides, b, a)
		if twin < 0 do return nil, .Bad_Shape
		if sides[twin].face != s.face do append(&rims, Rim{a, b, s.face})
	}

	corners: [MAX_HULL_CORNERS]i32
	count := 0
	for r, i in rims {
		uses, seen := 0, false
		for o, j in rims do if o.a == r.a {
			uses += 1
			seen |= j < i
		}
		if seen || uses < 3 do continue
		if count == MAX_HULL_CORNERS do return nil, .Bad_Shape
		corners[count] = r.a
		count += 1
	}
	if count < 4 do return nil, .Bad_Shape
	sort_by(corners[:count], nil, proc(s: ^State, a, b: ^i32) -> bool {return a^ < b^})

	h, e0 := new(Hull_Data, allocator)
	if e0 != nil do return nil, .Out_Of_Memory
	defer if err != .None do hull_free(h, allocator)
	ok := true
	{
		e: type_of(e0)
		h.points, e = make([]V3, count, allocator); ok &&= e == nil
		h.normals, e = make([]V3, faces, allocator); ok &&= e == nil
		h.faces, e = make([]Face, faces, allocator); ok &&= e == nil
		h.loops, e = make([]u8, 2 * (count + faces - 2), allocator); ok &&= e == nil   // Euler: twice the edges
		h.edges, e = make([]Edge, count + faces - 2, allocator); ok &&= e == nil
	}
	if !ok do return nil, .Out_Of_Memory
	for corner, i in corners[:count] do h.points[i] = points[corner]

	used := 0
	for face in 0 ..< faces {
		start := NONE
		for r in rims do if int(r.face) == face {
			start = r.a
			break
		}
		h.faces[face].first = u16(used)
		at := start
		for turn := 0; ; turn += 1 {
			if turn > len(rims) do return nil, .Bad_Shape
			if place, found := slice.binary_search(corners[:count], at); found {
				if used == len(h.loops) do return nil, .Bad_Shape
				h.loops[used] = u8(place)
				used += 1
			}
			following := NONE
			for r in rims do if int(r.face) == face && r.a == at do following = r.b
			at = following
			if at == start do break
			if at == NONE do return nil, .Bad_Shape
		}
		n := used - int(h.faces[face].first)
		if n < 3 do return nil, .Bad_Shape
		h.faces[face].count = u16(n)
		loop := h.loops[used - n:used]
		sum: D3
		o := lift(h.points[loop[0]])
		for k in 1 ..< n - 1 do sum += dcross(lift(h.points[loop[k]]) - o, lift(h.points[loop[k + 1]]) - o)
		l := dlength(sum)
		if !(l > 0) do return nil, .Bad_Shape
		sum /= l
		h.normals[face] = {f32(sum.x), f32(sum.y), f32(sum.z)}
	}
	if used != len(h.loops) do return nil, .Bad_Shape

	edges := 0
	for f, left in h.faces do for k in 0 ..< int(f.count) {
		loop := h.loops[f.first:][:f.count]
		a, b := loop[k], loop[(k + 1) % len(loop)]
		if a > b do continue
		right := -1
		for g, i in h.faces {
			other := h.loops[g.first:][:g.count]
			for j in 0 ..< len(other) do if other[j] == b && other[(j + 1) % len(other)] == a do right = i
		}
		if right < 0 || edges == len(h.edges) do return nil, .Bad_Shape
		h.edges[edges] = {a, b, u8(left), u8(right)}
		edges += 1
	}
	if edges != len(h.edges) do return nil, .Bad_Shape
	h.bulk = hull_bulk(h)
	if !(h.bulk.volume > 0) do return nil, .Bad_Shape
	return h, .None
}

// Adds up the tetrahedra from one corner to each triangle.
@(private = "file")
hull_bulk :: proc(h: ^Hull_Data) -> (out: Bulk) {
	o := lift(h.points[0])
	volume: f64
	centre: D3
	square: [3]D3    // the integral of x_i x_j
	for f in h.faces do for k in 1 ..< int(f.count) - 1 {
		loop := h.loops[f.first:][:f.count]
		v := [3]D3{lift(h.points[loop[0]]) - o, lift(h.points[loop[k]]) - o, lift(h.points[loop[k + 1]]) - o}
		det := ddot(v[0], dcross(v[1], v[2]))
		sum := v[0] + v[1] + v[2]
		volume += det / 6
		centre += sum * (det / 24)
		for i in 0 ..< 3 do square[i] += (sum * sum[i] + v[0] * v[0][i] + v[1] * v[1][i] + v[2] * v[2][i]) * (det / 120)
	}
	if !(volume > 0) do return
	centre /= volume
	for i in 0 ..< 3 do square[i] -= centre * (centre[i] * volume)
	trace := square[0].x + square[1].y + square[2].z
	out.volume = f32(volume)
	at := centre + o
	out.centre = {f32(at.x), f32(at.y), f32(at.z)}
	for i in 0 ..< 3 {
		column := -square[i]
		column[i] += trace
		out.inertia[i] = {f32(column.x), f32(column.y), f32(column.z)}
	}
	return
}

// ---- Meshes

Mesh_Data :: struct {
	points:     []V3,
	triangles:  [][3]u32,
	normals:    []V3,          // nothing for a triangle without area
	neighbours: [][3]i32,      // over the edges 0-1, 1-2, 2-0. NONE at a rim, or where more than two meet
	tree:       Tree,          // leaves: a is the triangle
	lo, hi:     V3,
	users:      int,
	lent:       bool,          // a world has it that doesn't own it
	sum:        u64,           // of the points and triangles
}

mesh_free :: proc(m: ^Mesh_Data, allocator := context.allocator) {
	delete(m.points, allocator)
	delete(m.triangles, allocator)
	delete(m.normals, allocator)
	delete(m.neighbours, allocator)
	delete(m.tree.nodes)
	free(m, allocator)
}

@(private = "file") Rim :: struct {a, b: u32, triangle, edge: i32}
@(private = "file") Spot :: struct {key: f32, triangle: i32}

// The world lets go of it.
give_back :: proc(m: ^Mesh_Data, allocator: runtime.Allocator) {
	if m.lent do m.lent, m.users = false, 0
	else do mesh_free(m, allocator)
}

// Leaves only the mesh itself in `allocator`, what it needs meanwhile is in `scratch`.
mesh_make :: proc(points: []V3, triangles: [][3]u32, solid: int, allocator, scratch: runtime.Allocator) -> (mesh: ^Mesh_Data, err: Error) {
	if solid < 1 || solid > len(triangles) do return nil, .Bad_Shape
	if len(triangles) > 1 << 28 || len(points) > 1 << 31 do return nil, .Too_Many
	for p in points do if !fine_v(p) do return nil, .Bad_Value
	for t in triangles do for corner in t do if int(corner) >= len(points) do return nil, .Bad_Shape

	m, oops := new(Mesh_Data, allocator)
	if oops != nil do return nil, .Out_Of_Memory
	defer if err != .None do mesh_free(m, allocator)
	tree_init(&m.tree, allocator)
	rims: []Rim
	spots: []Spot
	defer delete(rims, scratch)
	defer delete(spots, scratch)
	{
		e := oops
		ok := true
		m.points, e = slice.clone(points, allocator); ok &&= e == nil
		m.triangles, e = slice.clone(triangles, allocator); ok &&= e == nil
		m.normals, e = make([]V3, len(triangles), allocator); ok &&= e == nil
		m.neighbours, e = make([][3]i32, len(triangles), allocator); ok &&= e == nil
		rims, e = make([]Rim, 3 * len(triangles), scratch); ok &&= e == nil
		spots, e = make([]Spot, len(triangles), scratch); ok &&= e == nil
		if !ok || !tree_reserve(&m.tree, len(triangles)) do return nil, .Out_Of_Memory
	}

	used := 0
	for t, i in triangles {
		m.neighbours[i] = NONE
		p := [3]V3{points[t[0]], points[t[1]], points[t[2]]}
		n := dcross(lift(p[1]) - lift(p[0]), lift(p[2]) - lift(p[0]))
		l := dlength(n)
		longest := max(dlength(lift(p[1]) - lift(p[0])), dlength(lift(p[2]) - lift(p[1])), dlength(lift(p[0]) - lift(p[2])))
		if l <= longest * longest * 1e-9 {   // no direction, so nothing can stand on it
			for k in 0 ..< 3 do rims[3 * i + k] = {max(u32), max(u32), i32(i), i32(k)}
			continue
		}
		n /= l
		m.normals[i] = {f32(n.x), f32(n.y), f32(n.z)}
		for k in 0 ..< 3 do rims[3 * i + k] = {min(t[k], t[(k + 1) % 3]), max(t[k], t[(k + 1) % 3]), i32(i), i32(k)}
		if i >= solid do continue
		spots[used].triangle = i32(i)
		used += 1
	}
	if used == 0 do return nil, .Bad_Shape

	sort_by(rims, nil, proc(s: ^State, x, y: ^Rim) -> bool {
		if x.a != y.a do return x.a < y.a
		if x.b != y.b do return x.b < y.b
		return x.triangle < y.triangle || (x.triangle == y.triangle && x.edge < y.edge)
	})
	for i := 0; i < len(rims); {
		j := i + 1
		for j < len(rims) && rims[j].a == rims[i].a && rims[j].b == rims[i].b do j += 1
		x, y := rims[i], rims[j - 1]
		// Only where the two run opposite ways along the edge: otherwise one of them is inside out.
		if j - i == 2 && x.a != max(u32) && triangles[x.triangle][x.edge] != triangles[y.triangle][y.edge] {
			m.neighbours[x.triangle][x.edge], m.neighbours[y.triangle][y.edge] = y.triangle, x.triangle
		}
		i = j
	}

	m.sum = checksum(points, triangles) + u64(len(triangles) - solid)
	m.tree.root = branch(m, spots[:used], NONE)
	m.lo, m.hi = m.tree.nodes[m.tree.root].lo, m.tree.nodes[m.tree.root].hi
	return m, .None
}

// Halves the triangles by their middles along the longest side.
@(private = "file")
branch :: proc(m: ^Mesh_Data, spots: []Spot, parent: i32) -> i32 {
	here := i32(len(m.tree.nodes))
	append(&m.tree.nodes, Node{parent = parent})
	if len(spots) == 1 {
		t := m.triangles[spots[0].triangle]
		a, b, c := m.points[t[0]], m.points[t[1]], m.points[t[2]]
		m.tree.nodes[here] = {lo = low(low(a, b), c), hi = high(high(a, b), c), parent = parent, a = spots[0].triangle, leaf = true}
		return here
	}
	middle :: proc(m: ^Mesh_Data, triangle: i32) -> V3 {
		t := m.triangles[triangle]
		return m.points[t[0]] / 3 + m.points[t[1]] / 3 + m.points[t[2]] / 3
	}
	lo := middle(m, spots[0].triangle)
	hi := lo
	for s in spots[1:] {
		p := middle(m, s.triangle)
		lo, hi = low(lo, p), high(hi, p)
	}
	d := hi - lo
	axis := 0 if d.x >= d.y && d.x >= d.z else 1 if d.y >= d.z else 2
	for &s in spots do s.key = middle(m, s.triangle)[axis]
	sort_by(spots, nil, proc(s: ^State, x, y: ^Spot) -> bool {return x.key < y.key || (x.key == y.key && x.triangle < y.triangle)})
	a := branch(m, spots[:len(spots) / 2], here)
	b := branch(m, spots[len(spots) / 2:], here)
	x, y := m.tree.nodes[a], m.tree.nodes[b]
	m.tree.nodes[here] = {lo = low(x.lo, y.lo), hi = high(x.hi, y.hi), parent = parent, a = a, b = b}
	return here
}
