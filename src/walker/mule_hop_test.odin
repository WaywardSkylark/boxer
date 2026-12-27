// SPDX-License-Identifier: GPL-2.0-or-later
package walker

import "core:testing"

// On its cranks, with the engine at its usual turns.
@(test)
mule_leaps_out_of_the_walk :: proc(t: ^testing.T) {
	d := MULE
	d.buttons = {dip = 0.12, sinks = 0.2, crouched = 0.6, damping = 1}
	d.hop = HOP
	hops(t, d, "Mule", {move = {1, 0}})
	hops(t, d, "Mule in a bend", {move = {1, 0}, look = {0.5, 0}})
	d.chassis[0].mass += 200
	hops(t, d, "Mule loaded", {move = {1, 0}})
}
