// SPDX-License-Identifier: GPL-2.0-or-later
package walker

import "core:hash"
import "core:log"
import "core:math"
import "core:math/linalg"
import "core:slice"
import "core:strings"
import "core:testing"
import "../lib/physics"

METRE :: 32

// The machine on level ground, its feet `above` metres over it.
Yard :: struct {
	w: physics.World,
	m: Machine,
	d: Design,
}
yard :: proc(t: ^testing.T, y: ^Yard, rod: f64, above: f64 = 0, grip: f32 = 0.9, slope: [2]f32 = 0, sub_steps := 4) {
	y.d = HARE
	testing.expect_value(t, physics.init(&y.w, {gravity = {0, 0, -9.8 * METRE}, metre = METRE, sub_steps = sub_steps}), physics.Error.None)
	turn := quaternion128(1)
	if slope != 0 do turn = linalg.quaternion_angle_axis_f32(-math.to_radians(slope.x), {0, 1, 0}) * linalg.quaternion_angle_axis_f32(math.to_radians(slope.y), {1, 0, 0})
	ground := [?]physics.Shape{{solid = physics.Box{{4096, 4096, 32}}, place = {at = linalg.quaternion_mul_vector3(turn, [3]f32{0, 0, -32}), turn = turn}, friction = grip}}
	_, err := physics.create(&y.w, {number = 1, kind = .Fixed, place = physics.HERE, shapes = ground[:]})
	testing.expect_value(t, err, physics.Error.None)
	at := [3]f32{0, 0, f32(height_over_ground(&y.d, rod) + above) * METRE}
	testing.expect_value(t, build(&y.m, &y.w, &y.d, 100, {at, 1}, METRE, rod), physics.Error.None)
}

Seen :: struct {
	open:   f64,          // metres, the most a joint came apart
	joint:  u64,          // which one
	lowest: f64,          // hips over the ground
	tilt:   f64,          // degrees, the most the chassis leaned
}
hold :: proc(t: ^testing.T, y: ^Yard, steps: int, seen: ^Seen) {
	if seen.lowest == 0 do seen.lowest = 100
	for _ in 0 ..< steps {
		poses := stand(&y.m, &y.w, &y.d, METRE)
		testing.expect_value(t, before(&y.m, &y.w, &y.d, &poses, DT, METRE), physics.Error.None)
		testing.expect_value(t, physics.step(&y.w, DT), physics.Error.None)
		after(&y.m, &y.w, &y.d, DT, METRE)
		for i in 0 ..< joints(&y.m) {
			state, _ := physics.state_of(&y.w, y.m.first + u64(i))
			if f64(state.apart) / METRE > seen.open do seen.open, seen.joint = f64(state.apart) / METRE, u64(i)
		}
		at, tilt := chassis(y)
		seen.lowest, seen.tilt = min(seen.lowest, at), max(seen.tilt, tilt)
	}
}
chassis :: proc(y: ^Yard) -> (height, tilt: f64) {
	body, _ := physics.find(&y.w, y.m.first)
	place, _ := physics.place_of(&y.w, body)
	up := linalg.quaternion128_mul_vector3(place.turn, [3]f32{0, 0, 1})
	return f64(place.at.z) / METRE, math.to_degrees(math.acos(f64(min(up.z, 1))))
}

@(test)
size_and_mass_are_the_table :: proc(t: ^testing.T) {
	y: Yard
	yard(t, &y, 0.5)
	defer physics.destroy(&y.w)
	mass := f32(0)
	for i in 0 ..< bodies(&y.m) {
		body, ok := physics.find(&y.w, y.m.first + u64(i))
		m, _, _ := physics.mass_of(&y.w, body)
		testing.expect(t, ok && m > 0)
		mass += m
	}
	testing.expect(t, abs(mass - 600) < 0.01)
	height, _ := chassis(&y)
	rider := y.d.chassis[1]
	testing.expect(t, abs(height + rider.middle.z + rider.half.z - 3) < 0.02)
}

// Pushes that a stiff machine would fall from: forward, back, sideways, and at the nose, which twists it.
@(test)
keeps_its_balance :: proc(t: ^testing.T) {
	Push :: struct {blow, at: [3]f32}
	for p in ([]Push{{{200, 0, 0}, 0}, {{-200, 0, 0}, 0}, {{0, 200, 0}, 0}, {{0, 100, 0}, {1.2, 0, 0}}}) {
		y: Yard
		yard(t, &y, 0.5)
		defer physics.destroy(&y.w)
		seen: Seen
		hold(t, &y, 60, &seen)
		body, _ := physics.find(&y.w, y.m.first)
		_, centre, _ := physics.mass_of(&y.w, body)
		physics.push(&y.w, body, p.blow * METRE, centre + p.at * METRE)
		hold(t, &y, 900, &seen)
		height, tilt := chassis(&y)
		_, spin, _ := physics.motion_of(&y.w, body)
		log.infof("pushed with %v kg m/s at %v: leaned %.1f degrees, %.2f at last, hips at %.2f m, turns %.4f", p.blow, p.at, seen.tilt, tilt, height, spin.z)
		testing.expect(t, tilt < 0.2 && height > 1.5 && abs(spin.z) < 0.01)
	}
}

@(test)
stands :: proc(t: ^testing.T) {
	y: Yard
	yard(t, &y, 0.5)
	defer physics.destroy(&y.w)
	seen: Seen
	hold(t, &y, 120, &seen)
	start, _ := chassis(&y)
	hold(t, &y, 600, &seen)
	end, tilt := chassis(&y)
	log.infof("hips at %.3f m, then %.3f; leans %.2f degrees; joint %v opened %.1f mm", start, end, tilt, seen.joint, seen.open * 1e3)
	testing.expect(t, abs(end - start) < 0.01 && tilt < 1)
	testing.expect(t, seen.open < 0.01)
}

@(test)
lands_on_its_feet :: proc(t: ^testing.T) {
	for from in ([]f64{0.3, 0.8, 1.2}) {
		y: Yard
		yard(t, &y, 0.6, from)
		defer physics.destroy(&y.w)
		first := stored(&y.m.power, &y.d.power)
		seen: Seen
		hold(t, &y, 1200, &seen)
		end, tilt := chassis(&y)
		b := y.m.power.book
		log.infof("fall of %.1f m: hips down to %.2f, then %.2f; leans %.1f at most, %.1f at last; joint %v opened %.0f mm; lock %.2f kJ, dampers %.2f, stops %.2f, give %.2f, rounding %.3f",
			from, seen.lowest, end, seen.tilt, tilt, seen.joint, seen.open * 1e3, b.lost[.Lock] / 1e3, b.lost[.Damping] / 1e3, b.lost[.Stops] / 1e3, b.lost[.Give] / 1e3, b.rounding / 1e3)
		fell := WEIGHT * (from + 0.6 - y.m.power.legs[0].rod)
		testing.expect(t, b.lost[.Give] > 0 && b.lost[.Give] < 0.25 * fell && b.rounding > -0.01 * fell && b.rounding < 0.1 * fell)
		testing.expect(t, seen.tilt < 5 && tilt < 0.2 && end > 1.2)
		testing.expect(t, seen.open < 0.04)
		testing.expect(t, missing(&y.m.power, &y.d.power, first) < 1e-9)
	}
}

// Saved in the middle of a landing, thrown away and loaded: from there both runs are the same to the bit.
@(test)
goes_on_the_same_after_loading :: proc(t: ^testing.T) {
	a, b: Yard
	yard(t, &a, 0.6, 0.8)
	defer physics.destroy(&a.w)
	yard(t, &b, 0.5)
	defer physics.destroy(&b.w)
	seen: Seen
	hold(t, &a, 40, &seen)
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

// Only joints, valves and locks move the machine. No line of the package may move a body in any other way.
@(test)
nothing_moves_it_from_outside :: proc(t: ^testing.T) {
	seen := 0
	for file in #load_directory(".") {
		if !strings.has_suffix(file.name, ".odin") || strings.has_suffix(file.name, "_test.odin") do continue
		seen += 1
		for call in ([]string{"push", "set_motion", "set_place", "set_gravity"}) {
			testing.expectf(t, !strings.contains(string(file.data), strings.concatenate({"physics.", call}, context.temp_allocator)), "%v calls %v", file.name, call)
		}
	}
	testing.expect(t, seen >= 4)
}

// A fast controller used to increase the position gain every time the
// step was divided. With quiet feet the roll grew until a leg lifted.
@(test)
stands_at_high_rates :: proc(t: ^testing.T) {
	for parts in ([3]int{2, 4, 8}) {
		y: Yard
		yard(t, &y, 0.25, grip = 0.8, sub_steps = parts)
		defer physics.destroy(&y.w)
		dt :: 1.0/240
		for tick in 0..<240*12 {
			poses := stand(&y.m, &y.w, &y.d, METRE)
			testing.expect_value(t, before(&y.m, &y.w, &y.d, &poses, dt, METRE), physics.Error.None)
			testing.expect_value(t, physics.step(&y.w, dt), physics.Error.None)
			after(&y.m, &y.w, &y.d, dt, METRE)
			at, tilt := chassis(&y)
			if at < 1.3 || tilt > 2 {
				testing.expectf(t, false, "%d parts, tick %d, height %.3f tilt %.3f", parts, tick, at, tilt)
				break
			}
		}
	}
}

// The servo setting is saved too. Put the old setting back before
// comparing all the other bytes of the two worlds.
@(test)
same_position_drive_at_sixty :: proc(t: ^testing.T) {
	old: []byte
	for i in 0..<2 {
		y: Yard
		yard(t, &y, 0.5, grip = 0.8)
		defer physics.destroy(&y.w)
		if i == 0 do y.d.position_rate = 0
		go(t, &y, {move = {1, 0}}, 240)
		for j in 0..<joints(&y.m) {
			n := y.m.first + u64(j)
			drive, ok := physics.drive_of(&y.w, n)
			testing.expect(t, ok)
			if drive.motor.mode == .Position do testing.expect_value(t, drive.motor.rate, y.d.position_rate)
			drive.motor.rate = 0
			testing.expect_value(t, physics.set_drive(&y.w, n, drive), physics.Error.None)
		}
		data, err := physics.save(&y.w, context.temp_allocator)
		testing.expect_value(t, err, physics.Error.None)
		if i == 0 do old = data
		else do testing.expect(t, slice.equal(old, data))
	}
}
