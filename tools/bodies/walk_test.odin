// SPDX-License-Identifier: GPL-2.0-or-later
// The bodies in assets/bodies walk: on the flat, and the spider over a step.
package bodies_test

import "core:strings"
import "core:testing"
import "../../src/bodies"
import "../../src/lib/physics"

M :: 32

// Ten seconds of walking after one of standing. Gives the speed over the last five, metres a second.
walks :: proc(t: ^testing.T, plan: []byte, speed: f64, step: f64, place := #caller_location) -> (went: f64) {
	b: bodies.Body
	problem := bodies.read(&b, plan)
	defer bodies.destroy(&b)
	if !testing.expect_value(t, problem.text, "", loc = place) do return
	w: physics.World
	_ = physics.init(&w, {gravity = {0, 0, -9.8 * M}, metre = M, sub_steps = 2})
	defer physics.destroy(&w)
	ground := [?]physics.Shape{
		{solid = physics.Box{{54 * M, 20 * M, M}}, place = {at = {-50 * M, 0, -M}, turn = 1}, friction = 0.8},
		{solid = physics.Box{{50 * M, 20 * M, M}}, place = {at = {54 * M, 0, f32(step - 1) * M}, turn = 1}, friction = 0.8},
	}
	_, _ = physics.create(&w, {number = 1, kind = .Fixed, place = physics.HERE, shapes = ground[:]})
	m: bodies.Mover
	problem = bodies.start(&m, &w, &b, 100, 0, M)
	if !testing.expect_value(t, problem.text, "", loc = place) do return
	from: f64
	for n in 0 ..< 11 * 240 {
		wish: bodies.Wish
		if n >= 240 do wish.speed.x = speed
		bodies.step(&m, &w, &b, wish, 1.0 / 240, M)
		_ = physics.step(&w, 1.0 / 240)
		bodies.after(&m, &w, M)
		if !testing.expectf(t, !m.fallen, "fell after %.2f s", f64(n) / 240, loc = place) do return
		if n == 6 * 240 do from = bodies.seen(&m, &w, M).at.x
		free_all(context.temp_allocator)
	}
	return (bodies.seen(&m, &w, M).at.x - from) / 5
}

@(test)
human_walks :: proc(t: ^testing.T) {
	went := walks(t, #load("../../assets/bodies/human.json5"), 1, 0)
	testing.expectf(t, abs(went - 1) < 0.1, "%.2f m/s", went)
}

@(test)
spider_walks_up_a_step :: proc(t: ^testing.T) {
	went := walks(t, #load("../../assets/bodies/spider.json5"), 1.4, 0.3)
	testing.expectf(t, abs(went - 1.4) < 0.14, "%.2f m/s", went)
}

// The spider walks with springs that throw its legs, and the body gets no more than drives and springs give.
@(test)
springs_throw_the_legs :: proc(t: ^testing.T) {
	Trial :: struct {went, extra, work: f64, hooked: int, open: f64}
	trial :: proc(t: ^testing.T, plan: string) -> (r: Trial) {
		b: bodies.Body
		problem := bodies.read(&b, transmute([]byte)plan)
		defer bodies.destroy(&b)
		testing.expect_value(t, problem.text, "")
		w: physics.World
		_ = physics.init(&w, {gravity = {0, 0, -9.8 * M}, metre = M, sub_steps = 2})
		defer physics.destroy(&w)
		ground := [?]physics.Shape{{solid = physics.Box{{50 * M, 20 * M, M}}, place = {at = {0, 0, -M}, turn = 1}, friction = 0.8}}
		_, _ = physics.create(&w, {number = 1, kind = .Fixed, place = physics.HERE, shapes = ground[:]})
		m: bodies.Mover
		problem = bodies.start(&m, &w, &b, 100, 0, M)
		testing.expect_value(t, problem.text, "")
		has :: proc(m: ^bodies.Mover, w: ^physics.World) -> f64 {
			at := bodies.seen(m, w, M)
			return m.mass * (at.speed.x * at.speed.x + at.speed.y * at.speed.y + at.speed.z * at.speed.z) / 2 + m.mass * bodies.GRAVITY * at.at.z
		}
		before := has(&m, &w)
		for n in 0 ..< 10 * 240 {
			bodies.step(&m, &w, &b, {speed = {1.4 if n >= 240 else 0, 0}}, 1.0 / 240, M)
			_ = physics.step(&w, 1.0 / 240)
			bodies.after(&m, &w, M)
			free_all(context.temp_allocator)
		}
		testing.expect(t, !m.fallen)
		k := m.book
		r = {went = bodies.seen(&m, &w, M).at.x, extra = has(&m, &w) - before - (k.work - k.taken + k.springs), work = k.work}
		stored: f64
		for &foot, i in m.feet do for s, j in m.legs[i].springs do if foot.hooked[j] {
			r.hooked += 1
			stored += s.stiff * foot.wound[j] * foot.wound[j] / 2
		}
		r.open = k.springs + k.clutches + stored
		return
	}
	THROW :: `drives: [{name: "throw", kind: "spring", over: ["hip.turn"], torque: 183, rest: 0, wind: 35, clutch: true},`
	SPIDER := #load("../../assets/bodies/spider.json5", string)
	with, _ := strings.replace(SPIDER, "drives: [", THROW, 1)
	defer delete(with)
	plain, sprung := trial(t, SPIDER), trial(t, with)
	testing.expect_value(t, sprung.hooked, 8)
	testing.expectf(t, abs(sprung.went - plain.went) < 0.5, "%.2f m, %.2f without springs", sprung.went, plain.went)
	testing.expectf(t, abs(sprung.open) < 1e-6, "%.3f J not in the book", sprung.open)
	testing.expectf(t, sprung.extra < plain.extra + 0.015 * plain.work, "%.0f J from nowhere, %.0f without springs, of %.0f", sprung.extra, plain.extra, plain.work)
}
