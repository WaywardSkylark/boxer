// SPDX-License-Identifier: GPL-2.0-or-later
package main

import "core:fmt"
import "core:math"
import "core:os"
import "../../src/lib/physics"
import "../../src/walker"

METRE :: 32
DT :: 1.0 / 60

check :: proc(err: physics.Error) {
	if err != .None {
		fmt.eprintln("Stand failed", err)
		os.exit(1)
	}
}

main :: proc() {
	fmt.println("Hip and lift in m, pitch in degrees, flow in L/s, store in MPa and energy in J")
	for run in 0..<4 {
		world: physics.World
		h: walker.Hydraulic
		d := walker.loader(run > 0)
		frame := &d.frame
		check(physics.init(&world, {gravity = {0, 0, -9.8 * METRE}, metre = METRE}))
		defer physics.destroy(&world)
		ground := [?]physics.Shape{{solid = physics.Box{{1024, 1024, METRE}}, place = {at = {0, 0, -METRE}, turn = 1}, friction = 0.9}}
		_, err := physics.create(&world, {number = 1, kind = .Fixed, place = physics.HERE, shapes = ground[:]})
		check(err)
		start := walker.height_over_ground(frame, frame.stands - frame.ankle)
		check(walker.build_loader(&h, &world, &d, 100, {{0, 0, f32(start) * METRE}, 1}, METRE))
		names := [?]string{"Empty", "200 kg held", "200 kg lifted after rising", "200 kg lifted while rising"}
		fmt.println()
		fmt.println(names[run])
		fmt.println("time    hip   pitch   lift  asked  grant   used   pump  store   shaft")
		rise, limited, filled := 0, 0, 0
		for tick in 0..<600 {
			length := frame.reach.x if tick >= 120 && tick < 300 else frame.stands
			raise := run == 2 && tick >= 420 || run == 3 && tick >= 300
			lift := d.stroke if raise else 0.0
			had := h.oil.oil
			check(walker.before_hydraulic(&h, &world, &d, length, lift, DT, METRE))
			check(physics.step(&world, DT))
			if !walker.after_hydraulic(&h, &world, &d, DT, METRE) do check(.Bad_Value)
			f := walker.feel(&h.body, &world, frame, METRE)
			reading := walker.flow_reading(&h, &d)
			if filled == 0 && h.oil.oil >= h.target do filled = tick + 1
			if tick >= 300 {
				if f.middle.z > start - 0.02 && rise == 0 do rise = tick - 299
				if reading.limited do limited += 1
			}
			if tick%15 == 14 || tick == 0 {
				pump := h.used + (h.oil.oil - had)/DT
				fmt.printf("%5.2f %5.3f %7.2f %6.3f %6.3f %6.3f %6.3f %6.3f %6.2f %7.0f %s\n",
					f64(tick+1)*DT, f.middle.z, math.to_degrees(f.pitch), reading.height, reading.asked*1000, reading.granted*1000,
					reading.used*1000, pump*1000, reading.pressure/1e6, d.energy-h.oil.shaft, "NOT ENOUGH OIL FLOW" if reading.limited else "")
			}
		}
		_, stored := walker.oil_store(&d.supply, h.oil.oil)
		loss := h.oil.book.lost
		fmt.printf("Fill %.3f s, rise %.3f s, flow limited after crouch %.3f s\n", f64(filled)*DT, f64(rise)*DT, f64(limited)*DT)
		fmt.printf("Stored %.1f, motor work %.1f (ram %.1f), heat pump %.1f valve %.1f relief %.1f, solver difference %.4f\n",
			stored, h.work, h.lift_work, loss[.Pump], loss[.Valve_Oil], loss[.Relief], h.drift)
	}
}
