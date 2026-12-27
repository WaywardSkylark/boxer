// SPDX-License-Identifier: GPL-2.0-or-later
package walker

PALLET_AT_REST :: [3]f64{0,0,1.78}

// Wild Lines Loader. The pallet rides on the centre line. Its height is relative to the hips.
loader :: proc(loaded: bool) -> (d: Hydraulic_Def) {
	d.frame = {
		has = {.Sideways, .Turn, .Forward, .Knee, .Ankle},
		chassis = {{mass = 300, middle = {0, 0, 0.435}, half = {0.54, 0.24, 0.115}},
		           {mass = 80, middle = {0, 0, 1.20}, half = {0.23, 0.19, 0.30}}},
		parts = #partial {
			.Hip   = {mass = 15, middle = {0, 0, 0.30}, half = {0.12, 0.08, 0.08}},
			.Yoke  = {mass = 15, middle = {0, 0, 0.12}, half = {0.08, 0.08, 0.10}},
			.Upper = {mass = 35, middle = {0, 0, -0.30}, half = {0.06, 0.06, 0.26}},
			.Shin  = {mass = 25, middle = {0, 0, -0.90}, half = {0.05, 0.05, 0.26}},
			.Foot  = {mass = 20, middle = {0, 0, -1.28}, half = {0.31, 0.16, 0.04}},
		},
		flat = true, apart = 0.35, hip = 0.30, knee = 0.60, ankle = 1.20,
		reach = {0.72, 1.18}, stands = 1.08, grip = 0.9,
		joints = #partial {
			.Sideways = {low = -0.35, high = 0.6},
			.Turn = {low = -0.6, high = 0.6},
			.Forward = {low = -1.5, high = 1.2},
			.Knee = {low = 0.02, high = 2.1},
			.Ankle = {low = -1.3, high = 0.9},
		},
	}
	d.supply = {gas = 0.004, precharge = 20e6, relief = 28e6, shaft = 12e3,
	            efficiency = 0.8, pump = 0.00192, delivery = 0.0065}
	d.frame.stiff, d.frame.damping = 40000, 5000
	d.frame.buttons = {boost = 0.30, bend = 0.5, dip = 0.10, push = 0.025, duration = 0.10, damping = 0.2, sinks = 0.25, both = true}
	// Damped by its weight the light chassis trembles and drinks the oil. On the level shorter steps cost more oil.
	d.frame.gait = {forward = 0.35, back = 0.25, aside = 0.25, turning = 0.4, pull = 0.5, gaining = 0.33, lift = 0.04, tall = 1.02, beat = 0.38, slant = 0.32, calm = 35}
	d.frame.pace = {slips = 0.03, slippery = 0.2, mends = 0.01}
	d.swing = 10e6 if loaded else 8e6
	d.energy, d.pressure = 10.8e6, 21e6
	d.displacement = #partial {.Sideways = 180e-6, .Turn = 40e-6, .Forward = 105e-6, .Knee = 245e-6, .Ankle = 70e-6}
	d.rate = 1.4
	if loaded {
		d.cargo = {mass = 200, middle = PALLET_AT_REST, half = {0.46, 0.34, 0.12}}
		d.ram, d.stroke, d.lift = 500e-6, 0.36, 0.30
	}
	return
}
