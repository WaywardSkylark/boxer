// SPDX-License-Identifier: GPL-2.0-or-later
package walker

import "core:hash"
import "core:log"
import "core:slice"
import "core:testing"
import "../lib/physics"

// Everything the engine's side has, with all that went out of it.
@(private = "file")
engine_side :: proc(m: ^Machine, d: ^Design) -> (sum: f64) {
	s := &m.shaft
	sum = stored_in_shaft(s, &d.shaft) + in_cranks(m, d) + m.swung + m.levered + m.power.book.dynamo + s.book.rounding
	for l in s.book.lost do sum += l
	for &c in m.cams do sum += in_cam(&c, &d.cam) + c.given + c.rounding
	return
}

@(test)
walks_on_cranks :: proc(t: ^testing.T) {
	for cargo in ([]f64{0, 200}) {
		d := MULE
		d.chassis[0].mass += cargo
		y: Yard
		bent_yard(t, &y, d)
		defer physics.destroy(&y.w)
		first, battery := engine_side(&y.m, &d), stored(&y.m.power, &d.power)
		go(t, &y, {}, 30)
		start := go(t, &y, {move = {1, 0}}, 420)
		bend := go(t, &y, {move = {1, 0}, look = {0.5, 0}}, 240)
		turns := y.m.shaft.speed * 9.5493
		halt(t, &y)
		log.infof("%v kg of cargo: %.2f m/s, leans %.1f degrees; fuel %.0f J, from the battery %.0f; to the hips by cranks %.0f and levers %.0f, to the knees %.0f; %.0f turns a minute", cargo, start.last, max(start.tilt, bend.tilt), d.shaft.fuel - y.m.shaft.fuel, battery - stored(&y.m.power, &d.power), y.m.swung, y.m.levered, y.m.cams[0].given + y.m.cams[1].given, turns)
		testing.expect(t, !start.fell && !bend.fell && start.last > 1.05)
		testing.expect(t, abs(engine_side(&y.m, &d) - first) < 1e-3)
		testing.expect(t, missing(&y.m.power, &d.power, battery) < 1e-9)
	}
}

// The cranks give the beat: another gear, or an engine that turns slower, makes other steps.
@(test)
gear_gives_the_beat :: proc(t: ^testing.T) {
	step :: proc(t: ^testing.T, y: ^Yard) -> f64 {
		steps, was := 0, y.m.gait.stance
		for _ in 0 ..< 360 {
			if r := go(t, y, {move = {0.6, 0}}, 1); r.fell {
				testing.expect(t, false, "it fell")
				break
			}
			if y.m.gait.stance != was do steps, was = steps + 1, y.m.gait.stance
		}
		return 6 / f64(max(steps, 1))
	}
	y: Yard
	bent_yard(t, &y, MULE)
	defer physics.destroy(&y.w)
	go(t, &y, {move = {0.6, 0}}, 180)
	second := step(t, &y)
	y.m.order.gear = 0
	first := step(t, &y)
	y.m.order.gear = 1
	again := step(t, &y)
	log.infof("a step takes %.2f s in second gear, %.2f in first, %.2f in second again", second, first, again)
	testing.expect(t, first > second * 1.12 && abs(again - second) < 0.05)
	halt(t, &y)
}

@(test)
walks_on_the_same_on_cranks :: proc(t: ^testing.T) {
	a, b: Yard
	bent_yard(t, &a, MULE)
	defer physics.destroy(&a.w)
	bent_yard(t, &b, MULE)
	defer physics.destroy(&b.w)
	wish := Wish{move = {0.8, 0}, look = {0.3, 0}}
	go(t, &a, wish, 250)
	saved, err := physics.save(&a.w)
	defer delete(saved)
	testing.expect_value(t, err, physics.Error.None)
	_, err = physics.load(&b.w, saved)
	testing.expect_value(t, err, physics.Error.None)
	b.m = a.m
	one, two := go(t, &a, wish, 200), go(t, &b, wish, 200)
	testing.expect(t, !one.fell && one == two)
	x, _ := physics.save(&a.w)
	defer delete(x)
	z, _ := physics.save(&b.w)
	defer delete(z)
	testing.expect(t, slice.equal(x, z) && a.m == b.m)
	log.infof("checksum %x", hash.crc64_xz(x))
}
