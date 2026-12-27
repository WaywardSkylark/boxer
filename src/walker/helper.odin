// SPDX-License-Identifier: GPL-2.0-or-later
package walker

import "core:math"
import "core:math/linalg"
import "../lib/physics"

// The helper: it only chooses better, it never pushes. Its first piece is the pace, the highest speed allowed now. It stands between
// what the rider asks and the walk, for every machine, and it doesn't ask which one it is: each brings only its limits.

Help :: enum u8 {Off, Warn, On}       // Warn: it says what it would do, and does nothing

Pace_Def :: struct {
	steep:    [2]f64,     // metres up or down in a metre: from the first on it goes slower, from the second on at `slow`. 0: never
	slow:     f64,        // metres a second
	looks:    f64,        // for so many seconds ahead
	slips:    f64,        // metres a foot may slide on the ground in a step. 0: it doesn't mind
	slippery: f64,        // metres a second after that,
	mends:    f64,        // and it tries again, faster by so much a second. The same after a slope
	cool:     [3]f64,     // kelvin of its hottest motor: from the first on it goes slower, at the second half as fast, at the third it
	                      // stands until it has cooled. 0: never
}

Helper :: struct {
	pace:    Help,        // the rider's choice
	allowed: f64,         // metres a second, for the needle. NONE: as fast as it can
	rests:   bool,        // too hot to walk
	slid:    [LEGS]f64,   // metres each foot has slid since it came down
}

NONE :: 1000.0            // no limit

// What the rider asks, no faster than allowed. With nothing in the way it is the same to the bit.
@(private)
paced :: proc(m: ^Machine, w: ^physics.World, d: ^Design, f: ^Feel, wish: Wish, dt: f64, metre: f32) -> Wish {
	h := &m.helper
	if h.pace == .Off {
		h^ = {allowed = NONE}
		return wish
	}
	wish := wish
	walks := [2]f64{clamp(wish.move.x, -1, 1) * (d.gait.forward if wish.move.x > 0 else d.gait.back), clamp(wish.move.y, -1, 1) * d.gait.aside}
	runs := clamp(wish.run, 0, 1) * max(d.run.fastest - d.gait.forward, 0)
	asked := linalg.length(walks) + runs
	// Off the ground nothing changes.
	if m.record.stands[0] || m.record.stands[1] do look_out(m, w, d, f, walks, asked, dt, metre)
	if h.pace == .Warn do return wish
	// Turning on the spot is walking too.
	if h.rests do wish.look.x = 0
	if asked <= h.allowed do return wish
	if over := h.allowed - linalg.length(walks); over > 0 do wish.run = over / (d.run.fastest - d.gait.forward)
	else do wish.run, wish.move = 0, wish.move * (h.allowed / linalg.length(walks))
	return wish
}

@(private = "file")
look_out :: proc(m: ^Machine, w: ^physics.World, d: ^Design, f: ^Feel, walks: [2]f64, asked, dt: f64, metre: f32) {
	APART :: 0.5             // metres between two looks
	COOLS :: 10              // kelvin under the first limit, before it sets off again: else it would stop every few steps
	h, def := &m.helper, &d.pace
	fastest := max(d.gait.forward, d.run.fastest)
	most := NONE
	if def.steep[1] > 0 && asked > 0 {
		way := f.forward
		if walks != 0 do way = linalg.normalize(f.forward * walks.x + f.left * walks.y)
		at := f.at
		at.z = min(f.ankles[0].z, f.ankles[1].z)
		steepest := 0.0
		for far := 0.0; far <= linalg.length(f.speed.xy) * def.looks + APART; far += APART {
			grade, height, found := surface_under(m, w, at + way * far, 0, metre, 1.5, {m.first, m.first + BODIES})
			if !found do continue
			steepest = max(steepest, linalg.length(grade))
			at.z = height
		}
		if steepest > def.steep[0] do most = math.lerp(fastest, def.slow, min((steepest - def.steep[0]) / (def.steep[1] - def.steep[0]), 1))
	}
	if def.slips > 0 do for &slid, i in h.slid {
		if !m.record.stands[i] {
			slid = 0
			continue
		}
		slid += sliding(m, w, i, f.mass, metre) * dt
		if slid > def.slips do most = min(most, def.slippery)
	}
	// What gave way mends slowly. What it still has in its motors it knows at once.
	h.allowed = min(most, h.allowed + def.mends * dt)
	if h.allowed > fastest do h.allowed = NONE
	if def.cool[2] > 0 {
		hottest := 0.0
		for leg in m.warm do for joint in leg do hottest = max(hottest, joint.winding)
		// Carrying heats as much at any speed, so slower doesn't cool it: it only asks less of weaker motors.
		if hottest >= def.cool[2] do h.rests = true
		if hottest <= def.cool[0] - COOLS do h.rests = false
		if h.rests do h.allowed = 0
		else if hottest > def.cool[0] do h.allowed = min(h.allowed, fastest * (1 - min((hottest - def.cool[0]) / (def.cool[1] - def.cool[0]), 1) / 2))
	}
}
