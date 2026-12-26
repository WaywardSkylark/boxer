// SPDX-License-Identifier: GPL-2.0-or-later
// Adapted from Quake III Arena tr_curve.c and tr_surface.c.
// Copyright (C) 1999-2005 Id Software, Inc.
package mapscene

import "core:math"
import world "../../world"

Vec :: world.Vec
Vertex :: struct {
	pos,normal: Vec,
	tile:int,
	uv, lm: [2]f32,
	color: [4]byte,
}


LIMIT :: 65
Grid :: [LIMIT][LIMIT]Vertex
Patch :: struct {
	errors: [2][LIMIT]f32,
	width, height: int,
	origin: Vec,
	radius: f32,
}

mid :: proc(a, b: Vertex) -> Vertex {
	c := Vertex{tile=a.tile,normal=unit(a.normal+b.normal),pos = (a.pos+b.pos)*0.5, uv = (a.uv+b.uv)*0.5, lm = (a.lm+b.lm)*0.5}
	for &v, k in c.color do v = byte((int(a.color[k])+int(b.color[k]))/2)
	return c
}

transpose :: proc(g: ^Grid, w, h: int) {
	for i in 0..<max(w,h) {
		for j in 0..<min(i,min(w,h)) do g[i][j], g[j][i] = g[j][i], g[i][j]
	}
}

subdivide :: proc(g: ^Grid, p: ^Patch, threshold:=f32(4)) {
	w, h := p.width, p.height
	for &errors in p.errors {
		for j := 0; j+2 < w; j += 2 {
			worst: f32
			for i in 0..<h {
				a, b, c := g[i][j].pos, g[i][j+1].pos, g[i][j+2].pos
				delta := (a+2*b+c)*0.25-a
				axis := c-a
				length := math.sqrt(world.dot(axis,axis))
				if length != 0 do axis *= 1/length
				offset := delta - axis*world.dot(delta,axis)
				worst = max(worst,world.dot(offset,offset))
			}
			error := math.sqrt(worst)
			if error < 0.1 {
				errors[j+1] = 999
				continue
			}
			if error <= threshold || w+2 > LIMIT {
				errors[j+1] = 1/error
				continue
			}
			errors[j+2] = 1/error
			w += 2
			for i in 0..<h {
				row := &g[i]
				left, right := mid(row[j],row[j+1]), mid(row[j+1],row[j+2])
				for k := w-1; k > j+3; k -= 1 do row[k] = row[k-2]
				row[j+1], row[j+2], row[j+3] = left, mid(left,right), right
			}
			j -= 2
		}
		transpose(g,w,h)
		w,h = h,w
	}
	// Project odd control points onto the quadratic, vertical first.
	for pass in 0..<2 {
		for x in 0..<w {
			for y := 1; y < h; y += 2 {
				c := g[y][x]
				g[y][x] = mid(mid(c,g[y-1][x]),mid(c,g[y+1][x]))
			}
		}
		transpose(g,w,h)
		w,h = h,w
	}
	for &errors in p.errors {
		dst := 0
		for x in 0..<w {
			if errors[x] == 999 { continue }
			for y in 0..<h do g[y][dst] = g[y][x]
			errors[dst] = errors[x]
			dst += 1
		}
		w = dst
		transpose(g,w,h)
		w,h = h,w
	}
	if h > w {
		transpose(g,w,h)
		w,h = h,w
		old := p.errors
		p.errors[1] = old[0]
		for x in 0..<w do p.errors[0][x] = old[1][w-1-x]
		for y in 0..<h {
			for x in 0..<w/2 do g[y][x], g[y][w-1-x] = g[y][w-1-x], g[y][x]
		}
	}
	p.width, p.height = w,h
}

patch_indices :: proc(p: ^Patch, start: u32, eye, forward: Vec, out: ^[dynamic]u32, error:=f32(250)) {
	d := abs(world.dot(p.origin-eye,forward))-p.radius
	threshold := max(error,0)/max(f32(1),d)
	columns: [LIMIT]u32
	n := 0
	for i in 0..<p.width {
		if i != 0 && i != p.width-1 && p.errors[0][i] > threshold { continue }
		columns[n] = u32(i)
		n += 1
	}
	prev := start
	for y in 1..<p.height {
		if y != p.height-1 && p.errors[1][y] > threshold { continue }
		row := start + u32(y*p.width)
		for x in 1..<n {
			a,b := columns[x-1], columns[x]
			append(out,prev+a,row+a,prev+b,prev+b,row+a,row+b)
		}
		prev = row
	}
}
