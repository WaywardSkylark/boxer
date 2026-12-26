// SPDX-License-Identifier: GPL-2.0-or-later
package machine_sound

import "core:hash"
import "core:log"
import "core:math"
import "core:slice"
import "core:testing"

RATE :: 22050

// One step on this ground, `hard` times as strong as at a walk.
one_step :: proc(ground: Ground, hard: f32) -> (pcm: [dynamic]i16) {
	s := make(RATE)
	for i in 0 ..< 50 {
		h: Heard
		for &leg in h.legs do leg.locked = true
		h.feet[0].ground = ground
		if i == 5 do h.feet[0].falls = 1.2 * hard
		if i >= 5 && i < 35 {
			p := f32(i - 5) / 30
			h.feet[0].push = hard * (4500 if i == 5 else 1000 + 30000 * p * (1 - p))
		}
		from := len(pcm)
		resize(&pcm, from + samples(&s, 1.0 / 60))
		render(&s, &h, pcm[from:])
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
			pcm := one_step(ground, hard)
			defer delete(pcm)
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

// The same number on Linux and Windows.
@(test)
same_steps_same_samples :: proc(t: ^testing.T) {
	sum := u32(0)
	for ground in Ground {
		a, b := one_step(ground, 1), one_step(ground, 1)
		defer delete(a)
		defer delete(b)
		testing.expect(t, slice.equal(a[:], b[:]))
		sum = hash.crc32(slice.to_bytes(a[:]), sum)
	}
	testing.expect_value(t, sum, 1576437702)
}

@(test)
quiet_when_it_stands_and_never_clips :: proc(t: ^testing.T) {
	s := make(RATE)
	h: Heard
	for &leg in h.legs do leg.locked = true
	for &foot in h.feet do foot.push = 2700
	pcm: [400]i16
	for _ in 0 ..< 120 {
		n := samples(&s, 1.0 / 60)
		render(&s, &h, pcm[:n])
		loud, _ := measured(pcm[:n])
		testing.expect(t, loud < 0.01)
	}
	// All of it at once, and far more than there can be.
	for i in 0 ..< 120 {
		for &foot in h.feet do foot = {ground = .Hard, push = 1e5 if i % 2 == 0 else 0, falls = 50, slips = 20}
		for &leg in h.legs do leg = {fill = 1e6, breath = -1e6, pressed = f32(i % 2), gives = 100, locked = i % 2 == 0}
		for &motor in h.motors do motor = {1, 1}
		h.compressor = 3000
		n := samples(&s, 1.0 / 60)
		render(&s, &h, pcm[:n])
		for x in pcm[:n] do testing.expect(t, abs(int(x)) <= 32000)
	}
}
