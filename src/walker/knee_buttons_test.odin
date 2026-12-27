// SPDX-License-Identifier: GPL-2.0-or-later
package walker

import "core:testing"
import "../lib/physics"

@(test)
buttons_oil :: proc(t: ^testing.T) {
	// A second to charge, two to get moving, three on the controls.
	for loaded in ([2]bool{false, true}) {
		control: f64
		for input, run in ([5]Wish{{}, {side = {1, 0}}, {side = {0, 1}}, {side = {1, 1}}, {load = 1}}) {
			d := loader(loaded)
			h: Hydraulic
			w: physics.World
			testing.expect_value(t, physics.init(&w, {gravity = {0, 0, -9.8 * METRE}, metre = METRE}), physics.Error.None)
			defer physics.destroy(&w)
			floor := [?]physics.Shape{{solid = physics.Box{{1024, 1024, METRE}}, place = {at = {0, 0, -METRE}, turn = 1}, friction = 0.9}}
			_, err := physics.create(&w, {number = 1, kind = .Fixed, place = physics.HERE, shapes = floor[:]})
			testing.expect_value(t, err, physics.Error.None)
			high := height_over_ground(&d.frame, d.frame.stands - d.frame.ankle)
			testing.expect_value(t, build_hydraulic(&h, &w, &d, 100, {{0, 0, f32(high) * METRE}, 1}, METRE), physics.Error.None)

			turn, low, up := 0.0, 10.0, 0.0
			for i in 0..<520 {
				if i < 60 {
					err = before_hydraulic(&h, &w, &d, d.frame.stands, 0, DT, METRE)
				} else {
					wish := input if i >= 180 && i < 360 else Wish{}
					wish.move.x = 1
					err = walk_oil(&h, &w, &d, wish, 0, DT, METRE)
				}
				testing.expect_value(t, err, physics.Error.None)
				testing.expect_value(t, physics.step(&w, DT), physics.Error.None)
				testing.expect(t, after_hydraulic(&h, &w, &d, DT, METRE))
				testing.expect(t, h.used <= h.granted + 1e-12 && h.granted <= d.supply.delivery + 1e-12)
				f := feel(&h.body, &w, &d.frame, METRE)
				testing.expectf(t, f.middle.z > 0.6 && abs(f.roll) < 0.6 && abs(f.pitch) < 0.6, "fell on %d, loaded %v at %d", run, loaded, i)
				turn += h.body.assist.turn * DT
				if i >= 180 && i < 360 do low = min(low, f.middle.z)
				if i >= 360 do up = max(up, f.speed.z)
				if i == 359 {
					if run == 0 do control = f.middle.x
					if run == 3 do testing.expect(t, f.middle.x > control + 0.1)
				}
			}
			if run == 1 do testing.expect(t, turn < -0.3)
			if run == 2 do testing.expect(t, turn > 0.3)
			if run == 4 do testing.expect(t, low < 1.07 && up > 0.25 && h.body.buttons.dip == 0)
			_, stored := oil_store(&d.supply, h.oil.oil)
			balance := d.energy - h.oil.shaft - stored - h.work + h.drift
			for heat in h.oil.book.lost do balance -= heat
			testing.expect(t, abs(balance) < 1e-5)
		}
	}
}
