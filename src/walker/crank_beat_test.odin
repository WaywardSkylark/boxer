// SPDX-License-Identifier: GPL-2.0-or-later
package walker

import "core:math"
import "core:testing"

@(test)
beat_comes_from_the_crank :: proc(t: ^testing.T) {
	// Second gear at 3000 turns a minute: half a turn of the crank takes half a second.
	speed := 3000.0 / 60 * 2 * math.PI / 50
	c := Crank{turn = -math.PI / 2, stroke = 0.3}
	b := crank_beat(c, speed)
	testing.expect(t, abs(b.whole - 0.5) < 1e-9 && abs(b.left - 0.5) < 1e-9)
	steps := 0
	for ; b.left > 0; steps += 1 {
		crank_on(&c, speed, 1.0 / 60)
		b = crank_beat(c, speed)
	}
	testing.expect(t, steps == 30 || steps == 31) // the last one may be a rounding
	testing.expect(t, crank_beat({turn = 0}, 0).left < 1)
}
