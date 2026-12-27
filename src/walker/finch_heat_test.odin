// SPDX-License-Identifier: GPL-2.0-or-later
package walker

import "core:log"
import "core:math/linalg"
import "core:testing"
import "../lib/physics"

// Two minutes at full stick, and the ground ends soon after. Its springs still are where they were, and no motor is on its way to getting too hot.
@(test)
finch_walks_all_day :: proc(t: ^testing.T) {
	d := FINCH
	y: Yard
	bent_yard(t, &y, d)
	defer physics.destroy(&y.w)
	go(t, &y, {}, 60)
	r := go(t, &y, {move = {1, 0}}, 900)
	from: [LEGS][Joint]f64
	stored := proc(d: ^Warm_Def, warm: Warm) -> f64 {return d.winding * warm.winding + d.housing * warm.housing}
	for leg, i in y.m.warm do for motor, joint in leg do from[i][joint] = stored(&d.warm, motor)
	r = go(t, &y, {move = {1, 0}}, 7200)
	testing.expectf(t, !r.fell && linalg.length(r.far.xy) > 95, "%v", r)
	for leg, i in y.m.warm do for motor, joint in leg {
		// What goes in, and how warm that makes it in the end: the little that goes out meanwhile is on top.
		watts := (stored(&d.warm, motor) - from[i][joint]) / r.seconds + motor.housing / 2 / d.warm.outside
		ends := watts * (d.warm.inside + d.warm.outside)
		if ends > 30 do log.infof("leg %d %v: %.0f W, would settle at %.0f K", i, joint, watts, ends)
		testing.expectf(t, ends < 72, "leg %d %v would settle at %.0f K", i, joint, ends)
	}
	for c in y.m.coils do testing.expectf(t, c.rest == d.coil.loose, "a spring is loose at %.3f", c.rest)
}
