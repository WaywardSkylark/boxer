// SPDX-License-Identifier: GPL-2.0-or-later
package walker

import "core:math"
import "core:testing"
import "../lib/physics"

@(test)
hydraulic_stand :: proc(t: ^testing.T) {
	// First the bare machine, then the same cargo with the ram
	// closed, moving on its own and moving during the rise.
	times: [4]int
	for run in 0..<4 {
		w: physics.World
		d := loader(run != 0)
		h: Hydraulic
		testing.expect_value(t, physics.init(&w, {gravity = {0,0,-9.8*METRE}, metre = METRE}), physics.Error.None)
		defer physics.destroy(&w)
		ground := [?]physics.Shape{{solid = physics.Box{{1024,1024,METRE}}, place = {at = {0,0,-METRE}, turn = 1}, friction = 0.9}}
		_, err := physics.create(&w, {number = 1, kind = .Fixed, place = physics.HERE, shapes = ground[:]})
		testing.expect_value(t, err, physics.Error.None)
		high := height_over_ground(&d.frame, d.frame.stands - d.frame.ankle)
		place := physics.Place{{0,0,f32(high*METRE)},1}
		testing.expect_value(t, build_hydraulic(&h, &w, &d, 100, place, METRE), physics.Error.None)
		f := feel(&h.body, &w, &d.frame, METRE)
		testing.expect(t, abs(f.mass-600) < 0.01)
		if run > 0 {
			cargo, ok := physics.find(&w, h.lift)
			testing.expect(t, ok)
			kg, _, _ := physics.mass_of(&w, cargo)
			testing.expect(t, abs(kg-200) < 0.01)
		}
		limited := 0
		for i in 0..<600 {
			length := d.frame.reach.x if 120 <= i && i < 300 else d.frame.stands
			raise := run == 2 && i >= 420 || run == 3 && i >= 300
			height := d.stroke if raise else 0.0
			start := h.oil.shaft
			testing.expect_value(t, before_hydraulic(&h, &w, &d, length, height, DT, METRE), physics.Error.None)
			testing.expect_value(t, physics.step(&w, DT), physics.Error.None)
			testing.expect(t, after_hydraulic(&h, &w, &d, DT, METRE))
			f = feel(&h.body, &w, &d.frame, METRE)
			if i >= 300 && h.asked > h.granted + 1e-8 do limited += 1
			if i >= 300 && f.middle.z > high-0.02 && times[run] == 0 do times[run] = i-299
			testing.expect(t, abs(f.pitch) < math.to_radians(f64(8)) && abs(f.roll) < math.to_radians(f64(8)))
			testing.expect(t, h.used <= h.granted + 1e-12 && h.granted <= d.supply.delivery + 1e-12)
			testing.expect(t, start - h.oil.shaft <= d.supply.shaft * DT + 1e-6)
			_, stored_oil := oil_store(&d.supply, h.oil.oil)
			balance := d.energy - h.oil.shaft - stored_oil - h.work + h.drift
			for heat in h.oil.book.lost do balance -= heat
			testing.expect(t, abs(balance) < 1e-5)
			testing.expect(t, h.drift < 5)
			if i == 119 || i == 299 || i == 599 {
				testing.expectf(t, abs(f.middle.z - (high + length - d.frame.stands)) < 0.025, "run %d tick %d height %.4f", run, i, f.middle.z)
				testing.expect(t, abs(h.height-height) < 0.005)
			}
		}
		testing.expect(t, times[run] > 0 && limited > 0)
		if run == 2 do testing.expectf(t, abs(h.lift_work-706) < 10, "lift work %.3f", h.lift_work)
	}
	testing.expectf(t, times[3] > times[1], "ticks to rise: %v", times)
}

// With the accumulator empty, a closed valve can hold but the lift
// cannot climb. The load has its own mass even with the pump stopped.
@(test)
hydraulic_empty :: proc(t: ^testing.T) {
	w: physics.World
	d := loader(true)
	h: Hydraulic
	d.energy = 0
	testing.expect_value(t, physics.init(&w, {gravity = {0,0,-9.8*METRE}, metre = METRE}), physics.Error.None)
	defer physics.destroy(&w)
	ground := [?]physics.Shape{{solid = physics.Box{{1024,1024,METRE}}, place = {at = {0,0,-METRE}, turn = 1}, friction = 0.9}}
	_, err := physics.create(&w, {number = 1, kind = .Fixed, place = physics.HERE, shapes = ground[:]})
	testing.expect_value(t, err, physics.Error.None)
	high := height_over_ground(&d.frame, d.frame.stands - d.frame.ankle)
	testing.expect_value(t, build_hydraulic(&h, &w, &d, 100, {{0,0,f32(high)*METRE},1}, METRE), physics.Error.None)
	for _ in 0..<120 {
		testing.expect_value(t, before_hydraulic(&h, &w, &d, d.frame.stands, d.stroke, DT, METRE), physics.Error.None)
		testing.expect_value(t, physics.step(&w, DT), physics.Error.None)
		testing.expect(t, after_hydraulic(&h, &w, &d, DT, METRE))
		testing.expect(t, h.asked > 0 && h.granted == 0 && h.used == 0 && h.oil.oil == 0)
	}
	testing.expect(t, abs(h.height) < 0.005)
}
