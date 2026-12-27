// SPDX-License-Identifier: GPL-2.0-or-later
package walker

import "core:math"

// Heat that stays in a motor: from its winding into its housing and from there into the air. The book has counted it as lost already,
// this only remembers where it is. A hot motor has less torque, down to what it can hold for ever, never none.

Warm_Def :: struct {
	winding, housing: f64,      // joules for each kelvin. 0: a motor that never gets too hot
	inside, outside:  f64,      // kelvin for each watt, from the winding to the housing and from there to the air
}
Warm :: struct {winding, housing: f64}      // kelvin above the air

WARM, HOT :: 80, 100      // kelvin: up to the first it has all its torque, at the second what it can hold for ever

// The part of its most torque that a motor has when it is this warm.
warm_share :: proc "contextless" (d: ^Warm_Def, motor: Motor_Def, warm: Warm) -> f64 {
	if d.winding <= 0 do return 1
	ever := min(math.sqrt(HOT / ((d.inside + d.outside) * motor.heat)), 1)
	return 1 - (1 - ever) * clamp((warm.winding - WARM) / (HOT - WARM), 0, 1)
}

// `heat` is in joules, what came into the winding in this step.
warm_step :: proc "contextless" (d: ^Warm_Def, warm: ^Warm, heat, dt: f64) {
	if d.winding <= 0 do return
	through, away := (warm.winding - warm.housing) / d.inside * dt, warm.housing / d.outside * dt
	warm.winding += (heat - through) / d.winding
	warm.housing += (through - away) / d.housing
}
