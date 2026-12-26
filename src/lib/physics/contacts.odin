// SPDX-License-Identifier: GPL-2.0-or-later
#+private
package physics

import "core:simd"

// Where two solids touch, or are about to: up to four points and one direction.

Touch :: struct {
	at:   V3,
	gap:  f32,   // below 0 is the depth
}

Manifold :: struct {
	normal:  V3,   // from the first to the second
	touches: [4]Touch,
	n:       int,
}

// Whether two pieces touch, with gaps up to `margin`. `triangle` picks one when the first is a mesh; meshes come first.
collide :: proc(s: ^State, a: ^Piece, pa: Place, b: ^Piece, pb: Place, triangle: int, margin: f32) -> (m: Manifold, ok: bool) {
	ba, bb: Buffer = ---, ---
	if mesh, is := a.solid.(Mesh); is {
		// Seen from the mesh's axes, but around the other solid: a level is large and the gap is small.
		data := s.meshes[mesh.number]
		r := relative(pa, pb)
		c := convex_of(s, b.solid, {0, r.turn}, &bb)
		t := triangle_of(data, triangle, &ba)
		for &p in ba.points[:3] do p -= r.at
		m = triangle_touches(data, triangle, &t, &c, margin)
		for &x in m.touches[:m.n] do x.at = pb.at + rotate(pa.turn, x.at)
	} else {
		x := convex_of(s, a.solid, HERE, &ba)
		y := convex_of(s, b.solid, relative(pa, pb), &bb)
		m = convex_touches(&x, &y, margin)
		for &t in m.touches[:m.n] do t.at = to_world(pa, t.at)
	}
	m.normal = rotate(pa.turn, m.normal)
	return m, m.n > 0
}

convex_touches :: proc(a, b: ^Convex, margin: f32) -> (m: Manifold) {
	if len(a.faces) == 0 && len(b.faces) == 0 do return round_touches(a, b, margin)
	if len(a.faces) == 0 {
		m = round_solid_touches(b, a, margin)
		m.normal = -m.normal
		return
	}
	if len(b.faces) == 0 do return round_solid_touches(a, b, margin)
	axis := part_them(a, b, margin)
	if axis.gap > margin do return
	return solid_touches(a, b, axis, margin)
}

@(private = "file")
add :: proc "contextless" (m: ^Manifold, at: V3, gap: f32) {
	m.touches[m.n] = {at, gap}
	m.n += 1
}

// Balls and capsules.
@(private = "file")
round_touches :: proc(a, b: ^Convex, margin: f32) -> (m: Manifold) {
	pa, pb := a.points[0], b.points[0]
	da := a.points[len(a.points) - 1] - pa
	db := b.points[len(b.points) - 1] - pb
	s, t := nearest_lines(pa, da, pb, db)
	x, y := pa + da * s, pb + db * t
	gap := length(y - x) - a.radius - b.radius
	if gap > margin do return
	n, ok := direction(y - x)
	if !ok {
		n, ok = direction(cross(da, db))
		if !ok {
			along, _ := direction(da if da != 0 else db)
			n = square_to(along)
		}
	}
	m.normal = n

	// Two capsules side by side touch along a line: its two ends.
	la, lb := dot(da, da), dot(db, db)
	if c := cross(da, db); la > 0 && lb > 0 && dot(c, c) < 1e-4 * la * lb {
		t0, t1 := dot(pb - pa, da) / la, dot(pb + db - pa, da) / la
		lo, hi := max(0, min(t0, t1)), min(1, max(t0, t1))
		if (hi - lo) * (hi - lo) * la > 1e-4 * a.radius * a.radius {
			for part in ([2]f32{lo, hi}) {
				p := pa + da * part
				q := pb + db * clamp(dot(p - pb, db) / lb, 0, 1)
				g := dot(q - p, n) - a.radius - b.radius
				if g <= margin do add(&m, p + n * (a.radius + g / 2), g)
			}
			if m.n > 0 do return
		}
	}
	add(&m, x + n * (a.radius + gap / 2), gap)
	return
}

// A solid with faces against a ball or capsule.
@(private = "file")
round_solid_touches :: proc(a, b: ^Convex, margin: f32) -> (m: Manifold) {
	distance, x, y, away := nearest(a, b, 0)
	if distance - b.radius > margin do return
	n: V3
	if distance > 1e-3 * b.radius {
		n = away
	} else {
		axis := part_them(a, b, max(f32))
		n, distance = axis.normal, axis.gap
		y = b.points[furthest_along(b.points, -n)]
		x = y - n * distance
	}
	m.normal = n
	first := n
	if len(b.points) == 2 {
		// A capsule that lies on a face touches at both ends of what is over the face.
		best, along := 0, min(f32)
		for normal, i in a.normals[:len(a.faces)] do if d := dot(normal, n); d > along do best, along = i, d
		p, d := b.points[0], b.points[1] - b.points[0]
		slope := dot(a.normals[best], d)
		if along > 0.995 && slope * slope < 0.03 * dot(d, d) {
			n = a.normals[best]
			lo, hi := cut_line(a, best, p, d)
			if (hi - lo) * (hi - lo) * dot(d, d) > 1e-4 * b.radius * b.radius {
				m.normal = n
				plane := dot(n, a.points[a.loops[a.faces[best].first]])
				for part in ([2]f32{lo, hi}) {
					q := p + d * part
					g := dot(n, q) - plane - b.radius
					if g <= margin do add(&m, q - n * (b.radius + g / 2), g)
				}
				if m.n > 0 do return
				m.normal = first
			}
		}
	}
	gap := distance - b.radius
	add(&m, y - m.normal * (b.radius + gap / 2), gap)
	return
}

furthest_along :: proc "contextless" (points: []V3, along: V3) -> int {
	best, most := 0, dot(points[0], along)
	for p, i in points do if d := dot(p, along); d > most do best, most = i, d
	return best
}

// The part of a line that is over a face.
@(private = "file")
cut_line :: proc(c: ^Convex, face: int, p, d: V3) -> (lo, hi: f32) {
	lo, hi = 0, 1
	loop := c.loops[c.faces[face].first:][:c.faces[face].count]
	for corner, i in loop {
		a, b := c.points[corner], c.points[loop[(i + 1) % len(loop)]]
		out := cross(b - a, c.normals[face])
		off, v := dot(out, p - a), dot(out, d)
		if v == 0 {
			if off > 0 do return 0, 0
		} else if v > 0 {
			hi = min(hi, -off / v)
		} else do lo = max(lo, -off / v)
	}
	if hi < lo do return 0, 0
	return
}

// ---- Separating axes

@(private = "file")
Axis :: struct {
	normal: V3,     // from a to b
	gap:    f32,
	kind:   enum {A_Face, B_Face, Edges},
	i, j:   int,    // the face, or an edge of each
}

@(private = "file")
face_axis :: proc(a, b: ^Convex, margin: f32) -> (face: int, gap: f32) {
	gap = min(f32)
	for f, i in a.faces {
		n := a.normals[i]
		plane := dot(n, a.points[a.loops[f.first]])
		d := max(f32)
		for p in b.points do d = min(d, dot(n, p))
		if d - plane > gap do face, gap = i, d - plane
		if gap > margin do return
	}
	return
}

@(private = "file") four :: simd.f32x4

// Which of four edges of b cross an edge of a: bits from the lowest.
@(private = "file")
crossing :: #force_inline proc "contextless" (b: ^[9]four, n1, n2, d: V3, solid: bool) -> u32 {
	along :: #force_inline proc "contextless" (v: V3, x, y, z: four) -> four {return four(v.x) * x + four(v.y) * y + four(v.z) * z}
	s1, s2 := along(n1, b[0], b[1], b[2]), along(n2, b[0], b[1], b[2])
	yes := simd.lanes_lt(s1 * s2, four(0))
	if solid {
		t1, t2 := along(d, b[3], b[4], b[5]), along(d, b[6], b[7], b[8])
		yes &= simd.lanes_lt(t1 * t2, four(0)) & simd.lanes_gt(t1 * s2, four(0))
	}
	return u32(transmute(u8)simd.extract_msbs(yes))
}

// The edges of a solid, four by four: how they run, and the turned normals of the faces to both sides. For many triangles
// against the same solid they are laid out once.
Edge_Lanes :: [MAX_EDGES / 4][9]simd.f32x4
Edges :: struct {
	lanes: ^Edge_Lanes,      // whoever makes them holds the lanes apart: in one struct with `ready` the compiler clears them all
	ready: bool,
}

@(private = "file")
pack_edges :: proc(b: ^Convex, out: ^Edge_Lanes) {
	solid := len(b.faces) > 0
	for g in 0 ..< (len(b.edges) + 3) / 4 {
		part: [9][4]f32
		for e, k in b.edges[4 * g:min(4 * g + 4, len(b.edges))] {
			d := b.points[e.b] - b.points[e.a]
			m1, m2 := -b.normals[e.left] if solid else 0, -b.normals[e.right] if solid else 0
			part[0][k], part[1][k], part[2][k] = d.x, d.y, d.z
			part[3][k], part[4][k], part[5][k] = m1.x, m1.y, m1.z
			part[6][k], part[7][k], part[8][k] = m2.x, m2.y, m2.z
		}
		for x, k in part do out[g][k] = transmute(four)x
	}
}

// The direction in which they are furthest apart, or least deep. It stops early when that is more than the margin.
// a has faces. A face is taken unless a pair of edges is clearly better, so that the answer doesn't flicker.
@(private = "file")
part_them :: proc(a, b: ^Convex, margin: f32, edges: ^Edges = nil) -> (axis: Axis) {
	face, gap := face_axis(a, b, margin)
	axis = {a.normals[face], gap, .A_Face, face, 0}
	if gap > margin do return
	across := length(a.points[0] - a.points[len(a.points) - 1])
	if len(b.points) > 1 do across = min(across, length(b.points[0] - b.points[len(b.points) - 1]))
	slack := 1e-3 * across
	if len(b.faces) > 0 {
		if other, g := face_axis(b, a, margin); g > gap + slack || g > margin {
			axis = {-b.normals[other], g, .B_Face, other, 0}
			if g > margin do return
		}
	}
	// Only edges that can be the nearest features of the two: seen as arcs between the normals of their faces on a ball,
	// a's arc and the mirrored arc of b have to cross. Few pass, so four of b's are tried at once. For a line without
	// faces every direction square to it counts.
	own: Edge_Lanes = ---
	lanes := &own if edges == nil else edges.lanes
	if edges == nil || !edges.ready do pack_edges(b, lanes)
	if edges != nil do edges.ready = true
	groups, solid := (len(b.edges) + 3) / 4, len(b.faces) > 0
	for ea, i in a.edges {
		p := a.points[ea.a]
		da := a.points[ea.b] - p
		la := dot(da, da)
		n1, n2 := a.normals[ea.left], a.normals[ea.right]
		for g in 0 ..< groups do for left := crossing(&lanes[g], n1, n2, da, solid); left != 0; left &= left - 1 {
			j := 4 * g + int(simd.count_trailing_zeros(left))
			if j >= len(b.edges) do break
			q := b.points[b.edges[j].a]
			db := b.points[b.edges[j].b] - q
			n := cross(da, db)
			l := length(n)
			if l * l < 1e-6 * la * dot(db, db) do continue
			n /= l
			// Out of a. The arc runs from n1 to n2, and the triangle's two normals cancel, so its edge decides.
			out := n1 + n2
			if dot(out, out) < 1e-6 do out = cross(da, n1)
			if dot(n, out) < 0 do n = -n
			if g := dot(n, q - p); g > axis.gap + slack do axis = {n, g, .Edges, i, j}
			if axis.gap > margin do return
		}
	}
	return
}

// ---- Touching faces

@(private = "file")
solid_touches :: proc(a, b: ^Convex, axis: Axis, margin: f32, all: ^[dynamic]Touch = nil) -> (m: Manifold) {
	switch axis.kind {
	case .A_Face:
		m = face_touches(a, b, axis, margin, all)
	case .B_Face:
		m = face_touches(b, a, axis, margin, all)
		m.normal = -m.normal
	case .Edges:
		ea, eb := a.edges[axis.i], b.edges[axis.j]
		p, q := a.points[ea.a], b.points[eb.a]
		da, db := a.points[ea.b] - p, b.points[eb.b] - q
		s, t := nearest_lines(p, da, q, db)
		m.normal = axis.normal
		add(&m, (p + da * s + q + db * t) / 2, axis.gap)
	}
	return
}

// Cuts the face of b that looks most against a's face to the outline of that face. With `all` every corner goes there, and
// none into the manifold. It has to have room for 2 * MAX_HULL_CORNERS more.
@(private = "file")
face_touches :: proc(a, b: ^Convex, axis: Axis, margin: f32, all: ^[dynamic]Touch) -> (m: Manifold) {
	face := axis.i
	n := a.normals[face]
	other, against := 0, max(f32)
	for normal, i in b.normals[:len(b.faces)] do if d := dot(normal, n); d < against do other, against = i, d

	store: [2][2 * MAX_HULL_CORNERS]Touch = ---
	count := int(b.faces[other].count)
	for corner, i in b.loops[b.faces[other].first:][:count] do store[0][i].at = b.points[corner]
	from := 0
	loop := a.loops[a.faces[face].first:][:a.faces[face].count]
	for corner, i in loop {
		p := a.points[corner]
		out := cross(a.points[loop[(i + 1) % len(loop)]] - p, n)
		into := 1 - from
		made := 0
		for k in 0 ..< count {
			x, y := store[from][k], store[from][(k + 1) % count]
			dx, dy := dot(out, x.at - p), dot(out, y.at - p)
			if dx <= 0 {
				store[into][made] = x
				made += 1
			}
			if (dx <= 0) != (dy <= 0) {
				store[into][made].at = x.at + (y.at - x.at) * (dx / (dx - dy))
				made += 1
			}
		}
		from, count = into, made
		if count == 0 do break
	}

	plane := dot(n, a.points[loop[0]])
	kept := 0
	for k in 0 ..< count {
		c := store[from][k]
		c.gap = dot(n, c.at) - plane
		if c.gap > margin do continue
		store[from][kept] = c
		kept += 1
	}
	if axis.gap < 0 {
		// When the faces are small, all that is deep may lie beside this one. Something has to push all the same: the
		// deepest corner. Not so for a triangle of a mesh, where the one beside it does the work.
		deepest := max(f32)
		for c in store[from][:kept] do deepest = min(deepest, c.gap)
		if deepest > axis.gap / 2 && len(a.faces) > 1 && len(b.faces) > 1 {
			k := furthest_along(b.points, -n)
			store[from][kept] = {b.points[k], dot(n, b.points[k]) - plane}
			kept += 1
		}
	}
	if kept == 0 do return
	m.normal = n
	if all != nil {
		for c in store[from][:kept] do append(all, Touch{c.at - n * (c.gap / 2), c.gap})
		return
	}
	for k in pick_four(store[from][:kept], n) {
		if k < 0 do continue
		c := store[from][k]
		add(&m, c.at - n * (c.gap / 2), c.gap)
	}
	return
}

// The deepest, the one furthest from it, and one to each side as far out as possible. Of a patch, where many are equally
// deep and some are in the middle, it begins with the outermost of the deepest, and leaves out what adds nothing.
pick_four :: proc(c: []Touch, n: V3, patch := false) -> (out: [4]int) {
	out = -1
	if len(c) <= 4 && !patch {
		for i in 0 ..< len(c) do out[i] = i
		return
	}
	// Corners count as equally deep within a hair, so that the choice stays the same while a body rests.
	size: f32
	for x in c do size = max(size, dot(x.at - c[0].at, x.at - c[0].at))
	hair := root(size) * 1e-3
	first := 0
	for x, i in c do if x.gap < c[first].gap - hair do first = i
	if patch {
		middle: V3
		for x in c do middle += x.at / f32(len(c))
		deepest, out_most := c[first].gap + hair, f32(-1)
		for x, i in c do if d := dot(x.at - middle, x.at - middle); x.gap <= deepest && d > out_most * 1.001 do out_most, first = d, i
	}
	second, best := -1, f32(0)
	for x, i in c do if d := dot(x.at - c[first].at, x.at - c[first].at); d > best * 1.001 do second, best = i, d
	out[0] = first
	if second < 0 do return
	out[1] = second
	side := cross(n, c[second].at - c[first].at)
	most, least := hair * root(best), -hair * root(best)
	for x, i in c {
		d := dot(side, x.at - c[first].at)
		if d > most do most, out[2] = d * 1.001, i
		if d < least do least, out[3] = d * 1.001, i
	}
	return
}

// ---- Triangles of a mesh

// Whether something may be pushed that way by this triangle: not when it leans over an edge behind which the surface
// goes on flat or rises, nor further over an edge than the neighbour's own direction. This keeps things that slide from
// catching on the edges inside a floor.
@(private = "file")
allowed :: proc(mesh: ^Mesh_Data, triangle: int, t: ^Convex, n: V3) -> bool {
	up := t.normals[0]
	for k in 0 ..< 3 {
		other := mesh.neighbours[triangle][k]
		if other == NONE do continue
		along := t.points[(k + 1) % 3] - t.points[k]
		l := length(along)
		if dot(n, cross(along, up)) <= 1e-3 * l do continue
		beyond := mesh.normals[other]
		inward := cross(along, beyond)               // away from the edge, in the neighbour's plane
		if dot(up, inward) >= -1e-3 * l do return false  // flat or rising
		if dot(n, inward) > 1e-3 * l do return false     // further round than the neighbour
	}
	return true
}

triangle_touches :: proc(mesh: ^Mesh_Data, triangle: int, t, b: ^Convex, margin: f32, all: ^[dynamic]Touch = nil, edges: ^Edges = nil) -> (m: Manifold) {
	// Solid from the front only: what has its middle behind it isn't stopped.
	up := t.normals[0]
	middle: V3
	for p in b.points do middle += p
	if dot(up, middle / f32(len(b.points)) - t.points[0]) < 0 do return

	if len(b.faces) == 0 {
		m = round_solid_touches(t, b, margin)
		if m.n > 0 && !(dot(m.normal, up) > 0 && allowed(mesh, triangle, t, m.normal)) do m.n = 0
		return
	}
	axis := part_them(t, b, margin, edges)
	if axis.gap > margin do return
	if axis.kind != .A_Face && !(dot(axis.normal, up) > 0 && allowed(mesh, triangle, t, axis.normal)) {
		axis = {kind = .A_Face}
	}
	return solid_touches(t, b, axis, margin, all)
}
