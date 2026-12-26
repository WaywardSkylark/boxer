// SPDX-License-Identifier: GPL-2.0-or-later
package walker

// The Hare: electric hips, legs that stretch by air, springs in the lower legs.
HARE_POWER :: Power_Def {
	battery     = 3 * 3.6e6,
	motors_peak = 25e3,
	returned    = 0.6,

	tank        = 0.050,
	full        = 15e5,
	compressor  = 3e3,
	compressing = 0.6,
	intake      = 0.010,

	piston      = 0.0133,
	stroke      = 0.6,
	dead        = 0.08,
	valve       = 0.03,

	spring      = 60e3,
	travel      = 0.25,
}
HARE_HIP_FORWARD  :: Motor_Def{torque = 1500, fastest = 12, heat = 3000}
HARE_HIP_SIDEWAYS :: Motor_Def{torque = 1500, fastest = 12, heat = 3000}
HARE_HIP_TURN     :: Motor_Def{torque = 500, fastest = 12, heat = 1000}
HARE_ANKLE        :: Motor_Def{torque = 800, fastest = 12, heat = 1600}     // with 400 it only comes back from a lean of about 3.5 degrees

HARE :: Design {
	power   = HARE_POWER,
	chassis = {
		{mass = 300, middle = {0, 0, 0.65}, half = {1.20, 0.25, 0.30}},
		{mass = 80, middle = {0, 0, 1.12}, half = {0.25, 0.20, 0.17}},
	},
	parts   = {
		.Hip   = {mass = 25, middle = {0, 0, 0.35}, half = {0.12, 0.08, 0.08}},
		.Yoke  = {mass = 25, middle = {0, 0, 0.12}, half = {0.08, 0.08, 0.12}},
		.Upper = {mass = 30, middle = {0, 0, -0.35}, half = {0.06, 0.06, 0.32}},
		.Lower = {mass = 18, middle = {0, 0, -0.82}, half = {0.045, 0.045, 0.26}},
		.Foot  = {mass = 12, middle = {0.05, 0, -1.14}, half = {0.30, 0.06, 0.06}},
	},
	apart   = 0.45,
	hip     = 0.35,
	ankle   = 1.08,
	joints  = {
		.Sideways = {HARE_HIP_SIDEWAYS, 100, -0.35, 0.6},
		.Turn     = {HARE_HIP_TURN, 100, -0.6, 0.6},
		.Forward  = {HARE_HIP_FORWARD, 100, -1.2, 1.2},
		.Slide    = {},
		.Ankle    = {HARE_ANKLE, 30, -0.9, 0.9},
	},
	damping = 600,
	grip    = 0.9,
}
