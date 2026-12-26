// SPDX-License-Identifier: GPL-2.0-or-later
#+private
package physics

// Distances between convex solids, and lines against them.

// The nearest points of two lines, a to a + da and b to b + db, as parts of them. A point is a line without length.
nearest_lines :: proc "contextless" (a, da, b, db: V3) -> (s, t: f32) {
	r := a - b
	aa, bb, f := dot(da, da), dot(db, db), dot(db, r)
	if aa == 0 && bb == 0 do return 0, 0
	if aa == 0 do return 0, clamp(f / bb, 0, 1)
	c := dot(da, r)
	if bb == 0 do return clamp(-c / aa, 0, 1), 0
	ab := dot(da, db)
	below := aa * bb - ab * ab
	if below > 1e-6 * aa * bb do s = clamp((ab * f - c * bb) / below, 0, 1)
	t = (ab * s + f) / bb
	if t < 0 do return clamp(-c / aa, 0, 1), 0
	if t > 1 do return clamp((ab - c) / aa, 0, 1), 1
	return
}

// ---- GJK

// Up to four points of the difference a - b, with the weights that make its point nearest to the origin.
@(private = "file")
Simplex :: struct {
	w:      [4]V3,
	a, b:   [4]int,
	weight: [4]f32,
	n:      int,
}

@(private = "file")
keep :: proc "contextless" (s: ^Simplex, places: [3]int, weights: [3]f32, n: int) {
	old := s^
	for i in 0 ..< n {
		k := places[i]
		s.w[i], s.a[i], s.b[i], s.weight[i] = old.w[k], old.a[k], old.b[k], weights[i]
	}
	s.n = n
}

@(private = "file")
nearest_on_line :: proc "contextless" (p, q: V3) -> (weights: [2]f32, at: V3) {
	d := q - p
	l := dot(d, d)
	t := clamp(-dot(p, d) / l, 0, 1) if l > 0 else 0
	return {1 - t, t}, p + d * t
}

// The nearest point of a triangle to the origin, by which corner, edge or side the origin lies over.
@(private = "file")
nearest_on_triangle :: proc "contextless" (a, b, c: V3) -> (weights: [3]f32, at: V3) {
	ab, ac := b - a, c - a
	d1, d2 := -dot(ab, a), -dot(ac, a)
	if d1 <= 0 && d2 <= 0 do return {1, 0, 0}, a
	d3, d4 := -dot(ab, b), -dot(ac, b)
	if d3 >= 0 && d4 <= d3 do return {0, 1, 0}, b
	d5, d6 := -dot(ab, c), -dot(ac, c)
	if d6 >= 0 && d5 <= d6 do return {0, 0, 1}, c
	n := cross(ab, ac)
	nn := dot(n, n)
	// Which edges the origin is outside of. Computed from the normal: steadier for thin triangles than d1 to d6.
	wc := dot(cross(a, b), n)
	wa := dot(cross(b, c), n)
	wb := dot(cross(c, a), n)
	if nn > 0 && wa > 0 && wb > 0 && wc > 0 {
		sum := wa + wb + wc
		return {wa / sum, wb / sum, wc / sum}, n * (dot(n, a) / nn)
	}
	best := max(f32)
	consider :: #force_inline proc "contextless" (p, q: V3, i, j: int, best: ^f32, weights: ^[3]f32, at: ^V3) {
		w, x := nearest_on_line(p, q)
		if d := dot(x, x); d < best^ {
			best^, at^ = d, x
			weights^ = 0
			weights[i], weights[j] = w[0], w[1]
		}
	}
	if !(nn > 0) || wc <= 0 do consider(a, b, 0, 1, &best, &weights, &at)
	if !(nn > 0) || wa <= 0 do consider(b, c, 1, 2, &best, &weights, &at)
	if !(nn > 0) || wb <= 0 do consider(c, a, 2, 0, &best, &weights, &at)
	return
}

// Puts the simplex down to the part of it that is nearest. False when the origin is inside.
@(private = "file")
reduce :: proc "contextless" (s: ^Simplex) -> (at: V3, outside: bool) {
	drop :: proc "contextless" (s: ^Simplex, places: [3]int, weights: [3]f32) {
		p: [3]int
		w: [3]f32
		n := 0
		for k in 0 ..< 3 do if weights[k] > 0 {
			p[n], w[n] = places[k], weights[k]
			n += 1
		}
		keep(s, p, w, n)
	}
	switch s.n {
	case 1:
		s.weight[0] = 1
		return s.w[0], true
	case 2:
		w, x := nearest_on_line(s.w[0], s.w[1])
		drop(s, {0, 1, 1}, {w[0], w[1], 0})
		return x, true
	case 3:
		w, x := nearest_on_triangle(s.w[0], s.w[1], s.w[2])
		drop(s, {0, 1, 2}, w)
		return x, true
	}
	best := max(f32)
	places: [3]int
	weights: [3]f32
	for side in ([4][4]int{{0, 1, 2, 3}, {0, 1, 3, 2}, {0, 2, 3, 1}, {1, 2, 3, 0}}) {
		a, b, c, d := s.w[side[0]], s.w[side[1]], s.w[side[2]], s.w[side[3]]
		n := cross(b - a, c - a)
		o, other := -dot(n, a), dot(n, d - a)
		// The origin is on the inner side of this one. A flat simplex has no inner side.
		if other * other > 1e-10 * dot(n, n) * dot(d - a, d - a) && o * other > 0 do continue
		w, x := nearest_on_triangle(a, b, c)
		if l := dot(x, x); l < best do best, at, places, weights = l, x, {side[0], side[1], side[2]}, w
	}
	if best == max(f32) do return 0, false
	drop(s, places, weights)
	return at, true
}

@(private = "file")
furthest :: #force_inline proc "contextless" (points: []V3, along: V3) -> int {
	best, most := 0, dot(points[0], along)
	for p, i in points[1:] do if d := dot(p, along); d > most do best, most = i + 1, d
	return best
}

// The distance between the points, lines and faces themselves, radius left out, with b moved by `shift`, and the
// direction from a to b. 0 when they meet, and then the rest means nothing.
nearest :: proc "contextless" (a, b: ^Convex, shift: V3) -> (distance: f32, on_a, on_b, normal: V3) {
	s: Simplex
	s.w[0] = a.points[0] - b.points[0] - shift
	s.n = 1
	at := s.w[0]
	last := max(f32)
	size: f32
	good := s
	for _ in 0 ..< 48 {
		now, outside := reduce(&s)
		if !outside do return 0, {}, {}, {}
		d := dot(now, now)
		size = 0
		for w in s.w[:s.n] do size = max(size, dot(w, w))
		if d <= size * 1e-12 do return 0, {}, {}, {}
		if d >= last do break          // rounding: no nearer any more
		last, at, good = d, now, s
		i, j := furthest(a.points, -at), furthest(b.points, at)
		w := a.points[i] - b.points[j] - shift
		if d - dot(at, w) <= d * 1e-6 do break
		for k in 0 ..< s.n do if s.a[k] == i && s.b[k] == j {
			w = at
			break
		}
		if w == at || s.n == 4 do break
		s.w[s.n], s.a[s.n], s.b[s.n] = w, i, j
		s.n += 1
	}
	for k in 0 ..< good.n {
		on_a += a.points[good.a[k]] * good.weight[k]
		on_b += (b.points[good.b[k]] + shift) * good.weight[k]
	}
	// The difference of two near points has few digits. The direction of the face or edge they are on has them all.
	distance = length(at)
	normal = -at / distance
	if good.n == 3 {
		n := cross(good.w[1] - good.w[0], good.w[2] - good.w[0])
		l := length(n)
		if l > 1e-4 * size {
			n /= l
			d := dot(n, good.w[0])
			if abs(d) > 0 do return abs(d), on_a, on_b, -n if d > 0 else n
		}
	} else if good.n == 2 {
		d := good.w[1] - good.w[0]
		n := normal - d * (dot(normal, d) / dot(d, d))
		normal = n / length(n)
	}
	return
}

// ---- Rays

// From `from`, which is seen from the solid's own place, along `move`. `part` 0 with a depth: it begins inside.
ray_convex :: proc "contextless" (c: ^Convex, from, move: V3) -> (part, depth: f32, normal: V3, ok: bool) {
	if len(c.faces) == 0 {
		a := c.points[0]
		if len(c.points) == 1 do return ray_ball(from - a, move, c.radius)
		return ray_capsule(from, move, a, c.points[1], c.radius)
	}
	enter, leave := f32(-1), f32(1)
	least := max(f32)
	inner: V3
	inside := true
	for f, i in c.faces {
		n := c.normals[i]
		d := dot(n, from - c.points[c.loops[f.first]])
		if d > 0 do inside = false
		if -d < least do least, inner = -d, n
		v := dot(n, move)
		if v == 0 {
			if d > 0 do return
			continue
		}
		t := -d / v
		if v < 0 {
			if t > enter do enter, normal = t, n
		} else do leave = min(leave, t)
	}
	if inside do return 0, least, inner, true
	if enter < 0 || enter > leave do return 0, 0, {}, false
	return enter, 0, normal, true
}

@(private = "file")
ray_ball :: proc "contextless" (from, move: V3, radius: f32) -> (part, depth: f32, normal: V3, ok: bool) {
	outside := dot(from, from) - radius * radius
	if outside <= 0 {
		n, has := direction(from)
		return 0, radius - length(from), n if has else V3{0, 0, 1}, true
	}
	b, mm := dot(from, move), dot(move, move)
	if b >= 0 do return
	// The nearest point first: the usual formula loses its digits when the ball is small and far.
	middle := -b / mm
	off := from + move * middle
	room := radius * radius - dot(off, off)
	if room < 0 do return
	part = middle - root(room / mm)
	if part > 1 do return 0, 0, {}, false
	part = max(part, 0)
	return part, 0, (from + move * part) / radius, true
}

@(private = "file")
ray_capsule :: proc "contextless" (from, move, a, b: V3, radius: f32) -> (part, depth: f32, normal: V3, ok: bool) {
	d := b - a
	dd := dot(d, d)
	if dd == 0 do return ray_ball(from - a, move, radius)
	s := clamp(dot(from - a, d) / dd, 0, 1)
	off := from - (a + d * s)
	if dot(off, off) <= radius * radius {
		n, has := direction(off)
		if !has {
			u, _ := direction(d)
			n = square_to(u)
		}
		return 0, radius - length(off), n, true
	}
	// The round side, with what goes along the line taken out; then the ends.
	part = 2
	f, m := from - a, move
	f -= d * (dot(f, d) / dd)
	m -= d * (dot(m, d) / dd)
	if mm := dot(m, m); mm > 0 {
		if t, _, n, hit := ray_ball(f, m, radius); hit {
			along := dot(from + move * t - a, d) / dd
			if along >= 0 && along <= 1 && dot(f, f) > radius * radius do part, normal, ok = t, n, true
		}
	}
	for end in ([2]V3{a, b}) {
		if t, _, n, hit := ray_ball(from - end, move, radius); hit && t < part do part, normal, ok = t, n, true
	}
	if !ok do part = 0
	return
}

// Only from the front.
ray_triangle :: proc "contextless" (p: [3]V3, normal, from, move: V3) -> (part: f32, ok: bool) {
	v := dot(normal, move)
	if v >= 0 do return
	a, b, c := p[0] - from, p[1] - from, p[2] - from
	d := dot(normal, a)
	if d > 0 || d < v do return
	// Which side of each edge the line passes. The same numbers for the two triangles of an edge, so none slips through.
	if edge_side(a, b, move) < 0 || edge_side(b, c, move) < 0 || edge_side(c, a, move) < 0 do return
	return d / v, true
}

@(private = "file")
edge_side :: proc "contextless" (a, b, move: V3) -> f32 {
	turned := a.x > b.x || (a.x == b.x && (a.y > b.y || (a.y == b.y && a.z > b.z)))
	return dot(cross(b, a), move) if !turned else -dot(cross(a, b), move)
}
