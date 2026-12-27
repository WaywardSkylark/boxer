// SPDX-License-Identifier: GPL-2.0-or-later
package walker

import "core:testing"
import "core:math"
import "core:log"
import "core:math/linalg"
import "../lib/physics"

// Set SIDES to repeat from twelve heights. Zero ticks means a loaded jump.
@(test)
side_trials :: proc(t: ^testing.T) {
	for ticks in ([3]int{60, 6, 0}) {
		for pattern in 0 ..< 3 {
			for ask in ([4]f64{0, 0.25, 0.5, 1}) {
				if ask == 0 && (pattern != 2 || ticks != 0) do continue
				for start in 0 ..< (12 if #config(SIDES, false) else 1) {
					side := [LEGS]f64{ask, ask}
					if pattern < 2 do side[1 - pattern] = 0
					side_trial(t, ticks, side, start)
				}
			}
		}
	}
}

// On level ground the vertical reaction at the hip follows from the
// change of momentum of the whole leg, its weight and the foot load.
leg_motion :: proc(y: ^Yard) -> (momentum, mass: [LEGS]f64) {
	for i in 0 ..< LEGS {
		for joint in y.m.has {
			part := Part(joint)
			body, _ := physics.find(&y.w, body_number(&y.m, i, part))
			kg, _, _ := physics.mass_of(&y.w, body)
			speed, _, _ := physics.motion_of(&y.w, body)
			momentum[i] += f64(kg) * f64(speed.z / METRE)
			mass[i] += f64(kg)
		}
	}
	return
}

// Negative offsets start the triggers first, positive ones the load button.
@(test)
pull_order :: proc(t: ^testing.T) {
	for offset in ([4]int{-60, 1, 2, 60}) do side_trial(t, 0, {1, 1}, 0, offset)
}

side_trial :: proc(t: ^testing.T, ticks: int, side: [LEGS]f64, start: int, offset := 0) {
	y: Yard
	yard(t, &y, 0.5, f64(start) / 100, 0.8)
	defer physics.destroy(&y.w)
	m, d, w := &y.m, &y.d, &y.w
	p := &m.power
	first := stored(p, &d.power)
	go(t, &y, {}, 90)
	height, lean, force, travel, used := 0.0, 0.0, 0.0, 0.0, 0.0
	steady := 0
	flying, landed := false, false
	r: Report
	previous, mass := leg_motion(&y)
	hip := 0.0
	for k in (-60 - abs(offset)) ..< 240 {
		wish := Wish{}
		if k < 0 && (ticks == 0 && k >= -60 + min(offset, 0) || k >= -ticks) do wish.side = side
		if k < 0 && ticks == 0 && k >= -60 - max(offset, 0) do wish.load = 1
		poses := steer(m, w, d, wish, DT, METRE)
		tank := p.tank
		testing.expect_value(t, before(m, w, d, &poses, DT, METRE), physics.Error.None)
		testing.expect_value(t, physics.step(w, DT), physics.Error.None)
		// Litres at one bar, measured before the compressor replaces any.
		used += (tank - p.tank) * 1000 / OUTSIDE
		after(m, w, d, DT, METRE)
		look(&r, m, w, d, proc(data: rawptr, on: u64) -> f64 {return 0.8}, nil, DT, METRE)
		lean = max(lean, math.to_degrees(math.acos(clamp(r.up.z, -1, 1))))
		current, _ := leg_motion(&y)
		for foot, i in r.feet {
			hip = max(hip, abs(foot.load - GRAVITY * mass[i] - (current[i] - previous[i]) / DT))
		}
		previous = current
		if r.fallen do break
		height = max(height, min(sole(&y, 0), sole(&y, 1)))
		if k >= 0 && !landed && r.feet[0].load + r.feet[1].load == 0 {
			flying = true
			travel = (r.feet[0].at.y + r.feet[1].at.y) / 2
		} else if flying do landed = true
		if landed || ticks != 0 do for foot in r.feet do force = max(force, foot.load)
		if r.stands && r.up.z > 0.995 && linalg.length(r.speed) < 0.05 {
			steady += 1
		} else do steady = 0
	}
	log.infof("trial %d %.2f %.2f %d %.4f %.4f %.3f %.2f %.2f %v %d %.0f %d", ticks, side.x, side.y, start, height, travel, hip, lean, used, r.fallen, steady, force, offset)
	testing.expect(t, missing(p, &d.power, first) < 1e-9)
	testing.expect(t, !r.fallen && steady >= 60 && used > 0 && force < 15e3)
	if ticks == 0 {
		testing.expect(t, landed)
		if max(side.x, side.y) <= 0.5 do testing.expect(t, force < 13e3)
		if side == {1, 1} {
			minimum := 0.45 if offset == 0 else 0.35 if offset == 60 else 0.40
			testing.expect(t, height >= minimum)
		}
		if side.x != side.y do testing.expect(t, travel * (side.y - side.x) > 0)
	}
}

@(test)
standing_supply :: proc(t: ^testing.T) {
	y: Yard
	yard(t, &y, 0.5, 0, 0.8)
	defer physics.destroy(&y.w)
	y.d.power.compressor = 0
	p := &y.m.power
	first := stored(p, &y.d.power)
	go(t, &y, {}, 90)
	for _ in 0 ..< 2 {
		wish := Wish{side = {1, 0}}
		had := p.tank
		other := p.legs[1].air
		for k in 1 ..= 60 do go(t, &y, {side = {f64(k)/60, 0}}, 1)
		go(t, &y, wish, 60)
		used := had - p.tank
		testing.expect(t, used > 0 && p.legs[1].air == other)
		go(t, &y, wish, 180)
		testing.expectf(t, abs(had - p.tank - used) < 0.01, "extra air %.6f", had - p.tank - used)
		recovered := go(t, &y, {}, 180)
		testing.expect(t, !recovered.fell && y.m.charge.active == {})
	}
	testing.expect(t, missing(p, &y.d.power, first) < 1e-9)
}

@(test)
empty_sides :: proc(t: ^testing.T) {
	a, b: Yard
	for y in ([2]^Yard{&a, &b}) {
		yard(t, y, 0.5, 0, 0.8)
		y.d.power.compressor = 0
		y.m.power.tank = OUTSIDE * y.d.power.tank
		go(t, y, {}, 90)
	}
	defer physics.destroy(&a.w)
	defer physics.destroy(&b.w)
	for wish in ([4]Wish{{}, {load = 1}, {}, {move = {1, 0}}}) {
		go(t, &a, wish, 120)
		with_side := wish
		with_side.side = {1, 0.5}
		go(t, &b, with_side, 120)
		testing.expect(t, a.m.power == b.m.power)
	}
	testing.expect(t, b.m.gait.walks)
}

// Ask for more only once the regular charge has finished. Keeping that
// trigger down on landing must not fire a second, standing impulse.
@(test)
late_pull :: proc(t: ^testing.T) {
	y: Yard
	yard(t, &y, 0.5, 0, 0.8)
	defer physics.destroy(&y.w)
	p := &y.m.power
	first := stored(p, &y.d.power)
	go(t, &y, {}, 90)
	go(t, &y, {load = 1}, 60)
	left, right := p.legs[0].air, p.legs[1].air
	go(t, &y, {load = 1, side = {1, 0}}, 60)
	testing.expect(t, p.legs[0].air > left && p.legs[1].air == right)
	left = p.legs[0].air
	go(t, &y, {load = 1, side = {1, 0}}, 120)
	testing.expect_value(t, p.legs[0].air, left)
	flew := go(t, &y, {side = {1, 0}}, 240)
	testing.expect(t, !flew.fell && y.m.record.stands[0] && y.m.record.stands[1])
	testing.expect(t, y.m.charge.active == {} && y.m.charge.spent[0])
	testing.expect(t, missing(p, &y.d.power, first) < 1e-9)
}
