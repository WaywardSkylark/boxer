// SPDX-License-Identifier: GPL-2.0-or-later
package main

import "core:testing"

@(test)
it_walks_feeling_its_legs :: proc(t: ^testing.T) {
	for nudge in ([]f64{-0.1, 0.1}) do for moment in ([]f64{0.1, 0.5}) {
		c := run({file = "assets/bodies/human.json5", speed = 1, hz = 240, arms = 1, twist = true, rest = true}, {nudge, moment})
		testing.expectf(t, c.up, "%v at %v: %v", nudge, moment, c)
	}
}
