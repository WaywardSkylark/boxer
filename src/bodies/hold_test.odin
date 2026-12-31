// SPDX-License-Identifier: GPL-2.0-or-later
package bodies

import "core:testing"

// What moves steadily, or gets faster no quicker than friction can follow, keeps the foot. What shoots away doesn't.
@(test)
only_what_shoots_away_loses_the_foot :: proc(t: ^testing.T) {
	PULLS, DT :: 0.76 * GRAVITY, 1.0 / 240
	after :: proc(starts: V3, gains: V3) -> (steps: int) {       // until it is lost, at most two seconds
		foot := Foot{along = {starts.x, starts.y, 0}}
		for n in 1 ..= 480 do if runs_away(&foot, starts + gains * (f64(n) * DT), PULLS, DT) do return n
		return 0
	}
	testing.expect_value(t, after({20, -5, 0}, 0), 0)            // a deck
	testing.expect_value(t, after({0, 0, 4}, {0, 0, 9}), 0)      // a lift, and one that starts
	testing.expect_value(t, after({20, 0, 0}, {-5, 5, 0}), 0)    // a deck that brakes in a bend
	lost := after(0, {40, 0, 0})                                 // a stone
	testing.expectf(t, lost > 0 && lost < 6, "after %d steps", lost)
}
