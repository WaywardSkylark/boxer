// SPDX-License-Identifier: GPL-2.0-or-later
package walker

import "core:math"
import "core:math/linalg"
import "../lib/physics"

// x is forward, y left and z up. Lengths here are in metres; the world's units only appear where physics is called.
//
// Each leg, from the top: the hip swings sideways, the yoke turns, the upper leg swings forward, the lower leg slides out of
// it, the foot tips. All positions are 0 when the machine stands straight with its rods in and its springs loose.

Part :: enum u8 {Hip, Yoke, Upper, Lower, Foot}
Joint :: enum u8 {Sideways, Turn, Forward, Slide, Ankle}
BODIES :: 1 + LEGS * len(Part)
JOINTS :: LEGS * len(Joint)

Block :: struct {
	mass:   f64,
	middle: [3]f64,       // from the middle between both hips' forward axes, or from the leg's own axis
	half:   [3]f64,
}
Turning :: struct {
	motor:     Motor_Def,
	friction:  f64,       // newton metres for each radian a second. The gears have it, and nothing calms the legs as surely:
	                      // a torque from the control comes a step late, which is too late for parts this light
	low, high: f64,       // radians. For the left leg; the right one's sideways and turn are mirrored
}
Design :: struct {
	power:                   Power_Def,
	chassis:                 [2]Block,           // the frame and the rider
	parts:                   [Part]Block,        // the foot's is a bar with round ends, half.x long and half.z thick
	apart:                   f64,                // each leg's distance from the middle
	hip:                     f64,                // height of the sideways and turning axes above the forward one
	ankle:                   f64,                // depth of the ankle below the forward axis, rod in
	joints:                  [Joint]Turning,     // the slider's comes from `power`
	damping:                 f64,                // of the slider: newton for each metre a second
	grip:                    f64,
}

Machine :: struct {
	first: u64,           // number of the chassis, the legs' parts follow. The joints have the same numbers from here
	power: Power,
}

// What the motors of one leg should do, and its air. The slider has no motor.
Pose :: struct {
	at:     [Joint]f64,       // radians: the motor goes there and holds it
	torque: [Joint]f64,       // or, for those in `free`, it only turns with this much, whatever the place
	free:   bit_set[Joint],
	speed:  f64,              // no faster than this on the way to `at`, radians a second
	order:  Leg_Order,
}

body_number :: proc "contextless" (m: ^Machine, leg: int, part: Part) -> u64 {return m.first + 1 + u64(leg * len(Part)) + u64(part)}
joint_number :: proc "contextless" (m: ^Machine, leg: int, joint: Joint) -> u64 {return m.first + u64(leg * len(Joint)) + u64(joint)}

// Height of the forward axes over flat ground, with legs of this length.
height_over_ground :: proc "contextless" (d: ^Design, length: f64) -> f64 {
	foot := d.parts[.Foot]
	return length - foot.middle.z + foot.half.z
}

// `place` is the middle between the hips' forward axes, in the world's units. The rods are out by `rod`, and locked.
// After an error nothing of the machine is in the world.
build :: proc(m: ^Machine, w: ^physics.World, d: ^Design, first: u64, place: physics.Place, metre: f32, rod: f64 = 0) -> (err: physics.Error) {
	m^ = {first = first, power = make_power(&d.power)}
	for &leg in m.power.legs {
		leg.rod, leg.length = rod, rod
		leg.air = OUTSIDE * room_behind(&d.power, rod)
	}
	made: [BODIES]physics.Handle
	count := 0
	defer if err != .None do physics.remove_part(w, made[:count])

	in_world :: proc(place: physics.Place, at: [3]f64, metre: f32) -> physics.Place {
		return {place.at + linalg.quaternion128_mul_vector3(place.turn, vector(at, metre)), place.turn}
	}
	frame: [2]physics.Shape
	for b, i in d.chassis do frame[i] = box(b, d.grip, metre, b.middle)
	made[0] = physics.create(w, {number = first, kind = .Free, place = place, gravity = 1, shapes = frame[:]}) or_return
	count = 1
	for leg in 0 ..< LEGS {
		side := [3]f64{0, d.apart if leg == 0 else -d.apart, 0}
		for b, part in d.parts {
			at := b.middle
			if part >= .Lower do at.z -= rod
			shape := [1]physics.Shape{box(b, d.grip, metre, 0) if part != .Foot else bar(b, d.grip, metre)}
			made[count] = physics.create(w, {number = body_number(m, leg, part), kind = .Free, place = in_world(place, side + at, metre), gravity = 1, shapes = shape[:]}) or_return
			count += 1
		}
	}

	for leg in 0 ..< LEGS {
		side := [3]f64{0, d.apart if leg == 0 else -d.apart, 0}
		for joint in Joint {
			a := made[0] if joint == .Sideways else made[1 + leg * len(Part) + int(joint) - 1]
			b := made[1 + leg * len(Part) + int(joint)]
			from := side if joint == .Sideways else -d.parts[Part(int(joint) - 1)].middle
			to := -d.parts[Part(joint)].middle
			def := physics.Joint_Def{number = joint_number(m, leg, joint), a = a, b = b}
			// The point on the axis, from the leg's own axis.
			point: [3]f64
			switch joint {
			case .Sideways: point, def.axis = {0, 0, d.hip}, {1, 0, 0}
			case .Turn:     point, def.axis = {0, 0, d.hip}, {0, 0, 1}
			case .Forward:  def.axis = {0, 1, 0}
			case .Slide:    def.kind, def.axis = .Slider, {0, 0, -1}
			case .Ankle:    point, def.axis = {0, 0, -d.ankle}, {0, 1, 0}
			}
			def.on_a, def.on_b = vector(from + point, metre), vector(to + point, metre)
			def.drive = limits_of(d, leg, joint, metre)
			physics.join(w, def) or_return
		}
	}
	return .None
}

// Before the world's step.
before :: proc(m: ^Machine, w: ^physics.World, d: ^Design, poses: ^[LEGS]Pose, dt: f64, metre: f32) -> physics.Error {
	NEARER :: 8      // of the way, each second
	motors: [JOINTS]Motor_Def
	asked, speeds, most, places: [JOINTS]f64
	each: for leg in 0 ..< LEGS do for joint in Joint {
		i := leg * len(Joint) + int(joint)
		state := physics.state_of(w, joint_number(m, leg, joint)) or_continue
		motors[i] = d.joints[joint].motor
		speeds[i], places[i] = f64(state.speed), f64(state.position)
		if joint == .Slide {
			speeds[i] /= f64(metre)
			motors[i] = {torque = 1, fastest = 1}      // it has none
			continue
		}
		asked[i] = poses[leg].torque[joint] if joint in poses[leg].free else math.copy_sign(motors[i].torque, poses[leg].at[joint] - f64(state.position))
	}
	motor_limits(&m.power, &d.power, motors[:], asked[:], speeds[:], most[:], dt)

	slides: [LEGS]f64
	orders: [LEGS]Leg_Order
	for leg in 0 ..< LEGS {
		slides[leg] = speeds[leg * len(Joint) + int(Joint.Slide)]
		orders[leg] = poses[leg].order
	}
	pushes := before_step(&m.power, &d.power, orders, slides, dt)

	for leg in 0 ..< LEGS do for joint in Joint {
		drive := limits_of(d, leg, joint, metre)
		if joint == .Slide {
			p := pushes[leg]
			drive.stiffness, drive.rest = f32(p.stiffness), f32(p.rest) * metre
			drive.damping = f32(d.damping)
		} else {
			pose := &poses[leg]
			// Slower the nearer it is. Physics' own way to a position is so sharp that a standing machine starts to swing.
			i := leg * len(Joint) + int(joint)
			wish := clamp((pose.at[joint] - places[i]) * NEARER, -pose.speed, pose.speed)
			drive.motor = {mode = .Speed, wish = f32(wish)}
			// A torque is a motor that wants to go faster than it can, and may not push harder than that.
			if joint in pose.free do drive.motor.wish = f32(math.copy_sign(d.joints[joint].motor.fastest, pose.torque[joint]))
			drive.motor.most = f32(most[i]) * metre * metre
		}
		physics.set_drive(w, joint_number(m, leg, joint), drive) or_return
	}
	return .None
}

// After it.
after :: proc(m: ^Machine, w: ^physics.World, d: ^Design, dt: f64, metre: f32) {
	lengths, work: [LEGS]f64
	joules := 1 / (f64(metre) * f64(metre))
	for leg in 0 ..< LEGS do for joint in Joint {
		state, _ := physics.state_of(w, joint_number(m, leg, joint))
		stop, damped := f64(state.work.limit) * joules, f64(state.work.damper) * joules
		m.power.book.legs += stop + damped
		m.power.book.lost[.Stops] -= stop
		m.power.book.lost[.Damping] -= damped
		if joint == .Slide {
			lengths[leg], work[leg] = f64(state.position) / f64(metre), f64(state.work.spring) * joules
		} else {
			motor_step(&m.power, &d.power, d.joints[joint].motor, f64(state.work.motor) * joules, f64(state.motor) * joules, dt)
		}
	}
	after_step(&m.power, &d.power, lengths, work)
	compress(&m.power, &d.power, dt)
}

@(private = "file")
limits_of :: proc "contextless" (d: ^Design, leg: int, joint: Joint, metre: f32) -> physics.Drive {
	t := d.joints[joint]
	low, high := t.low, t.high
	switch {
	case joint == .Slide:
		return {limited = true, low = f32(-d.power.travel) * metre, high = f32(d.power.stroke + d.power.travel) * metre}
	case leg == 1 && (joint == .Sideways || joint == .Turn):
		low, high = -t.high, -t.low
	}
	return {limited = true, low = f32(low), high = f32(high), damping = f32(t.friction) * metre * metre}
}

@(private)
vector :: proc "contextless" (v: [3]f64, metre: f32) -> [3]f32 {return {f32(v.x), f32(v.y), f32(v.z)} * metre}

@(private = "file")
box :: proc "contextless" (b: Block, grip: f64, metre: f32, at: [3]f64) -> physics.Shape {
	h := vector(b.half, metre)
	return {solid = physics.Box{h}, place = {vector(at, metre), 1}, density = f32(b.mass) / (8 * h.x * h.y * h.z), friction = f32(grip)}
}
// Lies along x: it stands on its whole length and rolls sideways.
@(private = "file")
bar :: proc "contextless" (b: Block, grip: f64, metre: f32) -> physics.Shape {
	h := vector(b.half, metre)
	r, line := h.z, 2 * (h.x - h.z)
	return {
		solid = physics.Capsule{{-line / 2, 0, 0}, {line / 2, 0, 0}, r}, place = physics.HERE,
		density = f32(b.mass) / (math.PI * r * r * (line + 4 * r / 3)), friction = f32(grip),
	}
}
