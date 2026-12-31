// SPDX-License-Identifier: GPL-2.0-or-later
package bodies

import "core:math"
import "core:math/linalg"
import "../lib/physics"

// Walking on feet too few to hold a body level. It tips over the standing foot like a pendulum on its head, and only the next foot catches
// it. The point it is falling to is its middle and `tips` seconds of its speed together: that point runs away from the spot that carries,
// e-fold each `tips`, however the body got there. So a step is planned by it: the spot rolls from the heel to the toes and, while both
// feet stand, on to the next foot; the plan is the one step that repeats itself at the wished speed. After Khadiv and others,
// arXiv 1704.01271.

@(private)
Stride :: struct {
	lasts, both: f64,           // from foot to foot, and of that with two on the ground
	heel, toes:  f64,           // where the spot starts and ends, from the middle of the sole
	goes:        [2]f64,        // to the next foot
	falls:       [2]f64,        // the falling point from the middle of the foot that came down, as it does
	ends:        [2]f64,        // and when the next one does
}

@(private)
stride_of :: proc(m: ^Mover, c: ^Course, set: int, lasts: f64) -> (p: Stride) {
	p.lasts, p.both = lasts, clamp(-c.flies, 0.02, 0.4 * lasts)
	low, high, beside, n: f64
	for &l in m.legs do if l.set == set {
		mid := middle_of(&l)
		for s in l.sole[:l.soles] do low, high = min(low, s.x - mid.x), max(high, s.x - mid.x)
		beside += l.home.y
		n += 1
	}
	p.heel, p.toes = m.habits.rolls * low, m.habits.rolls * high
	p.goes = {(m.speed.x + m.more) * lasts, -2 * beside / n}
	pulled := roll(&p, c, 0)
	grows, along := math.exp(lasts / c.tips), m.speed.y * lasts
	leans := c.gains.y * c.tips * c.tips
	p.falls = {(p.goes.x + pulled.x) / (grows - 1), (p.goes.y + pulled.y) / (grows + 1) + along / (grows - 1) + leans}
	p.ends = p.falls * grows - pulled
	p.ends.y -= leans * (grows - 1)
	return
}

// The spot so long after the foot came down.
@(private = "file")
spot_at :: proc "contextless" (p: ^Stride, since: f64) -> [2]f64 {
	if since < p.both do return linalg.lerp([2]f64{p.toes - p.goes.x, p.goes.y}, [2]f64{p.heel, 0}, since / p.both)
	return {math.lerp(p.heel, p.toes, min((since - p.both) / (p.lasts - p.both), 1)), 0}
}

// How far the spot, on its way from now to the step's end, will have held the falling point back.
@(private = "file")
roll :: proc "contextless" (p: ^Stride, c: ^Course, since: f64) -> (sum: [2]f64) {
	N :: 12
	part := max(p.lasts - since, 0) / N
	for k in 0 ..< N {
		at := since + (f64(k) + 0.5) * part
		sum += spot_at(p, at) * (math.exp((p.lasts - at) / c.tips) * part / c.tips)
	}
	return
}

// The falling point when the next foot comes down, from the middle of this one, if the spot goes as planned.
@(private)
falls_to :: proc(m: ^Mover, w: ^physics.World, t: ^Trunk, c: ^Course, p: ^Stride, set: int, metre: f32) -> [2]f64 {
	from := t.centre - sole_of(m, w, c, set, metre)
	now := [2]f64{linalg.dot(from, c.ahead) + c.going * c.tips, linalg.dot(from, c.left) + c.sideways * c.tips}
	since := min(m.time[set], p.lasts)
	return now * math.exp((p.lasts - since) / c.tips) - roll(p, c, since)
}

// Where the foot must come down, seen from the trunk as it will be then.
@(private)
walk_to :: proc(m: ^Mover, w: ^physics.World, t: ^Trunk, c: ^Course, i: int, until: f64, metre: f32) -> V3 {
	l := &m.legs[i]
	next, mid := stride_of(m, c, l.set, c.step), middle_of(l)
	from := t.centre
	foot := [2]f64{c.going, c.sideways} * c.tips - next.falls
	if other := 1 - l.set; standing(m, other) {
		p := stride_of(m, c, other, m.time[other] + until)
		from = sole_of(m, w, c, other, metre)
		falls := falls_to(m, w, t, c, &p, other, metre) - m.shifts * (math.exp(until / c.tips) - 1)
		// Between the feet the spot comes from where this foot really stands, so a foot set further also throws the body further. The
		// place from which the next step ends as planned:
		here, one := next, Stride{lasts = next.lasts, both = next.both, goes = 1}
		here.goes = 0
		grows, throws := math.exp(next.lasts / c.tips), roll(&one, c, 0).y
		foot = (falls * grows - roll(&here, c, 0) - next.ends) / (grows - throws)
	}
	at := from - t.at
	to := [2]f64{linalg.dot(at, c.ahead), linalg.dot(at, c.left)} + foot - [2]f64{c.going, c.sideways} * until - mid.xy
	to.x = clamp(to.x, l.home.x - m.sweep, l.home.x + m.sweep)
	// Never across the other leg, but for a catch.
	near := 0.4 * l.home.y - math.sign(l.home.y) * crosses(m, c, i)
	to.y = clamp(to.y, near, l.home.y + 0.5 * m.tall) if l.home.y > 0 else clamp(to.y, l.home.y - 0.5 * m.tall, near)
	return c.ahead * to.x + c.left * to.y
}

// The push of a walking body: from the spot through its middle, so that it doesn't turn. Under the sole the spot leaves the plan to steer.
@(private)
walk_over :: proc(m: ^Mover, w: ^physics.World, t: ^Trunk, c: ^Course, stand: [2]bool, left: [2]f64, up: f64, metre: f32) -> V3 {
	spot: V3
	new := 0 if stand[0] && (!stand[1] || m.time[0] < m.time[1]) else 1
	m.shifts = 0
	if m.readies {
		spot = sole_of(m, w, c, 1, metre)      // away from the foot that stays, a little from behind
		for &l in m.legs do if l.set == 1 do spot += c.ahead * (0.8 * math.sign(m.speed.x) * (l.sole[0].x - middle_of(&l).x))
	} else if stand[1 - new] {
		p := stride_of(m, c, new, c.step)
		last, next := sole_of(m, w, c, 1 - new, metre) + c.ahead * p.toes, sole_of(m, w, c, new, metre) + c.ahead * p.heel
		spot = linalg.lerp(last, next, clamp(m.time[new] / p.both, 0, 1))
	} else {
		until := max(left[new] + c.flies, 0.05)
		p := stride_of(m, c, new, m.time[new] + until)
		plan := spot_at(&p, m.time[new])
		by := (falls_to(m, w, t, c, &p, new, metre) - p.ends) / (math.exp(until / c.tips) - 1)
		low, high := V3(1e9), V3(-1e9)
		for &l, i in m.legs do if l.set == new && m.feet[i].stands {
			mid := middle_of(&l)
			for s in l.sole[:l.soles] do if bears(&l, s, m.feet[i].heel) do low, high = linalg.min(low, s - mid), linalg.max(high, s - mid)
		}
		is := [2]f64{clamp(plan.x + by.x, m.habits.rolls * low.x, m.habits.rolls * high.x), clamp(plan.y + by.y, m.habits.rolls * low.y, m.habits.rolls * high.y)}
		m.shifts = is - plan
		spot = sole_of(m, w, c, new, metre) + c.ahead * is.x + c.left * is.y
	}
	from := t.centre - spot
	return V3{from.x, from.y, 0} * (up / max(from.z, 0.1))
}
