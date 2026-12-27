// SPDX-License-Identifier: GPL-2.0-or-later
package walker

import "core:hash"
import "core:log"
import "core:math/linalg"
import "core:slice"
import "core:testing"
import "../lib/physics"

@(private = "file")
Pace :: struct {
	name: string,
	wish: Wish,
	push: [3]f32,              // kg m/s, after eight seconds
}

Kind :: enum {Knee, Knee_On_Boards, Hock}

@(private = "file")
paces :: proc(t: ^testing.T, kind: Kind, ways: []Pace, slope: [2]f32 = 0) {
	for way in ways {
		d := bird() if kind == .Hock else bent()
		d.flat = kind == .Knee_On_Boards
		if d.flat do d.gait.beat, d.gait.lift, d.gait.pull = 0.36, 0.06, 0.12      // a toe catches the ground on longer, higher steps
		y: Yard
		bent_yard(t, &y, d, slope = slope)
		defer physics.destroy(&y.w)
		first := stored(&y.m.power, &y.d.power)
		seen: Seen
		hold(t, &y, 60, &seen)
		start := go(t, &y, way.wish, 480)
		if way.push != 0 {
			body, _ := physics.find(&y.w, y.m.first)
			_, centre, _ := physics.mass_of(&y.w, body)
			physics.push(&y.w, body, way.push * METRE, centre)
		}
		r := go(t, &y, way.wish, 720)
		testing.expectf(t, !start.fell && !r.fell, "%v, %s, slope %v: it fell", kind, way.name, slope)
		if start.fell || r.fell do continue
		stop := halt(t, &y)
		log.infof("%v, %s: %.2f m/s, leans %.1f degrees, %.1f kW, peak %.1f; stops in %.1f m",
			kind, way.name, r.speed, max(start.tilt, r.tilt), r.watts / 1e3, max(start.peak, r.peak) / 1e3, linalg.length(stop.far.xy))
		if way.wish.look.x == 0 {
			g := d.gait
			asked := linalg.length([2]f64{way.wish.move.x * (g.forward if way.wish.move.x > 0 else g.back), way.wish.move.y * g.aside})
			testing.expectf(t, abs(r.speed - asked) < 0.1 + 0.1 * asked, "%v, %s: %.2f m/s instead of %.2f", kind, way.name, r.speed, asked)
		}
		testing.expect(t, missing(&y.m.power, &y.d.power, first) < 1e-9)
	}
}

@(private = "file")
STILL :: Pace{"in place", {move = {0.01, 0}}, 0}
@(private = "file")
HALF :: Pace{"half", {move = {0.5, 0}}, 0}
@(private = "file")
FULL :: Pace{"full", {move = {1, 0}}, 0}
@(private = "file")
BACK :: Pace{"backwards", {move = {-1, 0}}, 0}
@(private = "file")
TURN :: Pace{"turning on the spot", {look = {1, 0}}, 0}
@(private = "file")
LEFT :: Pace{"to the left", {move = {0, 1}}, 0}
@(private = "file")
RIGHT :: Pace{"to the right", {move = {0, -1}}, 0}
@(private = "file")
FULL_LEFT :: Pace{"full, turning left", {move = {1, 0}, look = {1, 0}}, 0}
@(private = "file")
FULL_RIGHT :: Pace{"full, turning right", {move = {1, 0}, look = {-1, 0}}, 0}
@(private = "file")
BACK_LEFT :: Pace{"backwards, turning left", {move = {-1, 0}, look = {1, 0}}, 0}
@(private = "file")
FAST_LEFT :: Pace{"0.8 of full, turning left", {move = {0.8, 0}, look = {1, 0}}, 0}
@(private = "file")
FAST_RIGHT :: Pace{"0.8 of full, turning right", {move = {0.8, 0}, look = {-1, 0}}, 0}
@(private = "file")
FULL_ASIDE :: Pace{"full, to the left too", {move = {1, 1}}, 0}

@(test)
paces_on_knees :: proc(t: ^testing.T) {
	paces(t, .Knee, {STILL, HALF, FULL, BACK, TURN, LEFT, RIGHT, FULL_RIGHT, BACK_LEFT})
}
@(test)
paces_on_when_pushed :: proc(t: ^testing.T) {
	paces(t, .Knee, {{"in place, pushed left", {move = {0.01, 0}}, {0, 100, 0}}, {"half, pushed right", {move = {0.5, 0}}, {0, -100, 0}}, {"full, pushed ahead", {move = {1, 0}}, {100, 0, 0}}, {"full, pushed back", {move = {1, 0}}, {-100, 0, 0}}})
}
// Not here, as it still falls: turning at full speed.
@(test)
paces_on_flat_soles :: proc(t: ^testing.T) {
	paces(t, .Knee_On_Boards, {STILL, HALF, FULL, BACK, TURN, LEFT, RIGHT, BACK_LEFT, FAST_LEFT, FAST_RIGHT, FULL_ASIDE})
}
// Not here, as it still falls: faster than 1 m/s, sharper turns at that speed, and flat soles.
@(test)
paces_on_hocks :: proc(t: ^testing.T) {
	paces(t, .Hock, {STILL, HALF, FULL, BACK, TURN, LEFT, RIGHT, FULL_LEFT, FULL_RIGHT, BACK_LEFT, {"half, turning left", {move = {0.5, 0}, look = {1, 0}}, 0}, FULL_ASIDE})
}

// Not here, as they still fall: a hock across a slope, and at full speed or turning up it; flat soles at full speed.
@(test)
paces_up_and_down_slopes :: proc(t: ^testing.T) {
	for slope in ([]([2]f32){{5, 0}, {-5, 0}}) do paces(t, .Knee, {HALF, FULL, BACK, LEFT, TURN}, slope)
}
@(test)
paces_across_a_slope :: proc(t: ^testing.T) {
	paces(t, .Knee, {HALF, FULL, BACK, LEFT, TURN}, {0, 5})
}

// Saved in the middle of a step and loaded into another world: from there the same to the bit.
@(test)
paces_on_the_same_after_loading :: proc(t: ^testing.T) {
	a, b: Yard
	bent_yard(t, &a, bird())
	defer physics.destroy(&a.w)
	bent_yard(t, &b, bird())
	defer physics.destroy(&b.w)
	wish := Wish{move = {0.5, 0.3}}
	go(t, &a, wish, 200)
	saved, err := physics.save(&a.w)
	defer delete(saved)
	testing.expect_value(t, err, physics.Error.None)
	_, err = physics.load(&b.w, saved)
	testing.expect_value(t, err, physics.Error.None)
	b.m = a.m
	one, two := go(t, &a, wish, 300), go(t, &b, wish, 300)
	testing.expect(t, !one.fell && one == two)
	x, _ := physics.save(&a.w)
	defer delete(x)
	z, _ := physics.save(&b.w)
	defer delete(z)
	testing.expect(t, slice.equal(x, z) && a.m == b.m)
	log.infof("checksum %x", hash.crc64_xz(x))
}
