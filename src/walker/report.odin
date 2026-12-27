// SPDX-License-Identifier: GPL-2.0-or-later
package walker

import "core:math"
import "core:math/linalg"
import "../lib/physics"

// What the machine did in the last step, for gauges, sounds and pictures. Only for reading: nothing of it goes back into the
// machine. Metres, newton, watts and pascal. Same steps, same numbers.
//
//	r: Report
//	... steer, before, the world's step, after ...
//	look(&r, &m, &w, &d, grip, data, dt, metre)      // once after each step, or `landed` and the watts are wrong
//
// Numbers of a step can jump: a landing is over in two or three of them. What a person reads needs smoothing.
Report :: struct {
	step:         u64,                 // steps looked at, 0: none yet
	at, speed:    [3]f64,              // of the middle between the hips
	ahead, up:    [3]f64,              // the chassis' own
	turning:      f64,                 // to the left, radians a second
	load:         f64,                 // fraction of spring travel loaded above standing, 0 to 1
	stands:       bool,                // on both feet, not walking
	fallen:       bool,                // the chassis leans more than 60 degrees

	too_fast:     bool,                // for the pace, whether it only warns or slows down

	battery:      f64,                 // 0 to 1, how full
	tank:         f64,                 // the same: 0 has the pressure outside
	pressure:     f64,                 // in the tank, the outside's 100000 included

	from_battery: f64,                 // watts, less than 0 when more comes back
	compressor:   f64,                 // of these, into the compressor
	motors:       f64,                 // watts from the motors to the body, less than 0 when they brake
	lost:         [Loss]f64,           // watts

	legs:         [LEGS]Leg_Report,    // left, right
	feet:         [LEGS]Foot_Report,
	was:          Was,
	flow:         Flow_Reading,        // filled by the hydraulic ride after look
}

Leg_Report :: struct {
	joints:   [Joint]Joint_Report,
	rod:      f64,        // how far it is out
	pressure: f64,        // behind it
	flow:     f64,        // watts of air through the valves: above 0 in from the tank, below 0 out into the open
	pressed:  f64,        // the spring, 0 to 1 at its end. Below 0 it is pulled
	locked:   bool,
	caught:   bool,       // slider catch engaged, including while slipping. Heat in lost[.Catch]
}

// The slider in metres and newton, the others in radians and newton metres.
Joint_Report :: struct {
	at, speed: f64,
	motor:     f64,       // what the motor gave
	effort:    f64,       // the part of the most it can, 0 to 1
	stopped:   bool,      // it is at one of its ends
	hot:       f64,       // 0 to 1: there its motor only has the torque it can hold for ever
}

Foot_Report :: struct {
	on:       u64,        // number of the body that carries most of it, 0: nothing pushes on it
	friction: f64,        // that body's: hard 0.8, gravel 0.25, wet 0.17
	load:     f64,        // newton, straight out of the ground
	rub:      f64,        // newton along it
	grip:     f64,        // the part of the friction there is that it uses. At 1 it slips
	slip:     f64,        // metres a second along the ground where it pushes. Rolling isn't slipping
	landed:   bool,       // pushed in this step and not in the one before
	hit:      f64,        // then: how fast it came down, metres a second
	at:       [3]f64,     // the middle of its sole
	aim:      [3]f64,     // where the control wants it to come down, only while it is in the air and the machine walks
	aims:     bool,
}

// Of the step before.
Was :: struct {
	power: Power,
	down:  [LEGS]f64,     // how fast each foot sank
	on:    [LEGS]bool,
}

// `grip` gives the friction of a body with this number.
look :: proc(r: ^Report, m: ^Machine, w: ^physics.World, d: ^Design, grip: proc(data: rawptr, on: u64) -> f64, data: rawptr, dt: f64, metre: f32) {
	metres :: proc "contextless" (v: [3]f32, metre: f32) -> [3]f64 {return {f64(v.x), f64(v.y), f64(v.z)} / f64(metre)}
	first := r.step == 0
	was := r.was if !first else {power = m.power}
	r^ = {step = r.step + 1}

	chassis, _ := physics.find(w, m.first)
	place, _ := physics.place_of(w, chassis)
	speed, _ := physics.speed_at(w, chassis, place.at)
	_, spin, _ := physics.motion_of(w, chassis)
	r.at, r.speed = metres(place.at, metre), metres(speed, metre)
	r.ahead = metres(linalg.quaternion128_mul_vector3(place.turn, [3]f32{1, 0, 0}), 1)
	r.up = metres(linalg.quaternion128_mul_vector3(place.turn, [3]f32{0, 0, 1}), 1)
	r.turning = f64(spin.z)
	r.fallen = r.up.z < 0.5

	r.too_fast = m.helper.pace != .Off && (m.helper.rests || linalg.length(r.speed.xy) > m.helper.allowed)

	p := &m.power
	if d.power.battery > 0 do r.battery = p.battery / d.power.battery
	if d.power.tank > 0 && d.power.full > OUTSIDE {
		r.pressure = pressure_in_tank(p, &d.power)
		r.tank = (r.pressure - OUTSIDE) / (d.power.full - OUTSIDE)
	}
	r.from_battery = (was.power.battery - p.battery) / dt
	r.motors = (p.book.motors - was.power.book.motors) / dt
	for &l, k in r.lost do l = (p.book.lost[k] - was.power.book.lost[k]) / dt
	if d.power.compressing < 1 do r.compressor = r.lost[.Compressor] / (1 - d.power.compressing)

	for &leg, i in r.legs {
		has := p.legs[i]
		leg.rod, leg.locked, leg.caught = has.rod, has.locked, has.caught
		if d.power.piston > 0 do leg.pressure = pressure_in_leg(&d.power, has)
		leg.flow = (has.air - was.power.legs[i].air) / dt
		leg.pressed = (has.rod - has.length) / d.power.travel if d.power.travel > 0 else 0
		if .Slide not_in m.has {
			leg.locked = false
			if d.coil.stiff > 0 {
				j := d.joints[d.coil.joint]
				travel := max(abs(j.low), abs(j.high)) - d.coil.loose
				if travel > 0 do leg.pressed = clamp(m.coils[i].wound/travel, 0, 1)
				leg.locked = m.coils[i].held
			}
		}
		if m.charge.held > 0 {
			r.load += clamp((leg.pressed - 0.2) / 0.8, 0, 1) / LEGS
		}
		for joint in m.has {
			j := &leg.joints[joint]
			state, _ := physics.state_of(w, joint_number(m, i, joint))
			motor, unit := d.joints[joint].motor, f64(metre) * f64(metre)
			j.at, j.speed = f64(state.position), f64(state.speed)
			if joint == .Slide {
				j.at, j.speed, unit = j.at / f64(metre), j.speed / f64(metre), f64(metre)
				if m.fast[i] do motor = d.swings
			}
			// A closed catch uses the motor constraint but draws no motor power.
			if joint != .Slide || !has.caught do j.motor = f64(state.motor) / unit
			if motor.torque > 0 do j.effort = abs(j.motor) / motor.torque
			j.stopped = state.low || state.high
			j.hot = clamp(m.warm[i][joint].winding / HOT, 0, 1)
		}
	}

	for &foot, i in r.feet {
		body, _ := physics.find(w, body_number(m, i, .Foot))
		lies, _ := physics.place_of(w, body)
		going, _, _ := physics.motion_of(w, body)
		foot.at = metres(lies.at, metre) - {0, 0, d.parts[.Foot].half.z}
		found: [32]physics.Pressing
		count := min(physics.pressing(w, body, found[:]), len(found))
		most: f64
		rub: [3]f64
		could: f64
		// One body after the other: they are sorted.
		for k := 0; k < count; {
			other := found[k].other
			number, _ := physics.number_of(w, other)
			own := number >= m.first && number < m.first + BODIES
			friction := 0.0 if own else grip(data, number)
			carried: f64
			for ; k < count && found[k].other == other; k += 1 {
				if own do continue
				c := found[k]
				push := f64(c.push / metre)
				here, _ := physics.speed_at(w, body, c.at)
				there, _ := physics.speed_at(w, other, c.at)
				over := metres(here - there, metre)
				// The normal isn't told. Up and down is little of a slip on ground that can be walked.
				foot.slip += linalg.length(over.xy) * push
				rub += metres(c.rub, metre)
				carried += push
			}
			foot.load += carried
			could += carried * math.sqrt(friction * d.grip)
			if carried > most do most, foot.on, foot.friction = carried, number, friction
		}
		if foot.load > 0 do foot.slip /= foot.load
		foot.rub = linalg.length(rub)
		if could > 0 do foot.grip = min(foot.rub / could, 1)
		pushed := foot.load > 0
		foot.landed = pushed && !was.on[i] && !first
		if foot.landed do foot.hit = max(was.down[i], 0)
		if m.gait.walks && i != m.gait.stance && !pushed do foot.aims, foot.aim = true, m.record.foothold[i]
		r.was.down[i], r.was.on[i] = -f64(going.z / metre), pushed
	}
	r.stands = r.was.on[0] && r.was.on[1] && !m.gait.walks && !r.fallen
	r.was.power = p^
}
