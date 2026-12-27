// SPDX-License-Identifier: GPL-2.0-or-later
package walker

import "core:hash"
import "core:log"
import "core:math/linalg"
import "core:slice"
import "core:testing"
import "../lib/physics"

ALL_OF_IT :: Wish{move = {1, 0}, run = 1}

// Walks, runs with this wish and walks again. `start` moves the moment it begins to run.
run_and_stop :: proc(t: ^testing.T, name: string, wish: Wish, grip: f32, start: int, slope: [2]f32 = 0) -> (r: Walked) {
	y: Yard
	yard(t, &y, 0.5, 0, grip, slope)
	defer physics.destroy(&y.w)
	first := stored(&y.m.power, &y.d.power)
	go(t, &y, {move = {1, 0}}, 420 + 7 * start)
	r = go(t, &y, ALL_OF_IT, 300)
	if !r.fell do r = go(t, &y, wish, 600)
	testing.expectf(t, !r.fell, "%s, start %d: it fell while it ran", name, start)
	if r.fell do return
	testing.expectf(t, y.m.run.runs, "%s, start %d: it doesn't run", name, start)
	testing.expectf(t, r.peak < 1.1 * y.d.power.motors_peak, "%s, start %d: %.1f kW", name, start, r.peak / 1e3)
	// Back to walking, and on for a while.
	back := go(t, &y, {move = {1, 0}}, 720)
	testing.expectf(t, !back.fell && !y.m.run.runs && y.m.gait.walks, "%s, start %d: it doesn't walk again: fell %v, runs %v", name, start, back.fell, y.m.run.runs)
	if back.fell do return
	testing.expectf(t, missing(&y.m.power, &y.d.power, first) < 1e-9, "%s: %v missing", name, missing(&y.m.power, &y.d.power, first))
	log.infof("%s, start %d: %.2f m/s, leans %.1f degrees, %.1f kW, peak %.1f; walking again leans %.1f", name, start, r.speed, r.tilt, r.watts / 1e3, r.peak / 1e3, back.tilt)
	return
}

@(test)
runs_and_walks_again :: proc(t: ^testing.T) {
	for start in 0 ..< 4 {
		r := run_and_stop(t, "hard", ALL_OF_IT, 0.8, start)
		testing.expectf(t, r.speed > 2.6, "only %.2f m/s", r.speed)
	}
}
@(test)
runs_where_it_slips :: proc(t: ^testing.T) {
	for start in 0 ..< 3 do run_and_stop(t, "gravel", ALL_OF_IT, 0.25, start)
	for start in 0 ..< 3 do run_and_stop(t, "wet", ALL_OF_IT, 0.17, start)
}
@(test)
runs_around_a_bend :: proc(t: ^testing.T) {
	for start in 0 ..< 3 {
		run_and_stop(t, "to the left", {move = {1, 0}, run = 1, look = {1, 0}}, 0.8, start)
		run_and_stop(t, "to the right", {move = {1, 0}, run = 1, look = {-1, 0}}, 0.8, start)
	}
}

// A rider keeps correcting: another small look to the side every 0.5 to 1.5 seconds. Straight runs don't show what that does.
@(test)
runs_while_the_rider_corrects :: proc(t: ^testing.T) {
	for start in 0 ..< 6 {
		y: Yard
		yard(t, &y, 0.5)
		defer physics.destroy(&y.w)
		go(t, &y, {move = {1, 0}}, 420 + start * 7)
		state := u32(start + 1)
		ran, steps := 0, 0
		for steps < 900 {
			state = state * 1664525 + 1013904223
			some := int(state >> 16)
			looks := f64(some % 7 - 3) / 3
			long := 30 + some / 7 % 60
			if r := go(t, &y, {move = {1, 0}, run = 1, look = {looks, 0}}, long); r.fell {
				testing.expectf(t, false, "start %d fell after %.1f s, leans %.0f", start, f64(steps) * DT, r.tilt)
				break
			}
			steps += long
			if y.m.run.runs do ran += long
		}
		testing.expectf(t, ran * 2 > steps, "start %d ran only %d of %d steps", start, ran, steps)
	}
}

// Nearly level, in degrees up and to the side.
@(test)
runs_on_gentle_slopes :: proc(t: ^testing.T) {
	for slope, start in ([4][2]f32{{1, 0}, {-1, 0}, {0, 3}, {0, -3}}) do run_and_stop(t, "slope", ALL_OF_IT, 0.8, start, slope)
}

// Saved with both feet off the ground.
@(test)
runs_on_the_same_after_loading :: proc(t: ^testing.T) {
	a, b: Yard
	yard(t, &a, 0.5)
	defer physics.destroy(&a.w)
	yard(t, &b, 0.3)
	defer physics.destroy(&b.w)
	go(t, &a, {move = {1, 0}}, 420)
	go(t, &a, ALL_OF_IT, 300)
	for i := 0; i < 60 && (!a.m.run.runs || a.m.run.on); i += 1 do go(t, &a, ALL_OF_IT, 1)
	testing.expect(t, a.m.run.runs && !a.m.run.on)
	saved, _ := physics.save(&a.w)
	defer delete(saved)
	_, err := physics.load(&b.w, saved)
	testing.expect_value(t, err, physics.Error.None)
	b.m = a.m
	go(t, &a, ALL_OF_IT, 400)
	go(t, &b, ALL_OF_IT, 400)
	one, _ := physics.save(&a.w)
	defer delete(one)
	two, _ := physics.save(&b.w)
	defer delete(two)
	testing.expect(t, slice.equal(one, two) && a.m == b.m)
	log.infof("checksum %x", hash.crc64_xz(one))
}

// A ramp of 8 degrees: it walks up there.
@(test)
walks_where_it_is_steep :: proc(t: ^testing.T) {
	y: Yard
	yard(t, &y, 0.5)
	defer physics.destroy(&y.w)
	turn := linalg.quaternion_angle_axis_f32(-0.14, {0, 1, 0})
	// Its upper edge begins at 40 m, level with the ground.
	half := [3]f32{640, 320, 32}
	ramp := [?]physics.Shape{{solid = physics.Box{half}, place = {at = [3]f32{40 * METRE, 0, 0} - linalg.quaternion128_mul_vector3(turn, [3]f32{-half.x, 0, half.z}), turn = turn}, friction = 0.8}}
	_, err := physics.create(&y.w, {number = 2, kind = .Fixed, place = physics.HERE, shapes = ramp[:]})
	testing.expect_value(t, err, physics.Error.None)
	ran := false
	for _ in 0 ..< 40 {
		r := go(t, &y, ALL_OF_IT, 60)
		ran |= y.m.run.runs
		at := feel(&y.m, &y.w, &y.d, METRE).at
		testing.expect(t, !r.fell)
		if r.fell || at.x > 50 do break
		if at.x > 41 do testing.expectf(t, !y.m.run.runs, "it runs at %.1f m", at.x)
	}
	testing.expect(t, ran)
}

// A hole and a step of 15 cm across its way: it is walking when it comes there.
@(test)
walks_before_an_edge :: proc(t: ^testing.T) {
	for up in ([2]f32{0.15, -0.6}) {
		y: Yard
		y.d = HARE
		testing.expect_value(t, physics.init(&y.w, {gravity = {0, 0, -9.8 * METRE}, metre = METRE}), physics.Error.None)
		defer physics.destroy(&y.w)
		// Up to 30 m and from there to 90.
		for part, i in ([2][2]f32{{0, 0}, {60, up}}) {
			ground := [?]physics.Shape{{solid = physics.Box{{30 * METRE, 320, 32}}, place = {at = {part.x * METRE, 0, part.y * METRE - 32}, turn = 1}, friction = 0.8}}
			_, err := physics.create(&y.w, {number = u64(i + 1), kind = .Fixed, place = physics.HERE, shapes = ground[:]})
			testing.expect_value(t, err, physics.Error.None)
		}
		testing.expect_value(t, build(&y.m, &y.w, &y.d, 100, {{0, 0, f32(height_over_ground(&y.d, 0.5)) * METRE}, 1}, METRE, 0.5), physics.Error.None)
		ran := false
		for _ in 0 ..< 2400 {
			r := go(t, &y, ALL_OF_IT, 1)
			ran |= y.m.run.runs
			testing.expect(t, !r.fell)
			if r.fell || feel(&y.m, &y.w, &y.d, METRE).at.x > 29.5 do break
		}
		testing.expectf(t, ran && !y.m.run.runs, "edge of %.2f m: ran %v, runs there %v", up, ran, y.m.run.runs)
	}
}
