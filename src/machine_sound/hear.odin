// SPDX-License-Identifier: GPL-2.0-or-later
package machine_sound

import "core:math/linalg"
import "../lib/physics"
import "../walker"

Ground :: enum u8 {Hard, Gravel, Wet}

// What there is to hear of a machine in one step of the world. Metres, newton, watts and seconds.
Heard :: struct {
	feet:       [walker.LEGS]Foot,
	legs:       [walker.LEGS]Leg,
	motors:     [walker.JOINTS]Motor,
	compressor: f32,              // watts it takes
}
Foot :: struct {
	ground: Ground,
	push:   f32,                  // of the ground, straight up
	falls:  f32,                  // how fast it came down before this step
	slips:  f32,                  // how fast it slides along, while it is pushed
}
Leg :: struct {
	fill:        f32,             // watts of air that come from the tank
	breath:      f32,             // and through the wide way outside: below 0 is out
	pressed:     f32,             // of the spring's way, 1 is its end
	gives:       f32,             // how fast the rod slips through its lock
	locked:      bool,
}
Motor :: struct {
	speed: f32,                   // of all its speed, 0 to 1
	load:  f32,                   // of all its torque, 0 to 1
}

// What has to be remembered from before the step.
Before :: struct {
	power: walker.Power,
	falls: [walker.LEGS]f32,
}
before :: proc(m: ^walker.Machine, w: ^physics.World, metre: f32) -> (b: Before) {
	b.power = m.power
	for &falls, leg in b.falls {
		foot, _ := physics.find(w, walker.body_number(m, leg, .Foot))
		speed, _, _ := physics.motion_of(w, foot)
		falls = max(-speed.z / metre, 0)
	}
	return
}

// After `walker.after`. `grounds` is what each foot is over.
hear :: proc(m: ^walker.Machine, w: ^physics.World, d: ^walker.Design, b: ^Before, grounds: [walker.LEGS]Ground, dt: f64, metre: f32) -> (h: Heard) {
	from_tank := m.power.book.lost[.Valve] > b.power.book.lost[.Valve]
	for leg in 0 ..< walker.LEGS {
		foot, _ := physics.find(w, walker.body_number(m, leg, .Foot))
		f := &h.feet[leg]
		f.ground, f.falls = grounds[leg], b.falls[leg]
		found: [16]physics.Pressing
		n := min(physics.pressing(w, foot, found[:]), len(found))
		for p in found[:n] {
			number, _ := physics.number_of(w, p.other)
			if number >= m.first && number < m.first + walker.BODIES do continue
			f.push += p.push / metre
			speed, _ := physics.speed_at(w, foot, p.at)
			if p.push > 0 do f.slips = max(f.slips, linalg.length(speed.xy) / metre)
		}

		was, is := b.power.legs[leg], m.power.legs[leg]
		l := &h.legs[leg]
		flow := f32((is.air - was.air) / dt)
		// A cylinder sucks when its rod goes in the wide way: only air from the tank is lost in the valve.
		if from_tank && flow > 0 do l.fill = flow
		else do l.breath = flow
		l.pressed = clamp(f32((is.rod - is.length) / d.power.travel), 0, 1)
		l.locked = is.locked
		if is.locked do l.gives = f32(max(was.rod - is.rod, 0) / dt)

		for joint in walker.Joint {
			state, _ := physics.state_of(w, walker.joint_number(m, leg, joint))
			motor := d.swings if joint == .Slide && m.fast[leg] else d.joints[joint].motor
			unit := metre if joint == .Slide else 1
			h.motors[leg * len(walker.Joint) + int(joint)] = {
				speed = min(abs(state.speed) / unit / f32(motor.fastest), 1),
				load  = min(abs(state.force.motor) / (metre * (metre if joint != .Slide else 1)) / f32(motor.torque), 1),
			}
		}
	}
	h.compressor = f32((m.power.book.lost[.Compressor] - b.power.book.lost[.Compressor]) / (1 - d.power.compressing) / dt)
	return
}
