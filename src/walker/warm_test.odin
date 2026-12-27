// SPDX-License-Identifier: GPL-2.0-or-later
package walker

import "core:log"
import "core:testing"
import "../lib/physics"

@(test)
hot_motor_gets_weaker :: proc(t: ^testing.T) {
	d := FINCH
	hock := d.joints[.Hock].motor
	ever := HOT / (d.warm.inside + d.warm.outside)
	warm: Warm
	seconds := 0.0
	for ; warm.winding < WARM && seconds < 1000; seconds += DT do warm_step(&d.warm, &warm, hock.heat * DT, DT)
	log.infof("the hock at full torque is warm after %.1f s, and for ever it holds %.0f Nm with %.0f W", seconds, hock.torque * warm_share(&d.warm, hock, {winding = HOT}), ever)
	testing.expect(t, seconds > 15 && seconds < 40)
	testing.expect(t, warm_share(&d.warm, hock, {winding = WARM}) == 1)
	testing.expect(t, abs(hock.torque * warm_share(&d.warm, hock, {winding = HOT}) - 274.4) < 1)
	testing.expect(t, warm_share(&d.warm, hock, {winding = 5 * HOT}) == warm_share(&d.warm, hock, {winding = HOT}))
	// A design that says nothing of heat has none.
	none: Warm_Def
	testing.expect(t, warm_share(&none, hock, {winding = 5 * HOT}) == 1)
	// With what it can hold for ever it comes to rest right at the hot end.
	warm = {}
	for _ in 0 ..< 60 * 60 * 180 do warm_step(&d.warm, &warm, ever * DT, DT)
	testing.expectf(t, abs(warm.winding - HOT) < 1, "%.1f K", warm.winding)
}

// Only what a full battery refuses gets into the winding, beside the heat of the torque.
@(test)
braking_warms_only_with_a_full_battery :: proc(t: ^testing.T) {
	d := FINCH.power
	m := FINCH.joints[.Hock].motor
	p := make_power(&d)
	testing.expect(t, abs(motor_step(&p, &d, m, -100, 0, DT) - 60) < 1e-9)
	p.battery = d.battery - 20
	testing.expect(t, abs(motor_step(&p, &d, m, -100, 0, DT) - 40) < 1e-9)
	p.battery = d.battery / 2
	testing.expect(t, abs(motor_step(&p, &d, m, -100, 0, DT)) < 1e-9)
	testing.expect(t, abs(motor_step(&p, &d, m, 100, m.torque, 1) - m.heat) < 1e-9)
}

// Crouched it warms more than standing. With all motors hot it still stands.
@(test)
bird_stands_when_hot :: proc(t: ^testing.T) {
	y: Yard
	y.d = FINCH
	testing.expect_value(t, physics.init(&y.w, {gravity = {0, 0, -9.8 * METRE}, metre = METRE}), physics.Error.None)
	defer physics.destroy(&y.w)
	ground := [?]physics.Shape{{solid = physics.Box{{4096, 4096, 32}}, place = {at = {0, 0, -32}, turn = 1}, friction = 0.9}}
	_, err := physics.create(&y.w, {number = 1, kind = .Fixed, place = physics.HERE, shapes = ground[:]})
	testing.expect_value(t, err, physics.Error.None)
	rod := y.d.stands - y.d.ankle
	testing.expect_value(t, build(&y.m, &y.w, &y.d, 100, {{0, 0, f32(height_over_ground(&y.d, rod)) * METRE}, 1}, METRE, rod), physics.Error.None)
	first := stored(&y.m.power, &y.d.power)
	ride :: proc(t: ^testing.T, y: ^Yard, wish: Wish, steps: int) -> (height, tilt: f64) {
		for _ in 0 ..< steps {
			poses := steer(&y.m, &y.w, &y.d, wish, DT, METRE)
			testing.expect_value(t, before(&y.m, &y.w, &y.d, &poses, DT, METRE), physics.Error.None)
			testing.expect_value(t, physics.step(&y.w, DT), physics.Error.None)
			after(&y.m, &y.w, &y.d, DT, METRE)
			high, leans := chassis(y)
			height, tilt = high, max(tilt, leans)
		}
		return
	}
	hottest :: proc(m: ^Machine) -> (most: f64) {
		for leg in m.warm do for w in leg do most = max(most, w.winding)
		return
	}
	stands, _ := ride(t, &y, {}, 600)
	standing := hottest(&y.m)
	low, _ := ride(t, &y, {load = 1}, 600)
	crouched := hottest(&y.m)
	testing.expect(t, standing > 0 && crouched > 2 * standing)
	// shortcut: only standing. Crouched the hock needs more than a hot motor can hold, and it tips over; test that too when it gets up by itself.
	ride(t, &y, {}, 300)
	for &leg in y.m.warm do for &w in leg do w = {HOT, HOT}
	hot, tilt := ride(t, &y, {}, 1200)
	log.infof("10 s standing: %.2f K; crouched: %.2f K. Hips at %.2f m, crouched %.2f; hot %.2f, leaned %.1f degrees at most", standing, crouched, stands, low, hot, tilt)
	testing.expect(t, tilt < 1 && abs(hot - stands) < 0.01)
	testing.expect(t, missing(&y.m.power, &y.d.power, first) < 1e-9)
}
