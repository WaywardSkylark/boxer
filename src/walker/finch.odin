// SPDX-License-Identifier: GPL-2.0-or-later
package walker

// The Finch: light, electric, on a bird's legs. The knee bends forward and sits close under the hip, what one sees bending backwards is
// the hock. 321 kg with its rider.
FINCH :: Design {
	position_rate = POSITION_RATE,
	has     = {.Sideways, .Turn, .Forward, .Knee, .Hock, .Tip, .Ankle},
	power   = {battery = 1.8e6, motors_peak = 12e3, returned = 0.6},
	chassis = {
		{mass = 128, middle = {0, 0, 0.35}, half = {0.45, 0.16, 0.18}},
		{mass = 80, middle = {0, 0, 0.80}, half = {0.22, 0.20, 0.25}},
	},
	parts   = #partial {
		.Hip   = {mass = 10, middle = {0, 0, 0.14}, half = {0.07, 0.07, 0.05}},
		.Yoke  = {mass = 15, middle = {0, 0, 0.04}, half = {0.07, 0.07, 0.07}},
		.Upper = {mass = 11.8, middle = {0, 0, -0.11}, half = {0.05, 0.05, 0.08}},
		.Shin  = {mass = 10.8, middle = {0, 0, -0.42}, half = {0.035, 0.035, 0.19}},
		.Shank = {mass = 3.5, middle = {0, 0, -0.82}, half = {0.03, 0.03, 0.15}},
		.Ball  = {mass = 2, middle = {0, 0, -0.98}, half = {0.04, 0.045, 0.10}},
		.Foot  = {mass = 3.5, middle = {0.03, 0, -1.105}, half = {0.235, 0.115, 0.025}},
	},
	toes    = {{0.25, 0}, {0.22, 0.10}, {0.22, -0.10}, {-0.18, 0.09}, {-0.18, -0.09}},
	apart   = 0.17,
	hip     = 0.12,
	knee    = 0.22,
	hock    = 0.64,
	ankle   = 1.06,
	reach   = {0.55, 1.04},
	stands  = 0.90,
	joints  = #partial {
		.Sideways = {{700, 8, 700}, -0.5, 0.6},
		.Turn     = {{250, 10, 300}, -1.95, 1.95},       // a quarter turn on one foot
		// Walking all day heats this one, the knee and the hock most. They have 14 g for each newton metre, like the others.
		.Forward  = {{800, 14, 1244}, -1.6, 1.2},
		.Knee     = {{750, 14, 1159}, 0.02, 2.2},
		.Hock     = {{900, 14, 1800}, -2.2, -0.02},
		.Tip      = {{300, 14, 600}, -0.5, 0.5},
		.Ankle    = {{400, 14, 800}, -1.2, 1.0},
	},
	coil    = {joint = .Hock, stiff = 780, loose = 0.5, catch = 1.2},
	placed  = {low = 0.60, high = 1.02, lift = 0.12, turning = 2.5, gaining = 7, sinks = 0.8, shifts = 0.6, pushes = 3},
	buttons = {crouched = 0.60, current = 0.5, boost = 0.08, bend = 0.55, dip = 0.085, sinks = 0.45, push = 0.05, duration = 0.12, damping = 0.2},
	hop     = {push = 3, rise = 1.45, off = 1.02, lands = 0.95, stiff = 100, stays = 0.2, swings = 2},
	gait    = {forward = 0.8, back = 0.6, aside = 0.2, turning = 0.8, pull = 0.5, gaining = 0.8, lift = 0.13, tall = 0.88, beat = 0.4},
	pace    = {cool = {80, 84, 86}, mends = 0.1},
	warm    = {winding = 385, housing = 3600, inside = 0.25, outside = 0.35},
	damping = 0,
	grip    = RUBBER,
}
