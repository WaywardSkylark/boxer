// SPDX-License-Identifier: GPL-2.0-or-later
package mapscene

import "core:math"
import "core:strings"
import world "../../world"
import engine "../../core"
import fs "../../files"

SKY :: 0x4
NODRAW :: 0x80
Source :: struct { name: string, no_mip: bool }
Face :: struct {
	picture, next: int,
	start: u32,
	grid: ^Patch,
	stamp: u64,
}
Batch :: struct { picture: int, first, count: u32, sky: bool }
Scene :: struct {
	w: ^world.World,
	materials: []Material,
	sources: [dynamic]Source,
	faces: []Face,
	vertices: [dynamic]Vertex,
	indices: [dynamic]u32,
	batches: [dynamic]Batch,
	max_indices, tile_count: int,
	heads: []int,
	visible: [dynamic]int,
	cluster, leaf: int,
	stamp: u64,
	sky: [6]int,
	has_sky: bool,
}

destroy :: proc(s: ^Scene) {
	for m in s.materials { delete(m.picture); delete(m.sky) }
	for src in s.sources do delete(src.name)
	for f in s.faces do if f.grid != nil { free(f.grid) }
	delete(s.materials)
	delete(s.sources)
	delete(s.faces)
	delete(s.vertices)
	delete(s.indices)
	delete(s.batches)
	delete(s.heads)
	delete(s.visible)
	s^ = {}
}

// R_ColorShiftLightingBytes, mapOverBrightBits 2, windowed overBrightBits
// 0, default gamma and intensity 1. Normalize by the brightest channel.
lighting :: proc(rgb: [3]byte) -> [4]byte {
	scale := max(255,4*int(max(rgb[0],rgb[1],rgb[2])))
	c: [4]byte
	for v,i in rgb do c[i] = byte(4*int(v)*255/scale)
	c[3] = 255
	return c
}

atlas :: proc(s: ^Scene) -> []byte {
	size := s.tile_count*128
	pixels := make([]byte, size*size*4)
	for &tile,i in s.w.lightmaps {
		x,y := (i%s.tile_count)*128,(i/s.tile_count)*128
		for k in 0..<128*128 {
			a := 4*((y+k/128)*size+x+k%128)
			c := lighting({tile[3*k],tile[3*k+1],tile[3*k+2]})
			copy(pixels[a:a+4],c[:])
		}
	}
	return pixels
}

vertex :: proc(v: world.Vertex, lm, tiles: int) -> Vertex {
	out := Vertex{pos=v.xyz,uv=v.st,lm={-1,-1},color={255,255,255,255}}
	if lm < 0 {
		out.color = lighting({v.color[0],v.color[1],v.color[2]})
	} else {
		for u,k in v.light {
			cell := k==0 ? lm%tiles : lm/tiles
			out.lm[k] = (f32(cell)+clamp(u,0.5/128,127.5/128))/f32(tiles)
		}
	}
	return out
}

source :: proc(s: ^Scene, name: string, no_mip: bool) -> int {
	for item,i in s.sources {
		if item.no_mip == no_mip && strings.equal_fold(name,item.name) { return i }
	}
	append(&s.sources,Source{strings.clone(name),no_mip})
	return len(s.sources)-1
}

// tr_sky.c st_to_vec and sky_texorder. Each face uses its own picture.
add_sky :: proc(s: ^Scene, prefix, cloud: string) {
	axes := [6][3]int{{3,-1,2},{-3,1,2},{1,3,2},{-1,-3,2},{-2,-1,3},{2,-1,-3}}
	for side,i in ([6]string{"rt","lf","bk","ft","up","dn"}) {
		if prefix != "" {
			name := strings.concatenate({prefix,"_",side})
			defer delete(name)
			s.sky[i] = source(s,name,true)
		} else {
			s.sky[i] = source(s,cloud,true)
		}
		for uv in ([4][2]f32{{0,0},{0,1},{1,1},{1,0}}) {
			b := Vec{2*uv.x-1,1-2*uv.y,1}
			pos: Vec
			for axis,k in axes[i] do pos[k] = b[abs(axis)-1]*(axis<0 ? -512 : 512)
			append(&s.vertices,Vertex{pos=pos,uv=uv,lm={-2,-2},color={255,255,255,255}})
		}
	}
	s.has_sky = true
	s.max_indices = 36
}

build :: proc(s: ^Scene, w: ^world.World, files: ^fs.System) -> engine.Kind {
	s.w, s.cluster, s.tile_count = w,-2,1
	for s.tile_count*s.tile_count < len(w.lightmaps) do s.tile_count *= 2
	read_materials(s,files) or_return
	s.faces = make([]Face,len(w.surfaces))
	for &face in s.faces do face.picture = -1
	model := w.models[0]
	start, end := int(model.first_surface),int(model.first_surface+model.surfaces)
	for surf in w.surfaces[start:end] {
		if w.shaders[surf.shader].flags & SKY == 0 { continue }
		mat := s.materials[surf.shader]
		add_sky(s,mat.sky,mat.picture)
		break
	}
	g := new(Grid)
	defer free(g)
	for i in start..<end {
		surf := &w.surfaces[i]
		if w.shaders[surf.shader].flags & (NODRAW|SKY) != 0 || surf.kind == 4 || surf.vertices == 0 { continue }
		face := &s.faces[i]
		mat := s.materials[surf.shader]
		face.picture = source(s,mat.picture,mat.no_mip)
		face.start = u32(len(s.vertices))
		verts := w.vertices[surf.first_vertex:surf.first_vertex+surf.vertices]
		lm := int(surf.lightmap)
		if surf.kind == 2 {
			if surf.columns > LIMIT || surf.rows > LIMIT {
				return engine.raise_error(files.errors,.Drop,"Patch exceeds renderer grid")
			}
			p := new(Patch)
			face.grid = p
			p.width,p.height = int(surf.columns),int(surf.rows)
			p.origin = (surf.axes[0]+surf.axes[1])*0.5
			v := p.origin-surf.axes[0]
			p.radius = math.sqrt(world.dot(v,v))
			for point,k in verts do g[k/p.width][k%p.width] = vertex(point,lm,s.tile_count)
			subdivide(g,p)
			for y in 0..<p.height do append(&s.vertices,..g[y][:p.width])
			s.max_indices += 6*(p.width-1)*(p.height-1)
		} else {
			for v in verts do append(&s.vertices,vertex(v,lm,s.tile_count))
			s.max_indices += int(surf.indices)
		}
		if len(s.vertices)>2_000_000 || s.max_indices>12_000_000 {
			return engine.raise_error(files.errors,.Drop,"Map geometry budget exceeded")
		}
	}
	s.heads = make([]int,len(s.sources))
	reserve(&s.indices,s.max_indices)
	return .None
}

mark :: proc(s: ^Scene, c: ^Camera) {
	w := s.w
	s.leaf = leaf_at(w,c.eye)
	here := w.leaves[s.leaf]
	if s.cluster != int(here.cluster) {
		s.cluster = int(here.cluster)
		clear(&s.visible)
		pvs := world.cluster_pvs(w,s.cluster)
		for &l,i in w.leaves {
			k := int(l.cluster)
			if s.cluster >= 0 && (k<0 || k>=w.clusters || pvs[k/8] & (1<<uint(k%8)) == 0) { continue }
			append(&s.visible,i)
		}
	}
	s.stamp += 1
	for &head in s.heads do head = -1
	for i in s.visible {
		l := &w.leaves[i]
		if s.cluster >= 0 && !w.no_areas && l.area >= 0 && here.area >= 0 &&
		   w.flood[l.area] != w.flood[here.area] { continue }
		bounds: world.Bounds
		for b,k in l.bounds do bounds[k] = Vec{f32(b.x),f32(b.y),f32(b.z)}
		if !in_view(c,bounds) { continue }
		for n in w.leaf_surfaces[l.first_surface:l.first_surface+l.surfaces] {
			f := &s.faces[n]
			if f.picture < 0 || f.stamp == s.stamp { continue }
			f.stamp = s.stamp
			surf := &w.surfaces[n]
			if surf.kind == 1 && !s.materials[surf.shader].two_sided &&
			   world.dot(c.eye-w.vertices[surf.first_vertex].xyz,surf.axes[2]) < -8 { continue }
			f.next = s.heads[f.picture]
			s.heads[f.picture] = int(n)
		}
	}
}

// Only indices change each frame. Gather visible surfaces once per texture.
collect :: proc(s: ^Scene, c: ^Camera) {
	mark(s,c)
	clear(&s.indices)
	clear(&s.batches)
	if s.has_sky {
		for pic,i in s.sky {
			k := u32(4*i)
			append(&s.indices,k,k+1,k+2,k+2,k+3,k)
			append(&s.batches,Batch{pic,u32(6*i),6,true})
		}
	}
	for head,pic in s.heads {
		first := len(s.indices)
		for i := head; i >= 0; i = s.faces[i].next {
			f := &s.faces[i]
			if f.grid != nil {
				patch_indices(f.grid,f.start,c.eye,c.forward,&s.indices)
			} else {
				surf := &s.w.surfaces[i]
				for n in s.w.indices[surf.first_index:surf.first_index+surf.indices] do append(&s.indices,f.start+u32(n))
			}
		}
		if count := len(s.indices)-first; count > 0 do append(&s.batches,Batch{pic,u32(first),u32(count),false})
	}
}
