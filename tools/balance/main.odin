// SPDX-License-Identifier: GPL-2.0-or-later

// How hard a shove a walking body survives: from each side, at five moments of a step. Also how far that throws it off its line and how
// long it takes until it goes as asked again.
//
//     balance BODY.json5 [speed=1] [hz=240] [most=1.2] [by=0.05] [arms=1] [twist] [rest] [off]
//     balance BODY.json5 shove=-0.5 moment=0.3 [film]      follows that one, to the right with a minus
package main

import "core:fmt"
import "core:math"
import "core:math/linalg"
import "core:os"
import "core:strconv"
import "core:strings"
import "../../src/bodies"
import "../../src/lib/physics"

M :: f32(32)
FIRST :: 100
V3 :: [3]f64
LASTS :: 0.1         // seconds of a shove
MOMENTS :: 5

How :: struct {
	file:     string,
	speed:    f64,
	hz:       int,
	most, by: f64,
	trace:    f64,         // show one shove, this strong, at `moment`
	moment:   f64,
	arms:     f64,
	twist:    bool,
	balance:  bodies.Balance,
	rest:     bool,        // the stick only says ahead, nobody steers back to the line
	film:     bool,        // print where the bones are instead, 60 times a second
}
Shove :: struct {
	faster: f64,         // metres a second to the left for the whole body
	moment: f64,         // of a step, 0 to 1, from the coming down of the first set
}
Caught :: struct {
	up:        bool,
	off, back: f64,      // metres beside the line at most; seconds until it goes as asked
	ready:     bool,     // it walked until the shove
	at:        V3,       // where it is at the end
	through:   int,      // sixtieths of a second with a leg inside another
}

main :: proc() {
	how := How{speed = 1, hz = 240, most = 1.2, by = 0.05, arms = bodies.AGAINST}
	for arg in os.args[1:] {
		name, _, value := strings.partition(arg, "=")
		number, _ := strconv.parse_f64(value)
		switch name {
		case "speed": how.speed = number
		case "hz":    how.hz = int(number)
		case "most":  how.most = number
		case "by":    how.by = number
		case "shove": how.trace = number
		case "moment": how.moment = number
		case "film": how.film = true
		case "arms": how.arms = number
		case "twist": how.twist = true
		case "off": how.balance = .Off
		case "rest": how.rest = true
		case:
			// Its own sizes first, so the file comes before those to try instead.
			how.file = arg
			b: bodies.Body
			load(&b, arg)
			bodies.destroy(&b)
		}
	}
	if how.file == "" { fmt.eprintln("balance BODY.json5 [speed=1] [hz=240] [most=1.2] [by=0.05]"); os.exit(2) }
	if how.trace != 0 { fmt.println(run(how, {how.trace, how.moment})); return }
	fmt.printf("%s at %.1f m/s, shoves of %.1f s, in steps of %.2f m/s\n", how.file, how.speed, LASTS, how.by)
	fmt.println("moment of the step        0.1   0.3   0.5   0.7   0.9   weakest")
	kept, all, up: int
	for side in ([]f64{1, -1}) {
		least := f64(1e9)
		hardest: [MOMENTS]f64
		last: [MOMENTS]Caught
		for k in 0 ..< MOMENTS {
			fell := false
			for n := 1; f64(n) * how.by <= how.most + 1e-9; n += 1 {
				c := run(how, {side * f64(n) * how.by, (f64(k) + 0.5) / MOMENTS})
				all += 1
				if c.up do up += 1
				// A step through the other leg is no catch.
				if !c.up || c.through > 0 { fell = true; continue }
				kept += 1
				if !fell do hardest[k], last[k] = f64(n) * how.by, c
			}
			least = min(least, hardest[k])
		}
		fmt.printf("to the %s, m/s   ", "standing leg" if side > 0 else "free leg    ")
		for h in hardest do fmt.printf("  %.2f", h)
		fmt.printf("   %.2f\n", least)
		fmt.printf("  then off the line, m    ")
		for c in last do fmt.printf("  %.2f", c.off)
		fmt.printf("\n  and as asked after, s   ")
		for c in last do fmt.printf("  %.2f", c.back)
		fmt.println()
	}
	fmt.printf("caught %d of all %d shoves. Up after %d, in the others of them a leg went through another\n", kept, all, up)
}

load :: proc(b: ^bodies.Body, file: string) {
	text, failed := os.read_entire_file(file, context.temp_allocator)
	if failed != nil { fmt.eprintln("can't read", file); os.exit(1) }
	if p := bodies.read(b, text, context.temp_allocator); p.text != "" { fmt.eprintln(p.text); os.exit(1) }
}

run :: proc(how: How, shove: Shove) -> (r: Caught) {
	w: physics.World
	must(physics.init(&w, {gravity = {0, 0, -9.8 * M}, metre = M}))
	defer physics.destroy(&w)
	ground := []physics.Shape{{solid = physics.Box{{200 * M, 200 * M, M}}, place = {{0, 0, -M}, 1}, friction = 0.9}}
	_, err := physics.create(&w, {number = 1, kind = .Fixed, place = {{}, 1}, shapes = ground})
	must(err)
	b: bodies.Body
	defer bodies.destroy(&b)
	load(&b, how.file)
	m: bodies.Mover
	if p := bodies.start(&m, &w, &b, FIRST, {}, M); p.text != "" { fmt.eprintln(p.text); os.exit(1) }

	m.balance = how.balance
	m.against, m.twists = how.arms, how.twist
	dt := 1 / f64(how.hz)
	WALKS, AFTER :: 7.0, 6.0
	left := LASTS
	line, mean: f64
	turned, quickest: [2]f64      // least and most, in ordinary walking
	turned = {1e9, -1e9}
	before: f64
	at := f64(-1)        // when the shove began
	for n in 0 ..< how.hz * 16 {
		time := f64(n) * dt
		s := bodies.seen(&m, &w, M)
		wish: bodies.Wish
		nose_now := math.atan2(s.ahead.y, s.ahead.x)
		if at < 0 && time > 4 {
			turned = {min(turned.x, nose_now), max(turned.y, nose_now)}
			quickest = {min(quickest.x, (nose_now - before) / dt), max(quickest.y, (nose_now - before) / dt)}
		}
		before = nose_now
		if time > 1 {
			// Back to the line, as somebody with the stick would.
			going := max(linalg.length(s.speed.xy), 0.5)
			nose := math.atan2(s.ahead.y, s.ahead.x)
			wish = {{how.speed, 0}, 0 if how.rest else clamp(2 * (math.atan2(line - s.at.y, max(2.5, going)) - nose), -1, 1)}
		}
		step := m.stays + m.flies
		if at < 0 && time > WALKS && m.feet[0].stands && m.time[0] >= shove.moment * step && m.time[0] < shove.moment * step + 2 * dt {
			at, r.ready = time, true
		}
		if at >= 0 && left > 1e-9 {
			trunk, _ := physics.find(&w, FIRST)
			mass, middle, _ := physics.mass_of(&w, trunk)
			part := min(dt, left)
			left -= part
			must(physics.push(&w, trunk, {0, f32(shove.faster * part / LASTS), 0} * M * mass, middle))
		}
		if n % (how.hz / 60) == 0 && time > WALKS - 1 {
			bones := make([]bodies.Drawn, len(b.bones), context.temp_allocator)
			bodies.bones_now(&m, &w, &b, bones, M)
			if at >= 0 && touching(&m, &b, bones) do r.through += 1
			if how.film do for d, i in bones do fmt.println("bone", time - at if at >= 0 else -1, b.bones[i].name, b.bones[i].thick, d.root.x, d.root.y, d.root.z, d.end.x, d.end.y, d.end.z)
		}
		if how.trace != 0 && !how.film && n % (how.hz / 20) == 0 && time > (WALKS - 1 if at < 0 else 0) && (at < 0 || time < at + 3) {
			fmt.printf("%6.2f %s y %+.2f v %.2f %+.2f lean %4.1f  stands %d %d  time %.2f %.2f lasts %.2f %.2f  wrong %+.3f knows %.2f  feet y %+.2f %+.2f\n", time, "*" if at >= 0 else " ", s.at.y, s.speed.x, s.speed.y, 0.0, int(m.feet[0].stands), int(m.feet[1].stands), m.time[0], m.time[1], m.lasts[0], m.lasts[1], 0.0, 0.0, m.feet[0].point.y, m.feet[1].point.y)
		}
		if at >= 0 {
			r.off = max(r.off, abs(s.at.y - line))
			mean += (linalg.dot(s.speed, linalg.normalize(V3{-s.ahead.y, s.ahead.x, 0})) - mean) * min(dt / (2 * step), 1)
			if abs(mean) > 0.12 || abs(linalg.length(s.speed.xy) - how.speed) > 0.35 do r.back = time - at
			if time > at + AFTER do break
		}
		bodies.step(&m, &w, &b, wish, dt, M)
		must(physics.step(&w, f32(dt)))
		bodies.after(&m, &w, M)
		if m.fallen do return
	}
	if how.trace != 0 do fmt.printf("in ordinary walking the trunk turns %.2f degrees from side to side, at most %.1f degrees a second\n", math.to_degrees(turned.y - turned.x), math.to_degrees(max(quickest.y, -quickest.x)))
	r.up = r.ready
	r.at = bodies.seen(&m, &w, M).at
	return
}

must :: proc(err: physics.Error) {
	if err != .None { fmt.eprintln("physics:", err); os.exit(1) }
}

// Whether two legs are inside each other, from the knee down.
touching :: proc(m: ^bodies.Mover, b: ^bodies.Body, bones: []bodies.Drawn) -> bool {
	half :: proc(bone: ^bodies.Bone) -> f64 {return bone.thick / 2 if bone.thick > 0 else min(bone.half.x, bone.half.y, bone.half.z)}
	N :: 12
	for &l, i in m.legs do for &other in m.legs[:i] {
		for one in l.bones[l.turns[l.carries - 1].link:l.links] do for two in other.bones[other.turns[other.carries - 1].link:other.links] {
			for p in 0 ..= N do for q in 0 ..= N {
				from := linalg.lerp(bones[one].root, bones[one].end, f64(p) / N)
				to := linalg.lerp(bones[two].root, bones[two].end, f64(q) / N)
				if linalg.length(from - to) < (half(&b.bones[one]) + half(&b.bones[two])) * 0.8 do return true
			}
		}
	}
	return false
}
