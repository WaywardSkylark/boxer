// SPDX-License-Identifier: GPL-2.0-or-later
package main

import "core:fmt"
import "core:os"
import "../../src/lib/physics"
import ms "../../src/machine_sound"
import "../../src/walker"

METRE :: 32
STEPS :: 60               // a second
LONG :: 14                // metres of each ground
GRIPS :: [ms.Ground]f32{.Hard = 0.8, .Gravel = 0.25, .Wet = 0.17}

stop :: proc(args: ..any) -> ! {
	fmt.eprintln(..args)
	os.exit(1)
}

Walk :: struct {
	w: physics.World,
	m: walker.Machine,
	d: walker.Design,
	r: walker.Report,
}

// Hard ground, gravel and wet earth, one after the other along x.
begin :: proc(k: ^Walk) {
	k.d = walker.HARE
	if physics.init(&k.w, {gravity = {0, 0, -9.8 * METRE}, metre = METRE}) != .None do stop("the world")
	for grip, ground in GRIPS {
		low, high := f32(ground) * LONG, (f32(ground) + 1) * LONG
		if ground == .Hard do low -= 30
		if ground == .Wet do high += 30
		slab := [1]physics.Shape{{solid = physics.Box{{(high - low) / 2 * METRE, 640, 32}}, place = {at = {(low + high) / 2 * METRE, 0, -32}, turn = 1}, friction = grip}}
		if _, err := physics.create(&k.w, {number = (u64(ground) + 1) << 32, kind = .Fixed, place = physics.HERE, shapes = slab[:]}); err != .None do stop("the ground", err)
	}
	at := [3]f32{4, 0, f32(walker.height_over_ground(&k.d, 0.5))} * METRE
	if walker.build(&k.m, &k.w, &k.d, 100, {at, 1}, METRE, 0.5) != .None do stop("the machine")
}

step :: proc(k: ^Walk, wish: walker.Wish) -> ms.Heard {
	DT :: 1.0 / STEPS
	poses := walker.steer(&k.m, &k.w, &k.d, wish, DT, METRE)
	if walker.before(&k.m, &k.w, &k.d, &poses, DT, METRE) != .None || physics.step(&k.w, DT) != .None do stop("step")
	walker.after(&k.m, &k.w, &k.d, DT, METRE)
	grip :: proc(data: rawptr, on: u64) -> f64 {
		grips := GRIPS
		return f64(grips[ms.Ground(on >> 32 - 1)])
	}
	walker.look(&k.r, &k.m, &k.w, &k.d, grip, nil, DT, METRE)
	if k.r.fallen do stop("it fell at", k.r.at)
	return ms.hear(&k.r, &k.d)
}

// Stands, walks over the three grounds with a stop on the gravel, and stands again.
walk :: proc() -> (heard: [dynamic]ms.Heard) {
	k: Walk
	begin(&k)
	defer physics.destroy(&k.w)
	at :: proc(k: ^Walk) -> f64 {return walker.feel(&k.m, &k.w, &k.d, METRE).at.x}
	halt :: proc(k: ^Walk, heard: ^[dynamic]ms.Heard, still: int) {
		for i := 0; k.m.gait.walks; i += 1 {
			append(heard, step(k, {}))
			if i > 20 * STEPS do stop("it doesn't come to stand")
		}
		for _ in 0 ..< still do append(heard, step(k, {}))
	}
	halt(&k, &heard, 2 * STEPS)
	for goal in ([2]f64{1.6 * LONG, 2.8 * LONG}) {
		for at(&k) < goal {
			append(&heard, step(&k, {move = {1, 0}}))
			if len(heard) > 120 * STEPS do stop("it doesn't get there")
		}
		halt(&k, &heard, 2 * STEPS)
	}
	return
}
