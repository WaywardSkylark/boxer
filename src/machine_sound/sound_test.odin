// SPDX-License-Identifier: GPL-2.0-or-later
package machine_sound

import "core:hash"
import "core:log"
import "core:math"
import "core:slice"
import "core:testing"
import "../walker"

RATE :: 22050
STEP_LONG :: 367          // samples

standing :: proc() -> (h: Heard) {
	for &leg in h.legs do leg.locked = true
	return
}
// One step of the world, and the left leg's sound of it.
one :: proc(s: ^Sound, h: Heard, out: []i16) {
	other: [2][STEP_LONG]i16
	step(s, h)
	render(s, {.Left = out, .Right = other[0][:len(out)], .Body = other[1][:len(out)]})
}

// A foot that comes down on this ground, `hard` times as strong as at a walk.
landing :: proc(ground: Ground, hard: f32) -> (pcm: [50 * STEP_LONG]i16) {
	s := make(RATE)
	for i in 0 ..< 50 {
		h := standing()
		leg := &h.legs[0]
		leg.ground = ground
		if i == 5 do leg.landed, leg.hit = true, 1.2 * hard
		if i >= 5 && i < 35 {
			p := f32(i - 5) / 30
			leg.push = hard * (4500 if i == 5 else 1000 + 30000 * p * (1 - p))
		}
		one(&s, h, pcm[i * STEP_LONG:][:STEP_LONG])
	}
	return
}
// The mean height, and how much of it changes from sample to sample: more is a higher sound.
measured :: proc(pcm: []i16) -> (loud, high: f64) {
	last := 0.0
	for x in pcm {
		v := f64(x) / 32768
		loud += v * v
		high += (v - last) * (v - last)
		last = v
	}
	return math.sqrt(loud / f64(len(pcm))), math.sqrt(high / loud)
}

@(test)
steps_differ_by_weight_and_ground :: proc(t: ^testing.T) {
	highs: [Ground]f64
	for ground in Ground {
		last_loud, last_high := 0.0, 10.0
		for hard in ([]f32{0.25, 1, 2}) {
			pcm := landing(ground, hard)
			loud, high := measured(pcm[:])
			log.infof("%v, %.2f: loud %.4f, high %.3f", ground, hard, loud, high)
			testing.expectf(t, loud > 1.4 * last_loud, "%v: %v isn't louder: %.4f after %.4f", ground, hard, loud, last_loud)
			testing.expectf(t, high < last_high, "%v: %v isn't lower: %.3f after %.3f", ground, hard, high, last_high)
			last_loud, last_high = loud, high
			if hard == 1 do highs[ground] = high
		}
	}
	testing.expect(t, highs[.Gravel] > 1.5 * highs[.Hard] && highs[.Gravel] > 1.5 * highs[.Wet])
}

// Each part sounds in the step in which it moves, and is silent one step after it stops. What rings is over soon.
@(test)
every_part_in_its_own_step :: proc(t: ^testing.T) {
	Part :: struct {name: string, set: proc(leg: ^Leg, i: int), ends: int}
	for part in ([]Part{
		{"motor", proc(leg: ^Leg, i: int) {leg.motors[.Forward] = {0.5, 0.6}}, 2},
		{"air out", proc(leg: ^Leg, i: int) {leg.breath = -2000}, 2},
		{"air from the tank", proc(leg: ^Leg, i: int) {leg.fill = 2000}, 2},
		{"spring", proc(leg: ^Leg, i: int) {leg.pressed = 0.3 + 0.1 * f32(i % 2)}, 3},
		{"slip", proc(leg: ^Leg, i: int) {leg.push, leg.slips = 5000, 1}, 2},
		{"lock", proc(leg: ^Leg, i: int) {leg.locked = false}, 6},
		{"landing", proc(leg: ^Leg, i: int) {leg.landed, leg.hit, leg.push = i == 10, 1.2, 5000}, 6},
	}) {
		s := make(RATE)
		pcm: [40][STEP_LONG]i16
		for &out, i in pcm {
			h := standing()
			if i >= 10 && i < 20 do part.set(&h.legs[0], i)
			one(&s, h, out[:])
		}
		before, _ := measured(pcm[9][:])
		first, _ := measured(pcm[10][:])
		// Within the first quarter of the step already.
		at_once, _ := measured(pcm[10][:STEP_LONG / 4])
		after, _ := measured(pcm[20 + part.ends][:])
		log.infof("%s: %.5f, then %.5f (%.5f at once), after it %.5f", part.name, before, first, at_once, after)
		testing.expectf(t, before < 1e-4 && first > 2e-3 && at_once > 1e-3, "%s isn't there with its step: %.5f, %.5f", part.name, first, at_once)
		testing.expectf(t, after < 0.12 * first, "%s goes on: %.5f after %.5f", part.name, after, first)
	}
}

// Cut into any pieces it is the same steady sound, and without a new step it goes on.
@(test)
any_number_of_samples :: proc(t: ^testing.T) {
	loud: [3]f64
	for size, k in ([]int{92, STEP_LONG, 1378}) {
		s := make(RATE)
		h := standing()
		h.legs[0].motors[.Slide] = {0.6, 0.8}
		h.legs[0].breath = -1500
		pcm: [22048]i16
		rest: [2][1378]i16
		step(&s, h)
		step(&s, h)
		for at := 0; at + size <= len(pcm); at += size do render(&s, {.Left = pcm[at:][:size], .Right = rest[0][:size], .Body = rest[1][:size]})
		loud[k], _ = measured(pcm[2048:20000])
		// No gap and no jump: an edge would be far higher than the sound itself.
		most := 0
		for x, i in pcm[2049:20000] do most = max(most, abs(int(x) - int(pcm[2048 + i])))
		testing.expectf(t, most < 9000, "%v samples: jumps by %v", size, most)
	}
	testing.expectf(t, abs(loud[0] / loud[1] - 1) < 0.05 && abs(loud[2] / loud[1] - 1) < 0.05, "%v", loud)
}

// The same number on Linux and Windows.
@(test)
same_steps_same_samples :: proc(t: ^testing.T) {
	sum := u32(0)
	for ground in Ground {
		a, b := landing(ground, 1), landing(ground, 1)
		testing.expect(t, a == b)
		sum = hash.crc32(slice.to_bytes(a[:]), sum)
	}
	testing.expect_value(t, sum, 3367137059)
}

@(test)
quiet_when_it_stands_and_never_clips :: proc(t: ^testing.T) {
	s := make(RATE)
	h := standing()
	for &leg in h.legs do leg.push = 2700
	pcm: [Place][STEP_LONG]i16
	out := [Place][]i16{.Left = pcm[.Left][:], .Right = pcm[.Right][:], .Body = pcm[.Body][:]}
	for _ in 0 ..< 120 {
		step(&s, h)
		render(&s, out)
		for &p in pcm {
			loud, _ := measured(p[:])
			testing.expect(t, loud < 0.01)
		}
	}
	// All of it at once, and far more than there can be.
	for i in 0 ..< 120 {
		for &leg in h.legs {
			leg = {ground = .Hard, push = 1e5 if i % 2 == 0 else 0, landed = i % 2 == 0, hit = 50, slips = 20, fill = 1e6, breath = -1e6, pressed = f32(i % 2), gives = 1e6, locked = i % 2 == 0}
			for &motor in leg.motors do motor = {1, 1}
		}
		h.compressor = 3000
		step(&s, h)
		render(&s, out)
		for &p in pcm do for x in p do testing.expect(t, abs(int(x)) <= 32000)
	}
}

@(test)
non_air_drives :: proc(t: ^testing.T) {
	d:walker.Design
	r:walker.Report
	for i in 0..<3 {
		s:=make(RATE)
		if i==1 do r.flow.used=0.0005
		if i==2 {
			d.joints[.Hock].motor.fastest=14
			r.flow={}
			r.legs[0].joints[.Hock].speed=5
		}
		h:=hear(&r,&d)
		testing.expect(t,h.no_air && h.compressor==0)
		step(&s,h)
		pcm:[Place][STEP_LONG]i16
		render(&s,{.Left=pcm[.Left][:],.Right=pcm[.Right][:],.Body=pcm[.Body][:]})
		testing.expect(t,(pcm[.Body]!={}) == (i==1))
		testing.expect(t,(pcm[.Left]!={}) == (i==2))
	}
}
