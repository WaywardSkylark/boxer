// SPDX-License-Identifier: GPL-2.0-or-later
package mapscene

import "core:math"
import "core:fmt"
import "../md3"
import sh "../script"
import "core:strings"
import world "../../world"
import engine "../../core"
import fs "../../files"

SKY :: 0x4
SKY_FACE :: -3
NODRAW :: 0x80
Source :: struct { name: string, flags: int, video:bool }
Face :: struct {
	picture, next: int,
	start,count: u32,
	grid: ^Patch,
	stamp: u64,
}
Batch :: struct { picture: int, first, count: u32, sky: bool, mode:int, base:i32, sort:f32, weapon:bool, shader_order:u16 }
Scene :: struct {
	settings:Settings,
	stitches:int,
	dropped:u64,
	grid: Light_Grid,
	sun: Vec,
	spans: [dynamic]Span,
	area_mask:[32]byte,
	pvs_origin:^Vec,
	text:[8][32]byte,
	sines: md3.Sines,
	lights: []Light,
	light_left: int,
	w: ^world.World,
	library:sh.Library,
	fogs:[]Fog,
	models:[dynamic]Instance,
	cloud:Group,
	clouds:[dynamic]Vertex,
	groups:[dynamic]Group,
	lookup:map[[3]int]int,
	modes:[dynamic]Mode,
	order:[dynamic]int,
	last_shader_order:u16,
	output:[dynamic]Draw_Vertex,
	scratch:[dynamic]Vertex,
	max_vertices:int,
	time:f32,
	sources: [dynamic]Source,
	faces: []Face,
	light_bounds: []Light_Bounds,
	vertices: [dynamic]Vertex,
	indices: [dynamic]u32,
	batches: [dynamic]Batch,
	max_indices, tile_count: int,
	heads: []int,
	visible: [dynamic]int,
	leaf_order: [dynamic]int,
	cluster, leaf: int,
	stamp: u64,
	sky: [6]int,
	has_sky,sky_visible: bool,
	sky_bounds:[dynamic]world.Bounds,
	flare_head:int,
}

destroy :: proc(s: ^Scene) {
	sh.destroy(&s.library)
	delete(s.clouds)
	delete(s.sky_bounds)
	delete(s.spans)
	delete(s.models)
	delete(s.fogs)
	delete(s.groups)
	delete(s.lookup)
	delete(s.modes)
	delete(s.order)
	delete(s.output)
	delete(s.scratch)
	for src in s.sources do delete(src.name)
	for f in s.faces do if f.grid != nil { free(f.grid) }
	delete(s.sources)
	delete(s.light_bounds)
	delete(s.faces)
	delete(s.vertices)
	delete(s.indices)
	delete(s.batches)
	delete(s.heads)
	delete(s.visible)
	delete(s.leaf_order)
	s^ = {}
}

// R_ColorShiftLightingBytes. Maps have two bits of headroom. Reserve
// the display's share until after blending, then normalize by peak.
lighting :: proc(rgb: [3]byte, bits:=uint(0)) -> [4]byte {
	gain := int(4)>>bits
	scale := max(255,gain*int(max(rgb[0],rgb[1],rgb[2])))
	c: [4]byte
	for v,i in rgb do c[i] = byte(gain*int(v)*255/scale)
	c[3] = 255
	return c
}

// Duplicate edge texels so linear sampling clamps after interpolation.
TILE_SIZE :: 128+2

atlas :: proc(s: ^Scene) -> []byte {
	size := s.tile_count*TILE_SIZE
	pixels := make([]byte, size*size*4)
	if s.w==nil {return pixels}
	for &tile,i in s.w.lightmaps {
		x,y := (i%s.tile_count)*TILE_SIZE,(i/s.tile_count)*TILE_SIZE
		for j in 0..<TILE_SIZE*TILE_SIZE {
			u,v:=j%TILE_SIZE,j/TILE_SIZE
			k:=clamp(v-1,0,127)*128+clamp(u-1,0,127)
			a := 4*((y+v)*size+x+u)
			c := lighting({tile[3*k],tile[3*k+1],tile[3*k+2]},s.settings.overbright)
			copy(pixels[a:a+4],c[:])
		}
	}
	return pixels
}

vertex :: proc(v:world.Vertex,lm:int,bits:uint) -> Vertex {
	out:=Vertex{pos=v.xyz,normal=v.normal,uv=v.st,lm=v.light,tile=max(0,lm)}
	out.color=lighting({v.color[0],v.color[1],v.color[2]},bits)
	out.color[3]=v.color[3]
	return out
}

source :: proc(s: ^Scene, name: string, flags: int, video:=false) -> int {
	for item,i in s.sources {
		if item.video==video && item.flags == flags && strings.equal_fold(name,item.name) { return i }
	}
	append(&s.sources,Source{strings.clone(name),flags,video})
	return len(s.sources)-1
}

// ParseTriSurf always chooses LIGHTMAP_BY_VERTEX, even when the disk
// record says LIGHTMAP_NONE. The latter would request dynamic diffuse.
lightmap_index :: proc(surf:^world.Surface) -> int {
	return surf.kind==3 ? -3 : int(surf.lightmap)
}

build :: proc(s: ^Scene, w: ^world.World, files: ^fs.System, game_owned:=false) -> engine.Kind {
	s.w, s.cluster, s.tile_count = w,-2,1
	s.grid=grid_for_world(w)
	md3.init_sines(&s.sines)
	for s.tile_count*s.tile_count < len(w.lightmaps) do s.tile_count *= 2
	if !game_owned do s.settings=defaults
	if !game_owned do sh.load(&s.library,files) or_return
	_ = mode(s,{sh.DEPTH_WRITE,.Both,false})
	read_fogs(s)
	if !game_owned do s.models=instances(w)
	s.faces = make([]Face,len(w.surfaces))
	for &face in s.faces do face.picture = -1
	model := w.models[0]
	start, end := int(model.first_surface),int(model.first_surface+model.surfaces)
	// SURF_SKY also marks ordinary stage shaders with no skyParms.
	// Only an actual cloud or box shader bypasses the surface passes.
	sky_flags:=make([]bool,len(w.shaders))
	defer delete(sky_flags)
	have_sky:=false
	for &shader,id in w.shaders {
		if shader.flags & SKY == 0 { continue }
		name:=world.name(shader.name[:])
		mat:sh.Shader
		if body,ok:=sh.lookup(&s.library,name);ok do _=sh.parse(body,&mat)
		set_sun(s,&mat)
		sky_flags[id]=mat.sky
		if mat.sky && !have_sky {
			// RB_StageIteratorSky checks the first outer image. A missing
			// box still leaves the independent cloud stages active.
			if mat.outer!="" && files!=nil && !picture_exists(files,fmt.tprintf("%s_rt.tga",mat.outer)) {
				mat.outer=""
			}
			add_sky(s,&mat)
			have_sky=true
		}
	}
	g := new(Grid)
	defer free(g)
	owners:=make([]^Instance,len(w.surfaces))
	defer delete(owners)
	for &m in s.models {
		for j in m.first..<m.last do owners[j]=&m
	}
	for i in 0..<len(w.surfaces) {
		m:=owners[i]
		if (i<start || i>=end) && m==nil && !game_owned {continue}
		surf := &w.surfaces[i]
		face := &s.faces[i]
		// Some maps mark the sky boundary NODRAW as well as SKY.
		if sky_flags[surf.shader] && surf.vertices>0 {
			// Sky geometry is not emitted as an ordinary face. Retain its
			// bounds for each view, including a portal's separate PVS.
			verts:=w.vertices[surf.first_vertex:surf.first_vertex+surf.vertices]
			b:=world.Bounds{verts[0].xyz,verts[0].xyz}
			for v in verts[1:] {
				for x,j in v.xyz {
					b[0][j]=min(b[0][j],x)
					b[1][j]=max(b[1][j],x)
				}
			}
			face.picture,face.start=SKY_FACE,u32(len(s.sky_bounds))
			append(&s.sky_bounds,b)
			continue
		}
		if w.shaders[surf.shader].flags & NODRAW != 0 {continue}
		if surf.kind==4 {face.picture=FLARE_FACE; continue}
		if surf.vertices==0 {continue}
		lm:=lightmap_index(surf)
		face.picture=group(s,int(surf.shader),lm,int(surf.fog))
		if len(s.modes)>256 || len(s.groups)>4096 {
			return engine.raise_error(files.errors,.Drop,"Map exceeds pipeline or shader limit")
		}
		face.start = u32(len(s.vertices))
		verts := w.vertices[surf.first_vertex:surf.first_vertex+surf.vertices]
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
			for point,k in verts do g[k/p.width][k%p.width] = vertex(point,lm,s.settings.overbright)
			subdivide(g,p,s.settings.subdivisions)
			for y in 0..<p.height do append(&s.vertices,..g[y][:p.width])
			s.max_indices += 6*(p.width-1)*(p.height-1)
		} else {
			for v in verts {
				point:=vertex(v,lm,s.settings.overbright)
				if surf.kind==1 do point.normal=surf.axes[2]
				append(&s.vertices,point)
			}
			s.max_indices += int(surf.indices)
		}
		face.count=u32(len(s.vertices))-face.start
		if m!=nil {
			for &v in s.vertices[face.start:] {
				v.pos=m.origin+rotate(m,v.pos)
				v.normal=rotate(m,v.normal)
			}
			if face.grid!=nil do face.grid.origin=m.origin+rotate(m,face.grid.origin)
		}
		group_info:=&s.groups[face.picture]
		s.max_vertices+=int(face.count)*(group_info.program.count+int(group_info.fog_mode>=0))
		for d in group_info.program.deforms[:group_info.program.deform_count] {
			if d.kind>=.Text0 {s.max_vertices+=128*(group_info.program.count+1);s.max_indices+=192;break}
		}
		if s.max_vertices>4_000_000 || len(s.vertices)>2_000_000 || s.max_indices>12_000_000 {
			return engine.raise_error(files.errors,.Drop,"Map geometry budget exceeded")
		}
	}
	if !stitch(s) {return engine.raise_error(files.errors,.Drop,"Stitched geometry budget exceeded")}
	// Patches may acquire extra vertices during stitching.
	s.light_bounds=make([]Light_Bounds,len(s.faces))
	for &f,i in s.faces {
		if f.picture<0 || f.count==0 {continue}
		b:=&s.light_bounds[i].box
		b[0],b[1]=s.vertices[f.start].pos,s.vertices[f.start].pos
		for &v in s.vertices[f.start:f.start+f.count] {
			for x,k in v.pos {
				b[0][k]=min(b[0][k],x)
				b[1][k]=max(b[1][k],x)
			}
		}
	}
	s.heads = make([]int,len(s.groups))
	s.max_vertices+=LIGHT_VERTICES
	s.max_indices+=LIGHT_VERTICES
	reserve(&s.visible,len(w.leaves))
	seen:=make([]bool,len(w.leaves))
	defer delete(seen)
	order_leaves(s,0,seen)
	reserve(&s.scratch,max(128,len(s.vertices)))
	reserve(&s.batches,len(s.groups)*41+16)
	reserve(&s.output,s.max_vertices)
	reserve(&s.indices,s.max_indices)
	return .None
}

// R_RecursiveWorldNode visits child zero first regardless of eye position.
// The loader checks node indices and limits the depth of this tree.
order_leaves :: proc(s:^Scene,node:i32,seen:[]bool) {
	if node<0 {
		i:=int(-1-node)
		if !seen[i] {append(&s.leaf_order,i);seen[i]=true}
		return
	}
	for child in s.w.nodes[node].children do order_leaves(s,child,seen)
}

mark :: proc(s: ^Scene, c: ^Camera) {
	w := s.w
	s.leaf = leaf_at(w,s.pvs_origin!=nil ? s.pvs_origin^ : c.eye)
	here := w.leaves[s.leaf]
	if s.cluster != int(here.cluster) {
		s.cluster = int(here.cluster)
		clear(&s.visible)
		pvs := world.cluster_pvs(w,s.cluster)
		for i in s.leaf_order {
			k := int(w.leaves[i].cluster)
			if s.cluster >= 0 && (k<0 || k>=w.clusters || pvs[k/8] & (1<<uint(k%8)) == 0) { continue }
			append(&s.visible,i)
		}
	}
	s.stamp += 1
	s.flare_head= -1
	s.sky_visible=false
	for &head in s.heads do head = -1
	for i in s.visible {
		l := &w.leaves[i]
		// Only the server knows which doors are open. This copy of the
		// map never hears of it, so its own area links say nothing.
		// R_MarkLeaves bypasses both filters for an outside PVS origin.
		if s.cluster>=0 && l.area>=0 && l.area<256 && s.area_mask[l.area/8]&(1<<uint(l.area%8))!=0 {continue}
		bounds: world.Bounds
		for b,k in l.bounds do bounds[k] = Vec{f32(b.x),f32(b.y),f32(b.z)}
		if !in_view(c,bounds) { continue }
		for n in w.leaf_surfaces[l.first_surface:l.first_surface+l.surfaces] {
			f := &s.faces[n]
			if f.stamp == s.stamp { continue }
			f.stamp = s.stamp
			if f.picture<0 {
				if f.picture==SKY_FACE && !s.settings.fast_sky && !s.sky_visible {
					s.sky_visible=in_view(c,s.sky_bounds[f.start])
				} else if f.picture==FLARE_FACE {
					f.next=s.flare_head
					s.flare_head=int(n)
				}
				continue
			}
			surf := &w.surfaces[n]
			if surf.kind == 1 && s.groups[f.picture].program.cull==.Front &&
			   world.dot(c.eye-w.vertices[surf.first_vertex].xyz,surf.axes[2]) < -8 { continue }
			f.next = s.heads[f.picture]
			s.heads[f.picture] = int(n)
		}
	}
	mark_inline(s,c)
	// Restore submission order within a material. Equal-depth faces
	// can have different UVs and the last one wins the depth test.
	for &head in s.heads {
		i:=head
		head= -1
		for i>=0 {
			next:=s.faces[i].next
			s.faces[i].next=head
			head=i
			i=next
		}
	}
}

collect :: proc(s:^Scene,c:^Camera) {
	clear(&s.indices)
	clear(&s.output)
	clear(&s.batches)
	s.light_left=LIGHT_VERTICES
	draw_world(s,c)
}

draw_world :: proc(s:^Scene,c:^Camera,marked:=false) {
	if !marked do mark(s,c)
	for id in s.order {
		if s.groups[id].program.sort==1 && s.heads[id]>=0 do emit(s,c,&s.groups[id],s.heads[id])
	}
	if s.has_sky && s.sky_visible {
		base:=i32(len(s.output))
		first:=u32(len(s.indices))
		for v in s.vertices[:24] do append(&s.output,Draw_Vertex{v.pos,v.uv,v.color})
		for pic,i in s.sky {
			k:=u32(4*i)
			append(&s.indices,k,k+1,k+2,k+2,k+3,k)
			append(&s.batches,Batch{pic,first+u32(6*i),6,true,0,base,2,false,0})
		}
	}
	if s.sky_visible do draw_clouds(s,c)
	for id in s.order {
		if s.groups[id].program.sort!=1 && s.heads[id]>=0 do emit(s,c,&s.groups[id],s.heads[id])
	}
}

overflow :: proc(s:^Scene) {
	s.dropped+=1
	if s.dropped==1 do fmt.eprintln("Renderer submission buffer full. Further drops counted for this level.")
}
