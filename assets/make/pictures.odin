// SPDX-License-Identifier: GPL-2.0-or-later
package main

import "../../src/lib/procedural"
import "core:math"
import "core:math/linalg"
import "core:strings"

Color :: [3]f64   // 0 to 1, as shown
Picture :: struct { w, h: int, rgba: []byte }   // top row first

picture :: proc(w, h: int) -> Picture { return {w, h, make([]byte, w * h * 4)} }

put :: proc(p: Picture, x, y: int, c: Color, alpha := 1.0) {
	at := (y * p.w + x) * 4
	for k in 0 ..< 3 do p.rgba[at + k] = byte(math.round(clamp(c[k], 0, 1) * 255))
	p.rgba[at + 3] = byte(math.round(clamp(alpha, 0, 1) * 255))
}

// An uncompressed TGA, bottom row first as Quake III's own reader expects.
save :: proc(folder, name: string, p: Picture, alpha: bool) {
	size := 4 if alpha else 3
	out := make([]byte, 18 + p.w * p.h * size)
	out[2] = 2
	out[12], out[13], out[14], out[15] = byte(p.w), byte(p.w >> 8), byte(p.h), byte(p.h >> 8)
	out[16], out[17] = byte(size * 8), 8 if alpha else 0
	to := 18
	for y := p.h - 1; y >= 0; y -= 1 do for x in 0 ..< p.w {
		from := p.rgba[(y * p.w + x) * 4:]
		out[to], out[to + 1], out[to + 2] = from[2], from[1], from[0]
		if alpha do out[to + 3] = from[3]
		to += size
	}
	write(folder, name, out)
}

// font.txt: 8 x 16 dots a character, 16 across, 8 down, in ASCII order. Each dot is 2 texels wide, so the
// console, which draws the 16 x 16 cells 8 wide, shows every dot as one pixel.
font :: proc(base: string) {
	p := picture(256, 256)
	y := 0
	text := string(#load("font.txt"))
	for line in strings.split_lines_iterator(&text) {
		if line == "" do continue
		if len(line) != 16 * 9 - 1 do fail("font.txt: a line of another length:", line)
		for x in 0 ..< 128 do for k in 0 ..< 2 do put(p, x * 2 + k, y, 1, 1 if line[x + x / 8] == '#' else 0)
		y += 1
	}
	if y != 128 do fail("font.txt has", y, "lines of dots, not 128")
	for i in 128 * 256 ..< 256 * 256 do put(p, i % 256, i / 256, 1, 0)
	save(base, "gfx/2d/bigchars.tga", p, true)
}

// Noise that repeats after `size` texels, from 0 to 1; cell: the size of its largest grains.
grain :: proc(x, y, size: int, cell, seed: f64, stretch := [2]f64{1, 1}) -> f64 {
	at :: proc(x, y, cell, seed: f64) -> (v: f64) {
		return (procedural.noise2(x / cell, y / cell, seed) * 4 + procedural.noise2(x / cell * 2, y / cell * 2, seed + 1) * 2 + procedural.noise2(x / cell * 4, y / cell * 4, seed + 2)) / 7
	}
	fx, fy, s := f64(x), f64(y), f64(size)
	u, v := fx / s, fy / s
	k := stretch
	top := math.lerp(at(fx * k.x, fy * k.y, cell, seed), at((fx - s) * k.x, fy * k.y, cell, seed), u)
	low := math.lerp(at(fx * k.x, (fy - s) * k.y, cell, seed), at((fx - s) * k.x, (fy - s) * k.y, cell, seed), u)
	return math.lerp(top, low, v)
}

// How far a texel is from the edge of its cell.
edge :: proc(x, y, w, h: int) -> int {
	a, b := x %% w, y %% h
	return min(a, w - 1 - a, b, h - 1 - b)
}

SIDE :: 256   // each covers 128 units in a map: 2 texels a unit

floor :: proc(x, y: int) -> Color {
	c := Color{0.47, 0.46, 0.43} * (0.82 + 0.36 * grain(x, y, SIDE, 32, 11))
	if edge(x, y, 128, 128) < 2 do c *= 0.62
	return c
}

wall :: proc(x, y: int) -> Color {
	row := y / 64
	bx := x + 64 * (row % 2)
	block := f64(row * 2 + (bx %% SIDE) / 128)
	c := Color{0.43, 0.49, 0.55} * (0.80 + 0.30 * grain(x, y, SIDE, 24, 21) + 0.10 * procedural.random_at(block + 100))
	e := edge(bx, y, 128, 64)
	if e < 2 do c *= 0.55
	else if e < 4 do c *= 1.12
	return c
}

trim :: proc(x, y: int) -> Color {
	c := Color{0.50, 0.40, 0.28} * (0.85 + 0.3 * grain(x, y, SIDE, 40, 31, {0.25, 1}))
	band := y % 64
	if band < 3 || band >= 61 do c *= 0.5
	else if band < 6 || band >= 58 do c *= 1.25
	return c
}

metal :: proc(x, y: int) -> Color {
	c := Color{0.46, 0.48, 0.50} * (0.80 + 0.35 * grain(x, y, SIDE, 12, 41, {1, 0.125}))
	if edge(x, y, 128, 128) < 2 do return c * 0.5
	dx, dy := f64(abs(x % 128 - 64) - 52), f64(abs(y % 128 - 64) - 52)   // a bolt in each corner
	if r := math.sqrt(dx * dx + dy * dy); r < 5 do c *= 1.35 - 0.12 * r
	return c
}

// For measuring: a bright line every 64 units, a fine one every 16, and one corner square of each 128 marked.
grid :: proc(x, y: int) -> Color {
	if edge(x, y, 128, 128) < 2 do return {0.95, 0.80, 0.25}
	if edge(x, y, 32, 32) < 1 do return {0.42, 0.45, 0.48}
	return {0.25, 0.28, 0.31} if (x < 128) == (y < 128) else {0.19, 0.21, 0.24}
}

light :: proc(x, y: int) -> Color {
	e := edge(x, y, 128, 128)
	if e < 6 do return {0.35, 0.35, 0.36}
	return Color{1, 0.97, 0.88} * min(1, 0.82 + 0.01 * f64(e))
}

water :: proc(x, y: int) -> Color {
	v := grain(x, y, SIDE, 40, 51)
	ripple := 1 - abs(2 * v - 1)
	return linalg.lerp(Color{0.12, 0.40, 0.55}, Color{0.45, 0.78, 0.86}, Color(math.pow(ripple, 6)))
}

glass :: proc(x, y: int) -> Color {
	streak := (x + y) % SIDE
	return Color{0.62, 0.80, 0.82} * (1.15 if streak < 24 || (streak > 40 && streak < 48) else 1)
}

pictures :: proc(base, maps: string) {
	Texture :: struct { name: string, draw: proc(x, y: int) -> Color }
	for t in ([]Texture{{"floor", floor}, {"wall", wall}, {"trim", trim}, {"metal", metal}, {"grid", grid}, {"light", light}, {"water", water}, {"glass", glass}}) {
		p := picture(SIDE, SIDE)
		for y in 0 ..< SIDE do for x in 0 ..< SIDE do put(p, x, y, t.draw(x, y))
		save(maps, strings.concatenate({"textures/boxer/", t.name, ".tga"}), p, false)
	}

	// All round and from straight up to straight down; OdinRay cuts it into the six sides.
	sky := picture(1024, 512)
	for y in 0 ..< 512 do for x in 0 ..< 1024 {
		turn, up := f64(x) / 1024 * math.TAU, (0.5 - (f64(y) + 0.5) / 512) * math.PI
		c := linalg.lerp(Color{0.72, 0.80, 0.86}, Color{0.20, 0.38, 0.66}, Color(math.sqrt(max(math.sin(up), 0))))
		if up > 0.02 {
			// clouds on a flat ceiling, so that they have no seam and shrink to the horizon, where they fade
			far := min(1 / math.sin(up), 12)
			px, py := math.cos(turn) * math.cos(up) * far, math.sin(turn) * math.cos(up) * far
			n := (procedural.noise2(px, py, 61) * 4 + procedural.noise2(px * 2, py * 2, 62) * 2 + procedural.noise2(px * 4, py * 4, 63)) / 7
			c = linalg.lerp(c, Color{0.95, 0.96, 0.97}, Color(math.smoothstep(0.52, 0.78, n) * math.smoothstep(0.09, 0.35, up) * 0.8))
		} else if up < 0 do c = linalg.lerp(c, Color{0.36, 0.38, 0.40}, Color(min(-up * 4, 1)))
		put(sky, x, y, c)
	}
	save(maps, "textures/boxer/sky.tga", sky, false)

	// Dark and quiet, so that white text reads anywhere on it.
	back := picture(1024, 512)
	for y in 0 ..< 512 do for x in 0 ..< 1024 {
		c := linalg.lerp(Color{0.13, 0.17, 0.21}, Color{0.05, 0.06, 0.08}, Color(f64(y) / 511))
		if x % 64 == 0 || y % 64 == 0 do c += 0.02
		put(back, x, y, c + (procedural.random_at(f64(y * 1024 + x)) - 0.5) / 128)
	}
	save(base, "menu/background.tga", back, false)

	con := picture(64, 256)
	for y in 0 ..< 256 do for x in 0 ..< 64 do put(con, x, y, linalg.lerp(Color{0.04, 0.05, 0.07}, Color{0.10, 0.13, 0.17}, Color(f64(y) / 255)), 0.92)
	save(base, "gfx/2d/console.tga", con, true)

	// An arrow with its point in the top left corner: white, with a dark edge to show on light things too.
	cursor := picture(32, 32)
	inside :: proc(x, y: f64) -> bool {
		if x < 0 || y < 0 do return false
		return (x <= y * 0.72 && y <= 22 - x * 0.45) || (y > 15 && y < 27 && abs(x - 3 - (y - 11) * 0.42) < 2)
	}
	for y in 0 ..< 32 do for x in 0 ..< 32 {
		in_, near := 0, 0
		for k in 0 ..< 16 {
			px, py := f64(x) + (f64(k % 4) + 0.5) / 4, f64(y) + (f64(k / 4) + 0.5) / 4
			if inside(px - 1.5, py - 2.5) do in_ += 1
			hit := false
			for a in 0 ..< 8 do hit |= inside(px - 1.5 + 1.5 * math.cos(f64(a) * math.TAU / 8), py - 2.5 + 1.5 * math.sin(f64(a) * math.TAU / 8))
			if hit || inside(px - 1.5, py - 2.5) do near += 1
		}
		put(cursor, x, y, Color(f64(in_) / f64(max(near, 1))), f64(near) / 16)
	}
	save(base, "menu/cursor.tga", cursor, true)
}

// Two foreshortened barrels, built from the muzzle towards the hand.
// The puller's open jaws straddle the beam.
hand_pictures :: proc(base: string) {
    for file, tool in ([2]string{"gfx/launcher.tga", "gfx/grab.tga"}) {
        p := picture(512, 512)
        dark := Color{0.13, 0.17, 0.22}
        steel := Color{0.49, 0.56, 0.61}
        paint := tool == 0 ? Color{0.98, 0.35, 0.09} : Color{0.10, 0.64, 0.72}
        for i in 0..<500 {
            centre := [2]int{78 + i*2/3, 92 + i}
            r := 57 + i/4
            c := steel
            if i < 28 || i >= 132 && i < 160 || i >= 264 do c = dark
            if i >= 160 && i < 264 || i >= 340 && i < 380 do c = paint
            if i >= 52 && i < 126 && i%22 < 10 { c = dark; r += 8 }
            if i < 28 || i >= 132 && i < 160 || i >= 264 && i < 308 do r += 10
            if i%32 < 3 && i < 160 || i == 264 || i == 338 do c = steel
            split := tool == 1 && i < 132
            if split do r /= 3
            for jaw in 0..<(split ? 2 : 1) {
                cx := centre.x + (split ? (jaw*2-1)*(56-i/6) : 0)
                for y in max(0,centre.y-r)..<min(p.h,centre.y+r+1) {
                    v := f64(y-centre.y)/f64(r)
                    w := int(f64(r)*math.sqrt(max(0,1-v*v)))
                    for x in max(0,cx-w)..<min(p.w,cx+w+1) {
                        u := f64(x-cx)/f64(r)
                        shade := 0.47 if v > 0.04 else 0.83 if u < -0.74 else 1.0
                        if abs(u-0.2) < 0.055 && v < -0.6 do shade = 1.4
                        color := c*shade
                        if i >= 167 && i < 256 && u < -0.7 && v < 0 && (i+2*x)%36 < 17 do color = dark
                        if split && i%22 < 6 do color = Color{0.4, 1, 1}
                        put(p,x,y,color)
                    }
                }
            }
        }
        save(base,file,p,true)
    }
	flare := picture(64, 64)
	for y in 0..<64 do for x in 0..<64 {
		u, v := (f64(x)-31.5)/32, (f64(y)-31.5)/32
		a := max(1-u*u-v*v, 0)
		put(flare, x, y, Color{1,1,1} * (a*a*a))
	}
	save(base, "gfx/blast.tga", flare, false)
}

// 16 bit mono at 22050, the rate the engine mixes its effects at.
sounds :: proc(base: string) {
	RATE :: 22050
	Tone :: struct { name: string, seconds: f64, notes: [2]f64, loud: f64 }
	for t in ([]Tone{{"tool/fire.wav", 0.24, {175, 52}, 0.72}, {"tool/burst.wav", 0.52, {86, 31}, 0.88}, {"menu/move.wav", 0.04, {660, 660}, 0.25}, {"menu/select.wav", 0.12, {520, 780}, 0.35}}) {
		n := int(t.seconds * RATE)
		out := make([dynamic]byte)
		le :: proc(out: ^[dynamic]byte, v, size: int) { for k in 0 ..< size do append(out, byte(v >> uint(8 * k))) }
		append(&out, "RIFF"); le(&out, 36 + n * 2, 4); append(&out, "WAVEfmt ")
		le(&out, 16, 4); le(&out, 1, 2); le(&out, 1, 2); le(&out, RATE, 4); le(&out, RATE * 2, 4); le(&out, 2, 2); le(&out, 16, 2)
		append(&out, "data"); le(&out, n * 2, 4)
		phase := 0.0
		seed := u32(173)
		rumble := 0.0
		for i in 0 ..< n {
			at := f64(i) / f64(n)
			phase += t.notes[0 if at < 0.5 else 1] / RATE * math.TAU
			shape := min(at * 20, 1) * (1 - at) * (1 - at)   // no click at either end
			sample := math.sin(phase)
			if strings.has_prefix(t.name,"tool/") {
				seed = seed*1664525 + 1013904223
				hiss := f64(seed >> 16)/32768 - 1
				rumble += (hiss-rumble)*0.12
				sample = clamp(0.45*sample + 1.8*rumble + 0.45*hiss*(1-at), -1, 1)
			}
			le(&out, int(math.round(sample * shape * t.loud * 32767)), 2)
		}
		write(base, t.name, out[:])
	}
}
