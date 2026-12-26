// SPDX-License-Identifier: GPL-2.0-or-later
package main

import "core:testing"
import "../../src/lib/cells"
import "../../src/lib/ecs"
import "../../src/lib/physics"
import "../../src/own"
import "../../src/own/move"
import "../../src/things"
import "../../src/things/flat"

@(test)
picture_order :: proc(t: ^testing.T) {
	w: things.World
	testing.expect_value(t, things.init(&w, {size = flat.SIZE, floor = -2048}), things.Error.None)
	ground := flat.ground({}, SIDE)
	defer physics.delete_ground(ground)
	defer things.destroy(&w)
	starts, _, err := things.parse(flat.text({}, context.temp_allocator), {}, flat.SIZE, context.temp_allocator)
	testing.expect_value(t, err, things.Error.None)
	testing.expect_value(t, things.enter(&w, {}, ground, starts), things.Error.None)
	testing.expect_value(t, things.set_active(&w, {}, true), things.Error.None)
	crate, _ := ecs.find(&w.objects, {cells.number_of({}), 51})
	body, _ := ecs.get(&w.objects, crate, w.body)
	physics.set_motion(&w.bodies, body.handle, {1, 2, 3}, 0)
	view := own.Things{world = &w, left = 500}
	list: own.Things_Look
	defer delete(list.places)
	defer delete(list.groups)
	for &handle, i in list.models do handle = i32(i+1)
	for round in 0 ..< 2 {
		if round == 1 {
			// The same three parts may have been loaded in different orders.
			reorder :: proc(w: ^ecs.World, h: ecs.Handle, kind: ecs.Kind($T)) {
				p, _ := ecs.get(w, h, kind)
				v := p^
				ecs.remove(w, h, kind)
				ecs.add(w, h, kind, v)
			}
			reorder(&w.objects, crate, w.place)
			reorder(&w.objects, crate, w.body)
		}
		own.list_things(&view, &list)
		testing.expect_value(t, len(list.places), flat.OBJECTS)
		n := 0
		for group, i in list.groups {
			testing.expect_value(t, int(group.first), n)
			for h in ecs.owners(&w.objects, w.thing) {
				thing, _ := ecs.get(&w.objects, h, w.thing)
				if int(thing.number) != i do continue
				p, _ := ecs.get(&w.objects, h, w.place)
				b, _ := ecs.get(&w.objects, h, w.body)
				v, _, _ := physics.motion_of(&w.bodies, b.handle)
				want := p^
				want.at += v * (f32(view.left) / (1000 * things.STEPS_A_SECOND))
				testing.expect_value(t, list.places[n], want)
				n += 1
			}
			testing.expect_value(t, int(group.first + group.count), n)
		}
	}
}

// A walk can push a sleeping crate even if this picture needs no simulation step.
@(test)
push_and_rewind :: proc(t: ^testing.T) {
	w: things.World
	testing.expect_value(t, things.init(&w, {size = flat.SIZE, floor = -2048}), things.Error.None)
	ground := flat.ground({}, SIDE)
	defer physics.delete_ground(ground)
	defer things.destroy(&w)
	text :: `{ "classname" "thing" "what" "crate" "number" "1" "origin" "300 300 16" }`
	starts, _, err := things.parse(text, {}, flat.SIZE, context.temp_allocator)
	testing.expect_value(t, err, things.Error.None)
	testing.expect_value(t, things.enter(&w, {}, ground, starts), things.Error.None)
	testing.expect_value(t, things.set_active(&w, {}, true), things.Error.None)
	view := own.Things{world = &w, left = 60}
	list: own.Things_Look
	defer delete(list.places)
	defer delete(list.groups)
	list.models[0] = 1
	own.list_things(&view, &list)
	testing.expect(t, ecs.values(&w.objects, w.body)[0].still)
	saved: things.Moment
	defer things.forget_moment(&saved)
	testing.expect_value(t, things.save_moment(&w, &saved, {}, 1e9), things.Error.None)
	player := move.State{pos = {269, 300, 24.125}}
	testing.expect_value(t, own.after(&view, &player, {ms = 8, axes = {127,0,0}}), things.Error.None)
	testing.expect(t, w.clock == 0)
	own.list_things(&view, &list)
	testing.expect(t, list.places[0].at.x > 300)
	here := [1]things.Here{{{}, ground, starts, 0.8}}
	testing.expect_value(t, things.go_back(&w, &saved, here[:]), things.Error.None)
	testing.expect(t, !ecs.values(&w.objects, w.body)[0].still)
	own.list_things(&view, &list)
	testing.expect(t, list.places[0].at.x == 300)
}
