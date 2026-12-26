// SPDX-License-Identifier: GPL-2.0-or-later
package mapscene

import con "../../console"
import world "../../world"
import "../api"
import sh "../script"

LINES :: 0x800000

log_shader :: proc(s:^Scene,name:string) {
	if s.settings.print_shaders && s.log!=nil do con.say(s.log,"*SHADER* %s\n",name)
}

log_light :: proc(s:^Scene,l:api.Lighting) {
	if s.log!=nil do con.say(s.log,"amb:%d dir:%d\n",int(max(l.ambient.x,l.ambient.y,l.ambient.z)),int(max(l.directed.x,l.directed.y,l.directed.z)))
}

draw_sun :: proc(g:^Game,c:^Camera) {
	m:=material(g,g.sun_shader)
	if m==nil {return}
	s:=&g.scene
	n:=s.sun
	if n=={} do n=unit({0.45,0.3,0.9})
	right:=perpendicular(n)
	clear(&s.scratch)
	start,first:=len(s.indices),len(s.batches)
	stamp(s,n*512,right*51.2,cross(n,right)*51.2,-n,255)
	submit(g,c,m,nil,start)
	for &b in s.batches[first:] do b.sky=true
}

// Keep the overlay separate from the triangles used by portal and flare
// visibility. Never grow the frame's GPU buffers for debug geometry.
line :: proc(s:^Scene,a,b:Vec,color:[4]byte) {
	if len(s.lines)>=262144 {return}
	append(&s.lines,Draw_Vertex{a,{},color},Draw_Vertex{b,{},color})
}

mesh_lines :: proc(s:^Scene,first,count:int,e:^api.Entity) {
	v:=s.scratch[:]
	if s.settings.tris {
		for i:=first;i+2<first+count;i+=3 {
			for j in 0..<3 {
				a,b:=v[s.indices[i+j]].pos,v[s.indices[i+(j+1)%3]].pos
				if e!=nil {a,b=global_point(e,a),global_point(e,b)}
				line(s,a,b,255)
			}
		}
	}
	if s.settings.normals {
		for x in v {
			a,b:=x.pos,x.pos+x.normal*2
			if e!=nil {a,b=global_point(e,a),global_point(e,b)}
			line(s,a,b,{255,192,32,255})
		}
	}
}

// Clip the surface plane against the collision facet's border planes.
// The final border is the back of the surface itself.
patch_lines :: proc(s:^Scene,p:^world.Patch) {
	if p==nil {return}
	for &f in p.facets {
		q:=p.planes[f.surface]
		o:=q.normal*q.dist
		r:=perpendicular(q.normal)*131072
		u:=cross(q.normal,r)
		a,b:[32]Vec
		a[0],a[1],a[2],a[3]=o-r-u,o+r-u,o+r+u,o-r+u
		n:=4
		for i:=0;i<f.n-1 && n>2;i+=1 {
			h:=p.planes[f.border[i]]
			if f.inward[i] {h.normal= -h.normal;h.dist= -h.dist}
			k:=0
			for j in 0..<n {
				x,y:=a[j],a[(j+1)%n]
				dx,dy:=world.dot(x,h.normal)-h.dist,world.dot(y,h.normal)-h.dist
				if dx<=0 && k<len(b) {b[k]=x;k+=1}
				if (dx<0 && dy>0 || dx>0 && dy<0) && k<len(b) {b[k]=x+(y-x)*(dx/(dx-dy));k+=1}
			}
			a,n=b,k
		}
		if n>=3 do for j in 0..<n {line(s,a[j],a[(j+1)%n],{255,64,32,255})}
	}
}

draw_lines :: proc(s:^Scene) {
	n:=min(len(s.lines),cap(s.output)-len(s.output),cap(s.indices)-len(s.indices)) &~ 1
	if n<2 || len(s.batches)>=cap(s.batches) {return}
	base,start:=len(s.output),len(s.indices)
	append(&s.output,..s.lines[:n])
	for i in 0..<n do append(&s.indices,u32(i))
	append(&s.batches,Batch{picture=WHITE,first=u32(start),count=u32(n),base=i32(base),mode=mode(s,{LINES|sh.DEPTH_OFF,.Both,false})})
}
