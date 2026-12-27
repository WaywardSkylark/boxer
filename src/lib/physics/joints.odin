// SPDX-License-Identifier: GPL-2.0-or-later
package physics

// Joints hold two bodies together and leave one motion free: a hinge turns, a slider moves along a line. That motion can
// have limits, a spring with a damper, a steady force and a motor.
//
//	physics.join(&w, {number = 1, kind = .Hinge, a = body, b = leg, on_a = {0, 0, -0.5}, on_b = {0, 0, 0.6}, axis = {0, 1, 0},
//		drive = {limited = true, low = -1, high = 1, motor = {mode = .Position, wish = 0.3, fastest = 2, most = 800}}})
//
// The simplest way is to make all parts of a machine in one posture, all turned the same way: then every position is 0 there.
//
// Joined bodies fall asleep, wake and are saved together. Two that are joined directly don't collide, unless `touch` says so;
// all others do. Removing a body removes its joints. No loops of joints, they are not tested.

Joint_Kind :: enum u8 {
	Hinge,     // b turns around the axis, against a. The position is an angle, -pi to pi: whole turns aren't counted
	Slider,    // b moves along the axis and doesn't turn against a. The position is a length
}

Joint_Def :: struct {
	number:     u64,        // the joint for good, in saves and in every call here. Joints have numbers of their own
	kind:       Joint_Kind,
	a, b:       Handle,     // one of them .Free, at least
	on_a, on_b: [3]f32,     // the same point, in the axes of each body
	axis:       [3]f32,     // in the axes of both. Any length but 0
	                        // The position is 0 when both are turned the same way (hinge) or the points are in one place (slider)
	touch:      bool,       // the two collide with each other
	drive:      Drive,
}

// What may change at any time. "Force" is a torque for a hinge, and "position" an angle.
Drive :: struct {
	limited:   bool,
	low, high: f32,         // -3 to 3 for a hinge
	stiffness: f32,         // of a spring: force for each unit of position away from `rest`
	rest:      f32,
	damping:   f32,         // force for each unit of position a second
	force:     f32,         // towards a higher position, the same during the whole step
	motor:     Motor,
}

Motor :: struct {
	mode:    enum u8 {Off, Speed, Position},
	wish:    f32,           // the speed, or the position
	fastest: f32,           // .Position: on the way there
	most:    f32,           // force
	rate:    f32,           // .Position: gain per second, 0 keeps the default of 20% per substep
}

// Forces are the average of the last step, above 0 towards a higher position.
//
// `work` is what the bodies got in the last step, below 0 what was taken from them. Together with that of gravity and contacts
// it is the change of their energy, so a battery or a tank can count with it. A spring holds
// stiffness * (position - rest)^2 / 2, with the `stiffness` given here; what it doesn't give back of that is lost.
Joint_State :: struct {
	position, speed: f32,
	using force:     Efforts,
	work:            Efforts,
	stiffness:       f32,    // the spring's as it was used, less than asked for when it was too stiff for the steps
	low, high:       bool,   // the limits it was at during the step
	apart:           f32,    // how far the two points are from where the joint wants them
	bent:            f32,    // and by which angle b is turned out of the joint
}
Efforts :: struct {motor, spring, damper, steady, limit: f32}

join :: proc(w: ^World, def: Joint_Def) -> Error {
	s := w.impl
	if s == nil do return .Not_Ready
	if def.number == 0 do return .No_Number
	_, a := body_of(s, def.a) or_return
	_, b := body_of(s, def.b) or_return
	axis, long := direction(def.axis)
	if !long || !fine_v(def.axis) do return .Bad_Value
	enter_link(s, {number = def.number, kind = def.kind, a = a, b = b, on_a = def.on_a, on_b = def.on_b, axis = axis, touch = def.touch, drive = def.drive}) or_return
	wake_link(s, a, b)
	return .None
}

unjoin :: proc(w: ^World, number: u64) -> Error {
	l := link_of(w.impl, number) or_return
	s := w.impl
	wake_link(s, l.a, l.b)
	untie(s)
	ordered_remove(&s.links, find_link(s, number))
	tie(s)
	return .None
}

// Wakes the two if something is different.
set_drive :: proc(w: ^World, number: u64, drive: Drive) -> Error {
	l := link_of(w.impl, number) or_return
	if !fine_drive(l.kind, drive) do return .Bad_Value
	if l.drive == drive do return .None
	l.drive = drive
	wake_link(w.impl, l.a, l.b)
	return .None
}
drive_of :: proc(w: ^World, number: u64) -> (drive: Drive, ok: bool) {
	l, err := link_of(w.impl, number)
	if err != .None do return
	return l.drive, true
}

state_of :: proc(w: ^World, number: u64) -> (state: Joint_State, ok: bool) {
	s := w.impl
	l, err := link_of(s, number)
	if err != .None do return
	a, b := &s.slots[l.a], &s.slots[l.b]
	x := Mover{speed = a.speed, spin = a.spin, turn = a.place.turn}
	y := Mover{speed = b.speed, spin = b.spin, turn = b.place.turn}
	r := Row{link = l, x = &x, y = &y}
	aim(&r, a, b)
	state = l.state
	state.position, state.speed = r.position, drive_speed(&r)
	off := r.off if l.kind == .Hinge else r.off - r.axis * dot(r.off, r.axis)
	state.apart, state.bent = length(off), length(r.tilt)
	return state, true
}
