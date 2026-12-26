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
HARE_ANKLE        :: Motor_Def{torque = 400, fastest = 12, heat = 800}
