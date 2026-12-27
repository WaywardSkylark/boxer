// SPDX-License-Identifier: GPL-2.0-or-later
package walker

import "core:log"
import "core:math"
import "core:math/linalg"
import "core:testing"
import "../lib/physics"

@(test)
oil_stride :: proc(t: ^testing.T) {
	during: [3]f64
	for run in 0..<3 {
		d := loader(run != 0)
		h: Hydraulic
		w: physics.World
		testing.expect_value(t, physics.init(&w, {gravity = {0,0,-9.8*METRE}, metre = METRE}), physics.Error.None)
		defer physics.destroy(&w)
		ground := [?]physics.Shape{{solid = physics.Box{{1024,1024,METRE}}, place = {at = {0,0,-METRE}, turn = 1}, friction = 0.9}}
		_, err := physics.create(&w, {number = 1, kind = .Fixed, place = physics.HERE, shapes = ground[:]})
		testing.expect_value(t, err, physics.Error.None)
		high := height_over_ground(&d.frame, d.frame.stands - d.frame.ankle)
		testing.expect_value(t, build_hydraulic(&h, &w, &d, 100, {{0,0,f32(high)*METRE},1}, METRE), physics.Error.None)

		// Fill standing for one second. Walk for sixteen, then release.
		// The last run raises the pallet three seconds into the walk.
		f: Feel
		shared, limited := 0, 0
		for i in 0..<1260 {
			reserve := h.oil.shaft
			if i < 60 {
				err = before_hydraulic(&h, &w, &d, d.frame.stands, 0, DT, METRE)
			} else {
				wish: Wish
				if i < 1020 do wish.move.x = 1
				height := d.stroke if run == 2 && i >= 240 else 0.0
				err = walk_oil(&h, &w, &d, wish, height, DT, METRE)
			}
			testing.expect_value(t, err, physics.Error.None)
			testing.expect_value(t, physics.step(&w, DT), physics.Error.None)
			testing.expect(t, after_hydraulic(&h, &w, &d, DT, METRE))
			testing.expect(t, reserve - h.oil.shaft <= d.supply.shaft * DT + 1e-6)
			testing.expect(t, h.used <= h.granted + 1e-12 && h.granted <= d.supply.delivery + 1e-12)
			rails: [Oil_Rail]f64
			for grant, j in h.grants do rails[h.asks[j].rail] += grant.volume
			if rails[.Low] > 0 && rails[.High] > 0 do shared += 1
			if h.granted + 1e-8 < h.asked do limited += 1
			f = feel(&h.body, &w, &d.frame, METRE)
			if f.middle.z < 0.65 || abs(f.pitch) > 0.6 || abs(f.roll) > 0.6 {
				testing.expectf(t, false, "run %d fell at %d", run, i)
				return
			}
			if i == 239 do during[run] = -f.middle.x
			if i == 359 do during[run] += f.middle.x
		}
		_, stored := oil_store(&d.supply, h.oil.oil)
		balance := d.energy - h.oil.shaft - stored - h.work + h.drift
		for heat in h.oil.book.lost do balance -= heat
		log.infof("run %d, %.3f m forward, %.3f m across, %.3f m during lift window, %.3f m ram, %.1f J shaft, %.2f J solver difference, %d shared ticks, %d limited",
			run, f.middle.x, f.middle.y, during[run], h.height, d.energy-h.oil.shaft, h.drift, shared, limited)
		testing.expect(t, abs(balance) < 1e-5 && h.drift < (d.energy-h.oil.shaft)*0.001)
		testing.expect(t, !h.body.gait.walks && f.middle.x > 5 && abs(f.speed.x) < 0.1)
		testing.expect(t, shared > 100 && limited > 0)
		if run == 2 do testing.expect(t, abs(h.height-d.stroke) < 0.005)
	}
	testing.expect(t, during[2] < during[1])
}

// Across a slope, empty and with its cargo, either side up. A flat foot stands on its upper edge there, and one leg is longer than the other.
@(test)
loader_walks_across_a_slope :: proc(t: ^testing.T) {
	for loaded in ([2]bool{false, true}) do for up in ([2]f32{5, -5}) do for wish in ([]Wish{{move = {1, 0}}, {move = {-1, 0}}, {move = {0, 1}}}) {
		gone := slope_ride(t, loaded, {1, 0, 0}, up, wish)
		if wish.move.x != 0 do testing.expect(t, gone.x * wish.move.x > 1.5)
	}
}

// Up and down, and down with a trigger or A held for three seconds. A foot that touches the ground midway costs the oil it needs for the next step.
@(test)
loader_walks_up_and_down_a_slope :: proc(t: ^testing.T) {
	for loaded in ([2]bool{false, true}) {
		up := slope_ride(t, loaded, {0, 1, 0}, -5, {move = {1, 0}})
		down := slope_ride(t, loaded, {0, 1, 0}, 5, {move = {1, 0}})
		testing.expect(t, up.x > 2.5 && down.x > 2.5)
		for press in ([]Wish{{side = {1, 0}}, {side = {0, 1}}, {side = {1, 1}}, {load = 1}}) do slope_ride(t, loaded, {0, 1, 0}, 5, {move = {1, 0}}, press)
	}
}

@(private="file")
slope_ride :: proc(t: ^testing.T, loaded: bool, axis: [3]f32, degrees: f32, wish: Wish, press: Wish = {}) -> (gone: [3]f64) {
	d := loader(loaded)
	h: Hydraulic
	w: physics.World
	testing.expect_value(t, physics.init(&w, {gravity = {0,0,-9.8*METRE}, metre = METRE}), physics.Error.None)
	defer physics.destroy(&w)
	turn := linalg.quaternion_angle_axis_f32(math.to_radians(degrees), axis)
	ground := [?]physics.Shape{{solid = physics.Box{{1024,1024,METRE}}, place = {at = linalg.quaternion_mul_vector3(turn, [3]f32{0,0,-METRE}), turn = turn}, friction = 0.9}}
	_, err := physics.create(&w, {number = 1, kind = .Fixed, place = physics.HERE, shapes = ground[:]})
	testing.expect_value(t, err, physics.Error.None)
	high := height_over_ground(&d.frame, d.frame.stands - d.frame.ankle)
	testing.expect_value(t, build_hydraulic(&h, &w, &d, 100, {{0,0,f32(high)*METRE},1}, METRE), physics.Error.None)
	h.oil.oil = h.target
	from, f: Feel
	for i in 0..<660 {
		asks := wish if i >= 60 else {}
		if i >= 180 && i < 360 do asks.side, asks.load = press.side, press.load
		testing.expect_value(t, walk_oil(&h, &w, &d, asks, 0, DT, METRE), physics.Error.None)
		testing.expect_value(t, physics.step(&w, DT), physics.Error.None)
		testing.expect(t, after_hydraulic(&h, &w, &d, DT, METRE))
		f = feel(&h.body, &w, &d.frame, METRE)
		if i == 60 do from = f
		if abs(f.pitch) > 0.6 || abs(f.roll) > 0.6 || f.middle.z - min(f.ankles[0].z, f.ankles[1].z) < 0.6 {
			testing.expectf(t, false, "loaded %v, %v degrees around %v, %v, %v: it fell at %d", loaded, degrees, axis, wish.move, press, i)
			break
		}
	}
	gone = f.at - from.at
	log.infof("loaded %v, %v degrees around %v, %v, %v %v: %.2f m ahead, %.2f m to the left", loaded, degrees, axis, wish.move, press.side, press.load, gone.x, gone.y)
	return
}

// A toe that hangs down while its leg is tilted and turned drags over the ground midway. On rubber it holds there, and that ends in a fall.
@(test)
loader_swings_clear_of_the_ground :: proc(t: ^testing.T) {
	d := loader(false)
	h: Hydraulic
	w: physics.World
	testing.expect_value(t, physics.init(&w, {gravity = {0, 0, -9.8 * METRE}, metre = METRE}), physics.Error.None)
	defer physics.destroy(&w)
	ground := [?]physics.Shape{{solid = physics.Box{{1024, 1024, METRE}}, place = {at = {0, 0, -METRE}, turn = 1}, friction = 0.8}}
	physics.create(&w, {number = 1, kind = .Fixed, place = physics.HERE, shapes = ground[:]})
	high := height_over_ground(&d.frame, d.frame.stands - d.frame.ankle)
	testing.expect_value(t, build_hydraulic(&h, &w, &d, 100, {{0, 0, f32(high) * METRE}, 1}, METRE), physics.Error.None)
	h.oil.oil = h.target
	steps, scuffs := 0, 0
	off, scuffed: bool
	for i in 0 ..< 900 {
		testing.expect_value(t, walk_oil(&h, &w, &d, {move = {1 if i >= 60 else 0, 0}}, 0, DT, METRE), physics.Error.None)
		testing.expect_value(t, physics.step(&w, DT), physics.Error.None)
		testing.expect(t, after_hydraulic(&h, &w, &d, DT, METRE))
		g := &h.body.gait
		if g.off && !off do steps, scuffed = steps + 1, false
		off = g.off
		if !g.off || g.time < 0.12 || g.time > 0.22 || scuffed do continue
		if load, _ := on_foot(&h.body, &w, 1 - g.stance, METRE); load > 0 do scuffs, scuffed = scuffs + 1, true
	}
	testing.expectf(t, steps > 30 && scuffs * 10 <= steps, "%d of %d steps touch the ground midway", scuffs, steps)
}
