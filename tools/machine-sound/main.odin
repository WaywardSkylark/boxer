// SPDX-License-Identifier: GPL-2.0-or-later
// Writes what the walking machine sounds like, without a sound device: a walk over three grounds, or single steps from light to
// heavy on each.
package main

import "core:fmt"
import "core:os"
import "core:slice"
import "core:time"
import ms "../../src/machine_sound"

RATE :: 22050             // the mixer's

main :: proc() {
	if len(os.args) != 3 || (os.args[1] != "walk" && os.args[1] != "steps") do stop("usage: machine-sound walk|steps FILE.wav")
	heard := walk() if os.args[1] == "walk" else steps()
	s := ms.make(RATE)
	pcm: [dynamic]i16          // left and right in turn
	times: [dynamic]f64
	parts: [ms.Place][RATE / STEPS + 1]i16
	for h, i in heard {
		n := (i + 1) * RATE / STEPS - i * RATE / STEPS
		start := time.tick_now()
		ms.step(&s, h)
		ms.render(&s, {.Left = parts[.Left][:n], .Right = parts[.Right][:n], .Body = parts[.Body][:n]})
		append(&times, time.duration_microseconds(time.tick_since(start)))
		// As the rider hears it, about.
		for k in 0 ..< n {
			l, r, body := int(parts[.Left][k]), int(parts[.Right][k]), int(parts[.Body][k])
			append(&pcm, i16(clamp((65 * l + 25 * r + 50 * body) / 90, -32767, 32767)), i16(clamp((25 * l + 65 * r + 50 * body) / 90, -32767, 32767)))
		}
	}
	slice.sort(times[:])
	loudest := 0
	for x in pcm do loudest = max(loudest, abs(int(x)))
	write(os.args[2], pcm[:])
	fmt.printfln("%.1f s, loudest %.0f%%; for a step: middle %.0f us, 99th %.0f, most %.0f",
		f64(len(pcm)) / RATE / 2, f64(loudest) / 327.67, times[len(times) / 2], times[len(times) * 99 / 100], times[len(times) - 1])
}

// Three steps on each ground: light, as it walks, heavy.
steps :: proc() -> (heard: [dynamic]ms.Heard) {
	for ground in ms.Ground do for hard in ([3]f32{0.25, 1, 2}) do for i in 0 ..< 60 {
		h: ms.Heard
		for &leg in h.legs do leg.locked = true
		leg := &h.legs[0]
		leg.ground = ground
		if i == 11 do leg.landed, leg.hit = true, 1.2 * hard
		// Down, more weight, and up again, as the walk has it.
		if i >= 11 && i < 41 {
			p := f32(i - 11) / 30
			leg.push = hard * (4500 if i == 11 else 1000 + 30000 * p * (1 - p))
			leg.pressed = hard * 2 * p * (1 - p)
		}
		append(&heard, h)
	}
	return
}

write :: proc(path: string, pcm: []i16) {
	bytes: [dynamic]byte
	put :: proc(b: ^[dynamic]byte, x, size: int) {for i in 0 ..< size do append(b, byte(x >> uint(8 * i)))}
	size := 2 * len(pcm)
	append(&bytes, "RIFF"); put(&bytes, 36 + size, 4)
	append(&bytes, "WAVEfmt "); put(&bytes, 16, 4); put(&bytes, 1, 2); put(&bytes, 2, 2)
	put(&bytes, RATE, 4); put(&bytes, 4 * RATE, 4); put(&bytes, 4, 2); put(&bytes, 16, 2)
	append(&bytes, "data"); put(&bytes, size, 4)
	for x in pcm do put(&bytes, int(x), 2)
	if err := os.write_entire_file(path, bytes[:]); err != nil do stop("cannot write", path, err)
}
