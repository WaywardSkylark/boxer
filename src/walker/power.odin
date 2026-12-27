// SPDX-License-Identifier: GPL-2.0-or-later

// Machines that walk. This file is where their work comes from:
//
//	battery -> motors
//	battery -> compressor -> tank -> valve -> cylinder -> spring -> foot
//
// All in metres, kilograms, seconds and joules. A step of the world goes:
//
//	walker.motor_limits(&power, &def, motors, asked, speeds, most, dt)
//	pushes := walker.before_step(&power, &def, orders, speeds, dt)   // valves, locks, and what each leg's slider gets
//	... the world's step ...
//	walker.after_step(&power, &def, lengths, work)                   // where the legs are now, and what they gave
//	walker.motor_step(&power, &def, motor, work, torque, dt)         // for each motor
//	walker.compress(&power, &def, dt)
//
// Nothing here makes energy: at any time what the stores held at first is what they hold now, plus all that is in the book.
//
// Air keeps the temperature around it. It is counted by p * V, which is joules and goes with the amount of air, and is worth
// the work it can still do against the air outside.
package walker

import "core:math"

OUTSIDE :: 1e5         // pascal
LEGS :: 2

Motor_Def :: struct {
	torque:  f64,      // the most, up to half of `fastest`. From there it falls to nothing
	fastest: f64,      // radians a second
	heat:    f64,      // watts lost at the most torque, also when it only holds. A quarter of that at half the torque
}

Power_Def :: struct {
	battery:        f64,        // joules when full
	motors_peak:    f64,        // watts, all motors together
	returned:       f64,        // the part of braking work that gets back into the battery

	tank:           f64,        // cubic metres
	full:           f64,        // pascal, the outside's included
	compressor:     f64,        // watts it takes
	compressing:    f64,        // the part of it that ends up in the tank
	intake:         f64,        // cubic metres of outside air a second, at most

	piston:         f64,        // square metres
	stroke:         f64,        // metres the rod comes out
	dead:           f64,        // metres of cylinder behind the piston when the rod is in
	vent:           f64,        // the same for the way out, which is much wider: a swinging leg has to breathe
	valve:          f64,        // air through an open valve: joules a second for each pascal of difference

	spring:         f64,        // newton for each metre
	travel:         f64,        // pressed further than this, the lock slips
}

// What moves with time, all of it. Plain values: a copy is a save.
Power :: struct {
	battery: f64,          // joules
	tank:    f64,          // air
	legs:    [LEGS]Leg,
	book:    Book,         // since the machine was made
}
Leg :: struct {
	air:    f64,           // in the cylinder
	rod:    f64,           // how far it is out
	stop:   f64,           // lower bound on unlocked travel for this step
	length: f64,           // of the slider: the rod, less what the spring is pressed
	locked: bool,
	caught: bool,
}

Loss :: enum u8 {
	Motor_Heat,
	Braking,               // what doesn't get back, or finds the battery full
	Compressor,
	Valve,                 // air that goes from much pressure to little
	Used_Air,              // let out
	Rod,                   // it jumps when the lock opens under pressure
	Lock,                  // it slips when the spring is at its end
	Damping,               // in the legs' sliders
	Stops,                 // joints that came to their end
	Catch,                 // friction while the catch slips
	Give,                  // joints and ground give some millimetres while the load changes, and physics moves the bodies there
	                       // without counting it as speed. Goes with the square of that way, finer sub-steps change nothing
}
Book :: struct {
	motors, legs: f64,          // given to the bodies, less what those gave back
	lost:         [Loss]f64,    // each only grows, but .Stops, where a motor that presses gets back what it gives, and .Give within a landing
	rounding:     f64,          // air and catch work within a solver step
	dynamo:       f64,          // came into the battery from an engine
}

Leg_Order :: struct {
	lock:        bool,
	catch:       bool,
	fill, empty: f64,      // how far the valves are open, 0 to 1
	stop:        f64,      // return stop in metres, never extends the rod
	ceiling:     f64,      // inlet closes at this absolute pressure in Pa, zero disables
}

// For the leg's slider in the coming step: force = stiffness * (rest - length).
Push :: struct {
	stiffness, rest: f64,
	low, high:       f64,      // the ends the slider can't pass
}

make_power :: proc "contextless" (d: ^Power_Def) -> (p: Power) {
	p.battery = d.battery
	p.tank = d.full * d.tank
	for &leg in p.legs do leg = {air = OUTSIDE * room_behind(d, 0), locked = true}
	return
}

// ---- What is in the stores

room_behind :: proc "contextless" (d: ^Power_Def, rod: f64) -> f64 {return d.piston * (rod + d.dead)}

// Joules that air can still give in a room of this size.
worth :: proc "contextless" (air, room: f64) -> f64 {
	if air <= 0 do return OUTSIDE * room
	return air * math.ln(air / (OUTSIDE * room)) - air + OUTSIDE * room
}

pressure_in_tank :: proc "contextless" (p: ^Power, d: ^Power_Def) -> f64 {return p.tank / d.tank if d.tank > 0 else OUTSIDE}
pressure_in_leg :: proc "contextless" (d: ^Power_Def, leg: Leg) -> f64 {return leg.air / room_behind(d, leg.rod) if d.piston > 0 else OUTSIDE}

in_tank :: proc "contextless" (p: ^Power, d: ^Power_Def) -> f64 {return worth(p.tank, d.tank)}
in_cylinder :: proc "contextless" (d: ^Power_Def, leg: Leg) -> f64 {return worth(leg.air, room_behind(d, leg.rod))}
in_spring :: proc "contextless" (d: ^Power_Def, leg: Leg) -> f64 {
	pressed := leg.rod - leg.length
	return d.spring * pressed * pressed / 2
}
stored :: proc "contextless" (p: ^Power, d: ^Power_Def) -> f64 {
	sum := p.battery + in_tank(p, d)
	for leg in p.legs do sum += in_cylinder(d, leg) + in_spring(d, leg)
	return sum
}

// ---- Legs

// Where the rod comes to rest between air and spring, which push on it from both sides.
rod_at :: proc "contextless" (d: ^Power_Def, leg: Leg, length: f64) -> f64 {
	// spring * (rod - length) = air / (rod + dead) - OUTSIDE * piston, a square equation in rod + dead.
	b := OUTSIDE * d.piston - d.spring * (length + d.dead)
	root := math.sqrt(b * b + 4 * d.spring * leg.air)
	// The same root written in two ways: neither takes one large number from another.
	reach := (root - b) / (2 * d.spring) if b < 0 else 2 * leg.air / (root + b)
	free := clamp(reach - d.dead, 0, d.stroke)
	if !leg.locked do return max(leg.stop, free)
	// The lock slips, but not past the place where the air holds the rod by itself.
	return min(leg.rod, max(length + d.travel, free))
}

force_at :: proc "contextless" (d: ^Power_Def, leg: Leg, length: f64) -> f64 {
	return d.spring * (rod_at(d, leg, length) - length)
}

before_step :: proc "contextless" (p: ^Power, d: ^Power_Def, orders: [LEGS]Leg_Order, speeds: [LEGS]f64, dt: f64) -> (pushes: [LEGS]Push) {
	PARTS :: 8      // the rod moves while the air flows
	h := dt / PARTS
	for order, i in orders {
		leg := &p.legs[i]
		leg.locked, leg.caught = order.lock, order.catch
		leg.stop = clamp(order.stop, 0, leg.rod)
	}
	for _ in 0 ..< PARTS do for order, i in orders {
		leg := &p.legs[i]
		if order.fill > 0 {
			had := in_tank(p, d) + in_cylinder(d, leg^)
			room := room_behind(d, leg.rod)
			ease := 1 / d.tank + 1 / room
			if over := p.tank / d.tank - leg.air / room; over > 0 {
				flow := through(over / ease, d.valve * min(order.fill, 1) * h * ease)
				if order.ceiling > 0 do flow = min(flow, max(0, order.ceiling * room - leg.air))
				p.tank -= flow
				leg.air += flow
			}
			p.book.lost[.Valve] += had - in_tank(p, d) - in_cylinder(d, leg^)
		}
		if order.empty > 0 {
			had := in_cylinder(d, leg^)
			room := room_behind(d, leg.rod)
			leg.air -= through(leg.air - OUTSIDE * room, d.vent * min(order.empty, 1) * h / room)
			p.book.lost[.Used_Air] += had - in_cylinder(d, leg^)
		}
		if !leg.locked {
			had := in_cylinder(d, leg^) + in_spring(d, leg^)
			leg.rod = rod_at(d, leg^, leg.length)
			p.book.lost[.Rod] += had - in_cylinder(d, leg^) - in_spring(d, leg^)
		}
	}

	for &push, i in pushes {
		leg := p.legs[i]
		push = {low = -d.travel, high = d.stroke + d.travel}
		// A straight line through the force now and the force where the leg will about be, so that an end of the rod or a
		// slipping lock in between is in it.
		way := speeds[i] * dt
		if abs(way) < 1e-3 do way = 1e-3 if way >= 0 else -1e-3
		now := force_at(d, leg, leg.length)
		push.stiffness = max((now - force_at(d, leg, leg.length + way)) / way, 0)
		// Nearly level: the rest would be far away, and its distance too coarse for 32 bits.
		push.stiffness = max(push.stiffness, d.spring / 1000)
		push.rest = leg.length + now / push.stiffness
	}
	return
}

// Of what flows until both sides are even: the part that gets through in time. `ease` is how often it could have in this time.
@(private = "file")
through :: proc "contextless" (all, ease: f64) -> f64 {return all * ease / (1 + ease)}

// `lengths` and `work` are the sliders' after the world's step. Work is what the Push gave the bodies.
after_step :: proc "contextless" (p: ^Power, d: ^Power_Def, lengths, work: [LEGS]f64) {
	for &leg, i in p.legs {
		had := in_cylinder(d, leg) + in_spring(d, leg)
		rod := rod_at(d, leg, lengths[i])
		slips := leg.locked && rod < leg.rod
		if slips {
			// The lock let the rod follow under all of the spring's force. What didn't go into the air is heat.
			behind := in_cylinder(d, leg)
			heat := d.spring * (rod - lengths[i]) * (leg.rod - rod)
			leg.rod = rod
			heat -= in_cylinder(d, leg) - behind
			p.book.lost[.Lock] += heat
			had -= heat
		}
		leg.rod, leg.length = rod, lengths[i]
		gave := had - in_cylinder(d, leg) - in_spring(d, leg)
		p.book.legs += work[i]
		// Behind a lock that holds, the force is that straight line exactly: what is missing then isn't rounding.
		if leg.locked && !slips do p.book.lost[.Give] += gave - work[i]
		else do p.book.rounding += gave - work[i]
	}
}

// The catch borrows the slider motor constraint. Work against it becomes
// heat. Small positive work from the solver cannot cool a slipping catch.
catch_work :: proc "contextless" (p: ^Power, work: f64) {
	p.book.legs += work
	p.book.lost[.Catch] -= min(0, work)
	p.book.rounding -= max(0, work)
}

// ---- Electricity

// The torque each motor may use in the coming step, for those it is asked for and the speeds it turns at. `likely` is what it
// will about need of it: all of them together have to stay under the peak.
motor_limits :: proc "contextless" (p: ^Power, d: ^Power_Def, motors: []Motor_Def, asked, likely, speeds, most: []f64, dt: f64) {
	watts := f64(0)
	for m, i in motors {
		speed := abs(speeds[i])
		most[i] = min(abs(asked[i]), m.torque)
		if asked[i] * speeds[i] > 0 do most[i] = min(most[i], m.torque * clamp(2 - 2 * speed / m.fastest, 0, 1))
		need := min(abs(likely[i]), most[i])
		part := need / m.torque
		watts += m.heat * part * part
		if asked[i] * speeds[i] > 0 do watts += need * speed
	}
	share := f64(1)
	if watts > d.motors_peak do share = d.motors_peak / watts
	// Enough for this step, whatever happens in it.
	if p.battery < 2 * d.motors_peak * dt do share = 0
	for &m in most[:len(motors)] do m *= share
}

// `work` is what the motor gave the bodies in the step, less than nothing when it braked. `torque` is the step's average.
// Returns the joules that stay in its winding: the torque's heat, and what a full battery doesn't take. The rest of the braking is lost
// on the way there.
motor_step :: proc "contextless" (p: ^Power, d: ^Power_Def, m: Motor_Def, work, torque, dt: f64) -> (heat: f64) {
	part := torque / m.torque
	heat = m.heat * part * part * dt
	p.book.motors += work
	p.book.lost[.Motor_Heat] += heat
	p.battery -= heat
	if work >= 0 {
		p.battery -= work
		return
	}
	back := min(-work * d.returned, d.battery - p.battery)
	p.battery += back
	p.book.lost[.Braking] += -work - back
	return heat - work * d.returned - back
}

// Runs until the tank is full.
compress :: proc "contextless" (p: ^Power, d: ^Power_Def, dt: f64) {
	want := d.full * d.tank - p.tank
	if want <= 0 || p.battery < 2 * d.compressor * dt do return
	had := in_tank(p, d)
	// A bit of air costs ln(pressure) times its amount, taken at the pressure it ends at so that it never costs more than there is.
	flow := min(want, d.intake * OUTSIDE * dt)
	p.tank += flow
	cost := math.ln(pressure_in_tank(p, d) / OUTSIDE)
	if cost * flow > d.compressor * d.compressing * dt {
		p.tank -= flow
		flow = d.compressor * d.compressing * dt / cost
		p.tank += flow
	}
	won := in_tank(p, d) - had
	p.battery -= won / d.compressing
	p.book.lost[.Compressor] += won / d.compressing - won
}
