// SPDX-License-Identifier: GPL-2.0-or-later
package walker

import "core:log"
import "core:testing"
import "../lib/physics"

@(private = "file")
leaper :: proc() -> (d: Design) {
	d = bent()
	d.flat = false             // on flat soles two of three still fall
	d.buttons = {dip = 0.08, sinks = 0.45, crouched = 0.8, damping = 1}
	d.hop = HOP
	return
}

@(private = "file")
HOP :: Hop_Def{push = 1.45, rise = 0.6, off = 1.03, lands = 0.95}

// On its cranks, with the engine at its usual turns.
@(private = "file")
mule_leaper :: proc() -> (d: Design) {
	d = MULE
	d.buttons = {dip = 0.12, sinks = 0.2, crouched = 0.6, damping = 1}
	d.hop = HOP
	return
}

// By the hips: `go` takes a deep crouch for a fall.
@(private = "file")
down :: proc(y: ^Yard) -> bool {
	f := feel(&y.m, &y.w, &y.d, METRE)
	return f.axes[2].z < 0.7 || f.middle.z - min(f.ankles[0].z, f.ankles[1].z) < 0.5
}

// Two leaps, from one foot each, and it walks on after them.
@(private = "file")
hops :: proc(t: ^testing.T, d: Design, name: string, wish: Wish, slope: [2]f32 = 0) {
	d := d
	for start in 0 ..< 3 {
		y: Yard
		bent_yard(t, &y, d, slope = slope)
		defer physics.destroy(&y.w)
		first := stored(&y.m.power, &y.d.power)
		seen: Seen
		hold(t, &y, 60 + 7 * start, &seen)
		r := go(t, &y, wish, 300)
		air, flights, fell, tilt := 0, 0, r.fell, r.tilt
		low := wish
		low.load = 1
		for _ in 0 ..< 2 {
			for _ in 0 ..< 60 {
				r = go(t, &y, low, 1)
				fell, tilt = fell || down(&y), max(tilt, r.tilt)
			}
			leap_off(&y.m, &y.d, 1)
			was := y.m.hop.now
			for _ in 0 ..< 180 {
				r = go(t, &y, wish, 1)
				fell, tilt = fell || down(&y), max(tilt, r.tilt)
				if y.m.hop.now == .Flies && was != .Flies do flights += 1
				if was = y.m.hop.now; was == .Flies && y.m.record.load == {} do air += 1
				if fell do break
			}
			if fell do break
		}
		log.infof("%s, slope %v, start %v: %v leaps, %v steps in the air, leans %.1f degrees", name, slope, start, flights, air, tilt)
		testing.expectf(t, !fell && flights == 2 && air >= 4, "%s, slope %v, start %v: fell %v, %v leaps, %v steps in the air", name, slope, start, fell, flights, air)
		testing.expect(t, missing(&y.m.power, &y.d.power, first) < 1e-9)
		if fell do continue
		r = go(t, &y, wish, 240)
		testing.expectf(t, !r.fell && y.m.hop == {}, "%s, slope %v: it doesn't walk on", name, slope)
		if wish.look.x == 0 do testing.expectf(t, r.speed > 0.8 * d.gait.forward, "%s, slope %v: only %.2f m/s afterwards", name, slope, r.speed)
	}
}

@(test)
leaps_out_of_the_walk :: proc(t: ^testing.T) {
	hops(t, leaper(), "straight", {move = {1, 0}})
	hops(t, leaper(), "in a bend", {move = {1, 0}, look = {0.5, 0}})
}

@(test)
leaps_loaded_out_of_the_walk :: proc(t: ^testing.T) {
	d := leaper()
	d.chassis[0].mass += 200
	hops(t, d, "loaded", {move = {1, 0}})
}

@(test)
mule_leaps_out_of_the_walk :: proc(t: ^testing.T) {
	d := mule_leaper()
	hops(t, d, "Mule", {move = {1, 0}})
	hops(t, d, "Mule in a bend", {move = {1, 0}, look = {0.5, 0}})
	d.chassis[0].mass += 200
	hops(t, d, "Mule loaded", {move = {1, 0}})
}

@(test)
leaps_on_a_slope :: proc(t: ^testing.T) {
	hops(t, leaper(), "up", {move = {1, 0}}, {3, 0})
	hops(t, leaper(), "down", {move = {1, 0}}, {-3, 0})
}

// Standing, or without the sizes for it, asking changes nothing.
@(test)
leaps_only_out_of_the_walk :: proc(t: ^testing.T) {
	y: Yard
	bent_yard(t, &y, leaper())
	defer physics.destroy(&y.w)
	seen: Seen
	hold(t, &y, 60, &seen)
	leap_off(&y.m, &y.d, 1)
	testing.expect(t, y.m.hop == {})
	y.d.hop = {}
	go(t, &y, {move = {1, 0}}, 120)
	leap_off(&y.m, &y.d, 1)
	testing.expect(t, y.m.gait.walks && y.m.hop == {})
}
