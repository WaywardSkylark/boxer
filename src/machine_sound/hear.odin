// SPDX-License-Identifier: GPL-2.0-or-later
package machine_sound

import "../walker"

Ground :: enum u8 {Hard, Gravel, Wet}

// What there is to hear of a machine in one step of the world. Metres, newton, watts and seconds.
Heard :: struct {
	legs:       [walker.LEGS]Leg,
	compressor: f32,              // watts it takes
	no_air:     bool,
	oil:        f32,              // actual valve flow in litres per second
}
Leg :: struct {
	motors:  [walker.Joint]Motor,
	ground:  Ground,
	push:    f32,                 // of the ground
	landed:  bool,                // in this step, and how fast it came down
	hit:     f32,
	slips:   f32,                 // how fast the foot slides along, while it is pushed
	fill:    f32,                 // watts of air that come from the tank
	breath:  f32,                 // and through the wide way outside: below 0 is out
	pressed: f32,                 // of the spring's way, 1 is its end
	gives:   f32,                 // watts in a lock that slips
	locked:  bool,
}
Motor :: struct {
	speed, load: f32,             // of the most it can, 0 to 1
}

hear :: proc(r: ^walker.Report, d: ^walker.Design) -> (h: Heard) {
	h.no_air = d.power.tank <= 0
	h.compressor = f32(r.compressor)
	h.oil = f32(r.flow.used * 1000)
	for &l, i in h.legs {
		leg, foot := &r.legs[i], &r.feet[i]
		for &m, joint in l.motors {
			motor := d.swings if joint == .Slide && !leg.locked else d.joints[joint].motor
			if motor.fastest == 0 do continue      // no such joint
			m = {min(f32(abs(leg.joints[joint].speed) / motor.fastest), 1), min(f32(leg.joints[joint].effort), 1)}
		}
		l.ground = ground_of(foot.on, foot.friction)
		l.push, l.landed, l.hit, l.slips = f32(foot.load), foot.landed, f32(foot.hit), f32(foot.slip)
		// Only air from the tank loses something in the valve: else the leg sucks it in from outside as its rod comes out.
		if leg.flow > 0 && r.lost[.Valve] > 0 do l.fill = f32(leg.flow)
		else do l.breath = f32(leg.flow)
		l.pressed, l.locked = clamp(f32(leg.pressed), 0, 1), leg.locked
		if leg.locked && leg.pressed > 0.95 do l.gives = f32(r.lost[.Lock])
	}
	return
}

// A cell's ground has the number 0 in its room. All else is a thing, and those are hard.
@(private)
ground_of :: proc(on: u64, friction: f64) -> Ground {
	if u32(on) != 0 || friction > 0.65 do return .Hard
	return .Gravel if friction > 0.375 else .Wet
}
