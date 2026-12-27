// SPDX-License-Identifier: GPL-2.0-or-later
package walker

import "core:log"
import "core:math"
import "core:math/linalg"
import "core:testing"
import "../lib/physics"

Leap :: struct {
	clearance, distance, lean, force, squat, spring: f64,
	steady: int,
}

// The lower of the two round pads, even when the foot tips.
sole :: proc(y: ^Yard, leg: int) -> f64 {
	foot, _ := physics.find(&y.w, body_number(&y.m, leg, .Foot))
	p, _ := physics.place_of(&y.w, foot)
	h := y.d.parts[.Foot].half
	axis := linalg.quaternion128_mul_vector3(p.turn, [3]f32{1, 0, 0})
	return f64(p.at.z) / METRE - h.z - abs(f64(axis.z)) * (h.x - h.z)
}

leap :: proc(t: ^testing.T, steps: int, grip: f32, dry: bool, ahead: f64, start: int) -> (r: Leap) {
	y: Yard
	yard(t, &y, 0.5, f64(start) / 100, grip)
	defer physics.destroy(&y.w)
	m, d := &y.m, &y.d
	p := &m.power
	if dry {
		p.tank = OUTSIDE * d.power.tank
		d.power.compressor = 0
	}
	first := stored(p, &d.power)
	go(t, &y, {}, 90)
	from := feel(m, &y.w, d, METRE)
	had := p^
	view: Report
	floor_grip := f64(grip)
	flying, landed := false, false
	for k in -steps ..< 240 {
		wish := Wish{load = 1 if k < 0 else 0}
		if k < 12 do wish.move.x = ahead
		poses := steer(m, &y.w, d, wish, DT, METRE)
		if flying && !landed && feel(m, &y.w, d, METRE).speed.z <= 0 {
			for pose in poses do testing.expect(t, !pose.pushing && !pose.lift)
		}
		testing.expect_value(t, before(m, &y.w, d, &poses, DT, METRE), physics.Error.None)
		testing.expect_value(t, physics.step(&y.w, DT), physics.Error.None)
		after(m, &y.w, d, DT, METRE)
		look(&view, m, &y.w, d, proc(data: rawptr, on: u64) -> f64 {return (cast(^f64)data)^}, &floor_grip, DT, METRE)
		r.lean = max(r.lean, math.to_degrees(math.acos(clamp(view.up.z, -1, 1))))
		if k < 0 {
			r.squat = max(r.squat, from.middle.z - view.at.z)
			r.spring = in_spring(&d.power, p.legs[0]) + in_spring(&d.power, p.legs[1])
			continue
		}
		if view.fallen do break
		if !landed && view.feet[0].load + view.feet[1].load == 0 {
			flying = true
			r.clearance = max(r.clearance, min(sole(&y, 0), sole(&y, 1)))
			r.distance = (view.feet[0].at.x + view.feet[1].at.x) / 2 - d.parts[.Foot].middle.x
		} else if flying do landed = true
		if landed do for foot in view.feet do r.force = max(r.force, foot.load)
		if view.stands && linalg.length(view.speed) < 0.05 && view.up.z > 0.995 {
			r.steady += 1
		} else {
			r.steady = 0
		}
	}
	testing.expect(t, missing(p, &d.power, first) < 1e-9)
	if dry do testing.expect_value(t, p.tank, had.tank)
	testing.expectf(t, landed && r.steady >= 60, "hold %d, grip %.2f, dry %v, ahead %.1f, start %d: %v", steps, grip, dry, ahead, start, r)
	if steps == 60 && grip == 0.8 && !dry && start == 0 && ahead == 0 {
		cylinders, springs := 0.0, 0.0
		for leg, i in p.legs {
			cylinders += in_cylinder(&d.power, had.legs[i]) - in_cylinder(&d.power, leg)
			springs += in_spring(&d.power, had.legs[i]) - in_spring(&d.power, leg)
		}
		log.infof("battery %.3f tank %.3f cylinders %.3f springs %.3f, motors %.3f legs %.3f rounding %.4f",
			had.battery - p.battery, in_tank(&had, &d.power) - in_tank(p, &d.power), cylinders, springs,
			p.book.motors - had.book.motors, p.book.legs - had.book.legs, p.book.rounding - had.book.rounding)
		for v, k in p.book.lost do log.infof("%v %.4f J", k, v - had.book.lost[k])
	}
	return
}

@(test)
load_and_let_go :: proc(t: ^testing.T) {
	// For the full series vary the initial drop from 0 to 11 cm before settling.
	all :: #config(LOAD_TRIALS, false)
	for dry in ([2]bool{false, true}) {
		for grip in ([3]f32{0.8, 0.25, 0.17}) {
			if all || grip == 0.8 {
				previous, charged := 0.0, 0.0
				for steps in ([6]int{6, 12, 24, 42, 60, 240}) {
					r := leap(t, steps, grip, dry, 0, 0)
					log.infof("height %v %.2f %d %.4f %.4f %.0f %d", dry, grip, steps, r.clearance, r.squat, r.spring, r.steady)
					testing.expect(t, r.clearance > 0.02 && r.clearance >= previous - 0.005)
					if steps == 60 do charged = r.spring
					if steps == 240 do testing.expect(t, abs(r.spring - charged) < 5)
					previous = r.clearance
				}
			}
			for ahead in ([2]f64{0, 1}) {
				for i in 0 ..< (12 if all else 1) {
					r := leap(t, 60, grip, dry, ahead, i)
					log.infof("start %v %.2f %.0f %d %.4f %.4f %.3f %.0f %d", dry, grip, ahead, i, r.clearance, r.distance, r.lean, r.force, r.steady)
					testing.expect(t, r.squat > 0.05 && r.clearance > (0.04 if dry else 0.2))
					testing.expect(t, r.lean < 10 && r.force > 0 && r.force < 15e3)
					if ahead > 0 do testing.expect(t, r.distance > (0.09 if dry else 0.2))
				}
			}
		}
	}
}

// Close the catches before dropping the machine. The friction constraint
// must yield on impact, leaving shorter legs and recording the lost work.
@(test)
catch_slips_on_overload :: proc(t: ^testing.T) {
	y: Yard
	yard(t, &y, 0.5, 0.8)
	defer physics.destroy(&y.w)
	p := &y.m.power
	first := stored(p, &y.d.power)
	peak, shortest := 0.0, 0.5
	for _ in 0 ..< 60 {
		poses := stand(&y.m, &y.w, &y.d, METRE)
		for &pose in poses do pose.order.catch = true
		testing.expect_value(t, before(&y.m, &y.w, &y.d, &poses, DT, METRE), physics.Error.None)
		testing.expect_value(t, physics.step(&y.w, DT), physics.Error.None)
		after(&y.m, &y.w, &y.d, DT, METRE)
		for leg, i in p.legs {
			slide, _ := physics.state_of(&y.w, joint_number(&y.m, i, .Slide))
			peak = max(peak, abs(f64(slide.motor)) / METRE)
			shortest = min(shortest, leg.length)
		}
	}
	log.infof("peak %.2f N, shortest %.4f m, catch heat %.2f J", peak, shortest, p.book.lost[.Catch])
	testing.expect(t, peak <= y.d.load.catch_force + 0.1 && peak > 0.95 * y.d.load.catch_force)
	testing.expect(t, shortest < 0.49 && p.book.lost[.Catch] > 1)
	testing.expect(t, missing(p, &y.d.power, first) < 1e-9)
}
