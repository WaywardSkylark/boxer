// SPDX-License-Identifier: GPL-2.0-or-later
package mapscene

import "core:math"
import "core:math/linalg"
import world "../../world"
import sh "../script"

// Seed once on upward-facing triangles of the named world surface. Near
// patches draw every blade. A distant patch draws a shorter prefix of the
// same shuffled list, so changing the view never reseeds the field.
Grass :: struct {
	mode, picture: int,
	patches: [dynamic]Patch_Grass,
}
Patch_Grass :: struct {
	centre: Vec,
	first,count: u32,
}
Blade :: struct {
	root: Vec,
	uv: UV,
	color: [3]f32,
	next: int,
}
Grass_Cell :: struct {
	centre: Vec,
	last: int,
}

grass_rand :: proc(seed:^u32) -> f32 {
	seed^=1664525*seed^+1013904223
	return f32(seed^>>8)*(1.0/16777216)
}

plant :: proc(s:^Scene, cover:^Grass) -> (out:[dynamic]Draw_Vertex) {
	w:=s.w
	if s.night.grass=="" || w==nil || len(w.models)==0 do return
	model:=w.models[0]
	cover.picture=WHITE
	seed:=u32(380982)
	cells:map[[3]i32]int
	defer delete(cells)
	roots:[dynamic]Blade
	defer delete(roots)
	plots:[dynamic]Grass_Cell
	defer delete(plots)
	MAX_ROOTS :: 360_000
	for &sf,j in w.surfaces[model.first_surface:model.first_surface+model.surfaces] {
		if sf.kind!=1 && sf.kind!=3 || world.name(w.shaders[sf.shader].name[:])!=s.night.grass do continue
		face:=s.faces[int(model.first_surface)+j]
		if face.count==0 do continue
		if face.picture>=0 && face.picture<len(s.groups) && s.groups[face.picture].program.count==1 {
			cover.picture=s.groups[face.picture].passes[0].pictures[0]
		}
		verts:=s.vertices[face.start:face.start+face.count]
		indices:=w.indices[sf.first_index:sf.first_index+sf.indices]
		for k:=0;k+2<len(indices) && len(roots)<MAX_ROOTS;k+=3 {
			a,b,c:=verts[indices[k]],verts[indices[k+1]],verts[indices[k+2]]
			if a.normal.z+b.normal.z+c.normal.z<2.1 do continue
			u,v:=b.pos-a.pos,c.pos-a.pos
			area:=abs(u.x*v.y-u.y*v.x)*.5
			if !(area>0 && area<1e10) do continue
			n:=min(MAX_ROOTS-len(roots),int(area*.52+grass_rand(&seed)))
			for _ in 0..<n {
				x,y:=grass_rand(&seed),grass_rand(&seed)
				if x+y>1 {x,y=1-x,1-y}
				p:=a.pos+x*u+y*v
				if !(abs(p.x)<1e6 && abs(p.y)<1e6 && abs(p.z)<1e6) do continue
				key:[3]i32
				for q,l in p do key[l]=i32(math.floor(q/48))
				cell,ok:=cells[key]
				if !ok {
					cell=len(plots)
					cells[key]=cell
					centre:=Vec{f32(key.x),f32(key.y),f32(key.z)}*48+24
					append(&plots,Grass_Cell{centre,-1})
				}
				root:=Blade{root=p,uv=a.uv+x*(b.uv-a.uv)+y*(c.uv-a.uv),next=plots[cell].last}
				for &val,l in root.color {
					val=f32(a.color[l])*(1-x-y)+f32(b.color[l])*x+f32(c.color[l])*y
				}
				plots[cell].last=len(roots)
				append(&roots,root)
			}
		}
	}
	if len(roots)==0 do return
	cover.mode=mode(s,{sh.DEPTH_WRITE,.Both,false})
	reserve(&out,3*len(roots))
	for plot in plots {
		base:=len(out)
		for id:=plot.last; id>=0; id=roots[id].next {
			blade:=&roots[id]
			p:=blade.root
			sn,cs:=math.sincos(grass_rand(&seed)*(2*math.PI))
			width:=(.16+grass_rand(&seed)*.20)*Vec{cs,sn,0}
			high:=2+grass_rand(&seed)*2
			lean:=grass_rand(&seed)*.77
			tip:=p+Vec{.23+sn*lean,cs*lean,high}
			shade:=1.06+grass_rand(&seed)*.18
			base_color,tip_color:=[4]byte{0,0,0,255},[4]byte{0,0,0,255}
			for v,i in blade.color {
				base_color[i]=byte(min(255,v))
				tip_color[i]=byte(min(255,v*shade))
			}
			p.z-=.06
			append(&out,Draw_Vertex{pos=p-width,uv=blade.uv,color=base_color},Draw_Vertex{pos=p+width,uv=blade.uv,color=base_color},Draw_Vertex{pos=tip,uv=blade.uv,color=tip_color})
		}
		// Input faces can be in long scan lines. Keep whole triangles
		// together, but scatter the retained blades over the entire patch.
		for i:=len(out)-3;i>base;i-=3 {
			j:=base+3*int(grass_rand(&seed)*f32(1+(i-base)/3))
			for k in 0..<3 do out[i+k],out[j+k]=out[j+k],out[i+k]
		}
		append(&cover.patches,Patch_Grass{plot.centre,u32(base),u32(len(out)-base)})
	}
	return
}

// Projected blade area relative to a 1600-wide view at 90 degrees.
// Cap density at the original field and absorb roundoff in rotated axes.
blade_scale :: proc(c:^Camera,width:f32) -> f32 {
	row:=Vec{c.sky[0,0],c.sky[0,1],c.sky[0,2]}
	scale:=width*width*linalg.dot(row,row)/(1600*1600)
	return scale>=.99999 ? 1 : scale
}

grass_count :: proc(c:^Camera,p:Patch_Grass,scale:f32) -> u32 {
	if scale<=0 do return 0
	delta:=p.centre-c.eye
	// Equivalent range in the reference view. At scale 1 this preserves
	// the original arithmetic, including the last whole blade.
	d2:=linalg.dot(delta,delta)/scale
	if d2>=440*440 do return 0
	if !in_view(c,world.Bounds{p.centre-29,p.centre+29}) do return 0
	density:=min(1,7100/max(1,d2))*(1-d2/(440*440))
	return 3*u32(f32(p.count/3)*density)
}
