// SPDX-License-Identifier: GPL-2.0-or-later
// Adapted from Quake III Arena tr_bsp.c and tr_curve.c.
// Copyright (C) 1999-2005 Id Software, Inc.
package mapscene

import "core:math"
import world "../../world"

Mesh_Edge :: struct { first,step,n:int, merged:bool }
Seam :: struct {
	grid:^Patch,
	points:[]Vertex,
	owned,done,fixed:bool,
	edge:[4]Mesh_Edge,
	next:int,
}

near_point :: proc(a,b:Vec) -> bool {
	d:=a-b
	return abs(d.x)<=0.1 && abs(d.y)<=0.1 && abs(d.z)<=0.1
}

edges :: proc(m:^Seam) {
	w,h:=m.grid.width,m.grid.height
	m.edge={{0,1,w,false},{w*(h-1),1,w,false},{0,w,h,false},{w-1,w,h,false}}
	for &e in m.edge {
		for i in 1..<e.n-1 {
			for j in i+1..<e.n-1 {
				if near_point(m.points[e.first+i*e.step].pos,m.points[e.first+j*e.step].pos) {
					e.merged=true
					break
				}
			}
			if e.merged {break}
		}
	}
}

insert_line :: proc(m:^Seam,edge,index:int,pos:Vec,err:f32) {
	p:=m.grid
	axis:=edge/2
	old:=p.width
	if axis==0 {p.width+=1} else {p.height+=1}
	w,h:=p.width,p.height
	dst:=make([]Vertex,w*h)
	for y in 0..<h {
		for x in 0..<w {
			k:=y*old+x
			along:=axis==0 ? x : y
			step:=axis==0 ? 1 : old
			if along==index {
				dst[y*w+x]=mid(m.points[k-step],m.points[k])
				across:=axis==0 ? y : x
				if across==(edge%2)*(axis==0 ? h-1 : w-1) do dst[y*w+x].pos=pos
			} else {
				dst[y*w+x]=m.points[along>index ? k-step : k]
			}
		}
	}
	for i:=m.edge[edge].n;i>index;i-=1 do p.errors[axis][i]=p.errors[axis][i-1]
	p.errors[axis][index]=err
	if m.owned do delete(m.points)
	m.points,m.owned,m.done=dst,true,false
	edges(m)
}

// Align one missing midpoint at a time. Try both directions, since the
// transpose in subdivision can reverse the order of a neighboring rim.
stitch_pair :: proc(a,b:^Seam) -> bool {
	for reverse in 0..<2 {
		for e,side in a.edge {
			if e.merged {continue}
			for k:=0;k+2<e.n;k+=2 {
				j:=reverse==0 ? k : e.n-1-k
				step:=1-2*reverse
				v:=a.points[e.first+j*e.step].pos
				u:=a.points[e.first+(j+2*step)*e.step].pos
				for f,target in b.edge {
					if f.n>=LIMIT {continue}
					for l in 0..<f.n-1 {
						p,q:=b.points[f.first+l*f.step].pos,b.points[f.first+(l+1)*f.step].pos
						if !near_point(v,p) || !near_point(u,q) {continue}
						d:=p-q
						if abs(d.x)<0.01 && abs(d.y)<0.01 && abs(d.z)<0.01 {continue}
						id:=j+step
						insert_line(b,target,l+1,a.points[e.first+id*e.step].pos,a.grid.errors[side/2][id])
						return true
					}
				}
			}
		}
	}
	return false
}

share_errors :: proc(a,b:^Seam) -> (touch:bool) {
	for e,side in a.edge {
		if e.merged {continue}
		for k in 1..<e.n-1 {
			point:=a.points[e.first+k*e.step].pos
			for f,target in b.edge {
				if f.merged {continue}
				for j in 1..<f.n-1 {
					if near_point(point,b.points[f.first+j*f.step].pos) {
						b.grid.errors[target/2][j]=a.grid.errors[side/2][k]
						touch=true
					}
				}
			}
		}
	}
	return
}

// Restore normals from the final, possibly wrapped, network of vertices.
mesh_normals :: proc(m:^Seam) {
	w,h:=m.grid.width,m.grid.height
	wrap_x,wrap_y:=true,true
	for y in 0..<h {
		d:=m.points[y*w].pos-m.points[y*w+w-1].pos
		if world.dot(d,d)>1 do wrap_x=false
	}
	for x in 0..<w {
		d:=m.points[x].pos-m.points[x+(h-1)*w].pos
		if world.dot(d,d)>1 do wrap_y=false
	}
	dirs:=[8][2]int{{0,1},{1,1},{1,0},{1,-1},{0,-1},{-1,-1},{-1,0},{-1,1}}
	for &v,i in m.points {
		around:[8]Vec
		for d,j in dirs {
			for r in 1..=3 {
				x,y:=i%w+d.x*r,i/w+d.y*r
				if wrap_x {if x<0 {x+=w-1} else if x>=w {x-=w-1}}
				if wrap_y {if y<0 {y+=h-1} else if y>=h {y-=h-1}}
				if x<0 || y<0 || x>=w || y>=h {break}
				a:=m.points[y*w+x].pos-v.pos
				if n:=math.sqrt(world.dot(a,a));n>=0.001 {around[j]=a*(1/n);break}
			}
		}
		sum:Vec
		for a,j in around {
			b:=cross(around[(j+1)%8],a)
			if n:=math.sqrt(world.dot(b,b));n>=0.001 do sum+=b*(1/n)
		}
		v.normal=unit(sum)
	}
}

// Preserve BSP order within each exact LOD group. Only patches that
// grow require private vertex storage. Repack once after all insertions.
stitch :: proc(s:^Scene) -> bool {
	items:=make([]Seam,len(s.faces))
	defer delete(items)
	defer {for &m in items do if m.owned {delete(m.points)}}
	heads:=make(map[[4]f32]int)
	defer delete(heads)
	for i:=len(s.faces)-1;i>=0;i-=1 {
		f:=&s.faces[i]
		p:=f.grid
		if p==nil {continue}
		key:=[4]f32{p.origin.x,p.origin.y,p.origin.z,p.radius}
		items[i]={grid=p,points=s.vertices[f.start:f.start+f.count],next=heads[key]-1}
		heads[key]=i+1
		edges(&items[i])
	}
	total:=len(s.vertices)
	stack:=make([dynamic][2]int)
	defer delete(stack)
	for _,head in heads {
		for {
			changed:=false
			for i:=head-1;i>=0;i=items[i].next {
				a:=&items[i]
				if a.done {continue}
				a.done=true
				for j:=head-1;j>=0;j=items[j].next {
					b:=&items[j]
					for stitch_pair(a,b) {
						f:=&s.faces[j]
						add:=len(b.points)-int(f.count)
						total+=add
						if f.picture!=SKY_FACE {
							program:=&s.groups[f.picture]
							s.max_vertices+=add*(program.program.count+int(program.fog_mode>=0))
						}
						s.max_indices+=6*(add-1)
						if total>2_000_000 || s.max_vertices>4_000_000 || s.max_indices>12_000_000 {return false}
						f.count=u32(len(b.points))
						s.stitches+=1
						changed=true
					}
				}
			}
			if !changed {break}
		}
		// Depth first, with explicit continuations for long chains.
		for i:=head-1;i>=0;i=items[i].next {
			if items[i].fixed {continue}
			items[i].fixed=true
			append(&stack,[2]int{i,items[i].next})
			for len(stack)>0 {
				state:=pop(&stack)
				for j:=state.y;j>=0;j=items[j].next {
					if items[j].fixed || !share_errors(&items[state.x],&items[j]) {continue}
					items[j].fixed=true
					append(&stack,[2]int{state.x,items[j].next},[2]int{j,items[i].next})
					break
				}
			}
		}
	}
	if total>len(s.vertices) {
		// While stitching, only count changed. Copy faces in their original
		// order, retaining sky vertices at the beginning of the buffer.
		out:=make([dynamic]Vertex,0,total)
		if s.has_sky do append(&out,..s.vertices[:OUTER_VERTICES])
		for &f,i in s.faces {
			if f.count==0 {continue}
			pos:=len(out)
			if items[i].owned {append(&out,..items[i].points)}
			else {append(&out,..s.vertices[f.start:f.start+f.count])}
			f.start=u32(pos)
		}
		delete(s.vertices)
		s.vertices=out
	}
	for &m,i in items {
		if m.grid==nil {continue}
		f:=&s.faces[i]
		tmp:=Seam{grid=m.grid,points=s.vertices[f.start:f.start+f.count]}
		mesh_normals(&tmp)
	}
	return true
}
