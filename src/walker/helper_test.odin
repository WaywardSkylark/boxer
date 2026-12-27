// SPDX-License-Identifier: GPL-2.0-or-later
package walker

import "core:hash"
import "core:log"
import "core:testing"
import "../lib/physics"

Helped :: struct {
	sum:     u64,        // of the whole physics at the end
	least:   f64,        // the lowest speed it allowed
	far:     f64,
	fell:    bool,
}

@(private = "file")
helped :: proc(t: ^testing.T, d: Design, help: Help, steps: int, warm := 0.0, slope: [2]f32 = 0) -> (r: Helped) {
	y: Yard
	if .Knee in d.has do bent_yard(t, &y, d, slope = slope)
	else do yard(t, &y, 0.5, slope = slope)
	defer physics.destroy(&y.w)
	for &leg in y.m.warm do for &motor in leg do motor = {warm, max(warm - 10, 0)}
	y.m.helper.pace = help
	go(t, &y, {}, 60)
	r.least = NONE
	for _ in 0 ..< steps {
		one := go(t, &y, {move = {1, 0}, run = 1}, 1)
		r.far += one.far.x
		r.least = min(r.least, y.m.helper.allowed)
		if one.fell {
			r.fell = true
			break
		}
	}
	saved, _ := physics.save(&y.w)
	defer delete(saved)
	r.sum = hash.crc64_xz(saved)
	return
}

@(private = "file")
helped_oil :: proc(t: ^testing.T, help: Help) -> (r: Helped) {
	d := loader(false)
	h: Hydraulic
	w: physics.World
	testing.expect_value(t, physics.init(&w, {gravity = {0, 0, -9.8 * METRE}, metre = METRE}), physics.Error.None)
	defer physics.destroy(&w)
	ground := [?]physics.Shape{{solid = physics.Box{{1024, 1024, METRE}}, place = {at = {0, 0, -METRE}, turn = 1}, friction = 0.9}}
	_, err := physics.create(&w, {number = 1, kind = .Fixed, place = physics.HERE, shapes = ground[:]})
	testing.expect_value(t, err, physics.Error.None)
	high := height_over_ground(&d.frame, d.frame.stands - d.frame.ankle)
	testing.expect_value(t, build_hydraulic(&h, &w, &d, 100, {{0, 0, f32(high) * METRE}, 1}, METRE), physics.Error.None)
	h.oil.oil = h.target
	h.body.helper.pace = help
	r.least = NONE
	for i in 0 ..< 660 {
		testing.expect_value(t, walk_oil(&h, &w, &d, {move = {1, 0}} if i >= 60 else {}, 0, DT, METRE), physics.Error.None)
		testing.expect_value(t, physics.step(&w, DT), physics.Error.None)
		testing.expect(t, after_hydraulic(&h, &w, &d, DT, METRE))
		r.least = min(r.least, h.body.helper.allowed)
	}
	r.far = feel(&h.body, &w, &d.frame, METRE).at.x
	saved, _ := physics.save(&w)
	defer delete(saved)
	r.sum = hash.crc64_xz(saved)
	return
}

// On level, dry ground with cool motors nobody notices the helper.
@(test)
pace_leaves_a_good_way_alone :: proc(t: ^testing.T) {
	names := [?]string{"Hare", "Finch", "Mule"}
	for d, i in ([?]Design{HARE, FINCH, MULE}) {
		off, on := helped(t, d, .Off, 900), helped(t, d, .On, 900)
		log.infof("%s: %.1f m, checksum %x", names[i], on.far, on.sum)
		testing.expectf(t, off == on && on.least == NONE && !on.fell && on.far > 5, "%s: off %v, on %v", names[i], off, on)
	}
	off, on := helped_oil(t, .Off), helped_oil(t, .On)
	log.infof("Loader: %.1f m, checksum %x", on.far, on.sum)
	testing.expectf(t, off == on && on.least == NONE && on.far > 2, "Loader: off %v, on %v", off, on)
}

// Motors this hot can't carry it at full speed. It stops, and only says so when the rider wants to hear it only.
@(test)
pace_stops_with_hot_motors :: proc(t: ^testing.T) {
	off, warn, on := helped(t, FINCH, .Off, 900, 85), helped(t, FINCH, .Warn, 900, 85), helped(t, FINCH, .On, 900, 85)
	log.infof("off %v, on %v", off, on)
	testing.expect(t, off.fell && !on.fell && on.least == 0)
	testing.expect(t, warn.sum == off.sum && warn.far == off.far && warn.least < 0.8)
}

@(test)
pace_goes_slower_on_a_slope :: proc(t: ^testing.T) {
	off, on := helped(t, HARE, .Off, 600, slope = {1.9, 0}), helped(t, HARE, .On, 600, slope = {1.9, 0})
	log.infof("off %v, on %v", off, on)
	testing.expect(t, !on.fell && on.least == HARE.pace.slow && on.far < off.far)
}
