// SPDX-License-Identifier: GPL-2.0-or-later
package main

import "core:testing"

@(test)
arms_hold_a_walk_that_feels_its_legs :: proc(t: ^testing.T) {
	how := How{file = "assets/bodies/human.json5", speed = 1, hz = 240, arms = 1, twist = true}
	with := run(how, {0, 0.9})
	testing.expectf(t, with.up && with.off < 0.5, "with arms: %v", with)
	how.arms = 0
	without := run(how, {0, 0.9})
	testing.expectf(t, !without.up, "without: %v", without)
}
