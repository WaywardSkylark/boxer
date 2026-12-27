// SPDX-License-Identifier: GPL-2.0-or-later
package walker

import "core:hash"
import "core:log"
import "core:math"
import "core:math/linalg"
import "core:slice"
import "core:testing"
import "../lib/physics"

// A plain machine of 600 kg on two knees that bend forward, a motor at each joint and flat soles. Nothing but a battery.
@(private)
bent :: proc() -> (d: Design) {
	d = {
		has     = {.Sideways, .Turn, .Forward, .Knee, .Ankle},
		power   = {battery = 3.6e6, motors_peak = 25e3, returned = 0.6},
		chassis = {{mass = 300, middle = {0, 0, 0.65}, half = {0.6, 0.25, 0.3}}, {mass = 80, middle = {0, 0, 1.12}, half = {0.25, 0.2, 0.17}}},
		parts   = #partial {
			.Hip   = {mass = 25, middle = {0, 0, 0.35}, half = {0.12, 0.08, 0.08}},
			.Yoke  = {mass = 25, middle = {0, 0, 0.12}, half = {0.08, 0.08, 0.12}},
			.Upper = {mass = 28, middle = {0, 0, -0.275}, half = {0.06, 0.06, 0.25}},
			.Shin  = {mass = 18, middle = {0, 0, -0.825}, half = {0.05, 0.05, 0.25}},
			.Foot  = {mass = 14, middle = {0.05, 0, -1.19}, half = {0.30, 0.15, 0.03}},
		},
		flat = true, apart = 0.35, hip = 0.35, knee = 0.55, ankle = 1.10,
		reach = {0.65, 1.09}, stands = 1.05, stiff = 40e3, damping = 5e3, grip = 0.9,
		gait    = {forward = 1.2, back = 0.6, aside = 0.3, turning = 0.4, pull = 0.5, gaining = 0.33, lift = 0.12, tall = 0.95, beat = 0.42, evens = 0.02},
		joints  = #partial {
			.Sideways = {{3500, 6, 1750}, -0.35, 0.6},
			.Turn     = {{800, 6, 400}, -0.6, 0.6},
			.Forward  = {{2400, 6, 1200}, -1.5, 1.2},
			.Knee     = {{4000, 10, 2000}, 0.02, 2},
			.Ankle    = {{1200, 12, 1600}, -1.2, 0.9},
		},
	}
	return
}
// The same on a bird's legs: the knee forward, a hock behind and below it.
@(private)
bird :: proc() -> (d: Design) {
	d = bent()
	d.has += {.Hock}
	d.knee, d.hock = 0.35, 0.80
	d.parts[.Upper] = {mass = 20, middle = {0, 0, -0.175}, half = {0.06, 0.06, 0.15}}
	d.parts[.Shin] = {mass = 14, middle = {0, 0, -0.575}, half = {0.05, 0.05, 0.2}}
	d.parts[.Shank] = {mass = 12, middle = {0, 0, -0.95}, half = {0.04, 0.04, 0.13}}
	d.joints[.Hock] = {{4000, 10, 2000}, -2, -0.02}
	d.gait.forward, d.gait.beat, d.gait.lift, d.gait.pull = 0.95, 0.36, 0.06, 0.12
	return
}

@(private)
// `slope` in degrees, as in `yard`: up ahead, and up to the left.
bent_yard :: proc(t: ^testing.T, y: ^Yard, d: Design, above: f64 = 0, ground := 0.9, slope: [2]f32 = 0) {
	y.d = d
	testing.expect_value(t, physics.init(&y.w, {gravity = {0, 0, -9.8 * METRE}, metre = METRE}), physics.Error.None)
	turn := quaternion128(1)
	if slope != 0 do turn = linalg.quaternion_angle_axis_f32(-math.to_radians(slope.x), {0, 1, 0}) * linalg.quaternion_angle_axis_f32(math.to_radians(slope.y), {1, 0, 0})
	floor := [?]physics.Shape{{solid = physics.Box{{4096, 4096, 32}}, place = {at = linalg.quaternion_mul_vector3(turn, [3]f32{0, 0, -32}), turn = turn}, friction = f32(ground)}}
	_, err := physics.create(&y.w, {number = 1, kind = .Fixed, place = physics.HERE, shapes = floor[:]})
	testing.expect_value(t, err, physics.Error.None)
	rod := d.stands - d.ankle
	testing.expect_value(t, build(&y.m, &y.w, &y.d, 100, {{0, 0, f32(height_over_ground(&y.d, rod) + above) * METRE}, 1}, METRE, rod), physics.Error.None)
}

@(test)
stands_on_knees :: proc(t: ^testing.T) {
	for d in ([]Design{bent(), bird()}) {
		y: Yard
		bent_yard(t, &y, d)
		defer physics.destroy(&y.w)
		testing.expect_value(t, bodies(&y.m), 1 + 2 * card(d.has))
		first := stored(&y.m.power, &y.d.power)
		seen: Seen
		hold(t, &y, 120, &seen)
		testing.expectf(t, seen.open < 0.01, "joint %v is open by %.1f mm", seen.joint, seen.open * 1e3)
		start, _ := chassis(&y)
		hold(t, &y, 600, &seen)
		end, tilt := chassis(&y)
		knee, _ := physics.state_of(&y.w, joint_number(&y.m, 0, .Knee))
		log.infof("%d joints a leg: hips at %.3f m, then %.3f; leans %.2f degrees; joint %v opened %.1f mm; knee at %.1f degrees with %.0f Nm; %.0f W",
			card(d.has), start, end, tilt, seen.joint, seen.open * 1e3, math.to_degrees(knee.position), f64(knee.motor) / METRE / METRE, (first - stored(&y.m.power, &y.d.power)) / 12)
		testing.expect(t, abs(end - start) < 0.01 && tilt < 1)
		testing.expect(t, abs(end - height_over_ground(&y.d, d.stands - d.ankle)) < 0.05)
		testing.expect(t, missing(&y.m.power, &y.d.power, first) < 1e-9)
	}
}

@(test)
keeps_its_balance_on_knees :: proc(t: ^testing.T) {
	for d in ([]Design{bent(), bird()}) do for blow in ([4][3]f32{{150, 0, 0}, {-150, 0, 0}, {0, 150, 0}, {0, -150, 0}}) {
		y: Yard
		bent_yard(t, &y, d)
		defer physics.destroy(&y.w)
		seen: Seen
		hold(t, &y, 60, &seen)
		body, _ := physics.find(&y.w, y.m.first)
		_, centre, _ := physics.mass_of(&y.w, body)
		physics.push(&y.w, body, blow * METRE, centre)
		hold(t, &y, 600, &seen)
		height, tilt := chassis(&y)
		log.infof("%d joints a leg, pushed with %v kg m/s: leaned %.1f degrees, %.2f at last, hips at %.2f m, joint %v opened %.1f mm", card(d.has), blow, seen.tilt, tilt, height, seen.joint, seen.open * 1e3)
		testing.expect(t, tilt < 0.5 && height > 1.1)
	}
}

@(test)
lands_on_knees :: proc(t: ^testing.T) {
	for d in ([]Design{bent(), bird()}) {
		y: Yard
		bent_yard(t, &y, d, 0.3)
		defer physics.destroy(&y.w)
		first := stored(&y.m.power, &y.d.power)
		seen: Seen
		hold(t, &y, 600, &seen)
		end, tilt := chassis(&y)
		log.infof("%d joints a leg, fall of 0.3 m: hips down to %.2f, then %.2f; leans %.1f at most, %.2f at last; joint %v opened %.0f mm", card(d.has), seen.lowest, end, seen.tilt, tilt, seen.joint, seen.open * 1e3)
		testing.expect(t, seen.tilt < 10 && tilt < 0.5 && end > 1.1)
		testing.expect(t, missing(&y.m.power, &y.d.power, first) < 1e-9)
	}
}

// Asked for a place it can reach, the angles bring the ankle there, and the foot is level.
@(test)
bends_to_the_place_asked_for :: proc(t: ^testing.T) {
	for d in ([]Design{bent(), bird()}) {
		d := d
		f := Feel{middle = {0, 0, 1.2}, axes = {{1, 0, 0}, {0, 1, 0}, {0, 0, 1}}, forward = {1, 0, 0}, left = {0, 1, 0}}
		for x in ([]f64{-0.35, 0, 0.1, 0.4}) do for y in ([]f64{0.25, 0.35, 0.5}) do for z in ([]f64{0.25, 0.35, 0.45}) do for turn in ([]f64{0, 0.3}) {
			at := reaching(&d, &f, 0, {x, y, z}, turn)
			// Down the leg with plain turns.
			q := linalg.quaternion_angle_axis_f64(at[.Sideways], {1, 0, 0}) * linalg.quaternion_angle_axis_f64(at[.Turn], {0, 0, 1})
			p := [3]f64{0, d.apart, 1.2 + d.hip} + linalg.quaternion256_mul_vector3(q, [3]f64{0, 0, -d.hip})
			before := 0.0
			for joint in ([3]Joint{.Forward, .Knee, .Hock}) {
				if joint not_in d.has do continue
				q *= linalg.quaternion_angle_axis_f64(at[joint], {0, 1, 0})
				next := d.knee if joint == .Forward else d.hock if joint == .Knee && .Hock in d.has else d.ankle
				p += linalg.quaternion256_mul_vector3(q, [3]f64{0, 0, before - next})
				before = next
			}
			testing.expectf(t, linalg.length(p - {x, y, z}) < 0.02, "%d joints: asked for %v, comes to %v", card(d.has), [3]f64{x, y, z}, p)
			testing.expect(t, abs(at[.Forward] + at[.Knee] + at[.Hock] + at[.Ankle]) < 1e-12)
			k, h := d.joints[.Knee], d.joints[.Hock]
			testing.expect(t, at[.Knee] >= k.low && at[.Knee] <= k.high && (.Hock not_in d.has || at[.Hock] >= h.low && at[.Hock] <= h.high))
		}
	}
}

// Saved in the middle of a landing and loaded into another world: from there the same to the bit.
@(test)
goes_on_the_same_on_knees :: proc(t: ^testing.T) {
	a, b: Yard
	bent_yard(t, &a, bird(), 0.3)
	defer physics.destroy(&a.w)
	bent_yard(t, &b, bird())
	defer physics.destroy(&b.w)
	seen: Seen
	hold(t, &a, 20, &seen)
	saved, err := physics.save(&a.w)
	defer delete(saved)
	testing.expect_value(t, err, physics.Error.None)
	_, err = physics.load(&b.w, saved)
	testing.expect_value(t, err, physics.Error.None)
	b.m = a.m
	hold(t, &a, 200, &seen)
	hold(t, &b, 200, &seen)
	one, _ := physics.save(&a.w)
	defer delete(one)
	two, _ := physics.save(&b.w)
	defer delete(two)
	testing.expect(t, slice.equal(one, two) && a.m == b.m)
	log.infof("checksum %x", hash.crc64_xz(one))
}

// One wish after the other, also those it has no answer to: it stays up, and the report has only plain numbers.
@(test)
stays_up_whatever_the_wish :: proc(t: ^testing.T) {
	y: Yard
	bent_yard(t, &y, bent())
	defer physics.destroy(&y.w)
	r: Report
	for wish in ([]Wish{{}, {move = {1, 0}}, {look = {1, 0}}, {load = 1}, {side = {1, 1}}, {move = {1, 0}, run = 1, load = 1, side = {1, 0}}, {}}) do for _ in 0 ..< 60 {
		poses := steer(&y.m, &y.w, &y.d, wish, DT, METRE)
		testing.expect_value(t, before(&y.m, &y.w, &y.d, &poses, DT, METRE), physics.Error.None)
		testing.expect_value(t, physics.step(&y.w, DT), physics.Error.None)
		after(&y.m, &y.w, &y.d, DT, METRE)
		look(&r, &y.m, &y.w, &y.d, proc(_: rawptr, _: u64) -> f64 {return 0.9}, nil, DT, METRE)
		sum := r.battery + r.tank + r.pressure + r.motors + r.compressor + r.from_battery
		for leg in r.legs {
			sum += leg.pressure + leg.flow + leg.pressed
			for j in leg.joints do sum += j.at + j.speed + j.motor + j.effort
		}
		testing.expectf(t, sum - sum == 0, "%v: %v", wish, r)
		if sum - sum != 0 do return
	}
	height, tilt := chassis(&y)
	testing.expectf(t, tilt < 3 && height > 1, "leans %.1f, hips at %.2f m", tilt, height)
}
