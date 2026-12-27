// SPDX-License-Identifier: GPL-2.0-or-later
package walker

import "core:log"
import "core:math/rand"
import "core:testing"

@(private = "file")
SPRING :: Coil_Def{joint = .Hock, stiff = 500, loose = 0.6}

// The joint goes to this bend in one step, and the spring does the work that its straight line says.
@(private = "file")
bend_to :: proc(c: ^Coil, bend: ^f64, to: f64, hold := false, guess := 1.0) -> (gave: f64) {
	d := SPRING
	stiff, rest := before_coil(c, &d, bend^, (to - bend^) * guess / DT, hold, DT)
	gave = stiff * (to + bend^ - 2 * rest) / 2 * (bend^ - to)
	bend^ = to
	after_coil(c, &d, to, gave)
	return
}

// Let go a little late, the spring is loose at a larger bend than new. Coming back there, it mustn't be wound again by itself.
@(test)
late_catch_makes_no_energy :: proc(t: ^testing.T) {
	d, bend := SPRING, 1.0
	c := make_coil(&d, bend)
	has := in_coil(&c, &d)
	for to in ([]f64{1.0, 1.3}) do has -= bend_to(&c, &bend, to, true)
	testing.expect(t, c.held && in_coil(&c, &d) == has)
	for to in ([]f64{1.35, 1.1, 0.97, 0.95, 0.93, 0.93, 0.93, 0.8, 0.7, 0.8, 0.93, 0.9, 0.61, 0.61, 0.59, 0.65, 0.59}) {
		has -= bend_to(&c, &bend, to)
		testing.expectf(t, in_coil(&c, &d) <= has + 1e-9, "at %v it holds %v J and may hold %v", to, in_coil(&c, &d), has)
	}
	testing.expect_value(t, c.rest, d.loose)
}

// Whatever joint and catch do, and however wrong the speed was guessed: what it holds and gave is never more than at first.
@(test)
coil_never_makes_energy :: proc(t: ^testing.T) {
	state := rand.create(3)
	context.random_generator = rand.default_random_generator(&state)
	d := SPRING
	worst: f64
	for _ in 0 ..< 2000 {
		bend := rand.float64_range(0.3, 1.6)
		c := make_coil(&d, bend)
		first, gave, hold := in_coil(&c, &d), 0.0, false
		for _ in 0 ..< 200 {
			if rand.float64() < 0.1 do hold = !hold
			gave += bend_to(&c, &bend, clamp(bend + rand.float64_range(-0.15, 0.15), 0.1, 2), hold, rand.float64_range(0, 2))
			worst = max(worst, in_coil(&c, &d) + gave - first)
		}
	}
	log.infof("at most %v J out of nothing", worst)
	testing.expect(t, worst < 1e-9)
}
