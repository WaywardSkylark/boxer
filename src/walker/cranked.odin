// SPDX-License-Identifier: GPL-2.0-or-later
package walker

import "core:math"

import "../lib/physics"

// Hips swung by the cranks of one engine. Between a crank and its hip sits the stroke lever, one behind the other: both have the same
// torque, the crank moves the hip as far as it turns, and the lever makes up what is missing. So the walk sends the hip where the
// foot has to go, as with motors, and what the crank does of it the shaft pays. The crank turns on by itself, held back by
// what the hip needs, and gives the beat: a slow or a labouring engine makes slow steps.

@(private)
start_cranks :: proc "contextless" (m: ^Machine, d: ^Design) {
	m.shaft = make_shaft(&d.shaft)
	m.shaft.gear, m.order.gear = 1, 1
	m.cranks = {{turn = math.PI / 2}, {turn = -math.PI / 2}}
}

// After the world's step: these torques went through the hips. Gives the joules that each crank did of the hip's work.
@(private)
turn_cranks :: proc "contextless" (m: ^Machine, d: ^Design, torques: [LEGS]f64, dt: f64) -> (did: [LEGS]f64) {
	own := d.shaft.heavier                      // kg m² of a crank with its chain
	speeds, pushes, work: [LEGS]f64
	for &c, i in m.cranks {
		s, co := math.sincos(c.turn)
		_, by := crank_joint(c, s, co)
		had := c.speed
		c.speed -= torques[i] * by.turn * dt / own
		did[i] = torques[i] * by.turn * dt * (had + c.speed) / 2
		m.swung += did[i]
		speeds[i] = c.speed
	}
	drives := before_shaft(&m.shaft, &d.shaft, m.order, speeds, dt)
	for &c, i in m.cranks {
		pushes[i] = clamp((drives[i].wish - c.speed) * own, -drives[i].most * dt, drives[i].most * dt)
		had := c.speed
		c.speed += pushes[i] / own
		work[i] = pushes[i] * (had + c.speed) / 2
		crank_on(&c, c.speed, dt)
	}
	after_shaft(&m.shaft, &d.shaft, pushes, work, dt)
	return
}

// The lever at a hip did this much. The shaft pays; what it can't, the battery does.
@(private)
work_lever :: proc "contextless" (m: ^Machine, d: ^Design, work: f64) {
	by_shaft := min(work, spare_in_shaft(&m.shaft, &d.shaft, d.shaft.levers))
	draw(&m.shaft, &d.shaft, by_shaft, d.shaft.levers)
	m.levered += by_shaft
	m.power.battery -= work - by_shaft
	m.power.book.motors += work - by_shaft
}

// A battery that isn't full holds the engine back a bit.
@(private)
charge :: proc "contextless" (m: ^Machine, d: ^Design, dt: f64) {
	// Less and less when it labours, and nothing before it dies.
	share := clamp((m.shaft.speed / d.shaft.cruise - 0.85) / 0.12, 0, 1)
	gets := clamp(d.power.battery - m.power.battery, 0, d.shaft.dynamo * share * dt)
	draw(&m.shaft, &d.shaft, gets, d.shaft.charges)
	m.power.battery += gets
	m.power.book.dynamo += gets
}

@(private)
in_cranks :: proc "contextless" (m: ^Machine, d: ^Design) -> (sum: f64) {
	for c in m.cranks do sum += d.shaft.heavier * c.speed * c.speed / 2
	return
}

@(private)
walks_cranked :: proc(m: ^Machine, w: ^physics.World, base: ^Design, f: ^Feel, input: Wish, dt: f64, metre: f32) -> [LEGS]Pose {
	tuned := base^
	d := &tuned
	if pace := d.shaft.paces[m.shaft.gear]; pace.forward > 0 do d.gait.beat, d.gait.forward = pace.beat, pace.forward
	LEVER :: 0.4               // radians a second, how fast the stroke changes
	NEAR :: 0.06               // radians
	RESERVE :: 10              // seconds of full power: enough to come to a stand and more
	RISES :: 0.1               // metres a second out of the crouch, when there is no fuel to leap
	g, o := &m.gait, &m.order
	walks := g.walks && !g.leans && !g.last
	swinging := 1 - g.stance
	beat := Beat{d.gait.beat, d.gait.beat}
	if walks {
		c := m.cranks[swinging]
		// It carried until now, and the foot came down before the crank was all the way round.
		if g.time < d.gait.beat / 2 && c.turn > math.PI / 2 do c.turn -= 2 * math.PI
		// The clutch is nearly closed: the crank will be as fast as the shaft in a moment.
		beat = crank_beat(c, m.shaft.speed / d.shaft.gears[m.shaft.gear])
	}
	// The engine runs up first. Falling, it steps at once.
	wish := input
	// Without the engine it can only stand. So it comes to a stand while there is fuel, whatever the rider wants.
	if m.shaft.fuel < RESERVE * d.shaft.watts {
		wish = {}
		b := &m.buttons
		if b.time == 0 {
			b.dip = max(b.dip - RISES * dt, 0)
			if b.dip > 0 do wish.load = b.dip / d.buttons.dip
		}
	}
	asks := wish.move != 0 || wish.look.x != 0 || wish.side != 0 || m.buttons.time > 0 || !m.record.stands[0] || !m.record.stands[1]
	ready := m.shaft.speed > 0.9 * d.shaft.cruise
	both := wish.side
	if !g.walks && !ready do wish.move, wish.look, wish.side = {}, {}, {}
	// A labouring engine makes shorter steps, before it dies.
	if g.walks do wish.move *= clamp((m.shaft.speed / d.shaft.cruise - 0.6) / 0.25, 0, 1)
	poses := pace(m, w, d, f, wish, beat, dt, metre)

	// The engine keeps its turns while it walks, and runs up all the way for a leap, or for both triggers while it stands.
	most := d.shaft.cruise if g.walks || asks else d.shaft.idle
	hurry := clamp(wish.load, 0, 1) if m.hop.wants == 0 else 1
	if !g.walks do hurry = max(hurry, clamp(min(both.x, both.y), 0, 1))
	most += (d.shaft.fastest - most) * hurry
	o.throttle = clamp((most - m.shaft.speed) / 10, 0, 1)
	o.clutch, o.band = 0, 0
	if m.hop.now != .Walks {
		// The step has just begun. The cranks wait there until the feet are down again, and the engine can recover.
		o.band = 1
		most = d.shaft.fastest
		o.throttle = clamp((most - m.shaft.speed) / 10, 0, 1)
	} else if g.walks && !g.leans && !g.last {
		// One leg's crank is half a turn behind the other's. The one ahead has to wait.
		o.clutch = 1
		ahead := round(m.cranks[g.stance].turn - m.cranks[1 - g.stance].turn - math.PI)
		if abs(ahead) > NEAR {
			i := g.stance if ahead > 0 else 1 - g.stance
			o.clutch[i], o.band[i] = 0, min(abs(ahead) / 4, 0.2)
		}
	} else {
		// Ready for the first step: the leg that will swing at the back end, the other at the front.
		for c, i in m.cranks {
			left := round((math.PI / 2 if i == g.stance else -math.PI / 2) - c.turn)
			if abs(left) < 2 * NEAR do o.band[i] = 1
			else do o.clutch[i] = 1
		}
	}
	aim := -g.speed.x * d.gait.beat / 2 / d.gait.tall if g.walks else 0
	for &c, i in m.cranks {
		c.stroke += clamp(aim - c.stroke, -LEVER * dt, LEVER * dt)
		s, _ := math.sincos(c.turn)
		c.trim = f64((physics.state_of(w, joint_number(m, i, .Forward)) or_else {}).position) - c.stroke * s
	}
	return poses
}

// An angle within half a turn to either side.
@(private = "file")
round :: proc "contextless" (angle: f64) -> f64 {
	s, c := math.sincos(angle)
	return math.atan2(s, c)
}
