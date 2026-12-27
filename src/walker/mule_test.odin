// SPDX-License-Identifier: GPL-2.0-or-later
package walker

import "core:math/linalg"
import "core:testing"
import "../lib/physics"

@(private = "file")
drive :: proc(t: ^testing.T, name: string, d: Design, turns: bool, ground := 0.9, fast := 1.1, gear := 1) {
	y: Yard
	bent_yard(t, &y, d, ground = ground)
	y.m.order.gear = gear
	defer physics.destroy(&y.w)
	hold: Walked = go(t, &y, {}, 60)
	testing.expectf(t, !hold.fell, "%s: fell while it stood", name)
	r := go(t, &y, {move = {1, 0}}, 480)
	state := u32(7)
	for i := 0; i < 10 && turns && !r.fell; i += 1 {
		state = state * 1664525 + 1013904223
		r = go(t, &y, {move = {1, 0}, look = {f64(int(state >> 16) % 5 - 2) / 2, 0}}, 50)
	}
	if !turns && !r.fell do r = go(t, &y, {move = {1, 0}}, 480)
	testing.expectf(t, !r.fell, "%s: it fell", name)
	if !turns && ground > 0.5 do testing.expectf(t, r.speed > fast, "%s: only %.2f m/s", name, r.speed)
	if !r.fell do halt(t, &y)
}

@(test)
mule_walks_in_second_gear :: proc(t: ^testing.T) {
	loaded := MULE
	loaded.chassis[0].mass += 200
	drive(t, "empty", MULE, false)
	drive(t, "200 kg of cargo", loaded, false)
	drive(t, "empty, steering", MULE, true)
	drive(t, "200 kg of cargo, steering", loaded, true)
}

@(test)
mule_walks_in_first_gear :: proc(t: ^testing.T) {
	drive(t, "first gear", in_gear(0), true, gear = 0)
}

@(private = "file")
in_gear :: proc(gear: int) -> (d: Design) {
	d = MULE
	gears := MULE_GEARS
	d.gait.beat, d.gait.forward = gears[gear].beat, gears[gear].forward
	return
}

@(test)
mule_walks_in_third_gear :: proc(t: ^testing.T) {
	d := in_gear(2)
	d.shaft, d.cam = {}, {}
	d.joints[.Forward].motor.fastest, d.joints[.Knee].motor.fastest = 9, 16
	loaded := d
	loaded.chassis[0].mass += 200
	drive(t, "third gear", d, false, fast = 1.3)
	drive(t, "third gear, 200 kg of cargo", loaded, false, fast = 1.3)
	drive(t, "third gear, steering", d, true)
	drive(t, "third gear, wet", d, false, 0.25)
}

// Where the ground holds a quarter of the weight sideways. With the whole stick: it has to find out by itself how fast it may go.
@(test)
mule_walks_on_wet_ground :: proc(t: ^testing.T) {
	loaded := MULE
	loaded.chassis[0].mass += 200
	drive(t, "wet", MULE, false, 0.25)
	drive(t, "wet, 200 kg of cargo", loaded, false, 0.25)
	drive(t, "wet, steering", MULE, true, 0.25)
	// Not promised: at a grip of 0.15 it still falls, about 1 time in 10.
}

// The low gear is slower and takes the cargo up where the second one runs the engine down.
@(test)
mule_climbs_in_first_gear :: proc(t: ^testing.T) {
	d := MULE
	d.chassis[0].mass += 200
	for up in ([]f32{0, 8}) {
		y: Yard
		bent_yard(t, &y, d, slope = {up, 0})
		defer physics.destroy(&y.w)
		y.m.order.gear = 0
		go(t, &y, {}, 60)
		r := go(t, &y, {move = {1, 0}}, 300)
		slowest, had := 1.0, y.m.power.battery
		for i := 0; i < 30 && !r.fell; i += 1 {
			r = go(t, &y, {move = {1, 0}}, 10)
			slowest = min(slowest, y.m.shaft.speed / d.shaft.cruise)
		}
		drain := (had - y.m.power.battery) / 5
		testing.expectf(t, drain < 300, "%v degrees up: the dynamo doesn't keep up, %.0f W from the battery", up, drain)
		speed := linalg.length(feel(&y.m, &y.w, &y.d, METRE).speed.xy)
		testing.expectf(t, !r.fell && slowest > 0.8 && speed > 0.6 && speed < 1.05, "%v degrees up: fell %v, %.2f m/s, the engine down to %.2f", up, r.fell, speed, slowest)
	}
}

// Standing, both triggers run the engine up and one turns it on the spot, once the engine has its turns.
@(test)
mule_answers_triggers_standing :: proc(t: ^testing.T) {
	for side in ([][2]f64{{1, 1}, {1, 0}, {0, 1}}) {
		y: Yard
		bent_yard(t, &y, MULE)
		defer physics.destroy(&y.w)
		go(t, &y, {}, 120)
		was := feel(&y.m, &y.w, &y.d, METRE)
		r: Walked
		early := false
		for i := 0; i < 24 && !r.fell; i += 1 {
			stood := !y.m.gait.walks
			r = go(t, &y, {side = side}, 10)
			early |= stood && y.m.gait.walks && y.m.shaft.speed < 0.7 * y.d.shaft.cruise
		}
		turned := linalg.dot(feel(&y.m, &y.w, &y.d, METRE).forward, was.left)
		testing.expectf(t, !r.fell && !early, "%v: fell %v, stepped before the engine was ready %v", side, r.fell, early)
		if side == 1 do testing.expectf(t, !y.m.gait.walks && y.m.shaft.speed > 1.1 * y.d.shaft.cruise, "both: walks %v, %.0f rad/s", y.m.gait.walks, y.m.shaft.speed)
		else do testing.expectf(t, turned * (side.y - side.x) > 0.3, "%v: turned %.2f", side, turned)
	}
}
