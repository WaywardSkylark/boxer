// SPDX-License-Identifier: GPL-2.0-or-later
#+private
package physics

import "core:simd"

// Contacts solved four at once, with the same bits as one after the other: every lane does what `solve_one` does, in the
// same order, with + - * / and sqrt only. Four of a batch share no body that can move, so their order is free, and only
// contacts with the same number of points go together: no lane is ever empty. What is left over, what hangs on joints
// and what fits into no batch is solved one by one.

@(private = "file") F :: simd.f32x4
@(private = "file") W3 :: [3]F

@(private = "file")
Wide_Point :: struct {
	ra, rb:                 W3,
	gap, push, most:        F,
	rub_1, rub_2:           F,
	give_n, give_1, give_2: F,
}

Wide :: struct {
	from, a, b:       [4]u32,       // the contacts and their movers
	n:                int,
	ground:           bool,         // no b can move, and none does
	soft:             [3]F,         // rate, share, less
	normal, t1, t2:   W3,
	friction:         F,
	light_a, light_b: F,
	loose_a, loose_b: [3]W3,
	points:           [4]Wide_Point,
}

// What is solved one after the other: a contact, or a place in wides.
Turn_Of :: struct {
	at:   u32,
	wide: bool,
}

// How a contact gives: rate, share and less, for two that move, and on the ground.
Softness :: [2][3]f32

@(private = "file") w_dot :: #force_inline proc "contextless" (a, b: W3) -> F {return a.x * b.x + a.y * b.y + a.z * b.z}
@(private = "file") w_cross :: #force_inline proc "contextless" (a, b: W3) -> W3 {
	return {a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x}
}
@(private = "file") w_scale :: #force_inline proc "contextless" (a: W3, f: F) -> W3 {return {a.x * f, a.y * f, a.z * f}}
@(private = "file") w_add :: #force_inline proc "contextless" (a, b: W3) -> W3 {return {a.x + b.x, a.y + b.y, a.z + b.z}}
@(private = "file") w_sub :: #force_inline proc "contextless" (a, b: W3) -> W3 {return {a.x - b.x, a.y - b.y, a.z - b.z}}
@(private = "file") w_times :: #force_inline proc "contextless" (m: ^[3]W3, v: W3) -> W3 {
	return w_add(w_add(w_scale(m[0], v.x), w_scale(m[1], v.y)), w_scale(m[2], v.z))
}
@(private = "file") put :: #force_inline proc "contextless" (to: ^F, lane: int, x: f32) {(^[4]f32)(to)[lane] = x}
@(private = "file") get :: #force_inline proc "contextless" (from: ^F, lane: int) -> f32 {return (^[4]f32)(from)[lane]}
@(private = "file") put_v :: #force_inline proc "contextless" (to: ^W3, lane: int, v: V3) {for i in 0 ..< 3 do put(&to[i], lane, v[i])}

// Lays the contacts out for solving. There is room for all: see prepare.
widen :: proc(s: ^State) {
	clear(&s.wides)
	clear(&s.turns)
	waiting: [5][4]u32          // by their number of points
	count: [5]int
	for at, i in s.sorted {
		batch := s.batch[at]
		c := &s.contacts[at]
		if batch == BATCHES / 2 - 1 || batch == BATCHES - 1 || s.slots[c.owner].link != 0 || s.slots[c.other].link != 0 {
			append(&s.turns, Turn_Of{at, false})
		} else {
			waiting[c.n][count[c.n]] = at
			count[c.n] += 1
			if count[c.n] == 4 {
				append(&s.turns, Turn_Of{u32(len(s.wides)), true})
				append(&s.wides, Wide{from = waiting[c.n], n = int(c.n), ground = true})
				fill(s, &s.wides[len(s.wides) - 1])
				count[c.n] = 0
			}
		}
		if i + 1 < len(s.sorted) && s.batch[s.sorted[i + 1]] == batch do continue
		for &n, points in count {
			for left in waiting[points][:n] do append(&s.turns, Turn_Of{left, false})
			n = 0
		}
	}
}

@(private = "file")
fill :: proc(s: ^State, w: ^Wide) {
	for at, k in w.from {
		c := &s.contacts[at]
		x, y := &s.movers[c.a], &s.movers[c.b]
		w.a[k], w.b[k] = u32(c.a), u32(c.b)
		w.ground &&= c.b == 0
		soft := s.softness[1 if y.lightness == 0 else 0]
		for v, i in soft do put(&w.soft[i], k, v)
		put_v(&w.normal, k, c.normal)
		put_v(&w.t1, k, c.t1)
		put_v(&w.t2, k, c.t2)
		put(&w.friction, k, c.friction)
		put(&w.light_a, k, x.lightness)
		put(&w.light_b, k, y.lightness)
		for i in 0 ..< 3 {
			put_v(&w.loose_a[i], k, x.loosening[i])
			put_v(&w.loose_b[i], k, y.loosening[i])
		}
		for &p, i in c.points[:c.n] {
			q := &w.points[i]
			put_v(&q.ra, k, p.ra)
			put_v(&q.rb, k, p.rb)
			put(&q.gap, k, p.gap)
			put(&q.push, k, p.push)
			put(&q.rub_1, k, p.rub[0])
			put(&q.rub_2, k, p.rub[1])
			put(&q.give_n, k, p.give_n)
			put(&q.give_1, k, p.give_1)
			put(&q.give_2, k, p.give_2)
		}
	}
}

// Brings the pushes back to the contacts.
narrow :: proc(s: ^State) {
	for &w in s.wides do for at, k in w.from {
		c := &s.contacts[at]
		for &p, i in c.points[:c.n] {
			q := &w.points[i]
			p.push, p.most, p.rub = get(&q.push, k), get(&q.most, k), {get(&q.rub_1, k), get(&q.rub_2, k)}
		}
	}
}

// Speed, spin, moved and turned of four movers.
@(private = "file") Wide_Mover :: struct {speed, spin, moved, turned: W3}
#assert(offset_of(Mover, speed) == 0 && offset_of(Mover, spin) == 12 && offset_of(Mover, moved) == 24 && offset_of(Mover, turned) == 36)

@(private = "file")
across :: #force_inline proc "contextless" (a, b, c, d: F) -> (x, y, z, w: F) {
	p, q := simd.shuffle(a, b, 0, 4, 1, 5), simd.shuffle(c, d, 0, 4, 1, 5)
	r, t := simd.shuffle(a, b, 2, 6, 3, 7), simd.shuffle(c, d, 2, 6, 3, 7)
	return simd.shuffle(p, q, 0, 1, 4, 5), simd.shuffle(p, q, 2, 3, 6, 7), simd.shuffle(r, t, 0, 1, 4, 5), simd.shuffle(r, t, 2, 3, 6, 7)
}

@(private = "file")
gather :: #force_inline proc "contextless" (s: ^State, m: [4]u32) -> (w: Wide_Mover) {
	part :: #force_inline proc "contextless" (s: ^State, m: u32, k: int) -> F {
		return simd.from_array((^[3][4]f32)(raw_data(s.movers[m:]))[k])
	}
	w.speed.x, w.speed.y, w.speed.z, w.spin.x = across(part(s, m[0], 0), part(s, m[1], 0), part(s, m[2], 0), part(s, m[3], 0))
	w.spin.y, w.spin.z, w.moved.x, w.moved.y = across(part(s, m[0], 1), part(s, m[1], 1), part(s, m[2], 1), part(s, m[3], 1))
	w.moved.z, w.turned.x, w.turned.y, w.turned.z = across(part(s, m[0], 2), part(s, m[1], 2), part(s, m[2], 2), part(s, m[3], 2))
	return
}

// Only speed and spin change while contacts are solved. They are the first six numbers.
@(private = "file")
scatter :: #force_inline proc "contextless" (s: ^State, m: [4]u32, w: ^Wide_Mover) {
	a, b, c, d := across(w.speed.x, w.speed.y, w.speed.z, w.spin.x)
	y, z := simd.to_array(w.spin.y), simd.to_array(w.spin.z)
	for first, k in ([4]F{a, b, c, d}) {
		to := (^[6]f32)(raw_data(s.movers[m[k]:]))
		(^[4]f32)(to)^ = simd.to_array(first)
		to[4], to[5] = y[k], z[k]
	}
}

@(private = "file")
w_hit :: #force_inline proc "contextless" (w: ^Wide, x, y: ^Wide_Mover, p: ^Wide_Point, blow: W3, $GROUND: bool) {
	x.speed = w_sub(x.speed, w_scale(blow, w.light_a))
	x.spin = w_sub(x.spin, w_times(&w.loose_a, w_cross(p.ra, blow)))
	when !GROUND {
		y.speed = w_add(y.speed, w_scale(blow, w.light_b))
		y.spin = w_add(y.spin, w_times(&w.loose_b, w_cross(p.rb, blow)))
	}
}

// The pushes of the last sub-step. A point without one leaves its bodies alone, to the sign of a zero.
start_wide :: proc(s: ^State, w: ^Wide) {
	x, y := gather(s, w.a), gather(s, w.b)
	for &p in w.points[:w.n] {
		on := simd.lanes_ne(p.push, F(0))
		blow := w_add(w_add(w_scale(w.normal, p.push), w_scale(w.t1, p.rub_1)), w_scale(w.t2, p.rub_2))
		x1, y1 := x, y
		w_hit(w, &x1, &y1, &p, blow, false)
		for i in 0 ..< 3 {
			x.speed[i], x.spin[i] = simd.select(on, x1.speed[i], x.speed[i]), simd.select(on, x1.spin[i], x.spin[i])
			y.speed[i], y.spin[i] = simd.select(on, y1.speed[i], y.speed[i]), simd.select(on, y1.spin[i], y.spin[i])
		}
	}
	scatter(s, w.a, &x)
	if !w.ground do scatter(s, w.b, &y)
}

solve_wide :: proc(s: ^State, w: ^Wide, h: f32, relax: bool, slop, out: f32) {
	if w.ground do wide_round(s, w, h, relax, slop, out, true)
	else do wide_round(s, w, h, relax, slop, out, false)
}

@(private = "file")
wide_round :: #force_inline proc(s: ^State, w: ^Wide, h: f32, relax: bool, slop, out: f32, $GROUND: bool) {
	x := gather(s, w.a)
	y: Wide_Mover
	when !GROUND do y = gather(s, w.b)
	// How the bodies move against each other at a point.
	apart :: #force_inline proc "contextless" (x_line, x_turn, y_line, y_turn: W3, p: ^Wide_Point, $GROUND: bool) -> W3 {
		when GROUND do return w_sub(w_sub(W3{}, x_line), w_cross(x_turn, p.ra))
		else do return w_sub(w_sub(w_add(y_line, w_cross(y_turn, p.rb)), x_line), w_cross(x_turn, p.ra))
	}
	for &p in w.points[:w.n] {
		v := apart(x.speed, x.spin, y.speed, y.spin, &p, GROUND)
		n1, n2 := p.rub_1 - w_dot(v, w.t1) * p.give_1, p.rub_2 - w_dot(v, w.t2) * p.give_2
		limit := w.friction * p.push
		long := n1 * n1 + n2 * n2
		over := simd.lanes_gt(long, limit * limit)
		f := limit / simd.sqrt(simd.select(over, long, F(1)))
		n1, n2 = simd.select(over, n1 * f, n1), simd.select(over, n2 * f, n2)
		d1, d2 := n1 - p.rub_1, n2 - p.rub_2
		p.rub_1, p.rub_2 = n1, n2
		w_hit(w, &x, &y, &p, w_add(w_scale(w.t1, d1), w_scale(w.t2, d2)), GROUND)
	}
	for &p in w.points[:w.n] {
		gap := p.gap + F(slop) + w_dot(w.normal, apart(x.moved, x.turned, y.moved, y.turned, &p, GROUND))
		open := simd.lanes_gt(gap, F(0))
		bias, share, back := F(0), F(1), F(0)
		if !relax {
			bias = gap * w.soft[0]
			bias = simd.select(simd.lanes_gt(bias, F(-out)), bias, F(-out))
			share, back = simd.select(open, F(1), w.soft[1]), simd.select(open, F(0), w.soft[2])
		}
		bias = simd.select(open, gap / F(h), bias)
		v := w_dot(w.normal, apart(x.speed, x.spin, y.speed, y.spin, &p, GROUND))
		new := p.push - p.give_n * share * (v + bias) - back * p.push
		new = simd.select(simd.lanes_gt(new, F(0)), new, F(0))
		d := new - p.push
		p.push, p.most = new, simd.select(simd.lanes_gt(p.most, new), p.most, new)
		w_hit(w, &x, &y, &p, w_scale(w.normal, d), GROUND)
	}
	scatter(s, w.a, &x)
	when !GROUND do scatter(s, w.b, &y)
}

// Rubbing first: what holds bodies apart has the last word.
solve_one :: proc(s: ^State, c: ^Contact, h: f32, relax: bool, slop, out: f32) {
	x, y := &s.movers[c.a], &s.movers[c.b]
	soft := s.softness[1 if y.lightness == 0 else 0]
	for &p in c.points[:c.n] {
		v := y.speed + cross(y.spin, p.rb) - x.speed - cross(x.spin, p.ra)
		new := p.rub - {dot(v, c.t1) * p.give_1, dot(v, c.t2) * p.give_2}
		limit := c.friction * p.push
		if long := new[0] * new[0] + new[1] * new[1]; long > limit * limit do new *= limit / root(long)
		d := new - p.rub
		p.rub = new
		hit(x, y, &p, c.t1 * d[0] + c.t2 * d[1])
	}
	for &p in c.points[:c.n] {
		gap := p.gap + slop + dot(c.normal, y.moved + cross(y.turned, p.rb) - x.moved - cross(x.turned, p.ra))
		bias, share, back := f32(0), f32(1), f32(0)
		if gap > 0 do bias = gap / h                       // it may close in this sub-step, no more
		else if !relax do bias, share, back = max(gap * soft[0], -out), soft[1], soft[2]
		v := dot(c.normal, y.speed + cross(y.spin, p.rb) - x.speed - cross(x.spin, p.ra))
		new := max(p.push - p.give_n * share * (v + bias) - back * p.push, 0)
		d := new - p.push
		p.push, p.most = new, max(p.most, new)
		hit(x, y, &p, c.normal * d)
	}
}
