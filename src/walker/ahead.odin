// SPDX-License-Identifier: GPL-2.0-or-later
package walker

import "core:math/linalg"

// Where the machine will be. For this it is one weight on legs that are springs without weight: rough, but it falls, bounces
// and takes its time like the real one, and a second of it costs about a microsecond a step.

Prop :: struct {
	foot: [3]f64,        // where the ground pushes
	rest: f64,           // from there to the weight when the spring is loose
	set:  bool,          // the leg is locked. Before that it only follows the ground
}
Weight :: struct {
	at, speed: [3]f64,
	mass:      f64,
	reach:     f64,      // from it to a foot at the end of the rod: from higher up a leg isn't on the ground yet
	helps:     [2]f64,   // newton of the leg's motor while the leg gives, and while it stretches
}

LOW :: 0.8               // of the weight: with less on the leg it isn't at its lowest

// Until the weight has been down and is up again, and starts to sink: seconds. `old` is the leg before, `for_long` how
// much longer it may carry. `rises` says that the weight has been at its lowest already.
bounce :: proc "contextless" (d: ^Design, b: ^Weight, leg, old: Prop, for_long: f64, rises: bool, longest: f64 = 1.5) -> (time: f64) {
	H :: 1.0 / 120
	leg, old, rises, for_long := leg, old, rises, for_long
	for time < longest {
		push := [3]f64{0, 0, -GRAVITY}
		if for_long > 0 {
			for_long -= H
			way, load, stretches := pressed(d, b, old)
			if load < CARRIES do for_long = 0
			else do push += way * (load + b.helps[int(stretches > 0)]) / b.mass
		}
		way, load, stretches := pressed(d, b, leg)
		if !leg.set {
			// The leg's motor holds it on the ground until the weight comes down on it.
			leg.rest = linalg.length(b.at - leg.foot)
			reaches := leg.rest <= b.reach
			leg.set = b.speed.z <= 0 && reaches
			load = d.joints[.Slide].motor.torque if reaches && !leg.set else 0
		} else {
			rises |= b.speed.z > 0 && for_long <= 0 && load + b.helps[1] > LOW * b.mass * GRAVITY
			if rises && b.speed.z <= 0 do return
			load += b.helps[int(stretches > 0)]
		}
		push += way * load / b.mass
		b.speed += push * H
		b.at += b.speed * H
		time += H
		if b.at.z - leg.foot.z < 0.5 do return
	}
	return
}

@(private = "file")
pressed :: proc "contextless" (d: ^Design, b: ^Weight, leg: Prop) -> (way: [3]f64, load, stretches: f64) {
	way = b.at - leg.foot
	long := max(linalg.length(way), 0.1)
	way /= long
	stretches = linalg.dot(way, b.speed)
	load = d.power.spring * (leg.rest - long) - d.damping * stretches
	return way, max(load, 0), stretches
}

// The foothold from which the weight has the wished speed at the end of the next step. `first` is a guess, best the last
// answer; `b` is the weight when the foot comes down. Nearer by one round each time it is asked. `ahead` and `left` are level;
// `wanted` is along them. The foot stays at least `beside` metres to that side of the old one.
foothold :: proc "contextless" (d: ^Design, b: Weight, old: Prop, for_long: f64, first, ahead, left: [3]f64, wanted: [2]f64, beside: f64, grade: [3]f64 = {}) -> [3]f64 {
	A_BIT :: 0.02
	REACH :: 0.8         // metres from under the weight
	ends: [3][2]f64
	for &end, i in ends {
		b := b
		foot := first
		if i == 1 do foot += ahead * A_BIT
		if i == 2 do foot += left * A_BIT
		foot.z += linalg.dot(grade, foot - first)
		bounce(d, &b, {foot = foot}, old, for_long, false)
		end = {linalg.dot(b.speed, ahead), linalg.dot(b.speed, left)}
	}
	// A foot further out always takes away more speed. Where the calculation says otherwise, or nearly nothing, a step is about
	// to become a jump, and following it would lead away.
	x, y := linalg.dot(first - b.at, ahead), linalg.dot(first - b.at, left)
	x += clamp((wanted.x - ends[0].x) / clamp((ends[1].x - ends[0].x) / A_BIT, -10, -2), -0.1, 0.1)
	y += clamp((wanted.y - ends[0].y) / clamp((ends[2].y - ends[0].y) / A_BIT, -10, -2), -0.1, 0.1)
	x, y = clamp(x, -REACH, REACH), clamp(y, -REACH, REACH)
	near := linalg.dot(old.foot - b.at, left) + beside
	y = max(y, near) if beside > 0 else min(y, near)
	to := b.at + ahead * x + left * y
	return {to.x, to.y, first.z + linalg.dot(grade, to - first)}
}
