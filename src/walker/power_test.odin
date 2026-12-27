// SPDX-License-Identifier: GPL-2.0-or-later
package walker

import "core:hash"
import "core:log"
import "core:math"
import "core:math/rand"
import "core:mem"
import "core:testing"

DT :: 1.0 / 60
WEIGHT :: 600 * 9.8

// Stands in for the world: 600 kg that only goes up and down, on two legs, solved in 4 parts to a step like the world does.
Drop :: struct {
	p:             Power,
	d:             Power_Def,
	height, speed: f64,          // of the hips, 0 where the rods are in and the springs loose
	air:           bool,         // the feet are off the ground
	landings:      int,
}

drop :: proc() -> (s: Drop) {
	s.d = HARE_POWER
	s.p = make_power(&s.d)
	return
}

// One step. While the feet are down the legs are as long as the hips are high.
fall :: proc(s: ^Drop, order: Leg_Order) {
	pushes := before_step(&s.p, &s.d, {order, order}, s.speed if !s.air else 0, DT)
	work: [LEGS]f64
	length := s.height if !s.air else s.p.legs[0].length
	for _ in 0 ..< 4 {
		h := f64(DT) / 4
		if s.air && s.height <= length {
			s.air = false
			s.landings += 1
		}
		force := f64(0)
		if !s.air do force = pushes[0].stiffness * (pushes[0].rest - s.height)
		if force < 0 do s.air, force = true, 0
		before := s.speed
		s.speed += (2 * force / 600 - 9.8) * h
		for &w in work do w += force * (before + s.speed) / 2 * h
		// The ground side of the slider's lower end: it can't get shorter than this.
		if s.height += s.speed * h; s.height < pushes[0].low do s.height, s.speed = pushes[0].low, 0
		if !s.air do length = s.height
	}
	after_step(&s.p, &s.d, length, work)
}

// What is missing in the books, as a part of everything that was ever in them.
missing :: proc(p: ^Power, d: ^Power_Def, first: f64) -> f64 {
	sum := stored(p, d) + p.book.motors + p.book.legs + p.book.rounding - p.book.dynamo
	for l in p.book.lost do sum += l
	return abs(sum - first) / first
}

settle_down :: proc(s: ^Drop) {
	// Rods in, no pressure: standing on the springs. The springs swing for good here, so it starts where they carry the weight.
	for &leg in s.p.legs do leg.length = -WEIGHT / 2 / s.d.spring
	s.height, s.speed, s.air = s.p.legs[0].length, 0, false
}

// Fills the cylinders behind the lock, lets go, and gives how far the hips rise after the feet have left.
jump :: proc(t: ^testing.T, s: ^Drop) -> (rise: f64) {
	for &leg in s.p.legs do leg = {air = OUTSIDE * room_behind(&s.d, 0), locked = true}
	settle_down(s)
	for _ in 0 ..< 60 do fall(s, {lock = true, fill = 1})
	for _ in 0 ..< 60 {
		fall(s, {fill = 1})          // the room behind the lock is small: most of the air comes in on the way
		if s.air do return s.speed * s.speed / 19.6 if s.speed > 0 else 0
	}
	return 0
}

@(test)
air_is_worth_what_it_does :: proc(t: ^testing.T) {
	// Push by push down to the pressure outside, against the formula.
	d := HARE_POWER
	air, room := f64(1200), f64(0.002)
	sum, way := f64(0), (air / OUTSIDE - room) / 1e6
	for i in 0 ..< 1_000_000 do sum += (air / (room + (f64(i) + 0.5) * way) - OUTSIDE) * way
	testing.expect(t, abs(sum / worth(air, room) - 1) < 1e-6)
	testing.expect_value(t, worth(OUTSIDE * room, room), 0)
	p := make_power(&d)
	testing.expect(t, abs(in_tank(&p, &d) - 133e3) < 1e3)
}

@(test)
rod_rests_between_air_and_spring :: proc(t: ^testing.T) {
	d := HARE_POWER
	for air in ([]f64{100, 106.4, 500, 1500, 6000}) do for length := f64(-0.25); length <= 0.8; length += 0.05 {
		leg := Leg{air = air, length = length}
		leg.rod = rod_at(&d, leg, length)
		by_air := (pressure_in_leg(&d, leg) - OUTSIDE) * d.piston
		by_spring := d.spring * (leg.rod - length)
		switch leg.rod {
		case 0:        testing.expect(t, by_spring >= by_air - 1e-6)
		case d.stroke: testing.expect(t, by_air >= by_spring - 1e-6)
		case:          testing.expectf(t, abs(by_air - by_spring) < 1e-6, "%v %v: %v and %v", air, length, by_air, by_spring)
		}
	}
}

@(test)
every_jump_is_lower_and_an_empty_tank_gives_none :: proc(t: ^testing.T) {
	s := drop()
	last := f64(10)
	for i in 0 ..< 5 {
		off := s.p.book
		tank := in_tank(&s.p, &s.d)
		rise := jump(t, &s)
		log.infof("jump %v: %.2f m, %.1f kJ from the tank, legs gave %.1f, lost %.1f, rounding %.3f", i + 1, rise,
			(tank - in_tank(&s.p, &s.d)) / 1e3, (s.p.book.legs - off.legs) / 1e3, math.sum(lost(s.p.book)) / 1e3 - math.sum(lost(off)) / 1e3,
			(s.p.book.rounding - off.rounding) / 1e3)
		testing.expect(t, rise > 0.1 && rise < last - 0.05)
		last = rise
	}
	empty := drop()
	empty.p.tank = OUTSIDE * empty.d.tank
	testing.expect_value(t, jump(t, &empty), 0)
}
lost :: proc(b: Book) -> []f64 {
	out := make([]f64, len(Loss), context.temp_allocator)
	for l, which in b.lost do out[int(which)] = l
	return out
}

// From 0.3 to 3 metres: the springs take what they can hold, the lock the rest, and nothing comes from nowhere.
@(test)
a_landing_goes_into_springs_and_lock :: proc(t: ^testing.T) {
	for from in ([]f64{0.3, 0.8, 1.2, 3}) {
		s := drop()
		for &leg in s.p.legs do leg.rod, leg.length = 0.6, 0.6
		for &leg in s.p.legs do leg.air = OUTSIDE * room_behind(&s.d, 0.6)
		first := stored(&s.p, &s.d)
		s.height, s.air = 0.6 + from, true
		lowest := s.height
		for _ in 0 ..< 240 {
			fall(&s, {lock = true})
			lowest = min(lowest, s.height)
			if s.speed > 0 do break
		}
		// All that the fall gave is in the springs or was lost in the lock.
		fell := WEIGHT * (0.6 + from - lowest)
		taken := in_spring(&s.d, s.p.legs[0]) * 2 + s.p.book.lost[.Lock]
		log.infof("fall of %.1f m: lowest %.2f, rod %.2f, %.2f kJ in, springs %.2f, lock %.2f, rounding %.3f", from, lowest,
			s.p.legs[0].rod, fell / 1e3, in_spring(&s.d, s.p.legs[0]) * 2 / 1e3, s.p.book.lost[.Lock] / 1e3, s.p.book.rounding / 1e3)
		if lowest > -s.d.travel do testing.expectf(t, abs(taken / fell - 1) < 0.05, "%v of %v", taken, fell)
		testing.expect(t, (s.p.book.lost[.Lock] > 0) == (s.p.legs[0].rod < 0.6))
		testing.expect_value(t, s.p.legs[0].rod < 0.6, from > 0.5)
		if s.p.legs[0].rod > 0 do testing.expect(t, s.p.legs[0].rod - lowest <= s.d.travel + 0.02)
		testing.expect(t, missing(&s.p, &s.d, first) < 1e-12)
	}
}

@(test)
tank_fills_in_time_and_battery_pays :: proc(t: ^testing.T) {
	d := HARE_POWER
	p := make_power(&d)
	p.tank = OUTSIDE * d.tank
	first, battery := stored(&p, &d), p.battery
	steps := 0
	for p.tank < d.full * d.tank && steps < 60 * 200 {
		before := p.battery
		compress(&p, &d, DT)
		testing.expect(t, before - p.battery <= d.compressor * DT * 1.01)
		steps += 1
	}
	log.infof("full after %.0f s, %.0f kJ from the battery", f64(steps) / 60, (battery - p.battery) / 1e3)
	testing.expect(t, steps > 60 * 65 && steps < 60 * 90)
	testing.expect(t, abs((battery - p.battery) * d.compressing / in_tank(&p, &d) - 1) < 1e-6)
	testing.expect(t, missing(&p, &d, first) < 1e-12)
}

@(test)
motors_stay_inside_their_power :: proc(t: ^testing.T) {
	d := HARE_POWER
	p := make_power(&d)
	motors := []Motor_Def{HARE_HIP_FORWARD, HARE_HIP_FORWARD, HARE_HIP_SIDEWAYS, HARE_HIP_SIDEWAYS}
	most: [4]f64
	motor_limits(&p, &d, motors, {5000, -5000, 5000, -5000}, {5000, -5000, 5000, -5000}, {3, -3, 3, -3}, most[:], DT)
	watts := (most[0] + most[1] + most[2] + most[3]) * 3
	for m, i in motors do watts += m.heat * (most[i] / m.torque) * (most[i] / m.torque)
	testing.expect(t, watts <= d.motors_peak && watts > d.motors_peak * 0.5 && most[0] < motors[0].torque)
	motor_limits(&p, &d, motors, {1500, 1500, 0, 0}, {1500, 1500, 0, 0}, {12, -12, 0, 0}, most[:], DT)
	testing.expect_value(t, most[0], 0)          // as fast as it goes
	testing.expect_value(t, most[1], 1500)       // but it brakes at any speed
	p.battery = 0
	motor_limits(&p, &d, motors, {1500, 1500, 0, 0}, {1500, 1500, 0, 0}, {0, 0, 0, 0}, most[:], DT)
	testing.expect_value(t, most[0], 0)

	// A leg's motor alone can't make a jump: it never gives more than this.
	for leg in ([]Motor_Def{HARE_LEG_LIFT, HARE_LEG_SWING}) do for speed := 0.0; speed < 4; speed += 0.05 {
		p.battery = d.battery
		motor_limits(&p, &d, {leg}, {1e5}, {0}, {speed}, most[:1], DT)
		testing.expect(t, most[0] <= 3000 && most[0] * speed < 1801)
	}
	p.battery = 0

	// Braking pays back a part, and none when the battery is full.
	first := stored(&p, &d)
	motor_step(&p, &d, motors[0], -100, 0, DT)
	testing.expect_value(t, p.battery, 60)
	testing.expect(t, missing(&p, &d, first) < 1e-12)
	p = make_power(&d)
	motor_step(&p, &d, motors[0], -100, 0, DT)
	testing.expect_value(t, p.battery, d.battery)
	testing.expect_value(t, p.book.lost[.Braking], 100)
}

// Ten minutes of anything at all: the books close, no loss ever shrinks, no store leaves its limits, and a copy goes on the same.
@(test)
books_close_over_a_long_run :: proc(t: ^testing.T) {
	r := rand.create(7)
	context.random_generator = rand.default_random_generator(&r)
	s := drop()
	s.p.battery = 2e6                       // it runs empty on the way
	settle_down(&s)
	s.p.book = {}
	first := stored(&s.p, &s.d)
	order: Leg_Order
	copy: Drop
	worst := f64(0)
	run :: proc(s: ^Drop, order: Leg_Order, turn: f64) {
		fall(s, order)
		motors := []Motor_Def{HARE_HIP_FORWARD}
		most: [1]f64
		motor_limits(&s.p, &s.d, motors, {1500 * turn}, {1500 * turn}, {8 * turn * turn * turn}, most[:], DT)
		motor_step(&s.p, &s.d, motors[0], most[0] * 8 * abs(turn) * DT * (1 if turn > -0.3 else -1), most[0], DT)
		compress(&s.p, &s.d, DT)
	}
	orders: [600]struct {order: Leg_Order, turn: f64}
	for i in 0 ..< 36_000 {
		if i % 20 == 0 {
			order = {lock = rand.float64() < 0.5}
			if rand.float64() < 0.4 do order.fill = rand.float64()
			if rand.float64() < 0.4 do order.empty = rand.float64()
		}
		turn := rand.float64() * 2 - 1
		if i == 9_000 do copy = s
		if i >= 9_000 && i < 9_600 do orders[i - 9_000] = {order, turn}
		before := s.p.book.lost
		run(&s, order, turn)
		for l, which in s.p.book.lost do if which != .Give && l < before[which] - 1e-6 {
			testing.expectf(t, false, "step %v: %v gave back %v J", i, which, before[which] - l)
			return
		}
		testing.expect(t, s.p.battery >= 0 && s.p.battery <= s.d.battery && s.p.tank >= OUTSIDE * s.d.tank * 0.999 && s.p.tank <= s.d.full * s.d.tank * 1.0001)
		for leg in s.p.legs do testing.expect(t, leg.rod >= 0 && leg.rod <= s.d.stroke && leg.air > 0)
		worst = max(worst, abs(s.p.book.rounding))
		if i == 9_599 {
			for o in orders do run(&copy, o.order, o.turn)
			testing.expect(t, copy == s)
		}
	}
	testing.expect(t, missing(&s.p, &s.d, first) < 1e-9)
	spent := first - stored(&s.p, &s.d)
	log.infof("legs gave %.0f kJ, motors %.0f, lost %.0f: %v", s.p.book.legs / 1e3, s.p.book.motors / 1e3, math.sum(lost(s.p.book)) / 1e3, s.p.book.lost)
	// The same number on Linux and Windows.
	log.infof("%v landings, hips at %.2f m, checksum %x", s.landings, s.height, hash.crc64_xz(mem.ptr_to_bytes(&s.p.book)))
	log.infof("rounding %.2f kJ at the end, %.2f at worst, of %.0f kJ used", s.p.book.rounding / 1e3, worst / 1e3, spent / 1e3)
	testing.expect(t, worst < spent * 0.01)
}
