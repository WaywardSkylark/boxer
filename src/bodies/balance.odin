// SPDX-License-Identifier: GPL-2.0-or-later

// Keeps its balance beside whoever steers: a layer between the wish and the feet. It knows how far the falling point is from where it
// should be at this moment of the step, and answers with what the body has. No push from outside, only other footsteps.
package bodies

import "core:math"
import "core:math/linalg"
import "../lib/physics"

Balance :: enum u8 {On, Warn, Off}       // Warn: it only says so, in `m.catch`

// How a body goes about it. All of it in parts of the body's own measures, so that it fits any.
Nature :: struct {
	late:   f64,     // seconds from knowing to doing
	minds:  f64,     // how far off the falling point may come to lie at the next landing, in body heights
	across: f64,     // how far a foot may go across the other leg, in front of it, in body heights
	beside: f64,     // how far a foot keeps beside the leg that stands, in thicknesses of a shin
	before: f64,     // and how far in front of it or behind it when it goes across
	quick:  f64,     // the shortest way of a foot through the air, in the time a leg of its length takes for a swing
}
NATURE :: Nature{late = 0.05, minds = 0.12, across = 0.35, beside = 1.2, before = 2.5, quick = 0.9}

CLEAR :: 0.1         // body heights a foot has to be ahead of the other before it goes across
Catch :: struct {
	wrong: [2]f64,   // metres ahead and to the left: the falling point from its place at the next landing, if nothing is done
	knows: f64,      // seconds since that was too much
}

// Metres a foot may go across the other leg now. Only going ahead, where it passes in front.
@(private)
crosses :: proc "contextless" (m: ^Mover, c: ^Course, i: int) -> f64 {
	if m.balance != .On || m.catch.knows < m.nature.late do return 0
	past := f64(1e9)
	for &foot, k in m.feet do if foot.stands && m.legs[k].set != m.legs[i].set do past = min(past, m.feet[i].point.x - foot.point.x)
	return m.nature.across * m.tall * clamp((past - CLEAR * m.tall) / (CLEAR * m.tall), 0, 1)
}

// Sooner down with the foot in the air when the body falls out of its step.
@(private)
keep_up :: proc(m: ^Mover, w: ^physics.World, t: ^Trunk, c: ^Course, stand: [2]bool, dt: f64, metre: f32) {
	if m.balance == .Off || c.walks <= 0 || !m.goes || m.readies || stand[0] == stand[1] do return
	set := 0 if stand[0] else 1
	comes := m.lasts[set] - m.time[set] + c.flies          // seconds until the other foot is due
	if comes <= dt do return
	p := stride_of(m, c, set, m.time[set] + comes)
	off := falls_to(m, w, t, c, &p, set, metre) - p.ends
	m.catch.wrong = off
	// Ahead it wanders by itself, with the speed. Only sideways a walker has nothing but the next foot.
	if abs(off.y) < m.nature.minds * m.tall { m.catch.knows = 0; return }
	m.catch.knows += dt
	if m.balance == .Warn || m.catch.knows < m.nature.late do return
	beat := math.sqrt((m.tall + m.hips) / GRAVITY)
	needs := max(m.nature.quick * beat - m.time[1 - set], 2 * dt)
	if needs < comes do m.lasts[set] = m.time[set] + needs - c.flies
}

// The foot's way round the leg that stands, in place of one through it: by on its own side, and across only in front of it or behind it.
// Seen from the foot that stands, for that is what it has to get round while the body moves on.
@(private)
go_round :: proc(m: ^Mover, b: ^Body, t: ^Trunk, c: ^Course, i: int, goal, pace: ^V3, time: ^f64) {
	if m.balance != .On || m.broad || c.walks <= 0 do return
	l := &m.legs[i]
	side := math.sign(l.home.y)
	for &other, k in m.feet {
		o := &m.legs[k]
		if !other.stands || o.set == l.set do continue
		thick := (b.bones[shin_of(l)].thick + b.bones[shin_of(o)].thick) / 2
		wide, clear := m.nature.beside * thick, m.nature.before * thick
		stands := t.turn * other.point
		foot := t.turn * m.feet[i].point
		from := foot - stands
		to := goal^ - stands - pace^ * time^
		here := [2]f64{linalg.dot(from, c.ahead), side * linalg.dot(from, c.left)}
		there := [2]f64{linalg.dot(to, c.ahead), side * linalg.dot(to, c.left)}
		// Not down on the other foot either: beside it or in front, whichever is nearer.
		if abs(there.x) < clear && there.y < wide {
			if clear - there.x < wide - there.y do there.x = clear
			else do there.y = wide
		}
		via := there
		blocked := false
		for n in 0 ..< 16 {
			at := linalg.lerp(here, there, f64(n) / 16)
			if abs(at.x) < clear && at.y < wide { blocked = true; break }
		}
		if blocked do via = {-clear, wide} if here.x <= -0.9 * clear && here.y < 0.9 * wide else {clear, wide}
		first, rest := linalg.length(via - here), linalg.length(there - via)
		part := first / max(first + rest, 1e-6) if blocked else 1
		takes := max(time^ * part, 1e-3)
		z := math.lerp(foot.z, goal.z, part)
		goal^ = stands + c.ahead * via.x + c.left * (side * via.y) + pace^ * takes
		goal.z = z
		// Round the corner it goes ahead only: with speed across it would first swing out for that.
		if blocked && time^ > takes do pace^ += c.ahead * (there.x - via.x) / (time^ - takes)
		time^ = takes
	}
}

@(private)
shin_of :: proc "contextless" (l: ^Leg_Def) -> int {return l.bones[l.turns[l.carries - 1].link]}
