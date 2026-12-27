// SPDX-License-Identifier: GPL-2.0-or-later
package walker

import "core:testing"
import "../lib/physics"

@(private = "file")
drive :: proc(t: ^testing.T, name: string, d: Design, turns: bool, ground := 0.9, fast := 1.2, gear := 1) {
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
