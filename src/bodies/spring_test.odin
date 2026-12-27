// SPDX-License-Identifier: GPL-2.0-or-later
package bodies

import "core:testing"


// A spring brings no energy when it is hooked in, gives back what it took up, and what is in it when it is let go is lost and booked.
@(test)
a_clutch_makes_no_energy :: proc(t: ^testing.T) {
	l := Leg_Def{count = 1}
	l.springs[0] = {stiff = 1000, clutch = true, throws = 0.2}
	f: Foot
	f.angles[0], f.wound[0] = 0.3, 0.3
	gave, lost := hook(&l, &f, 0.1)
	testing.expect(t, !f.hooked[0] && gave == 0 && lost == 0, "wound up it can't be hooked in")
	f.angles[0] = -0.04
	gave, lost = hook(&l, &f, 0.1)
	testing.expect(t, f.hooked[0] && gave == 0 && springs_of(&l, &f)[0] == 0, "loose where it is hooked in")
	sum, low: f64
	for angle in ([?]f64{-0.2, -0.34, -0.1, 0.1, 0.26, 0.02}) {
		f.angles[0] = angle
		gave, lost = hook(&l, &f, 0.1)
		sum += gave
		low = min(low, sum)
		testing.expect(t, f.hooked[0] && sum <= 1e-9 && lost == 0)
	}
	testing.expectf(t, abs(low + 45) < 1e-9, "wound by 0.3 it holds 45 J, not %.2f", -low)
	f.angles[0] = -0.08
	gave, lost = hook(&l, &f, 1)
	sum += gave
	testing.expectf(t, !f.hooked[0] && abs(sum + lost) < 1e-9 && lost > 0, "gave %.3f, lost %.3f", sum, lost)
	testing.expect_value(t, springs_of(&l, &f)[0], 0)
}
