// SPDX-License-Identifier: GPL-2.0-or-later
package walker

import "core:testing"

// The light one, whose feet can tip: it starts from less, and stops its fall on both feet.
@(test)
finch_leaps_out_of_the_walk :: proc(t: ^testing.T) {
	d := FINCH
	hops(t, d, "Finch", {move = {1, 0}})
	hops(t, d, "Finch in a bend", {move = {1, 0}, look = {0.5, 0}})
	hops(t, d, "Finch up", {move = {1, 0}}, {3, 0})
}
