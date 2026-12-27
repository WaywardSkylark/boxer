// SPDX-License-Identifier: GPL-2.0-or-later
package walker

// One engine for both legs:
//
//	fuel -> engine with a flywheel -> gears -> a clutch for each leg -> chain -> that leg's crank
//	                                           a band brake at each crank
//
// All of it is plain numbers, no bodies. Newton metres, radians, seconds, joules. A step of the world goes:
//
//	drives := walker.before_shaft(&shaft, &def, order, cranks, dt)      // how fast each crank turns now
//	... each crank's joint gets a motor that wants drives[i].wish and may use drives[i].most; the world's step ...
//	walker.after_shaft(&shaft, &def, pushes, work, dt)                  // torque times time at each crank, and the work it got
//
// So the shaft pays one step late. If a clutch asked the crank for the shaft's own speed, that would blow up as soon as the leg weighs
// more than the shaft, both seen from the crank. So it asks for the speed that both would have together, `heavier` being what the leg is
// taken for. With both clutches closed each has half of the shaft for that: the two halves can only lose energy when they become
// one shaft again, whatever the legs do. (One common speed for all three would make energy when a heavy leg is slower than the shaft and
// a light one faster.) It holds as long as a leg weighs no more than half the shaft and twice `heavier`.
//
// Nothing here makes energy: at any time the fuel and the flywheel at first are what they are now, plus all that is in the book.

import "core:math"

// What walking is like in a gear: seconds for a step at cruising turns, and metres a second.
Gear_Pace :: struct {beat, forward: f64}

Shaft_Def :: struct {
	fuel:    f64,          // joules the engine can give at its shaft
	watts:   f64,          // the most, at `rated`. Below that the torque stays the same, above it falls to nothing at `fastest`
	idle:    f64,          // radians a second. The engine keeps itself there. Below, the clutches open by themselves
	rated:   f64,
	fastest: f64,
	inertia: f64,          // kg m², engine and flywheel
	drag:    f64,          // newton metres that the engine takes to turn
	usable:  int,          // number of ratios available to the rider, starting at the slowest
	gears:   [GEARS]f64,   // turns of the engine for one of a crank, the slowest first
	paces:   [GEARS]Gear_Pace,
	shift:   f64,          // seconds without a clutch while the gear changes
	train:   f64,          // the part that gets through gears and chain, either way
	clutch:  f64,          // the most it holds, at the crank
	band:    f64,          // the same for the brake
	heavier: f64,          // kg m² at the crank
	levers:  f64,          // the part of the work that gets through to the levers at the hips, either way
	dynamo:  f64,          // watts for the battery, while it isn't full and the engine turns fast enough,
	charges: f64,          // and the part of the shaft's work that gets there
	cruise:  f64,          // radians a second: kept while it walks
}
GEARS :: 3

Shaft_Loss :: enum u8 {Engine, Gears, Clutch, Band, Levers}

// Plain values: a copy is a save.
Shaft :: struct {
	fuel:   f64,
	speed:  f64,           // of the engine, radians a second. Never below 0
	gear:   int,           // 0 is the slowest
	shifts: f64,           // seconds until the gear is in
	sides:  [LEGS]Side,
	book:   Shaft_Book,
}
Side :: struct {
	joined: enum u8 {Nothing, Clutch, Band},    // in the last step
	slip:   f64,           // how much faster the shaft's side of the clutch turned, radians a second at the crank
	torque: f64,           // at the crank, average of the last step
}
Shaft_Book :: struct {
	cranks:   f64,         // given to the legs, less what they gave back
	lost:     [Shaft_Loss]f64,
	rounding: f64,         // a load on the leg within a step: the clutch may lose a bit less than nothing then
}

Shaft_Order :: struct {
	throttle: f64,         // 0 to 1
	gear:     int,         // the one wished
	clutch:   [LEGS]f64,   // how firmly it is closed, 0 to 1
	band:     [LEGS]f64,   // the same for the brake. A crank has one motor in the world: with both only the band works
}
// For the motor at a crank: go on to this speed, with no more torque than this.
Crank_Drive :: struct {wish, most: f64}

make_shaft :: proc "contextless" (d: ^Shaft_Def) -> Shaft {return {fuel = d.fuel, speed = d.idle}}

in_flywheel :: proc "contextless" (s: ^Shaft, d: ^Shaft_Def) -> f64 {return d.inertia * s.speed * s.speed / 2}
stored_in_shaft :: proc "contextless" (s: ^Shaft, d: ^Shaft_Def) -> f64 {return s.fuel + in_flywheel(s, d)}

engine_torque :: proc "contextless" (d: ^Shaft_Def, speed: f64) -> f64 {
	return d.watts / d.rated * clamp((d.fastest - speed) / (d.fastest - d.rated), 0, 1)
}

before_shaft :: proc "contextless" (s: ^Shaft, d: ^Shaft_Def, order: Shaft_Order, cranks: [LEGS]f64, dt: f64) -> (drives: [LEGS]Crank_Drive) {
	if gear := clamp(order.gear, 0, GEARS - 1); gear != s.gear do s.gear, s.shifts = gear, d.shift
	shifting := s.shifts > 0
	s.shifts = max(s.shifts - dt, 0)

	// What the engine takes to turn, and then what it gives. Work is the change of what is in the flywheel, to the bit.
	had := in_flywheel(s, d)
	s.speed = max(s.speed - d.drag * dt / d.inertia, 0)
	s.book.lost[.Engine] += had - in_flywheel(s, d)
	had = in_flywheel(s, d)
	torque := engine_torque(d, s.speed)
	push := torque * clamp(order.throttle, 0, 1)
	// Up to the idle speed it helps itself.
	push = max(push, min(torque, (d.idle - s.speed) * d.inertia / dt))
	if s.fuel < 2 * d.watts * dt do push = 0
	s.speed += push * dt / d.inertia
	s.fuel -= in_flywheel(s, d) - had

	ratio := d.gears[s.gear]
	turns, half := s.speed / ratio, d.inertia * ratio * ratio / 2
	// It lets go before the engine dies.
	holds := d.clutch * clamp(4 * s.speed / d.idle - 3, 0, 1)
	for &side, i in s.sides {
		side.slip = turns - cranks[i]
		side.joined = .Nothing
		switch {
		case order.band[i] > 0:
			side.joined = .Band
			drives[i] = {most = d.band * min(order.band[i], 1)}
		case order.clutch[i] > 0 && holds > 0 && !shifting:
			side.joined = .Clutch
			drives[i] = {wish = (half * turns + d.heavier * cranks[i]) / (half + d.heavier), most = holds * min(order.clutch[i], 1)}
		}
	}
	return
}

// `pushes` is torque times time, `work` joules, both what the world's motor gave the crank in the step: below 0 what it took.
after_shaft :: proc "contextless" (s: ^Shaft, d: ^Shaft_Def, pushes, work: [LEGS]f64, dt: f64) {
	ratio := d.gears[s.gear]
	had, was := in_flywheel(s, d), s.speed
	paid, gears, given: f64
	for &side, i in s.sides {
		side.torque = pushes[i] / dt
		if side.joined == .Nothing do continue
		s.book.cranks += work[i]
		if side.joined == .Band {
			s.book.lost[.Band] -= min(work[i], 0)
			s.book.rounding -= max(work[i], 0)
			continue
		}
		// More goes in than comes out, whichever way it goes.
		through := pushes[i] / d.train if pushes[i] > 0 else pushes[i] * d.train
		paid += through
		gears += through - pushes[i]
		given += work[i]
	}
	if paid == 0 && given == 0 do return
	s.speed = max(s.speed - paid / ratio / d.inertia, 0)
	lost := gears / ratio * (was + s.speed) / 2
	heat := had - in_flywheel(s, d) - lost - given
	s.book.lost[.Gears] += lost
	s.book.lost[.Clutch] += max(heat, 0)
	s.book.rounding += min(heat, 0)
}

// Takes this much work straight from the shaft, for something that moves by its own gear and gets the part `gives` of it. Below 0 the
// work goes back into the shaft, with the same loss. What it could have at most, so that the engine doesn't die: `spare_in_shaft`.
draw :: proc "contextless" (s: ^Shaft, d: ^Shaft_Def, work, gives: f64) {
	had := in_flywheel(s, d)
	pays := work / gives if work > 0 else work * gives
	// Faster than it can turn it doesn't get, the rest is heat.
	s.speed = math.sqrt(clamp(s.speed * s.speed - 2 * pays / d.inertia, 0, max(s.speed * s.speed, d.fastest * d.fastest)))
	s.book.lost[.Levers] += had - in_flywheel(s, d) - work
}
spare_in_shaft :: proc "contextless" (s: ^Shaft, d: ^Shaft_Def, gives: f64) -> f64 {
	return max(d.inertia * (s.speed * s.speed - d.idle * d.idle) / 2, 0) * gives
}

// ---- The crank and the lever

// A crank swings a joint: angle = trim + stroke * sine(crank). `by` tells how much the joint turns for each radian of the crank, and for each
// radian of the stroke. The joint's torque times these is what the crank and the stroke lever have to hold; the trim lever holds
// all of it. At the ends of its way the crank holds nothing, and the lever everything.
Crank :: struct {
	turn:         f64,     // radians, -pi to pi
	speed:        f64,     // radians a second
	stroke, trim: f64,     // radians of the joint. A stroke below 0 goes backwards
}
crank_joint :: proc "contextless" (c: Crank, sine, cosine: f64) -> (angle: f64, by: struct {turn, stroke: f64}) {
	return c.trim + c.stroke * sine, {c.stroke * cosine, sine}
}
crank_on :: proc "contextless" (c: ^Crank, speed, dt: f64) {
	c.turn += speed * dt
	if c.turn > math.PI do c.turn -= 2 * math.PI
	if c.turn < -math.PI do c.turn += 2 * math.PI
}
