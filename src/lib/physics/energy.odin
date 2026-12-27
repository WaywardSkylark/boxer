// SPDX-License-Identifier: GPL-2.0-or-later
package physics

// Build with -define:PHYSICS_METER=true to measure every step. No extra storage or arithmetic otherwise.
// Signed joules on free bodies, positive into motion. Compare motion + height with the sum of the work
// columns (gravity already includes height). A positive constraint term is a numerical source, not fuel.
METER :: #config(PHYSICS_METER, false)
Energy :: struct {
	motion, height: f64, // measured changes, including sleep
	drive, limit:   f64, // motors, steady forces, springs and dampers together, then stops
	pin, turn:      f64, // constrained translation and rotation, including reactions within drive impulses
	axis:           f64, // work due to changing arms and axes and imposed support motion relative to Joint_State.work
	contact:        f64, // normal and friction, including restitution
	gravity:        f64, // gravity work plus change in height energy
	spin:           f64, // gyroscopic integration and rotating inertia
}

// After a successful step, before changing the world. No history in a save.
// Differences include rounding, speed clamps, discarded motion at sleep.
energy :: proc(w: ^World) -> Energy {
	when METER {
		if w.impl != nil do return w.impl.energy
	}
	return {}
}

when METER {
	@(private)
	Counter :: Energy
	@(private)
	Reading :: struct {speed, spin, gyro: V3, turn: Turn}
	@(private)
	Reaction :: struct {
		arm_a, arm_b, axis, pin, turn, counter: V3,
		along: f32,
	}
} else {
	@(private)
	Counter :: struct {}
	@(private)
	Reading :: struct {}
	@(private)
	Reaction :: struct {}
}

when METER {
	@(private)
	kinetic :: proc(b: ^Body) -> f64 {
		spin := unrotate(b.place.turn, b.spin)
		return (f64(b.mass) * f64(dot(b.speed, b.speed)) + f64(dot(spin, times(b.inertia, spin)))) / 2
	}

	// Keep the first pass's geometry. Relaxation acts at the new anchors. A motor along a hinge
	// carries a linear reaction to hold the pin. A slider carries an angular one to prevent twist.
	@(private)
	reaction :: proc(r: ^Row) -> Reaction {
		l := r.link
		p := l.along
		t := r.push.steady + r.push.spring + p.motor + p.damper + p.low - p.high
		a := Reaction{r.arm_a, r.arm_b, r.axis, l.pull, l.twist, {}, t}
		if l.kind == .Hinge {
			a.counter = r.line
		} else {
			x := times(r.x.loosening, cross(r.arm_a, r.axis))
			y := times(r.y.loosening, cross(r.arm_b, r.axis))
			a.counter = -times(r.twist, x + y)
		}
		return a
	}

	@(private)
	measure :: proc(s: ^State, h: f32) {
		e := &s.energy
		for slot, i in s.awake {
			b, x := &s.slots[slot], &s.movers[i + 1]
			old := x.reading
			// Combine the angular momentum change from gyrate with the change of inertia.
			inertia := turned(b.inertia, old.turn)
			change := times(turned(b.inertia, x.turn), x.spin) - times(inertia, x.spin)
			e.spin += f64(dot(change, old.spin) + dot(old.gyro, old.spin + x.spin)) / 2
			e.gravity += f64(h * b.factor * b.mass) * f64(dot(s.def.gravity, (old.speed + x.speed) / 2))
		}
		// Reuse the scratch for the mean endpoint velocities. Fixed and driven bodies have no kinetic account.
		for &x in s.movers[1:1 + len(s.awake)] {
			x.reading.speed = (x.reading.speed + x.speed) / 2
			x.reading.spin = (x.reading.spin + x.spin) / 2
		}
		for &r in s.rows {
			a, b := r.first, reaction(&r)
			x, y := r.x.reading, r.y.reading
			v := y.speed - x.speed
			spin := y.spin - x.spin
			va := v + cross(y.spin, a.arm_b) - cross(x.spin, a.arm_a)
			vb := v + cross(y.spin, b.arm_b) - cross(x.spin, b.arm_a)
			// Only the change in accumulated impulses acts during relaxation.
			pin, turn := b.pin - a.pin, b.turn
			last := (b.along - a.along) * b.counter
			if r.link.kind == .Hinge {
				a.pin += a.along * a.counter
				pin += last
			} else {
				turn += a.along * a.counter + last
			}
			e.pin += f64(dot(a.pin, va)) + f64(dot(pin, vb))
			e.turn += f64(dot(turn, spin))
			if r.link.kind == .Hinge do va, vb = spin, spin
			p := r.link.along
			mean := (r.speed + drive_speed(&r)) / 2
			e.drive += f64((r.push.steady + r.push.spring + p.motor + p.damper) * mean)
			e.limit += f64((p.low - p.high) * mean)
			e.axis += f64(a.along * dot(a.axis, va) + (b.along - a.along) * dot(b.axis, vb) - b.along * mean)
		}
		narrow(s)
		for &c in s.contacts {
			x, y := s.movers[c.a].reading, s.movers[c.b].reading
			for p in c.points[:c.n] {
				v := y.speed - x.speed + cross(y.spin, p.rb) - cross(x.spin, p.ra)
				e.contact += f64(dot(v, c.normal * p.push + c.t1 * p.rub.x + c.t2 * p.rub.y))
			}
		}
	}

	@(private)
	finish_meter :: proc(s: ^State) {
		for slot in s.awake do s.energy.motion += kinetic(&s.slots[slot])
		s.energy.gravity += s.energy.height
		unit := f64(s.def.metre) * f64(s.def.metre)
		e := &s.energy
		for v in ([?]^f64{&e.motion, &e.height, &e.drive, &e.limit, &e.pin, &e.turn, &e.axis, &e.contact, &e.gravity, &e.spin}) do v^ /= unit
	}
}
