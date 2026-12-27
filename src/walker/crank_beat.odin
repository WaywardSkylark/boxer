// SPDX-License-Identifier: GPL-2.0-or-later
package walker

import "core:math"

// The beat of a machine whose legs are swung by cranks: the joint stands at trim + stroke * sine(turn), so a leg swings forward while its
// crank goes from a quarter turn back to a quarter turn ahead, and carries during the other half.
@(private)
crank_beat :: proc "contextless" (swinging: Crank, speed: f64) -> Beat {
	SLOWEST :: 2.5 // radians a second. With the band on, or stalled, a step would last for ever
	turns := max(speed, SLOWEST)
	return {clamp(math.PI / 2 - swinging.turn, 0, math.PI) / turns, math.PI / turns}
}
