// SPDX-License-Identifier: GPL-2.0-or-later
// Adapted from Quake III Arena tr_marks.c.
// Copyright (C) 1999-2005 Id Software, Inc.
package mapscene

import engine "../../core"
import world "../../world"
import "../api"
import md3 "../md3"

Mark :: struct {
	box:world.Bounds,
	dir:Vec,
	planes:[66]world.Plane,
	n:int,
	points:[]Vec,
	fragments:[]api.Fragment,
	used,count,surfaces:int,
	precise:bool,
}

chop :: proc(incoming:[]Vec,out:^[64]Vec,p:world.Plane,epsilon:f32=0.5) -> int {
	if len(incoming)>=62 {return 0}
	side:[64]int
	d:[64]f32
	front,back:=false,false
	for v,i in incoming {
		d[i]=world.dot(v,p.normal)-p.dist
		if d[i]>epsilon {front=true;side[i]=1}
		if d[i]< -epsilon {back=true;side[i]= -1}
	}
	if !front {return 0}
	if !back {return copy(out[:],incoming)}
	n:=0
	for v,i in incoming {
		j:=(i+1)%len(incoming)
		if side[i]>=0 {out[n]=v;n+=1}
		if side[i]*side[j]<0 {
			out[n]=v+(incoming[j]-v)*(d[i]/(d[i]-d[j]))
			n+=1
		}
	}
	return n
}

add_fragment :: proc(m:^Mark,a,b,c:Vec,threshold:f32=0) {
	if m.count>=len(m.fragments) {return}
	if threshold<0 && world.dot(md3.fast_unit(cross(a-b,c-b)),m.dir)>=threshold {return}
	scratch:[2][64]Vec
	scratch[0][0],scratch[0][1],scratch[0][2]=a,b,c
	n,k:=3,0
	for p in m.planes[:m.n] {
		n=chop(scratch[k][:n],&scratch[1-k],p,0.001 if m.precise else 0.5)
		if n==0 {return}
		k=1-k
	}
	if n>len(m.points)-m.used {return}
	for v in scratch[k][:n] {
		for x,i in v {
			if x<m.box[0][i]-0.5 || x>m.box[1][i]+0.5 {return}
		}
	}
	m.fragments[m.count]={i32(m.used),i32(n)}
	m.count+=1
	m.used+=copy(m.points[m.used:],scratch[k][:n])
}

mark_leaf :: proc(s:^Scene,m:^Mark,index:int) {
	w:=s.w
	l:=&w.leaves[index]
	for j in w.leaf_surfaces[l.first_surface:l.first_surface+l.surfaces] {
		if m.surfaces>=64 || m.count==len(m.fragments) {return}
		f:=&s.faces[j]
		if f.stamp==s.stamp || f.count==0 {continue}
		f.stamp=s.stamp
		surf:=&w.surfaces[j]
		shader:=w.shaders[surf.shader]
		if shader.flags&0x30!=0 || shader.contents&64!=0 {continue}
		v:=s.vertices[f.start:f.start+f.count]
		switch surf.kind {
		case 1:
			n:=surf.axes[2]
			if world.dot(n,m.dir)> -0.5 || world.box_side(m.box,world.plane_of(n,world.dot(n,v[0].pos)))!=3 {continue}
			m.surfaces+=1
			indices:=w.indices[surf.first_index:surf.first_index+surf.indices]
			for k:=0;k+2<len(indices);k+=3 {
				add_fragment(m,v[indices[k]].pos,v[indices[k+1]].pos,v[indices[k+2]].pos)
			}
		case 2:
			mark_grid(m,f,v)
		case 3:m.surfaces+=1 // r_marksOnTriangleMeshes defaults to zero
		}
	}
}

mark_nodes :: proc(s:^Scene,m:^Mark,id:i32) {
	if m.surfaces==64 || m.count==len(m.fragments) {return}
	if id<0 {mark_leaf(s,m,-1-int(id));return}
	n:=&s.w.nodes[id]
	side:=world.box_side(m.box,s.w.planes[n.plane])
	if side&1!=0 do mark_nodes(s,m,n.children[0])
	if side&2!=0 do mark_nodes(s,m,n.children[1])
}

mark_fragments :: proc(data:rawptr,polygon:[]Vec,projection:Vec,points:[]Vec,frags:[]api.Fragment) -> (int,engine.Kind) {
	s:=&game(data).scene
	if s.w==nil || len(s.w.leaves)==0 || len(polygon)<3 || len(frags)==0 {return 0,.None}
	m:=Mark{dir=unit(projection),points=points,fragments=frags,box={polygon[0],polygon[0]}}
	for v in polygon {
		for a in ([3]Vec{v,v+projection,v-m.dir*20}) {
			for x,k in a {
				m.box[0][k]=min(x,m.box[0][k])
				m.box[1][k]=max(x,m.box[1][k])
			}
		}
	}
	n:=min(len(polygon),64)
	for v,i in polygon[:n] {
		normal:=md3.fast_unit(cross(polygon[(i+1)%n]-v,v-(v+projection)))
		m.planes[i]=world.plane_of(normal,world.dot(normal,v))
	}
	m.planes[n]=world.plane_of(m.dir,world.dot(m.dir,polygon[0])-32)
	m.planes[n+1]=world.plane_of(-m.dir,world.dot(-m.dir,polygon[0])-20)
	m.n=n+2
	s.stamp+=1
	if len(s.w.nodes)==0 {mark_leaf(s,&m,0)} else {mark_nodes(s,&m,0)}
	return m.count,.None
}


mark_grid :: proc(m:^Mark,f:^Face,v:[]Vertex) {
	if f.grid==nil {return}
	m.surfaces+=1
	step:=f.grid.width
	for y in 0..<f.grid.height-1 {
		for x in 0..<step-1 {
			i:=y*step+x
			add_fragment(m,v[i].pos,v[i+step].pos,v[i+1].pos,-0.1)
			add_fragment(m,v[i+1].pos,v[i+step].pos,v[i+step+1].pos,-0.05)
		}
	}
}

// Consecutive triangles on the same mesh usually belong to one strip.
// Store the tree in drawing order. A miss skips both children and their
// triangles, without sorting the mesh or changing the order of fragments.
Mark_Box :: struct { box:world.Bounds, next,end:int }
MARK_RUN :: 3*16

bound_run :: proc(s:^Scene,v:[]Vertex,idx:[]i32,start,end:int)->world.Bounds {
	id:=len(s.mark_bounds)
	append(&s.mark_bounds,Mark_Box{})
	b:=world.Bounds{max(f32),min(f32)}
	if end-start<=MARK_RUN {
		for j in idx[start:end] {
			for x,k in v[j].pos {
				b[0][k]=min(b[0][k],x)
				b[1][k]=max(b[1][k],x)
			}
		}
	} else {
		mid:=start+(end-start)/6*3
		b=bound_run(s,v,idx,start,mid)
		c:=bound_run(s,v,idx,mid,end)
		for k in 0..<3 {
			b[0][k]=min(b[0][k],c[0][k])
			b[1][k]=max(b[1][k],c[1][k])
		}
	}
	s.mark_bounds[id]={b,len(s.mark_bounds),end}
	return b
}

bound_marks :: proc(s:^Scene) {
	for &f,i in s.faces {
		surf:=&s.w.surfaces[i]
		if surf.kind!=3 || f.count==0 || surf.indices<=MARK_RUN {continue}
		f.mark_first=len(s.mark_bounds)
		v:=s.vertices[f.start:f.start+f.count]
		idx:=s.w.indices[surf.first_index:surf.first_index+surf.indices]
		bound_run(s,v,idx,0,len(idx))
	}
}

disjoint :: #force_inline proc(a,b:world.Bounds)->bool {
	return a[1].x<b[0].x || a[0].x>b[1].x || a[1].y<b[0].y || a[0].y>b[1].y || a[1].z<b[0].z || a[0].z>b[1].z
}

// Interpolate at the clipped corners, so a change of triangle never changes
// the tint along its shared edge. Page-lit surfaces use the light grid instead.
mark_light :: proc(colors:[][4]byte,points:[]Vec,a,b,c:^Vertex) {
	ab,ac:=b.pos-a.pos,c.pos-a.pos
	n:=cross(ab,ac)
	area:=world.dot(n,n)
	if area<1e-12 {return}
	u,v:=cross(ac,n)/area,cross(n,ab)/area
	for point,j in points {
		x,y:=world.dot(point-a.pos,u),world.dot(point-a.pos,v)
		for k in 0..<3 {
			value:=(1-x-y)*f32(a.color[k])+x*f32(b.color[k])+y*f32(c.color[k])
			colors[j][k]=byte(clamp(value+0.5,0,255))
		}
	}
}

// A shallow projection, in model coordinates. Unlike the original mark query this
// includes triangle meshes. Reject distant triangles before setting up clip planes.
project_mark :: proc(data:rawptr,model:int,at,normal,right,up:Vec,radius:f32,out:[]api.Poly_Vertex) -> int {
	s:=&game(data).scene
	w:=s.w
	if w==nil || model<0 || model>=len(w.models) || radius<=0 || len(out)<3 {return 0}
	points:[256]Vec
	colors:[256][4]byte
	fallback:[4]byte = 255
	sampled:=false
	frags:[64]api.Fragment
	m:=Mark{dir= -normal,points=points[:],fragments=frags[:],precise=true,n=6}
	for axis,i in ([3]Vec{right,up,normal}) {
		extent:=radius if i<2 else f32(1)
		m.planes[2*i]=world.plane_of(axis,world.dot(axis,at)-extent)
		m.planes[2*i+1]=world.plane_of(-axis,world.dot(-axis,at)-extent)
	}
	for x,i in at {
		d:=radius*(abs(right[i])+abs(up[i]))+abs(normal[i])
		m.box[0][i],m.box[1][i]=x-d,x+d
	}
	b:=w.models[model]
	for j in b.first_surface..<b.first_surface+b.surfaces {
		f:=&s.faces[j]
		if f.count==0 || f.picture<0 {continue}
		if len(s.light_bounds)>0 && disjoint(m.box,s.light_bounds[j].box) {continue}
		surf:=&w.surfaces[j]
		shader:=&w.shaders[surf.shader]
		p:=&brush_shader(&s.groups[f.picture]).program
		// Sky, no impact, no marks, nodraw; lava, slime, water and fog.
		if (u32(shader.flags)|p.surface)&0xb4!=0 || (u32(shader.contents)|p.contents)&0x78!=0 ||
		   p.sort!=3 || p.sky || p.deform_count!=0 {continue}
		v:=s.vertices[f.start:f.start+f.count]
		grid:=surf.kind==2
		for stage in p.stages[:p.count] do if stage.tc==.Lightmap {grid=true}
		start:=m.used
		if surf.kind==2 {
			mark_grid(&m,f,v)
		} else {
			idx:=w.indices[surf.first_index:surf.first_index+surf.indices]
			bounded:=surf.kind==3 && len(idx)>MARK_RUN && len(s.mark_bounds)>0
			first,node:=0,f.mark_first
			for first<len(idx) {
				last:=len(idx)
				if bounded {
					run:=&s.mark_bounds[node]
					if disjoint(m.box,run.box) {
						first,node=run.end,run.next
						continue
					}
					node+=1
					if node<run.next {continue}
					last=run.end
				}
				triangles: for k:=first;k+2<last;k+=3 {
					a,b,c:=v[idx[k]].pos,v[idx[k+1]].pos,v[idx[k+2]].pos
					for i in 0..<3 {
						if max(a[i],b[i],c[i])<m.box[0][i] || min(a[i],b[i],c[i])>m.box[1][i] {continue triangles}
					}
					before:=m.used
					add_fragment(&m,a,b,c,-0.5)
					if !grid && m.used>before {
						mark_light(colors[before:m.used],points[before:m.used],&v[idx[k]],&v[idx[k+1]],&v[idx[k+2]])
					}
				}
				first=last
			}
		}
		if grid && m.used>start {
			if !sampled {
				if l,ok:=grid_light(s,at+normal); ok {
					light:=l.ambient+l.directed*max(f32(0),world.dot(normal,l.direction))
					for x,i in light do fallback[i]=byte(clamp(x+0.5,0,255))
				}
				sampled=true
			}
			for &color in colors[start:m.used] do color=fallback
		}
	}
	n:=0
	for frag in frags[:m.count] {
		v:=points[frag.first_point:][:frag.num_points]
		for i in 2..<len(v) {
			if n+3>len(out) {return n}
			for k in ([3]int{0,i-1,i}) {
				a:=v[k]
				d:=(a-at)/(2*radius)
				tint:=colors[int(frag.first_point)+k]
				tint.a=255
				out[n]={a,{0.5+world.dot(d,right),0.5-world.dot(d,up)},tint}
				n+=1
			}
		}
	}
	return n
}
