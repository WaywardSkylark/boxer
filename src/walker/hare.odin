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
	vent        = 1,

	spring      = 60e3,
	travel      = 0.25,
}
// The hips turn slowly and hold much, so their gears are slow: at half the speed the same motor loses a quarter of the heat.
HARE_HIP_FORWARD  :: Motor_Def{torque = 2400, fastest = 6, heat = 1200}      // swings a leg of 73 kg twice a second and holds the chassis against it
HARE_HIP_SIDEWAYS :: Motor_Def{torque = 3500, fastest = 6, heat = 1750}     // on one leg up to 8000 N push 0.35 m beside the middle
// Running needs more of both. Sideways it is the same motor in a gear half as fast: up to 16 kN push there then. Forward it is
// one twice as strong and half as fast again, which walking doesn't use up: one leg is thrown forward while the other holds the
// chassis against it.
HARE_RUN_FORWARD  :: Motor_Def{torque = 4800, fastest = 9, heat = 2400}
HARE_RUN_SIDEWAYS :: Motor_Def{torque = 7000, fastest = 3, heat = 1750}
HARE_HIP_TURN     :: Motor_Def{torque = 800, fastest = 6, heat = 400}      // the swinging leg twists the chassis
HARE_ANKLE        :: Motor_Def{torque = 800, fastest = 12, heat = 1600}     // with 400 it only comes back from a lean of about 3.5 degrees

// Newton, and metres a second. Carries a part of the weight while it walks: on the springs alone each step ends lower than the
// last. All its force up to 0.6 m/s, none at 1.2, so never more than 1.8 kW: too little to jump, that is the air's work. With
// nothing on the foot it changes into a gear that is faster and weaker.
HARE_LEG_LIFT     :: Motor_Def{torque = 3000, fastest = 1.2, heat = 1200}
HARE_LEG_SWING    :: Motor_Def{torque = 600, fastest = 3, heat = 1200}

HARE :: Design {
	position_rate = POSITION_RATE,
	has     = {.Sideways, .Turn, .Forward, .Slide, .Ankle},
	power   = HARE_POWER,
	chassis = {
		{mass = 300, middle = {0, 0, 0.65}, half = {1.20, 0.25, 0.30}},
		{mass = 80, middle = {0, 0, 1.12}, half = {0.25, 0.20, 0.17}},
	},
	parts   = #partial {
		.Hip   = {mass = 25, middle = {0, 0, 0.35}, half = {0.12, 0.08, 0.08}},
		.Yoke  = {mass = 25, middle = {0, 0, 0.12}, half = {0.08, 0.08, 0.12}},
		.Upper = {mass = 30, middle = {0, 0, -0.35}, half = {0.06, 0.06, 0.32}},
		.Lower = {mass = 18, middle = {0, 0, -0.82}, half = {0.045, 0.045, 0.26}},
		.Foot  = {mass = 12, middle = {0.05, 0, -1.14}, half = {0.30, 0.06, 0.06}},
	},
	apart   = 0.35,          // as close as the chassis lets them: each step has to throw the weight from foot to foot
	hip     = 0.35,
	ankle   = 1.08,
	joints  = #partial {
		.Sideways = {HARE_HIP_SIDEWAYS, -0.35, 0.6},
		.Turn     = {HARE_HIP_TURN, -0.6, 0.6},
		.Forward  = {HARE_HIP_FORWARD, -1.2, 1.2},
		.Slide    = {motor = HARE_LEG_LIFT},
		.Ankle    = {HARE_ANKLE, -0.9, 0.9},
	},
	swings  = HARE_LEG_SWING,
	load    = {
		catch_force = 14e3, min_pressure = 7e5, compression = 0.24, valve = 0.85,
		catch_at = 0.18, fill_at = 0.06, stop_at = 0.95,
		push = 0.10, landing = 1, push_damping = 0,
		kick = 3000, lean = 0.06, squat = 0.03, draw = 0.047,
		tuck_speed = 0.4, tuck_at = 0.46, tuck_to = 0.44,
		forward = 0.14, dry_scale = 0.4, brake = 2100,
	},
	gait    = {forward = 2, back = 0.45, aside = 0.4, turning = 0.6, pull = 0.5, gaining = 0.33,
		// Gravel holds about 0.6 times the load, wet earth 0.5. Neither
		// reliably holds a braking step at 1.25 m/s².
		braking = 0.5, firm_braking = 1.25, brake_from = 1.5, brake_ease = 0.75, brake_end = 0.25, brake_grip = 0.75, brake_grade = 0.05241,
		step_grade = 0.05241, step_speed = 1.1, uphill = 1.4, downhill = 1.35, step_min = 0.03, step_max = 0.19,
		up_grade = 0.04, down_grade = 0.05, fill_grade = 0.04, fill_rod = 0.57, refill_rod = 0.52,
		lift = 0.11, rod = 0.555, strides = 0.065, sway = 0.47, slim = 0.35, carries = 0.61, lifts = 11.4},
	run     = {forward = HARE_RUN_FORWARD, sideways = HARE_RUN_SIDEWAYS, pull = 0.5, fastest = 4, gaining = 1, braking = 1, from = 1.6, until = 1.2, walks = 1.5, over = {0.3, 0.8}, softly = 1.2,
		air = {0.11, 0.18}, out = 0.25, rod = 0.53, lift = 0.18, changes = 0.3, slows = 0.13, enough = 0.45, rises = 1.5, steep = {0.055, 0.08}, looks = {7, 5}, slips = {0.15, 5}, shaky = {0.15, 0.8}, calms = 1.5, sees = 1.5, slower = {15, 20}, lean = {0, 0.03},
		sway = 0.2, beside = 0.18, matches = 1, slides = {0.02, 0.04}, gently = 0.2, slippery = 0.75, last_air = 0.25, last_sway = 0.17, last_beside = 0.12, quiet = 0.5, aloft = 1, level = 11300, steady = 2250, swings = 15, most = 3500, watts = 15e3, quickens = 0.5},
	pace    = {steep = {0.02, 0.03}, slow = 1.6, looks = 4, slips = 0.08, slippery = 1.6, mends = 0.5},
	assist = {pressure = {2e5, 5e5}, push = 4800, travel = 0.02, pull = 0.85,
		limit_grade = 0.014, share = 0.75, brace = 0.25, bend_grade = 0.022, on_grade = 0.4,
		quick = 1.95, climb = 1.9, descend = 1.6, walking = 0.35, outside = 0.65, sprint = 4.35, enough = 0.65, lean = 0.08, changes = 0.34},
	bound = {
		late = 0.04, air = 0.4, lift = 0.16,
		walk = {sink = 0.07, stop = 0.45, turn = 0.4, rod = {0.43, 0.43}, tuck = {0.22, 0.20}, valve = {1, 1}},
		run = {turn = 1, rod = {0.43, 0.41}, tuck = {0.22, 0.20}, valve = {1, 1}, unfold = {0, -0.2}},
		careful = {turn = 0.4, rod = {0.48, 0.48}, tuck = {0.22, 0.22}, valve = {0.6, 0.75}},
	},
	damping = 600,
	grip    = RUBBER,
}
