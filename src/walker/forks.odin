// SPDX-License-Identifier: GPL-2.0-or-later
package walker

import "../lib/physics"

// Metres in the chassis and lift frames respectively. The same boxes can
// be drawn at the two body poses. Only the first n in each list are used.
Fork_Assembly :: struct {
	frame: [16]Block,
	load: [5]Block,
	fixed, moving: int,
}

loader_blocks :: proc(d: ^Hydraulic_Def, left: f64 = 0) -> (a: Fork_Assembly) {
	// The 300 kg chassis includes the fork steel in the two guides.
	// The sliding ends collide but have no additional lumped mass.
	base := d.frame.chassis[0]
	base.mass -= 80
	a.frame[0], a.frame[1] = base, d.frame.chassis[1]
	a.frame[2] = {20, {0,0,0.59}, {0.54,0.35,0.04}}
	a.frame[3] = {10, {0,0,1.57}, {0.36,0.35,0.03}}
	// Rear mast and front counterweight.
	a.frame[4] = {12, {-0.495,0,1.075}, {0.045,0.30,0.445}}
	a.frame[5] = {12, { 0.495,0,0.72}, {0.045,0.30,0.09}}
	a.fixed = 6
	loaded := d.cargo.mass > 0
	at := PALLET_AT_REST
	if loaded do at = d.cargo.middle
	for side in ([2]f64{-1,1}) {
		for x in ([2]f64{-0.32,0.32}) {
			a.frame[a.fixed] = {4, {x,side*0.31,1.085}, {0.03,0.03,0.455}}
			a.fixed += 1
		}
		// A sleeved upright beside the mast stays engaged at full height.
		rail := Block{5, {-0.44,side*0.22,1.085}, {0.01,0.05,0.455}}
		a.frame[a.fixed] = rail
		a.fixed += 1
	}
	// Both blades stay over the cab when parked. With a pallet they
	// travel as part of the slider. The forks stay centred even when
	// the load is set down off centre.
	for side in ([2]f64{-1,1}) {
		y := side*0.22
		for b in ([2]Block{
			{0, {-0.405,y,-0.43}, {0.025,0.03,0.27}},
			{0, {0,y,-0.14}, {0.43,0.05,0.02}},
		}) {
			if loaded {
				a.load[a.moving] = b
				a.moving += 1
			} else {
				a.frame[a.fixed] = b
				a.frame[a.fixed].middle += at
				a.fixed += 1
			}
		}
	}
	if loaded {
		a.load[a.moving] = d.cargo
		a.load[a.moving].middle = {0,left,0}
		a.moving += 1
	}
	return
}

build_loader :: proc(h: ^Hydraulic, w: ^physics.World, d: ^Hydraulic_Def, first: u64, place: physics.Place, metre: f32, left: f64 = 0) -> physics.Error {
	a := loader_blocks(d, left)
	frame: [len(a.frame)]physics.Shape
	load: [len(a.load)]physics.Shape
	for b,i in a.frame[:a.fixed] do frame[i] = box(b, d.frame.grip, metre, b.middle)
	for b,i in a.load[:a.moving] do load[i] = box(b, d.frame.grip, metre, b.middle)
	return build_hydraulic(h, w, d, first, place, metre, frame[:a.fixed], load[:a.moving])
}
