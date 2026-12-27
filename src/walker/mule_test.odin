// SPDX-License-Identifier: GPL-2.0-or-later
package walker

import "core:testing"
import "../lib/physics"

@(private = "file")
drive :: proc(t: ^testing.T, name: string, d: Design, turns: bool) {
	y: Yard
	bent_yard(t, &y, d)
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
	if !turns do testing.expectf(t, r.speed > 0.95 * d.gait.forward, "%s: only %.2f m/s", name, r.speed)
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
	d := MULE
	d.gait.beat, d.gait.forward = 0.62, 0.8
	drive(t, "first gear", d, true)
}
