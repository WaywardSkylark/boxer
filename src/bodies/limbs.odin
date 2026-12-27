// SPDX-License-Identifier: GPL-2.0-or-later
package bodies

import "core:math"
import "core:math/linalg"
import "../lib/physics"

// Limbs that carry no foot, and what all that swings turns the trunk with. Everything here is between the trunk and its own limbs:
// what one gets the other loses.

// How much of the leg's angle on its side a free limb goes the other way.
AGAINST :: 1.0

// Goes against the leg on its side, by the drives in its joints.
@(private)
swing_limbs :: proc(m: ^Mover, b: ^Body, power: ^f64, dt: f64) {
	for &l, i in m.limbs {
		limb := &m.hands[i]
		// The nearest leg on its side.
		leg, nearest := -1, f64(1e9)
		for &other, k in m.legs do if away := linalg.length(other.root - l.root); away < nearest && other.root.y * l.root.y >= 0 do leg, nearest = k, away
		tilt, tilts: f64
		if leg >= 0 && m.goes {
			out := m.feet[leg].point - m.legs[leg].root
			tilt = -m.against * math.atan2(out.x, -out.z)
			// With the hip's speed too, or it would come a quarter of a swing late.
			goes := m.feet[leg].speed
			tilts = clamp(-m.against * (goes.x * -out.z + goes.z * out.x) / (out.x * out.x + out.z * out.z), -8, 8)
		}
		AHEAD :: V3{0, -1, 0}                 // turned about this what hangs goes ahead
		s := shape_of(b, &l, limb.angles)
		// As quick as a pendulum this long three times over: it follows a leg's swing and doesn't jerk.
		quick := 3 * math.sqrt(GRAVITY / l.reach)
		asked, heavy: [TURNS]f64
		for bone, n in l.bones[:l.links] {
			on := b.bones[bone]
			j := ways(&l, &s, s.at[n] + s.turn[n] * (on.middle - on.root))
			for k in 0 ..< l.count do if l.turns[k].link <= n do heavy[k] += on.mass * 1.1 * linalg.dot(j[k], j[k])
		}
		for k in 0 ..< l.count {
			heavy[k] += 0.01
			part := linalg.dot(l.turns[k].axis, AHEAD) if l.turns[k].link == 0 else 0
			goal := part * tilt
			goal = clamp(goal, l.turns[k].limits[0], l.turns[k].limits[1])
			asked[k] = heavy[k] * (quick * quick * (goal - limb.angles[k]) + 2 * quick * (part * tilts - limb.spins[k]))
		}
		forces, shortens, got := pull(&l, asked, springs_of(&l, limb), limb.spins, limb.held, dt)
		for k in 0 ..< l.count {
			is := clamp(limb.angles[k] + (limb.spins[k] + got[k] / heavy[k] * dt) * dt, l.turns[k].limits[0], l.turns[k].limits[1])
			limb.spins[k] = (is - limb.angles[k]) / dt
			limb.angles[k] = is
		}
		power^ -= max(pay(m, b, &l, limb, forces, shortens, dt), 0)
	}
}

// The turning a limb has about the trunk's centre, as its joints went from `was` to `is`. And what it `weighs` against turning about
// the upright, kilogram square metres.
@(private)
turning_of :: proc(m: ^Mover, b: ^Body, l: ^Leg_Def, was, is: [TURNS]f64, dt: f64) -> (all: V3, weighs: f64) {
	before, now := shape_of(b, l, was), shape_of(b, l, is)
	for bone, n in l.bones[:l.links] {
		on := b.bones[bone]
		place := now.at[n] + now.turn[n] * (on.middle - on.root)
		weighs += on.mass * linalg.dot((place - m.centre).xy, (place - m.centre).xy)
		all += on.mass * linalg.cross(place - m.centre, place - before.at[n] - before.turn[n] * (on.middle - on.root)) / dt
	}
	return
}

// A turn that nothing outside gives: two equal blows, opposite ways.
@(private)
twist :: proc(w: ^physics.World, t: ^Trunk, turn: V3, metre: f32) {
	size := linalg.length(turn)
	if size < 1e-9 do return
	way := turn / size
	arm := linalg.normalize(linalg.cross(way, V3{1, 0, 0} if abs(way.x) < 0.7 else V3{0, 1, 0}))
	blow := linalg.cross(way, arm) * (size / 2)
	_ = physics.push(w, t.body, units(blow, metre), units(t.centre + arm, metre))
	_ = physics.push(w, t.body, units(-blow, metre), units(t.centre - arm, metre))
}
