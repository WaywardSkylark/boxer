// SPDX-License-Identifier: GPL-2.0-or-later
package walker

import "core:math"
import "core:math/linalg"
import "../lib/physics"

// x is forward, y left and z up. Lengths here are in metres; the world's units only appear where physics is called.
//
// Each leg, from the top: the hip swings sideways, the yoke turns, the upper leg swings forward, the lower leg slides out of
// it, the foot tips. Another design may have a knee instead of the slider, and a hock below it: `Design.has` says which joints a
// leg has. All positions are 0 when the machine stands straight with its rods in and its springs loose.

// Each joint moves the part with the same place in the list, and that hangs on the part of the joint before, of those there are.
Part :: enum u8 {Hip, Yoke, Upper, Lower, Shin, Shank, Ball, Foot}
Joint :: enum u8 {Sideways, Turn, Forward, Slide, Knee, Hock, Tip, Ankle}      // .Tip lets the foot lean sideways
BODIES :: 1 + LEGS * len(Part)       // at most, and as many numbers belong to a machine. `bodies` tells how many it has

Block :: struct {
	mass:   f64,
	middle: [3]f64,       // from the middle between both hips' forward axes, or from the leg's own axis
	half:   [3]f64,
}
Turning :: struct {
	motor:     Motor_Def,
	low, high: f64,       // radians. For the left leg; the right one's sideways and turn are mirrored
}
// The old one-fifth per substep at 60 Hz with four substeps.
// Round up so the solver's own ceiling still wins at that rate.
POSITION_RATE :: 48.00001

Design :: struct {
	position_rate:           f32,                // position motor gain per second
	buttons: Knee_Buttons_Def,
	has:                     bit_set[Joint],     // the joints of a leg
	power:                   Power_Def,
	chassis:                 [2]Block,           // the frame and the rider
	parts:                   [Part]Block,        // the foot's is a bar on two round pads, half.x long and half.z thick
	apart:                   f64,                // each leg's distance from the middle
	hip:                     f64,                // height of the sideways and turning axes above the forward one
	knee, hock:              f64,                // depth of the knee and the hock below the forward axis, leg straight
	ankle:                   f64,                // depth of the ankle below the forward axis, rod in or leg straight
	joints:                  [Joint]Turning,     // the slider's comes from `power`
	reach:                   [2]f64,             // shortest and longest from hip to ankle, for a leg with a knee,
	stands:                  f64,                // the length it stands with,
	stiff:                   f64,                // and how hard it holds that: newton for each metre
	toes:                    [5][2]f64,          // where the foot's tips are, ahead and left of the ankle. All 0: it has none
	coil:                    Coil_Def,
	placed:                  Placed_Def,
	warm:                    Warm_Def,           // of each motor but the slider's
	shaft:                   Shaft_Def,          // an engine that swings the hips by cranks. 0 watts: it has none
	cam:                     Cam_Def,            // and winds the knees' springs. Without it they have motors
	flat:                    bool,               // the foot is a board, not a bar on two round pads
	swings:                  Motor_Def,          // the slider's motor in its fast gear, for a leg that carries nothing
	gait:                    Gait_Def,
	run:                     Run_Def,
	assist:                  Assist_Def,
	hop:                     Hop_Def,            // out of the walk, of a machine with knees
	pace:                    Pace_Def,           // where the helper goes slower
	bound:                   Bound_Def,
	load:                    Load_Def,
	feet:                    Feet_Def,           // the trial that pushes with the feet, feet.odin
	damping:                 f64,                // of the slider or the bent leg: newton for each metre a second
	grip:                    f64,
}

Machine :: struct {
	buttons: Knee_Buttons,
	first: u64,           // number of the chassis, the legs' parts follow. The joints have the same numbers from here
	has:   bit_set[Joint], // as in the design it was built from
	power: Power,
	gait:  Gait,
	run:   Run,
	assist: Assist,
	hop:   Hop,
	helper: Helper,
	bound: Bound,
	fast:  [LEGS]bool,    // the slider's motor is in its fast gear
	record: Record,
	charge: Charge,
	coils:  [LEGS]Coil,
	warm:   [LEGS][Joint]Warm,
	shaft:  Shaft,
	cranks: [LEGS]Crank,
	cams:   [LEGS]Cam,
	order:  Shaft_Order,  // of the shaft, for the next step. The gear is the rider's
	swung:  f64,          // joules the cranks gave the hips, less what they got back,
	levered: f64,         // and the levers there
	placed: Placed,
}

// What the motors of one leg should do, and its air. The slider's motor is the leg lift: newton and metres, only with `lift`.
Pose :: struct {
	at:     [Joint]f64,       // radians: the motor goes there and holds it
	torque: [Joint]f64,       // or, for those in `free`, it only turns with this much, whatever the place. For the others the most, 0 is all it has
	free:   bit_set[Joint],
	lift:   bool,
	pushing: bool,
	speed:  f64,              // no faster than this on the way to `at`, radians a second
	order:  Leg_Order,
	drags:  [Joint]f64,       // a damper beside the motor, newton metres for each radian a second. Not the slider's
	unhook: bool,             // the catch keeps the coil wound
	tied:   bool,             // two rods hold the hock at `at`, beside its motor's torque
}

// Only of parts and joints that it has.
body_number :: proc "contextless" (m: ^Machine, leg: int, part: Part) -> u64 {return joint_number(m, leg, Joint(part)) + 1}
joint_number :: proc "contextless" (m: ^Machine, leg: int, joint: Joint) -> u64 {return m.first + u64(spot(m.has, leg, joint))}

joints :: proc "contextless" (m: ^Machine) -> int {return LEGS * card(m.has)}
bodies :: proc "contextless" (m: ^Machine) -> int {return 1 + joints(m)}

// The part with this place among the bodies, which isn't the chassis.
part_of :: proc "contextless" (m: ^Machine, body: int) -> (part: Part) {
	left := (body - 1) % card(m.has)
	for joint in m.has {
		if left == 0 do return Part(joint)
		left -= 1
	}
	return
}

// The place of a joint in lists that have only those there are.
@(private = "file")
spot :: proc "contextless" (has: bit_set[Joint], leg: int, joint: Joint) -> int {
	above: bit_set[Joint]
	for other in has do if other < joint do above += {other}
	return leg * card(has) + card(above)
}

// Height of the forward axes over flat ground, with legs of this length.
height_over_ground :: proc "contextless" (d: ^Design, length: f64) -> f64 {
	foot := d.parts[.Foot]
	return length - foot.middle.z + foot.half.z
}

// `place` is the middle between the hips' forward axes, in the world's units. The rods are out by `rod`, and locked. With knees
// the legs are bent, and longer than straight by `rod`, which is below 0.
// A compound chassis can replace the two default shapes. Its origin is still the hip midpoint.
// After an error nothing of the machine is in the world.
build :: proc(m: ^Machine, w: ^physics.World, d: ^Design, first: u64, place: physics.Place, metre: f32, rod: f64 = 0, chassis: []physics.Shape = nil) -> (err: physics.Error) {
	m^ = {first = first, has = d.has, power = make_power(&d.power), helper = {allowed = NONE}}
	for &leg in m.power.legs {
		leg.rod, leg.length = rod, rod
		leg.air = OUTSIDE * room_behind(&d.power, rod)
	}
	if d.shaft.watts > 0 do start_cranks(m, d)
	made: [BODIES]physics.Handle
	count := 0
	defer if err != .None do physics.remove_part(w, made[:count])

	in_world :: proc(place: physics.Place, at: [3]f64, metre: f32) -> physics.Place {
		return {place.at + linalg.quaternion128_mul_vector3(place.turn, vector(at, metre)), place.turn}
	}
	frame: [2]physics.Shape
	for b, i in d.chassis do frame[i] = box(b, SHELL, metre, b.middle)
	made[0] = physics.create(w, {number = first, kind = .Free, place = place, gravity = 1, shapes = chassis if len(chassis) > 0 else frame[:]}) or_return
	count = 1
	for leg in 0 ..< LEGS {
		side := [3]f64{0, d.apart if leg == 0 else -d.apart, 0}
		angles: [Joint]f64
		if .Knee in d.has do bend(d, d.ankle + rod, 0, &angles)
		hanging := Hanging{turn = 1}
		for joint in d.has {
			part := Part(joint)
			b := d.parts[part]
			at := b.middle
			if .Knee in d.has {
				point, _ := axis_of(d, joint)
				at = hang(&hanging, point, b.middle, angles[joint])
			} else if part >= .Lower do at.z -= rod
			shape, foot := [1]physics.Shape{box(b, d.grip if part == .Foot else SHELL, metre, 0)}, pads(b, d.grip, metre)
			if joint == d.coil.joint && d.coil.stiff > 0 do m.coils[leg] = make_coil(&d.coil, abs(angles[joint]))
			if joint == .Knee do m.cams[leg] = {rest = angles[joint], bend = angles[joint]}
			tips := tips_of(d, metre)
			lies := in_world(place, side + at, metre)
			if .Knee in d.has do lies.turn *= hanging.turn
			made[count] = physics.create(w, {number = body_number(m, leg, part), kind = .Free, place = lies, gravity = 1, shapes = tips[:] if part == .Foot && d.toes != {} else shape[:] if part != .Foot || d.flat else foot[:]}) or_return
			count += 1
		}
	}

	for leg in 0 ..< LEGS {
		side := [3]f64{0, d.apart if leg == 0 else -d.apart, 0}
		a, from := made[0], side
		for joint in d.has {
			b := made[1 + spot(d.has, leg, joint)]
			to := -d.parts[Part(joint)].middle
			def := physics.Joint_Def{number = joint_number(m, leg, joint), a = a, b = b}
			point: [3]f64
			point, def.axis = axis_of(d, joint)
			if joint == .Slide do def.kind = .Slider
			def.on_a, def.on_b = vector(from + point, metre), vector(to + point, metre)
			def.drive = limits_of(d, leg, joint, metre)
			physics.join(w, def) or_return
			a, from = b, to
		}
	}
	return .None
}

// A point on the axis, from the leg's own axis, and the axis.
@(private)
axis_of :: proc "contextless" (d: ^Design, joint: Joint) -> (point: [3]f64, axis: [3]f32) {
	switch joint {
	case .Sideways: return {0, 0, d.hip}, {1, 0, 0}
	case .Turn:     return {0, 0, d.hip}, {0, 0, 1}
	case .Forward:  return 0, {0, 1, 0}
	case .Slide:    return 0, {0, 0, -1}
	case .Knee:     return {0, 0, -d.knee}, {0, 1, 0}
	case .Hock:     return {0, 0, -d.hock}, {0, 1, 0}
	case .Tip:      return {0, 0, -d.ankle}, {1, 0, 0}
	case .Ankle:    return {0, 0, -d.ankle}, {0, 1, 0}
	}
	return
}

@(private = "file")
motor_of :: proc "contextless" (m: ^Machine, d: ^Design, joint: Joint) -> Motor_Def {
	#partial switch joint {
	case .Forward:  if m.run.runs do return d.run.forward
	case .Sideways: if m.run.runs do return d.run.sideways
	}
	return d.joints[joint].motor
}

// Before the world's step.
before :: proc(m: ^Machine, w: ^physics.World, d: ^Design, poses: ^[LEGS]Pose, dt: f64, metre: f32) -> physics.Error {
	motors: [LEGS * len(Joint)]Motor_Def
	asked, likely, speeds, most: [LEGS * len(Joint)]f64
	count := joints(m)
	for leg in 0 ..< LEGS do for joint in m.has {
		i := spot(m.has, leg, joint)
		state := physics.state_of(w, joint_number(m, leg, joint)) or_continue
		motors[i] = motor_of(m, d, joint)
		if m.gait.walks && m.buttons.effort[leg] > 0 {
			// Overcurrent raises the limit. Actual heat is still
			// proportional to torque squared at the original rating.
			gain := 1 + m.buttons.effort[leg]
			motors[i].torque *= gain
			motors[i].heat *= gain * gain
		}
		speeds[i] = f64(state.speed)
		if joint == .Slide {
			speeds[i] /= f64(metre)
			m.fast[leg] = poses[leg].lift
			if poses[leg].order.catch do continue
			if m.fast[leg] do motors[i] = d.swings
			if .Slide in poses[leg].free do asked[i] = poses[leg].torque[.Slide]
			if poses[leg].lift do asked[i] = math.copy_sign(motors[i].torque, poses[leg].at[joint] - f64(state.position / metre))
			likely[i] = f64(state.motor / metre)
			continue
		}
		// A motor that holds a place may use all it has, and mostly needs about what it needed last.
		likely[i] = poses[leg].torque[joint] if joint in poses[leg].free else f64(state.motor / (metre * metre))
		asked[i] = poses[leg].torque[joint] if joint in poses[leg].free else math.copy_sign(poses[leg].torque[joint] if poses[leg].torque[joint] > 0 else motors[i].torque, poses[leg].at[joint] - f64(state.position))
		if d.warm.winding > 0 {
			has := motors[i].torque * warm_share(&d.warm, motors[i], m.warm[leg][joint])
			asked[i] = clamp(asked[i], -has, has)
		}
	}
	motor_limits(&m.power, &d.power, motors[:count], asked[:count], likely[:count], speeds[:count], most[:count], dt)

	slides: [LEGS]f64
	orders: [LEGS]Leg_Order
	for leg in 0 ..< LEGS {
		if .Slide in m.has do slides[leg] = speeds[spot(m.has, leg, .Slide)]
		orders[leg] = poses[leg].order
	}
	pushes: [LEGS]Push
	if .Slide in m.has do pushes = before_step(&m.power, &d.power, orders, slides, dt)

	for leg in 0 ..< LEGS do for joint in m.has {
		i := spot(m.has, leg, joint)
		drive := limits_of(d, leg, joint, metre)
		if joint == .Slide {
			p := pushes[leg]
			drive.stiffness, drive.rest = f32(p.stiffness), f32(p.rest) * metre
			drive.damping = f32(d.damping)
			if poses[leg].pushing do drive.damping *= f32(clamp(d.load.push_damping, 0, 1))
			if .Slide in poses[leg].free {
				drive.motor = {mode = .Speed, wish = f32(math.copy_sign(motors[i].fastest, asked[i])) * metre, most = f32(most[i]) * metre}
			}
			if poses[leg].lift {
				drive.damping = 0         // that is air pressed through the valves, which are open now
				drive.motor = {mode = .Position, wish = f32(poses[leg].at[joint]) * metre, fastest = f32(motors[i].fastest) * metre, most = f32(most[i]) * metre}
			}
			// A friction brake asks for zero speed up to its rated force.
			if orders[leg].catch {
				drive.motor = {mode = .Speed, most = f32(d.load.catch_force) * metre}
			}
		} else {
			pose := &poses[leg]
			drive.motor = {mode = .Position, wish = f32(pose.at[joint]), fastest = f32(pose.speed if joint != .Hock else motors[i].fastest)}      // it has to follow the knee
			// A torque is a motor that wants to go faster than it can, and may not push harder than that.
			if joint in pose.free do drive.motor = {mode = .Speed, wish = f32(math.copy_sign(motor_of(m, d, joint).fastest, pose.torque[joint]))}
			drive.motor.most = f32(most[i]) * metre * metre
			drive.damping = f32(pose.drags[joint]) * metre * metre
			if joint == .Knee && d.cam.stiff > 0 {
				state, _ := physics.state_of(w, joint_number(m, leg, joint))
				turn_cam(m, d, leg, pose, f64(state.position), f64(state.speed), dt)
				drive.motor = {}
				drive.stiffness, drive.rest = f32(d.cam.stiff) * metre * metre, f32(m.cams[leg].rest)
			}
			if joint == d.coil.joint && d.coil.stiff > 0 {
				state, _ := physics.state_of(w, joint_number(m, leg, joint))
				side := math.sign(f64(state.position))
				stiff, rest := before_coil(&m.coils[leg], &d.coil, abs(f64(state.position)), side * f64(state.speed), pose.unhook, dt)
				drive.stiffness, drive.rest = f32(stiff) * metre * metre, f32(side * rest)
			}
			if joint == .Hock && pose.tied {
				rods, coil := f32(RODS) * metre * metre, drive.stiffness
				drive.rest = (rods * f32(pose.at[joint]) + coil * drive.rest) / (rods + coil)
				drive.stiffness = rods + coil
				drive.damping += f32(RODS_DAMPING) * metre * metre
			}
		}
		if drive.motor.mode == .Position do drive.motor.rate = d.position_rate
		physics.set_drive(w, joint_number(m, leg, joint), drive) or_return
	}
	return .None
}

// After it.
after :: proc(m: ^Machine, w: ^physics.World, d: ^Design, dt: f64, metre: f32) {
	lengths, work: [LEGS]f64
	joules := 1 / (f64(metre) * f64(metre))
	cranked: [LEGS]f64
	if d.shaft.watts > 0 {
		torques: [LEGS]f64
		for &torque, leg in torques do torque = f64((physics.state_of(w, joint_number(m, leg, .Forward)) or_else {}).motor) * joules
		cranked = turn_cranks(m, d, torques, dt)
	}
	for leg in 0 ..< LEGS do for joint in m.has {
		state, _ := physics.state_of(w, joint_number(m, leg, joint))
		stop, damped := f64(state.work.limit) * joules, f64(state.work.damper) * joules
		m.power.book.legs += stop + damped
		m.power.book.lost[.Stops] -= stop
		m.power.book.lost[.Damping] -= damped
		if joint == .Slide {
			lengths[leg], work[leg] = f64(state.position) / f64(metre), f64(state.work.spring) * joules
			if m.power.legs[leg].caught {
				catch_work(&m.power, f64(state.work.motor) * joules)
				continue
			}
			motor_step(&m.power, &d.power, d.swings if m.fast[leg] else d.joints[joint].motor, f64(state.work.motor) * joules, f64(state.motor / metre), dt)
		} else {
			if joint == d.coil.joint && d.coil.stiff > 0 do after_coil(&m.coils[leg], &d.coil, abs(f64(state.position)), f64(state.work.spring) * joules)
			if joint == .Knee && d.cam.stiff > 0 {
				after_cam(&m.cams[leg], &d.cam, f64(state.position), f64(state.work.spring) * joules)
				continue
			}
			// Crank and lever sit one behind the other: the same torque goes through both, and the lever does the rest of the work.
			if joint == .Forward && d.shaft.watts > 0 {
				work_lever(m, d, f64(state.work.motor) * joules - cranked[leg])
				continue
			}
			heat := motor_step(&m.power, &d.power, motor_of(m, d, joint), f64(state.work.motor) * joules, f64(state.motor) * joules, dt)
			warm_step(&d.warm, &m.warm[leg][joint], heat, dt)
		}
	}
	if d.shaft.watts > 0 do charge(m, d, dt)
	if .Slide in m.has do after_step(&m.power, &d.power, lengths, work)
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
	return {limited = true, low = f32(low), high = f32(high)}
}

@(private)
vector :: proc "contextless" (v: [3]f64, metre: f32) -> [3]f32 {return {f32(v.x), f32(v.y), f32(v.z)} * metre}

// The soles are rubber, all the rest is not. Two surfaces hold with the root of their product: a tyre on dry stone (0.8) 1.1,
// on gravel 0.6 and on wet earth 0.5, where the ground itself gives way. shortcut: one number for holding and for sliding, a
// tyre that slides holds about a quarter less; a second number in the physics when slides should feel different.
RUBBER :: 1.5
@(private)
SHELL :: 0.9

@(private)
box :: proc "contextless" (b: Block, grip: f64, metre: f32, at: [3]f64) -> physics.Shape {
	h := vector(b.half, metre)
	return {solid = physics.Box{h}, place = {vector(at, metre), 1}, density = f32(b.mass) / (8 * h.x * h.y * h.z), friction = f32(grip)}
}
// Lies along x and stands on a round pad at each end, so that it rolls sideways. The bar between them is higher: a load near its
// middle would leave no grip against turning, and where the ground's triangles meet that is where the load goes.
@(private = "file")
pads :: proc "contextless" (b: Block, grip: f64, metre: f32) -> [3]physics.Shape {
	HIGHER :: 0.02
	h := vector(b.half, metre)
	r, thin, end := h.z, h.z - HIGHER * metre, h.x - h.z
	density := f32(b.mass) / (math.PI * (8 * r * r * r / 3 + thin * thin * (2 * end + 4 * thin / 3)))
	return {
		{solid = physics.Sphere{r}, place = {{end, 0, 0}, 1}, density = density, friction = f32(grip)},
		{solid = physics.Sphere{r}, place = {{-end, 0, 0}, 1}, density = density, friction = f32(grip)},
		{solid = physics.Capsule{{-end, 0, 0}, {end, 0, 0}, thin}, place = physics.HERE, density = density, friction = f32(grip)},
	}
}
// A round tip at the end of each toe. The toes are thinner, so that only tips touch level ground.
@(private = "file")
tips_of :: proc "contextless" (d: ^Design, metre: f32) -> (shapes: [2 * len(d.toes)]physics.Shape) {
	b := d.parts[.Foot]
	r, thin := f32(b.half.z) * metre, f32(b.half.z * 0.6) * metre
	ankle := vector({-b.middle.x, 0, 0}, metre)
	room: f32
	for toe, i in d.toes {
		tip := ankle + vector({toe.x, toe.y, 0}, metre)
		long := linalg.length(tip - ankle)
		room += math.PI * (4 * r * r * r / 3 + thin * thin * (long + 4 * thin / 3))
		shapes[2 * i] = {solid = physics.Sphere{r}, place = {tip, 1}, friction = f32(d.grip)}
		shapes[2 * i + 1] = {solid = physics.Capsule{ankle, tip, thin}, place = physics.HERE, friction = f32(d.grip)}
	}
	for &s in shapes do s.density = f32(b.mass) / room
	return
}
