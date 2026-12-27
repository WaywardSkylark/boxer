// SPDX-License-Identifier: GPL-2.0-or-later
package bodies

import "core:strings"
import "core:testing"
import "../lib/physics"

@(private = "file")
SPIDER := #load("../../assets/bodies/spider.json5", string)
@(private = "file")
M :: 32

// A spring brings no energy when it is hooked in, gives back what it took up, and what is in it when it is let go is lost and booked.
@(test)
a_clutch_makes_no_energy :: proc(t: ^testing.T) {
	l := Leg_Def{count = 1}
	l.springs[0] = {stiff = 1000, clutch = true, throws = 0.2}
	f: Foot
	f.angles[0], f.wound[0] = 0.3, 0.3
	gave, lost := hook(&l, &f, 0.1)
	testing.expect(t, !f.hooked[0] && gave == 0 && lost == 0, "wound up it can't be hooked in")
	f.angles[0] = -0.04
	gave, lost = hook(&l, &f, 0.1)
	testing.expect(t, f.hooked[0] && gave == 0 && springs_of(&l, &f)[0] == 0, "loose where it is hooked in")
	sum, low: f64
	for angle in ([?]f64{-0.2, -0.34, -0.1, 0.1, 0.26, 0.02}) {
		f.angles[0] = angle
		gave, lost = hook(&l, &f, 0.1)
		sum += gave
		low = min(low, sum)
		testing.expect(t, f.hooked[0] && sum <= 1e-9 && lost == 0)
	}
	testing.expectf(t, abs(low + 45) < 1e-9, "wound by 0.3 it holds 45 J, not %.2f", -low)
	f.angles[0] = -0.08
	gave, lost = hook(&l, &f, 1)
	sum += gave
	testing.expectf(t, !f.hooked[0] && abs(sum + lost) < 1e-9 && lost > 0, "gave %.3f, lost %.3f", sum, lost)
	testing.expect_value(t, springs_of(&l, &f)[0], 0)
}

// The spider walks with springs that throw its legs, and the body gets no more than drives and springs give.
@(test)
springs_throw_the_legs :: proc(t: ^testing.T) {
	Trial :: struct {went, extra, work: f64, hooked: int, open: f64}
	trial :: proc(t: ^testing.T, plan: string) -> (r: Trial) {
		b: Body
		problem := read(&b, transmute([]byte)plan)
		defer destroy(&b)
		testing.expect_value(t, problem.text, "")
		w: physics.World
		_ = physics.init(&w, {gravity = {0, 0, -9.8 * M}, metre = M, sub_steps = 2})
		defer physics.destroy(&w)
		ground := [?]physics.Shape{{solid = physics.Box{{50 * M, 20 * M, M}}, place = {at = {0, 0, -M}, turn = 1}, friction = 0.8}}
		_, _ = physics.create(&w, {number = 1, kind = .Fixed, place = physics.HERE, shapes = ground[:]})
		m: Mover
		problem = start(&m, &w, &b, 100, 0, M)
		testing.expect_value(t, problem.text, "")
		has :: proc(m: ^Mover, w: ^physics.World) -> f64 {
			at := trunk_of(m, w, M)
			return m.mass * (at.speed.x * at.speed.x + at.speed.y * at.speed.y + at.speed.z * at.speed.z) / 2 + m.mass * GRAVITY * at.centre.z
		}
		before := has(&m, &w)
		for n in 0 ..< 10 * 240 {
			step(&m, &w, &b, {speed = {1.4 if n >= 240 else 0, 0}}, 1.0 / 240, M)
			_ = physics.step(&w, 1.0 / 240)
			after(&m, &w, M)
			free_all(context.temp_allocator)
		}
		testing.expect(t, !m.fallen)
		k := m.book
		r = {went = trunk_of(&m, &w, M).at.x, extra = has(&m, &w) - before - (k.work - k.taken + k.springs), work = k.work}
		stored: f64
		for &foot, i in m.feet do for s, j in m.legs[i].springs do if foot.hooked[j] {
			r.hooked += 1
			stored += s.stiff * foot.wound[j] * foot.wound[j] / 2
		}
		r.open = k.springs + k.clutches + stored
		return
	}
	THROW :: `drives: [{name: "throw", kind: "spring", over: ["hip.turn"], torque: 183, rest: 0, wind: 35, clutch: true},`
	with, _ := strings.replace(SPIDER, "drives: [", THROW, 1)
	defer delete(with)
	plain, sprung := trial(t, SPIDER), trial(t, with)
	testing.expect_value(t, sprung.hooked, 8)
	testing.expectf(t, abs(sprung.went - plain.went) < 0.5, "%.2f m, %.2f without springs", sprung.went, plain.went)
	testing.expectf(t, abs(sprung.open) < 1e-6, "%.3f J not in the book", sprung.open)
	testing.expectf(t, sprung.extra < plain.extra + 0.015 * plain.work, "%.0f J from nowhere, %.0f without springs, of %.0f", sprung.extra, plain.extra, plain.work)
}
