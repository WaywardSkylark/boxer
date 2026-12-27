// SPDX-License-Identifier: GPL-2.0-or-later
package walker

import "core:math/linalg"
import "../lib/physics"

// Two planted legs on the high rail, with an optional vertical lift.
// Displacements in m³/rad on the hinges, m² on the ram.
Hydraulic_Def :: struct {
	frame: Design,
	supply: Oil_Def,
	energy, pressure, swing: f64,
	displacement: [Joint]f64,
	rate: f64,
	cargo: Block,
	ram, stroke, lift: f64,
}

PORTS :: LEGS * len(Joint) + 1
Hydraulic :: struct {
	body: Machine,
	oil: Oil,
	target, low: f64,
	lift: u64,
	asks: [PORTS]Oil_Demand,
	grants: [PORTS]Oil_Grant,
	start: [PORTS]f64,
	asked, granted, used, pressure, height: f64,
	work, drift, lift_work: f64,
}

// Reserve BODIES + 1 numbers including the optional pallet. Its joint
// uses the same number as the pallet in the separate joint table.
build_hydraulic :: proc(h: ^Hydraulic, w: ^physics.World, d: ^Hydraulic_Def, first: u64, place: physics.Place, metre: f32,
	chassis: []physics.Shape = nil, payload: []physics.Shape = nil) -> (err: physics.Error) {
	h^ = {oil = {shaft = d.energy}, target = oil_volume(&d.supply, d.pressure)}
	frame := &d.frame
	if .Knee not_in frame.has || .Slide in frame.has do return .Bad_Value
	for j in frame.has {
		if d.displacement[j] <= 0 do return .Bad_Value
	}
	if d.cargo.mass != 0 && d.ram <= 0 do return .Bad_Value
	build(&h.body, w, frame, first, place, metre, frame.stands - frame.ankle, chassis) or_return
	if d.cargo.mass == 0 do return
	made: [BODIES+1]physics.Handle
	n := bodies(&h.body)
	for i in 0..<n do made[i], _ = physics.find(w, first + u64(i))
	defer if err != .None do physics.remove_part(w, made[:n])
	at := vector(d.cargo.middle, metre)
	half := vector(d.cargo.half, metre)
	shape := [?]physics.Shape{{solid = physics.Box{half}, place = physics.HERE, friction = SHELL,
		density = f32(d.cargo.mass)/(8*half.x*half.y*half.z)}}
	cargo := place
	cargo.at += linalg.quaternion128_mul_vector3(place.turn, at)
	h.lift = first + BODIES
	made[n] = physics.create(w, {number = h.lift, kind = .Free, gravity = 1, place = cargo, shapes = payload if len(payload) > 0 else shape[:]}) or_return
	n += 1
	physics.join(w, {number = h.lift, kind = .Slider, a = made[0], b = made[n-1], axis = {0,0,1}, on_a = at,
		drive = {limited = true, high = f32(d.stroke)*metre}}) or_return
	return
}

@(private)
port :: proc(h: ^Hydraulic, i: int, metre: f32) -> (number: u64, scale: f64) {
	if i == joints(&h.body) do return h.lift, f64(metre)
	return h.body.first + u64(i), 1
}

// Call immediately before the physics step. Length is hip to ankle in
// metres. Height is the ram extension relative to the chassis.
before_hydraulic :: proc(h: ^Hydraulic, w: ^physics.World, d: ^Hydraulic_Def, length, height, dt: f64, metre: f32) -> physics.Error {
	angles: [Joint]f64
	bend(&d.frame, length, 0, &angles)
	n := 0
	ask :: proc(h: ^Hydraulic, i: int, w: ^physics.World, metre: f32, to, rate, volume: f64) {
		number, scale := port(h, i, metre)
		s, _ := physics.state_of(w, number)
		h.start[i] = f64(s.position)/scale
		error := to - h.start[i]
		a := &h.asks[i]
		a^ = {cylinder = {volume}}
		if abs(error) < 0.001 do return
		a.rail = .High
		a.speed = clamp(8*error, -rate, rate)
		// Ration in proportion to flow so all the joints slow together.
		a.urgency = abs(a.speed)*volume
	}
	for _ in 0..<LEGS do for j in d.frame.has {
		ask(h, n, w, metre, angles[j], d.rate if j == .Knee else d.rate/2, d.displacement[j])
		n += 1
	}
	if h.lift != 0 {
		ask(h, n, w, metre, clamp(height, 0, d.stroke), d.lift, d.ram)
		n += 1
	}
	h.low = d.pressure
	oil_plan(&h.oil, &d.supply, h.low, dt, h.asks[:n], h.grants[:n])
	return drive_ports(h, w, d, n, dt, metre, nil)
}

@(private)
drive_ports :: proc(h: ^Hydraulic, w: ^physics.World, d: ^Hydraulic_Def, n: int, dt: f64, metre: f32, poses: ^[LEGS]Pose) -> physics.Error {
	h.asked, h.granted = 0, 0
	for g,i in h.grants[:n] {
		number, scale := port(h, i, metre)
		drive, ok := physics.drive_of(w, number)
		if !ok do return .Gone
		a := h.asks[i]
		h.asked += abs(a.speed)*a.displacement
		h.granted += g.volume/dt
		// An empty supply shuts the valve. The parked piston still holds.
		most := g.most if g.volume > 0 else d.supply.relief*a.displacement
		drive.motor = {mode = .Speed, wish = f32(g.speed*scale), most = f32(most*f64(metre)*f64(metre)/scale)}
		if poses != nil && i < joints(&h.body) && g.volume > 0 {
			j := Joint(part_of(&h.body, i + 1))
			pose := poses[i / card(h.body.has)]
			if j in pose.free {
				drive.motor.most = f32(min(most, abs(pose.torque[j]))) * metre * metre
			} else {
				drive.motor = {mode = .Position, rate = d.frame.position_rate, wish = f32(pose.at[j]), fastest = f32(abs(g.speed)), most = drive.motor.most}
			}
		}
		physics.set_drive(w, number, drive) or_return
	}
	return .None
}

after_hydraulic :: proc(h: ^Hydraulic, w: ^physics.World, d: ^Hydraulic_Def, dt: f64, metre: f32) -> bool {
	n := joints(&h.body) + int(h.lift != 0)
	uses: [PORTS]Oil_Use
	h.used = 0
	for &u, i in uses[:n] {
		number, scale := port(h, i, metre)
		state, ok := physics.state_of(w, number)
		if !ok do return false
		at := f64(state.position)/scale
		work := f64(state.work.motor)/(f64(metre)*f64(metre))
		h.work += work
		if number == h.lift {
			h.height = at
			h.lift_work += work
		}
		g, a := h.grants[i], h.asks[i]
		// Meter only the stroke through the valve. The solver computes
		// impulse work at substeps, even on a shut valve. Keep any
		// excess in a separate account so it shows in the trial.
		u.travel = clamp(at - h.start[i], min(0, g.speed*dt), max(0, g.speed*dt))
		// A port can drive and then reverse within a step. Charge at
		// least the volume needed for the measured work, up to its grant.
		if g.volume > 0 && work > abs(u.travel)*g.most {
			u.travel = min(g.speed*dt, work/g.most) if g.speed > 0 else max(g.speed*dt, -work/g.most)
		}
		u.work = min(work, abs(u.travel)*g.most)
		h.drift += work - u.work
		h.used += abs(u.travel)*a.displacement/dt
	}
	// While crouching, use spare pump time to charge above walking pressure.
	target := h.target
	if h.body.buttons.dip > 0 do target = oil_volume(&d.supply, d.supply.relief)
	if !oil_settle(&h.oil, &d.supply, h.low, target, dt, h.asks[:n], h.grants[:n], uses[:n]) do return false
	h.pressure, _ = oil_store(&d.supply, h.oil.oil)
	return true
}
