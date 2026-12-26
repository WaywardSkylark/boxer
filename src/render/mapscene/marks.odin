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
}

chop :: proc(incoming:[]Vec,out:^[64]Vec,p:world.Plane) -> int {
	if len(incoming)>=62 {return 0}
	side:[64]int
	d:[64]f32
	front,back:=false,false
	for v,i in incoming {
		d[i]=world.dot(v,p.normal)-p.dist
		if d[i]>0.5 {front=true;side[i]=1}
		if d[i]< -0.5 {back=true;side[i]= -1}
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
		n=chop(scratch[k][:n],&scratch[1-k],p)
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
			if f.grid==nil {continue}
			m.surfaces+=1
			step:=f.grid.width
			for y in 0..<f.grid.height-1 {
				for x in 0..<step-1 {
					i:=y*step+x
					add_fragment(m,v[i].pos,v[i+step].pos,v[i+1].pos,-0.1)
					add_fragment(m,v[i+1].pos,v[i+step].pos,v[i+step+1].pos,-0.05)
				}
			}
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
