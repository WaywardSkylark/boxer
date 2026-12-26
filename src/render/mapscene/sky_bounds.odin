// SPDX-License-Identifier: GPL-2.0-or-later
// Adapted from Quake III Arena tr_sky.c.
// Copyright (C) 1999-2005 Id Software, Inc.
package mapscene

import "core:math"
import world "../../world"
import sh "../script"

Sky_Material :: struct { sky:bool, cull:sh.Cull }

// Project eye-relative triangles onto the six planes of the sky cube.
// The empty interval is reversed so a side that receives no points stays empty.
Sky_Side :: struct { lo, hi: UV }
Sky_Bounds :: [6]Sky_Side
Sky_Cells :: struct { left, top, right, bottom: int }

clear_sky :: proc(box:^Sky_Bounds) {
	for &side in box^ do side={{1,1},{-1,-1}}
}

sky_cells :: proc(side:Sky_Side) -> Sky_Cells {
	// Grid rows run down, opposite to projected t. Round before translating
	// to the 0..8 range so a point just over a grid line stays over it.
	return {
		4+int(math.floor(clamp(side.lo.x,-1,1)*4)),
		4-int(math.ceil(clamp(side.hi.y,-1,1)*4)),
		4+int(math.ceil(clamp(side.hi.x,-1,1)*4)),
		4-int(math.floor(clamp(side.lo.y,-1,1)*4)),
	}
}

project_sky :: proc(box:^Sky_Bounds,points:[]Vec) {
	sum:Vec
	for p in points do sum+=p
	x,y,z:=abs(sum.x),abs(sum.y),abs(sum.z)
	axis:=2
	if x>y && x>z {axis=0}
	else if y>z && y>x {axis=1}
	side:=2*axis+int(sum[axis]<0)
	b:=&box[side]
	for p in points {
		st:UV
		depth:f32
		switch side {
		case 0: st,depth={-p.y,p.z},p.x
		case 1: st,depth={p.y,p.z},-p.x
		case 2: st,depth={p.x,p.z},p.y
		case 3: st,depth={-p.x,p.z},-p.y
		case 4: st,depth={-p.y,-p.x},p.z
		case 5: st,depth={-p.y,p.x},-p.z
		}
		if depth<0.001 {continue}
		for a,i in st/depth {
			b.lo[i]=min(b.lo[i],a)
			b.hi[i]=max(b.hi[i],a)
		}
	}
}

clip_sky :: proc(box:^Sky_Bounds,points:[]Vec,stage:=0) {
	planes:=[6]Vec{{1,1,0},{1,-1,0},{0,-1,1},{0,1,1},{1,0,1},{-1,0,1}}
	// Only recurse at a split. A convex triangle gains at most one point
	// per plane. Keep id's larger limit for near-plane rounding.
	if len(points)>32 {return}
	for j in stage..<len(planes) {
		dist:[64]f32
		front,back:=false,false
		for v,i in points {
			d:=world.dot(v,planes[j])
			if d>0.1 {front=true}
			else if d< -0.1 {back=true}
			else {d=0}
			dist[i]=d
		}
		if !front || !back {continue}
		a,b:[64]Vec
		na,nb:=0,0
		for v,i in points {
			k:=i+1
			if k==len(points) do k=0
			d,e:=dist[i],dist[k]
			if d>=0 {a[na]=v;na+=1}
			if d<=0 {b[nb]=v;nb+=1}
			if d==0 || e==0 || (d>0)==(e>0) {continue}
			crossing:=v+(d/(d-e))*(points[k]-v)
			a[na],b[nb]=crossing,crossing
			na+=1
			nb+=1
		}
		clip_sky(box,a[:na],j+1)
		clip_sky(box,b[:nb],j+1)
		return
	}
	project_sky(box,points)
}

// R_CullSurface leaves a tolerance on both sides of a planar face.
cull_sky_face :: proc(s:^Scene,c:^Camera,n:int) -> bool {
	surf:=&s.w.surfaces[n]
	if surf.kind!=1 {return false}
	mode:=s.sky_materials[surf.shader].cull
	if mode==.Both {return false}
	d:=world.dot(c.eye,surf.axes[2])
	dist:=world.dot(s.vertices[s.faces[n].start].pos,surf.axes[2])
	return mode==.Front ? d<dist-8 : d>dist+8
}

bound_sky_face :: proc(s:^Scene,c:^Camera,n:int) {
	f:=&s.faces[n]
	surf:=&s.w.surfaces[n]
	first:=len(s.indices)
	indices:[]u32
	if f.grid!=nil {
		patch_indices(f.grid,0,c.eye,c.forward,&s.indices,s.settings.curve_error)
		indices=s.indices[first:]
	} else {
		indices=transmute([]u32)s.w.indices[surf.first_index:surf.first_index+surf.indices]
	}
	defer resize(&s.indices,first)
	for i:=0;i+2<len(indices);i+=3 {
		tri:[3]Vec
		for &p,k in tri do p=s.vertices[f.start+indices[i+k]].pos-c.eye
		clip_sky(&s.sky_bounds,tri[:])
	}
}
