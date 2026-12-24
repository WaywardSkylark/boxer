// SPDX-License-Identifier: GPL-2.0-or-later
// Adapted from Quake III Arena. Copyright (C) 1999-2005 Id Software, Inc.
package world

// Only the initial four edges clip the winding. A bevel tests a copy.
Winding :: struct { v:[64]Vec, n:int }

base_winding :: proc(p:Plane)->Winding {
	n:=p.normal
	axis:=0
	for x,i in n {
		if abs(x)>abs(n[axis]) do axis=i
	}
	up:Vec
	up[axis==2 ? 0 : 2]=1
	up-=n*dot(up,n)
	normalize(&up)
	o:=n*p.dist
	right:=cross(up,n)*65535
	up*=65535
	w:Winding
	w.n=4
	w.v[0],w.v[1],w.v[2],w.v[3]=o-right+up,o+right+up,o+right-up,o-right-up
	return w
}

chop :: proc(w:^Winding,p:Plane,inward:bool)->bool {
	n,d:=p.normal,p.dist
	if !inward { n= -n; d= -d }
	dist:[64]f32
	side:[64]int
	front,back:=false,false
	for v,i in w.v[:w.n] {
		x:=dot(n,v)-d
		dist[i]=x
		if x>0.1 { front=true; side[i]=1 }
		if x< -0.1 { back=true; side[i]= -1 }
	}
	if !front do return false
	if !back do return true
	out:Winding
	for a,i in w.v[:w.n] {
		j:=(i+1)%w.n
		if side[i]>=0 {
			if out.n==len(out.v) do return false
			out.v[out.n]=a
			out.n+=1
		}
		if side[i]*side[j]!= -1 do continue
		f:=dist[i]/(dist[i]-dist[j])
		v:=a+(w.v[j]-a)*f
		for x,k in n {
			if x==1 do v[k]=d
			if x== -1 do v[k]= -d
		}
		if out.n==len(out.v) do return false
		out.v[out.n]=v
		out.n+=1
	}
	w^=out
	return true
}

matches :: proc(a,b:Plane)->bool {
	if abs(f64(a.dist-b.dist))>=0.02 do return false
	for d in a.normal-b.normal {
		if abs(f64(d))>=0.0001 do return false
	}
	return true
}

bevel :: proc(g:^Grid,f:^Facet,p:Plane,w:^Winding=nil) {
	if f.n==len(f.border) do return
	inv:=Plane{normal= -p.normal,dist= -p.dist}
	s:=g.planes[f.surface]
	if matches(s,p) || matches(s,inv) do return
	for b in f.border[:f.n] {
		q:=g.planes[b]
		if matches(q,p) || matches(q,inv) do return
	}
	idx:= -1
	flip:=false
	for q,k in g.planes[:g.np] {
		if matches(q,p) { idx=k; break }
		if matches(q,inv) { idx=k; flip=true; break }
	}
	if idx<0 do idx=add_plane(g,p)
	if idx<0 do return
	if w!=nil {
		check:=w^
		if !chop(&check,g.planes[idx],flip) do return
	}
	f.border[f.n],f.inward[f.n]=idx,flip
	f.n+=1
}

facet :: proc(g:^Grid,surface:int,points:[]Vec,borders:[]int) {
	if g.nf>=len(g.facets) { g.failed=true; return }
	if surface<0 do return
	f:=&g.facets[g.nf]
	f.surface,f.n=surface,len(borders)
	w:=base_winding(g.planes[surface])
	for b,i in borders {
		if b<0 do return
		p:=g.planes[b]
		front,back:=false,false
		for v in points {
			d:=f64(dot(v,p.normal)-p.dist)
			if d>0.1 do front=true
			if d< -0.1 do back=true
		}
		if !front && !back do return
		f.border[i],f.inward[i]=b,front && !back
		if !chop(&w,p,f.inward[i]) do return
	}
	b:=Bounds{{65535,65535,65535},{-65535,-65535,-65535}}
	for v in w.v[:w.n] do extend(&b,v)
	for i in 0..<3 {
		if b[1][i]-b[0][i]>65535 || b[0][i]>=65535 || b[1][i]<= -65535 do return
	}
	for i in 0..<3 {
		for j in 0..<2 {
			n:Vec
			n[i]=f32(2*j-1)
			bevel(g,f,plane_of(n,b[j][i]*n[i]))
		}
	}
	for a,i in w.v[:w.n] {
		v:=a-w.v[(i+1)%w.n]
		if normalize(&v)<0.5 do continue
		axial:=false
		for x in v {
			if abs(f64(abs(x)-1))<0.0001 do axial=true
		}
		if axial do continue
		for j in 0..<6 {
			u:Vec
			u[j/2]=f32(2*(j%2)-1)
			n:=cross(v,u)
			if normalize(&n)<0.5 do continue
			d:=dot(a,n)
			support:=true
			for x in w.v[:w.n] {
				if f64(dot(x,n)-d)>0.1 { support=false; break }
			}
			if support do bevel(g,f,plane_of(n,d),&w)
		}
	}
	if f.n<len(f.border) {
		f.border[f.n],f.inward[f.n]=surface,true
		f.n+=1
	}
	g.nf+=1
}
