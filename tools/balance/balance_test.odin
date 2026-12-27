// SPDX-License-Identifier: GPL-2.0-or-later
package main

import "core:testing"
import "../../src/bodies"

@(test)
it_walks_feeling_its_legs :: proc(t: ^testing.T) {
	for nudge in ([]f64{-0.1, 0.1}) do for moment in ([]f64{0.1, 0.5}) {
		// shortcut: without the catching step, together they fall in one of these four; both when `twists` becomes the default.
		c := run({file = "assets/bodies/human.json5", speed = 1, hz = 240, arms = 1, twist = true, rest = true, balance = .Off}, {nudge, moment})
		testing.expectf(t, c.up, "%v at %v: %v", nudge, moment, c)
	}
}

@(test)
it_catches_more_shoves_with_balance :: proc(t: ^testing.T) {
	up: [bodies.Balance]int
	for faster in ([]f64{-1, -0.5, 0.5, 1}) do for moment in ([]f64{0.1, 0.3, 0.5, 0.7, 0.9}) do for balance in bodies.Balance {
		c := run({file = "assets/bodies/human.json5", speed = 1, hz = 240, arms = 1, balance = balance}, {faster, moment})
		if c.up && c.through == 0 do up[balance] += 1
	}
	testing.expectf(t, up[.On] > up[.Off] && up[.Warn] == up[.Off], "of 20: %v", up)
}
