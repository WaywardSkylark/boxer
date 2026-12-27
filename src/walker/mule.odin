// SPDX-License-Identifier: GPL-2.0-or-later
package walker

// The Mule: 600 kg with its rider on two knees, for 200 kg of cargo. Only sizes here.
MULE :: Design {
	position_rate = POSITION_RATE,
	has     = {.Sideways, .Turn, .Forward, .Knee, .Ankle},
	power   = {battery = 0.36e6, motors_peak = 25e3, returned = 0.6},
	chassis = {
		{mass = 300, middle = {0, 0, 0.65}, half = {0.60, 0.25, 0.30}},
		{mass = 80, middle = {0, 0, 1.12}, half = {0.25, 0.20, 0.17}},
	},
	parts   = #partial {
		.Hip   = {mass = 25, middle = {0, 0, 0.35}, half = {0.12, 0.08, 0.08}},
		.Yoke  = {mass = 25, middle = {0, 0, 0.12}, half = {0.08, 0.08, 0.12}},
		.Upper = {mass = 28, middle = {0, 0, -0.275}, half = {0.06, 0.06, 0.25}},
		.Shin  = {mass = 18, middle = {0, 0, -0.825}, half = {0.05, 0.05, 0.25}},
		// Round below, like a rocker: on the edge of a flat board it trips in bends.
		.Foot  = {mass = 14, middle = {0.05, 0, -1.19}, half = {0.30, 0.15, 0.03}},
	},
	apart   = 0.35,
	hip     = 0.35,
	knee    = 0.55,
	ankle   = 1.10,
	reach   = {0.65, 1.09},
	stands  = 1.05,
	stiff   = 40e3,
	damping = 5e3,
	grip    = RUBBER,
	joints  = #partial {
		.Sideways = {{3500, 6, 1750}, -0.35, 0.6},
		.Turn     = {{800, 6, 400}, -0.6, 0.6},
		.Forward  = {{2400, 6, 1200}, -1.5, 1.2},
		.Knee     = {{4000, 10, 2000}, 0.02, 2},
		.Ankle    = {{1200, 12, 1600}, -1.2, 0.9},
	},
	shaft   = {
		fuel = 10.8e6, watts = 12e3, idle = 94.2, rated = 314.2, fastest = 377, inertia = 0.05, drag = 4,
		usable = 2, gears = {62, 50, 32}, shift = 0.25, train = 0.9, clutch = 2000, band = 3000, heavier = 10, cruise = 314.2,
		paces = MULE_GEARS, levers = 0.85, dynamo = 4000, charges = 0.85,
	},
	cam     = {stiff = 4000, fastest = 25, calm = 0.4, gives = 0.85},
	hop = {push = 2, rise = 1.45, off = 1.03, lands = 1, stiff = 60},
	buttons = {boost = 0.12, bend = 0.5, crouched = 0.6, dip = 0.12, sinks = 0.20, push = 0.008, leap = 3, fastest = 1.8, duration = 0.12, rises = 1.1, damping = 0.5, both = true},
	// The feet nearer to the middle than the hips: out there each step pushes sideways with a quarter of the weight, too much on wet ground.
	// Second gear: a step in half a second. The hips are low enough that the longest step doesn't stretch a leg.
	gait    = {forward = 1.2, back = 0.6, aside = 0.3, turning = 0.4, pull = 0.5, gaining = 0.33, lift = 0.12, tall = 0.9, beat = 0.5, apart = 0.20, slides = 0.05, calm = 35},
}

// What changes with the gear: seconds for a step at 3000 turns a minute, and metres a second.
// shortcut: third holds with motors at the joints only, the hip at 9 radians a second and the knee at 16. On the cranks it still
// falls, more so in bends: `usable` leaves it out until then.
MULE_GEARS :: [GEARS]Gear_Pace{{0.62, 0.8}, {0.5, 1.2}, {0.32, 1.4}}
