// SPDX-License-Identifier: GPL-2.0-or-later
package walker

// The Mule: 600 kg with its rider on two knees, for 200 kg of cargo. Only sizes here.
// shortcut: motors with a battery turn its hips and knees, and a clock gives the beat. Until the shaft and its cranks are in the machine.
MULE :: Design {
	has     = {.Sideways, .Turn, .Forward, .Knee, .Ankle},
	power   = {battery = 3.6e6, motors_peak = 25e3, returned = 0.6},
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
	grip    = 0.9,
	joints  = #partial {
		.Sideways = {{3500, 6, 1750}, -0.35, 0.6},
		.Turn     = {{800, 6, 400}, -0.6, 0.6},
		.Forward  = {{3600, 9, 1200}, -1.5, 1.2},      // this much, and the knee this fast, only for the short steps of third gear
		.Knee     = {{4000, 16, 2000}, 0.02, 2},
		.Ankle    = {{1200, 12, 1600}, -1.2, 0.9},
	},
	// The feet nearer to the middle than the hips: out there each step pushes sideways with a quarter of the weight, too much on wet ground.
	// Second gear: a step in half a second. The hips are low enough that the longest step doesn't stretch a leg.
	gait    = {forward = 1.3, back = 0.6, aside = 0.3, turning = 0.4, pull = 0.5, gaining = 0.33, lift = 0.12, tall = 0.9, beat = 0.5, apart = 0.25, slides = 0.02},
}

// What changes with the gear: seconds for a step at 3000 turns a minute, metres a second, and how far a foot may slide in a step.
// In third the feet scrape a little even on dry ground.
MULE_GEARS :: [GEARS]struct {beat, forward, slides: f64} {{0.62, 0.8, 0.02}, {0.5, 1.3, 0.02}, {0.32, 1.6, 0.06}}
