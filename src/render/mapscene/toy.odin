// SPDX-License-Identifier: GPL-2.0-or-later
package mapscene

import "core:fmt"
import "core:math"
import "core:strings"
import engine "../../core"
import fs "../../files"
import "../../world"
import "../api"
import "../md3"
import sh "../script"

// Use the existing immutable copy buffers and frame-local instance ring.
// Surface identity is constant across each triangle. Only translucent plastic needs
// a separate draw, so a part with six solid materials still costs one draw.
TOY :: 0x2000000
TOY_DEPTH :: 0x4000000
TOY_IMAGE :: 1<<20
Toy_Material :: enum {Shell, Pane, Chrome, Brass, Rubber, Face, Glow, Front_Face}
Toy_Mesh :: struct {
	base,mask:int,
	levels:int,
	parts:[3][2]Part,
}
Toy_Request :: struct {
	part:api.Toy_Part,
	tint:api.Color,
	root:Vec,
	hand:bool,
}
Toy_Draw :: struct {draw:Copy_Draw, mask:int, hand,pane:bool}
Toys :: struct {
	models:map[api.Handle]Toy_Mesh,
	queue:[dynamic]Toy_Request,
	draws:[dynamic]Toy_Draw,
	cast_done:bool,
	far_wall,depth:int,
	key:Vec,
}

toy_material :: proc(name:string,points:[]md3.Point=nil)->Toy_Material {
	part:=name
	if at:=strings.index_byte(name,'_');at>=0 do part=name[:at]
	switch part {
	case "pane": return .Pane
	case "chrome": return .Chrome
	case "brass": return .Brass
	case "rubber": return .Rubber
	case "face":
		// Eyes, muzzle and teeth sit ahead of their pivot. The same paint
		// is also used for rear details. Tag whole surfaces, never vertices.
		for p in points do if p.xyz[0]<=0 do return .Face
		if len(points)>0 do return .Front_Face
		return .Face
	case "glow": return .Glow
	}
	return .Shell
}

toy_picture :: proc(g:^Game,dir,file:string)->int {
	name:=fmt.tprintf("%s%s.tga",dir,file)
	f,ok:=fs.open(g.files,name)
	if !ok do return WHITE
	fs.close(&f)
	return source(&g.scene,name,TOY_IMAGE|sh.MIP|sh.CLAMP)
}

register_toy :: proc(data:rawptr,name:string)->(handle:api.Handle,kind:engine.Kind) {
	g:=game(data)
	s:=&g.scene
	id:=register_model(data,name) or_return
	if id==0 do return 0,.None
	if id in s.toys.models do return id,.None
	if g.ready do return 0,bad(g,"Register parts before end_level")
	levels:=&g.models[id-1].levels
	if levels.count==0 do return 0,.None
	for &m in levels.models[:levels.count] {
		if len(m.frames)!=1 || len(m.surfaces)==0 do return 0,bad(g,"A part needs one static frame")
	}
	dir:=name[:strings.last_index_byte(name,'/')+1]
	model:=Toy_Mesh{levels=levels.count,base=toy_picture(g,dir,"base"),mask=toy_picture(g,dir,"mask")}
	opaque:=mode(s,{state=TOY|INSTANCED|sh.DEPTH_WRITE,cull=.Both})
	// MD3 triangles wind clockwise outside. Draw the inside of the
	// resin first, then its outside, sharing the same index range.
	s.toys.far_wall=mode(s,{state=TOY|INSTANCED|0x65,cull=.Back})
	pane:=mode(s,{state=TOY|INSTANCED|0x65,cull=.Front})
	s.toys.depth=mode(s,{state=TOY|TOY_DEPTH|INSTANCED|sh.DEPTH_WRITE,cull=.Both})
	if max(opaque,pane,s.toys.depth)>=512 || len(s.sources)>16384 do return 0,bad(g,"Part material limit")
	if !s.daylight.enabled do prepare_sun(s)
	store:=&s.copies
	for &m,level in levels.models[:levels.count] {
		for pass in 0..<2 {
			first:=u32(len(store.indices))
			for &mesh in m.surfaces {
				mat:=toy_material(mesh.name,mesh.points)
				if (mat==.Shell || mat==.Pane)!=(pass==1) do continue
				base:=u32(len(store.vertices))
				for uv,i in mesh.uv {
					pos,n:=md3.vertex(&s.sines,&mesh,i,0,0,0)
					v:=Draw_Vertex{pos,uv,255}
					append(&store.vertices,Copy_Vertex{v,{n.x,n.y,n.z,f32(mat)}})
				}
				for index in mesh.indices do append(&store.indices,base+u32(index))
			}
			model.parts[level][pass]={opaque if pass==0 else pane,model.base,first,u32(len(store.indices))-first,0}
		}
	}
	s.toys.models[id]=model
	return id,.None
}

draw_toy :: proc(data:rawptr,parts:[]api.Toy_Part,tint:api.Color,first_person:bool)->engine.Kind {
	g:=game(data)
	t:=&g.scene.toys
	if len(parts)==0 do return .None
	if len(parts)>SUN_POSES-len(t.queue) do return bad(g,"Too many parts in one view")
	for x in tint do if !(x>=0 && x<=1) do return bad(g,"Invalid part tint")
	for p in parts {
		if p.model not_in t.models || !md3.valid_vec(p.origin) do return bad(g,"Invalid part")
		for axis in p.axis do if !md3.valid_vec(axis) do return bad(g,"Invalid part axis")
	}
	for p in parts do append(&t.queue,Toy_Request{p,tint,parts[0].origin,first_person})
	return .None
}

toy_detail :: proc(v:Vec,levels:int,hand:bool)->int {
	if hand do return 0
	d:=world.dot(v,v)
	return min(levels-1,int(d>=320*320)+int(d>=960*960))
}

// Worldspawn _sun points from the field towards the key light.
// A map with only bank lights uses the first beam in reverse.
toy_key :: proc(text:string,night:^Night)->Vec {
	src:=text
	if token(&src).kind==.Open {
		for {
			k:=token(&src)
			if k.kind!=.Word do break
			v:=token(&src)
			if v.kind!=.Word do break
			if k.text=="_sun" {
				d,ok:=point_key(v.text)
				if ok && world.dot(d,d)>1e-8 do return d
			}
		}
	}
	if night.count>0 do return night.lights[0].origin-night.lights[0].aim
	return {0.74,0.59,0.32}
}

// Every camera submits the complete set of bodies, including its hidden
// local player. Fit a single square to the first set before any view cull.
toy_sun :: proc(s:^Scene) {
	a,t:=&s.daylight,&s.toys
	if t.cast_done do return
	t.cast_done=true
	a.mode=2
	a.direction=t.key
	a.shade={0.41,0.37,0.53}
	a.warmth={1,0.74,0.45}
	a.sky={0.52,0.56,0.78}
	a.ground={0.26,0.16,0.23}
	lo,hi:=Vec{1e8,1e8,1e8},Vec{-1e8,-1e8,-1e8}
	for q in t.queue {
		if q.hand do continue
		for x,i in q.part.origin {lo[i]=min(lo[i],x);hi[i]=max(hi[i],x)}
	}
	if lo.x>hi.x {a.width=192;a.centre={};return}
	a.centre=(hi+lo)*0.5
	// Leave the outer fifth for the fade at the map border.
	a.width=max(192,math.ceil((math.sqrt(world.dot(hi-lo,hi-lo))+112)/(32*.8))*32)
	// Both ranges are adjacent and cast the same silhouette. The second
	// camera can have different LODs, so use full detail for both shadows.
	used:[SUN_POSES]bool
	axes:=sun_axes(a)
	for q,i in t.queue {
		if used[i] || q.hand do continue
		first:=len(a.casters)
		for other,j in t.queue[i:] {
			p:=other.part
			if other.hand || p.model!=q.part.model do continue
			sun_pose(s,&axes,Pose{origin=p.origin,axis=p.axis},a.width) // the width already covers all of them
			used[i+j]=true
		}
		if len(a.casters)==first do continue
		ranges:=t.models[q.part.model].parts[0]
		part:=ranges[0]
		part.count+=ranges[1].count
		append(&a.draws,Copy_Draw{part,u32(first),u32(len(a.casters)-first),0})
	}
}

collect_toys :: proc(s:^Scene,c:^Camera) {
	t:=&s.toys
	toy_sun(s)
	poses:=&s.copies.poses
	if len(poses^)+len(t.queue)>MAX_COPIES+SUN_PARTS {overflow(s);return}
	used:[SUN_POSES]bool
	for q,i in t.queue {
		if used[i] || q.part.shadow_only do continue
		model:=t.models[q.part.model]
		level:=toy_detail(q.root-c.eye,model.levels,q.hand)
		first:=len(poses^)
		for other,j in t.queue[i:] {
			p:=other.part
			if p.shadow_only || p.model!=q.part.model || other.hand!=q.hand ||
				toy_detail(other.root-c.eye,model.levels,other.hand)!=level {continue}
			// The last three instance attributes carry tint, eye and flags.
			v:=other.tint
			pose:=Pose{origin=p.origin,axis=p.axis}
			pose.light.ambient={v.x,v.y,v.z}
			pose.light.directed=c.eye
			pose.light.direction={f32(int(q.hand)),v.w,f32(int(model.mask>=0))}
			append(poses,pose)
			used[i+j]=true
		}
		for part,j in model.parts[level] {
			if part.count==0 do continue
			draw:=Copy_Draw{part,u32(first),u32(len(poses^)-first),len(s.spans)-1}
			append(&t.draws,Toy_Draw{draw,model.mask,q.hand,j==1})
		}
	}
}
