// SPDX-License-Identifier: GPL-2.0-or-later
// Where every bone is now, for whoever draws the body.
package bodies

import "../lib/physics"

Drawn :: struct {
	root, end, middle: V3,       // metres, in the world
	turn:              M3,       // from how the bone was drawn in the plan
}

// One for each of the body's bones, in their order; `out` has room for them.
bones_now :: proc(m: ^Mover, w: ^physics.World, b: ^Body, out: []Drawn, metre: f32) {
	t := trunk_of(m, w, metre)
	// Of every bone: what the plan's place of a point becomes, turn * p + move, in the trunk.
	turns, moves := make([]M3, len(b.bones), context.temp_allocator), make([]V3, len(b.bones), context.temp_allocator)
	chained := make([]bool, len(b.bones), context.temp_allocator)
	for list, set in ([2][]Leg_Def{m.legs, m.limbs}) do for &l, i in list {
		s := shape_of(b, &l, m.feet[i].angles if set == 0 else m.hands[i].angles)
		for k in 0 ..< l.links {
			bone := l.bones[k]
			turns[bone], moves[bone], chained[bone] = s.turn[k], s.at[k] - s.turn[k] * b.bones[bone].root, true
		}
	}
	for &bone, i in b.bones {
		// What no leg moves goes with the part it hangs on, which is before it in the list.
		if !chained[i] {
			turns[i] = 1
			if bone.of >= 0 do turns[i], moves[i] = turns[bone.of], moves[bone.of]
		}
		turn, move := t.turn * turns[i], t.at + t.turn * moves[i]
		out[i] = {turn * bone.root + move, turn * bone.end + move, turn * bone.middle + move, turn}
	}
}
