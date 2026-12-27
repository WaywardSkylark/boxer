// SPDX-License-Identifier: GPL-2.0-or-later
package walker

import "core:testing"
import "../lib/physics"

@(test)
loader_cab_and_forks :: proc(t: ^testing.T) {
	for i in 0..<3 {
		w: physics.World
		testing.expect_value(t, physics.init(&w, {metre = METRE}), physics.Error.None)
		defer physics.destroy(&w)
		h: Hydraulic
		d := loader(i > 0)
		left := 0.08 if i == 2 else 0.0
		testing.expect_value(t, build_loader(&h, &w, &d, 1, physics.HERE, METRE, left), physics.Error.None)
		f := feel(&h.body, &w, &d.frame, METRE)
		testing.expect(t, abs(f.mass - 600) < 0.01)
		testing.expect(t, abs(f.at.y) < 0.0001)
		frame, _ := physics.find(&w, 1)
		probe :: proc(w: ^physics.World, at: [3]f64) -> physics.Handle {
			found: [2]physics.Handle
			n := physics.overlap(w, physics.Box{{0.1,0.1,0.1}}, {vector(at,METRE),1}, found[:])
			return found[0] if n > 0 else 0
		}
		testing.expect(t, probe(&w,{0,0,1.57}) == frame)
		testing.expect(t, probe(&w,{0,0,1.64}) == 0)
		testing.expect(t, probe(&w,{0.32,0.31,1.1}) == frame)
		testing.expect(t, abs(height_over_ground(&d.frame, d.frame.stands-d.frame.ankle)+1.60-2.80) < 1e-6)
		blade := probe(&w,{0,0.22,1.64})
		if i == 0 {
			testing.expect(t, blade == frame && probe(&w,{0,0,1.78}) == 0)
			continue
		}
		cargo, ok := physics.find(&w,h.lift)
		testing.expect(t, ok && blade == cargo && probe(&w,{0,0,1.78}) == cargo)
		kg, centre, _ := physics.mass_of(&w, cargo)
		testing.expect(t, abs(f.mass+f64(kg)-800) < 0.01)
		testing.expect(t, abs(f64(centre.y/METRE)-left) < 1e-5)
		p,_ := physics.place_of(&w,cargo)
		p.at.z += f32(d.stroke)*METRE
		testing.expect_value(t, physics.set_place(&w,cargo,p), physics.Error.None)
		_, up, _ := physics.mass_of(&w, cargo)
		testing.expect(t, abs(f64((up.z-centre.z)/METRE)-d.stroke) < 1e-5)
		testing.expect(t, probe(&w,{0,0.22,1.64}) == 0 && probe(&w,{0,0.22,2.00}) == cargo)
	}
}

@(test)
hydraulic_readings :: proc(t: ^testing.T) {
	d := loader(true)
	h := Hydraulic{lift = 120, pressure = 21e6, target = 0.0004, height = 0.16,
		asked = 0.00108, granted = 0.00048, used = 0.00032}
	h.oil.oil = h.target/4
	h.oil.shaft = d.energy/2
	r := flow_reading(&h, &d)
	testing.expect(t, r.mass == 200 && r.height == h.height && r.pressure == h.pressure)
	testing.expect(t, r.used == h.used && r.granted == h.granted && r.asked == h.asked && r.limited)
	testing.expect(t, r.reserve == 0.25 && r.energy == 0.5)
	h.asked = h.granted
	testing.expect(t, !flow_reading(&h, &d).limited)
	h, d = {}, {}
	testing.expect_value(t, flow_reading(&h, &d), Flow_Reading{})
}
