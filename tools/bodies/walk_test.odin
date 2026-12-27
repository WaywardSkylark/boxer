// SPDX-License-Identifier: GPL-2.0-or-later
// The bodies in assets/bodies walk: on the flat, and the spider over a step.
package bodies_test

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
