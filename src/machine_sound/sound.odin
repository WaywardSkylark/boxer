// SPDX-License-Identifier: GPL-2.0-or-later

// What a walking machine sounds like, made while it runs from what it does. No recordings.
//
//	s := machine_sound.make(rate)
//	n := machine_sound.samples(&s, 1.0 / 60)
//	machine_sound.render(&s, &heard, out[:n])       // one for each step of the world
//
// The samples are mono, 16 bits: `sound.raw` of the mixer takes them as a running stream and puts them in their place. The same
// steps give the same samples on every system, so nothing here calls the system's sine or exponential.
package machine_sound

import "core:math"
import "../walker"

FULL_PUSH :: 5000         // newton: about the weight of the machine
MOTOR_NOTE :: [walker.Joint][2]f32{.Sideways = {95, 520}, .Turn = {120, 610}, .Forward = {105, 700}, .Slide = {150, 640}, .Ankle = {210, 900}}      // hertz when it begins to turn, and how much more at full speed

Sound :: struct {
	rate:       f32,
	left:       f64,                       // part of a sample the steps so far were too long
	seed:       u32,
	was:        Heard,
	begun:      bool,
	feet:       [walker.LEGS]Foot_Sound,
	legs:       [walker.LEGS]Leg_Sound,
	motors:     [walker.JOINTS]Motor_Sound,
	beat:       f32,                       // the compressor's turn, 0 to 1
	breath:     Filter,
	pumps:      f32,
	slow:       f32,                       // what is taken off, so that the sound stays around 0
}

// Something that rings after a push: y = turn * y1 - keep * y2 + gain * push.
@(private)
Mode :: struct {turn, keep, gain, y1, y2: f32}
@(private)
Filter :: struct {low, band: f32}
@(private)
Foot_Sound :: struct {
	rings:       [6]Mode,
	hit:         f32,              // how strong the push on them is
	at, long:    int,              // samples since it began, and how many it has
	hiss:        f32,              // noise of the landing, fades
	fades:       f32,
	grain:       [3]Mode,          // stones, or bubbles
	rub:         Filter,
	squelch:     Filter,
	wet:         f32,              // how much of the squelch there is
	opens:       f32,              // and its pitch, hertz
}
@(private)
Leg_Sound :: struct {
	click:       [3]Mode,
	knock:       f32,
	breath, air: Filter,
	note:        f32,              // turn of the spring's note, 0 to 1
	moved, moves: f32,            // how fast the spring did and does, 0 to 1
}
@(private)
Motor_Sound :: struct {speed, load, turn: f32}

make :: proc "contextless" (rate: int) -> (s: Sound) {
	s.rate, s.seed = f32(rate), 0x9e3779b9
	for &leg in s.legs {
		tune(&s, &leg.click[0], 1450, 0.012, 0.5)
		tune(&s, &leg.click[1], 2730, 0.008, 0.6)
		tune(&s, &leg.click[2], 4600, 0.004, 0.4)
	}
	return
}

// How many samples the next step takes. Call it once for each step.
samples :: proc "contextless" (s: ^Sound, dt: f64) -> int {
	s.left += dt * f64(s.rate)
	n := int(s.left)
	s.left -= f64(n)
	return n
}

render :: proc "contextless" (s: ^Sound, h: ^Heard, out: []i16) {
	if len(out) == 0 do return
	if !s.begun do s.begun, s.was = true, h^
	events(s, h)
	part := 1 / f32(len(out))

	// Everything that goes on is a straight line from the last step to this one.
	Line :: struct {is, more: f32}
	line :: proc "contextless" (from, to, part: f32) -> Line {return {from, (to - from) * part}}
	next :: proc "contextless" (l: ^Line) -> f32 {l.is += l.more; return l.is}

	mix: [2048]f32
	for from := 0; from < len(out); from += len(mix) {
		// Longer steps than the block holds are only cut, their lines go on.
		n := min(len(mix), len(out) - from)
		block := mix[:n]
		for &x in block do x = 0
		done, end := f32(from) * part, f32(from + n) * part
		step := 1 / f32(n)
		between :: proc "contextless" (a, b, done, end, step: f32) -> Line {return line(a + (b - a) * done, a + (b - a) * end, step)}

		for &m, i in s.motors {
			was := m
			m.speed += (h.motors[i].speed - m.speed) * 0.3 * (end - done)
			m.load += (h.motors[i].load - m.load) * 0.3 * (end - done)
			loud :: proc "contextless" (m: Motor_Sound) -> f32 {return 0.17 * max(m.speed - 0.02, 0) * (0.2 + m.load)}
			a, b := loud(was), loud(m)
			if a + b < 1e-5 do continue
			notes := MOTOR_NOTE
			note := notes[walker.Joint(i % len(walker.Joint))] * (0.985 if i >= len(walker.Joint) else 1)      // no two legs are quite the same
			volume := line(a, b, step)
			pitch := line((note[0] + note[1] * was.speed) / s.rate, (note[0] + note[1] * m.speed) / s.rate, step)
			for &x in block {
				m.turn += next(&pitch)
				if m.turn >= 1 do m.turn -= 1
				// The coil, and the teeth of the gear over it.
				x += next(&volume) * (wave(m.turn) + 0.45 * wave(2 * m.turn) + 0.22 * wave(5 * m.turn) + 0.12 * wave(9 * m.turn))
			}
		}

		for &leg, i in s.legs {
			was, is := s.was.legs[i], h.legs[i]
			if was.breath != 0 || is.breath != 0 {
				// Out is lower and rounder than in.
				volume := between(airy(was.breath), airy(is.breath), done, end, step)
				high := bend((620 if is.breath < 0 else 1250) / s.rate)
				for &x in block do x += next(&volume) * band(&leg.breath, noise(s), high, 0.9)
			}
			if was.fill > 0 || is.fill > 0 {
				volume := between(1.6 * airy(was.fill), 1.6 * airy(is.fill), done, end, step)
				high := bend(3400 / s.rate)
				for &x in block do x += next(&volume) * band(&leg.air, noise(s), high, 0.6)
			}
			// The spring: a low note while it is pressed or let go, that rises as it gets short. Near its end it groans.
			groan :: proc "contextless" (pressed: f32) -> f32 {return max(pressed - 0.6, 0) / 0.4}
			a, b := was.pressed * leg.moved, is.pressed * leg.moves
			ga, gb := groan(was.pressed), groan(is.pressed)
			if a + b + ga + gb > 1e-4 {
				volume, end_note := between(0.05 * a, 0.05 * b, done, end, step), between(0.22 * ga * leg.moved, 0.22 * gb * leg.moves, done, end, step)
				pitch := between((85 + 95 * was.pressed) / s.rate, (85 + 95 * is.pressed) / s.rate, done, end, step)
				for &x in block {
					leg.note += next(&pitch)
					if leg.note >= 1 do leg.note -= 1
					x += next(&volume) * (wave(leg.note) + 0.3 * wave(3 * leg.note)) + next(&end_note) * (wave(2 * leg.note) + 0.6 * wave(5 * leg.note) + 0.4 * wave(7 * leg.note))
				}
			}
			// The lock, and the teeth it slips over.
			teeth := min(is.gives * 60, 400) / s.rate if is.gives > 0 else 0
			for &x in block {
				push := leg.knock
				leg.knock = 0
				if teeth > 0 && chance(s) < teeth do push += 0.5 + 0.5 * chance(s)
				for &mode in leg.click do x += ring(&mode, push)
			}
		}

		for &foot, i in s.feet {
			was, is := s.was.feet[i], h.feet[i]
			// Stones move while more weight comes on them, and when the foot slides.
			rises := max(is.push - was.push, 0) / FULL_PUSH
			slides := is.slips * min(is.push / FULL_PUSH, 1)
			grains, grain_size := f32(0), f32(0)
			#partial switch is.ground {
			case .Gravel: grains, grain_size = min(rises * 2600 + slides * 1500, 900) / s.rate, 0.10 + 0.25 * min(rises + slides, 1)
			case .Wet:    grains, grain_size = min(rises * 160 + slides * 60, 60) / s.rate, 0.10
			}
			scrub := between(0.35 * was.slips * min(was.push / FULL_PUSH, 1), 0.35 * slides, done, end, step)
			rub_pitch := bend((1500 if is.ground == .Hard else 2300 if is.ground == .Gravel else 480) / s.rate)
			for &x in block {
				push := f32(0)
				if foot.at < foot.long {
					p := f32(foot.at) / f32(foot.long)
					push = foot.hit * 4 * p * (1 - p) * (0.75 + 0.25 * noise(s))
					foot.at += 1
				}
				for &mode in foot.rings do x += ring(&mode, push)
				if grains > 0 && chance(s) < grains {
					k := int(chance(s) * 3)
					stone := chance(s)
					if is.ground == .Gravel do tune(s, &foot.grain[k], 1100 + 4200 * stone, 0.0035 - 0.002 * stone, 1)
					else do tune(s, &foot.grain[k], 380 + 700 * stone, 0.014, 1)
					foot.grain[k].y1 += grain_size * (0.3 + 0.7 * chance(s)) * foot.grain[k].gain
				}
				for &mode in foot.grain do x += ring(&mode, 0)
				rough := noise(s)
				x += (next(&scrub) + foot.hiss) * band(&foot.rub, rough, rub_pitch, 0.8)
				foot.hiss *= foot.fades
				if foot.wet > 1e-5 {
					x += foot.wet * band(&foot.squelch, rough, bend(foot.opens / s.rate), 0.25)
					foot.opens += (1150 - foot.opens) * 9 / s.rate
					foot.wet *= foot.fades
				}
			}
		}

		// The compressor: puffs of a small piston. Without work it only leaks a little, slowly up and down.
		runs := min(h.compressor / 3000, 1)
		pumps := s.pumps + (runs - s.pumps) * 0.12 * (end - done)
		level := line(s.pumps, pumps, step)
		s.pumps = pumps
		beats, low := (0.35 + 10.5 * pumps) / s.rate, bend(420 / s.rate)
		for &x in block {
			s.beat += beats
			if s.beat >= 1 do s.beat -= 1
			l := next(&level)
			puff := 4 * s.beat * (1 - s.beat)
			x += (0.004 + 0.034 * l) * (0.3 + 0.7 * puff * puff) * band(&s.breath, noise(s), low, 0.9) + 0.012 * l * wave(5 * s.beat)
		}

		for x, i in block {
			s.slow += (x - s.slow) * 100 / s.rate
			out[from + i] = i16(32000 * soft(1.25 * (x - s.slow)))
		}
	}
	s.was = h^
}

// What happens at once: a foot that lands or leaves, a lock.
@(private = "file")
events :: proc "contextless" (s: ^Sound, h: ^Heard) {
	for &foot, i in s.feet {
		was, is := s.was.feet[i], h.feet[i]
		if was.push <= 0 && is.push > 0 && is.falls > 0.05 {
			// Both count: how fast it comes, and how much comes with it.
			hard := min(0.55 * is.falls + 0.5 * is.push / FULL_PUSH, 3)
			land(s, &foot, is.ground, hard)
		}
		// Wet earth holds the foot, and lets go with a smack.
		if is.ground == .Wet && was.push > 0 && is.push <= 0 {
			foot.wet, foot.opens = max(foot.wet, 0.16), 500
			foot.fades = fade(s, 0.045)
		}
	}
	for &leg, i in s.legs {
		was, is := s.was.legs[i], h.legs[i]
		leg.moved, leg.moves = leg.moves, min(abs(is.pressed - was.pressed) * 12, 1)
		if was.locked != is.locked do leg.knock = 0.30 if is.locked else 0.14
	}
}

@(private = "file")
Ring :: struct {hertz, seconds, loud: f32}
@(private = "file")
land :: proc "contextless" (s: ^Sound, foot: ^Foot_Sound, ground: Ground, hard: f32) {
	RINGS :: [Ground][6]Ring {
		.Hard   = {{72, 0.090, 1.0}, {158, 0.060, 0.85}, {415, 0.045, 0.45}, {985, 0.034, 0.30}, {1740, 0.022, 0.22}, {2910, 0.012, 0.16}},
		.Gravel = {{78, 0.055, 0.8}, {140, 0.035, 0.55}, {290, 0.018, 0.25}, {0, 0, 0}, {0, 0, 0}, {0, 0, 0}},
		.Wet    = {{60, 0.075, 0.9}, {112, 0.050, 0.70}, {205, 0.030, 0.25}, {0, 0, 0}, {0, 0, 0}, {0, 0, 0}},
	}
	PUSHES :: [Ground]f32{.Hard = 0.0022, .Gravel = 0.007, .Wet = 0.013}        // seconds
	HISSES :: [Ground][2]f32{.Hard = {0.10, 0.018}, .Gravel = {0.42, 0.070}, .Wet = {0.10, 0.060}}
	rings, pushes, hisses := RINGS, PUSHES, HISSES
	more := min(hard, 2)
	for r, i in rings[ground] {
		// A heavy step is lower and rings longer, a light one is mostly its high part.
		high := f32(i) / 5
		loud := r.loud * ((1 - high) * min(0.35 + 0.65 * more, 1.5) + high)
		if r.hertz > 0 do tune(s, &foot.rings[i], r.hertz * (1.18 - 0.18 * more), r.seconds * (0.7 + 0.4 * more), loud)
		else do foot.rings[i].gain = 0
	}
	foot.at, foot.long = 0, max(int(pushes[ground] * (1.4 - 0.3 * more) * s.rate), 4)
	// The push is as long as it is: the same strength in all.
	foot.hit = 0.85 * hard * (0.5 + 0.5 * min(hard, 1)) * 1.5 / f32(foot.long)
	foot.hiss = max(foot.hiss, hisses[ground][0] * min(hard, 1.5))
	foot.fades = fade(s, hisses[ground][1] * (0.7 + 0.4 * more))
	if ground == .Wet do foot.wet, foot.opens = 0.34 * min(hard, 1.5), 240
}

// ---- Small parts

@(private = "file")
fade :: proc "contextless" (s: ^Sound, seconds: f32) -> f32 {return 1 - 1 / max(seconds * s.rate, 2)}

@(private = "file")
airy :: proc "contextless" (watts: f32) -> f32 {
	part := min(abs(watts) / 2500, 4)
	return 0.075 * part * (0.4 + 0.6 * math.sqrt(part))
}

// What was ringing goes on ringing, in the new way.
@(private = "file")
tune :: proc "contextless" (s: ^Sound, m: ^Mode, hertz, seconds, loud: f32) {
	if hertz * 2.2 > s.rate {
		m.gain = 0
		return
	}
	keep := fade(s, seconds)
	turn := hertz / s.rate
	m.turn, m.keep, m.gain = 2 * keep * wave(turn + 0.25 - (1 if turn >= 0.75 else 0)), keep * keep, loud * wave(turn)
}
@(private = "file")
ring :: #force_inline proc "contextless" (m: ^Mode, push: f32) -> f32 {
	y := m.turn * m.y1 - m.keep * m.y2 + m.gain * push
	if abs(y) < 1e-9 do y = 0        // the smallest numbers are slow
	m.y1, m.y2 = y, m.y1
	return y
}

// For `band`, from hertz / rate.
@(private = "file")
bend :: proc "contextless" (part: f32) -> f32 {return 2 * wave(min(part, 0.16) / 2)}
// What lies around a pitch. Less `wide` is closer to a note.
@(private = "file")
band :: #force_inline proc "contextless" (f: ^Filter, x, high, wide: f32) -> f32 {
	f.low += high * f.band
	f.band += high * (x - f.low - wide * f.band)
	return f.band
}

// A sine: `turn` 1 is once around, and any number from 0 on will do.
@(private)
wave :: #force_inline proc "contextless" (turn: f32) -> f32 {
	x := turn - f32(i32(turn))
	x = 2 * x if x < 0.5 else 2 * x - 2          // -1 to 1
	y := 4 * x * (1 - abs(x))
	return y * (0.775 + 0.225 * abs(y))
}
@(private = "file")
noise :: #force_inline proc "contextless" (s: ^Sound) -> f32 {return 2 * chance(s) - 1}
@(private = "file")
chance :: #force_inline proc "contextless" (s: ^Sound) -> f32 {
	s.seed ~= s.seed << 13
	s.seed ~= s.seed >> 17
	s.seed ~= s.seed << 5
	return f32(s.seed >> 8) / (1 << 24)
}
// Straight up to 0.6, then ever flatter, and never 1.
@(private = "file")
soft :: proc "contextless" (x: f32) -> f32 {
	over := (abs(x) - 0.6) / 0.4
	if over <= 0 do return x
	y := 0.6 + 0.4 * over / (1 + over)
	return y if x > 0 else -y
}
