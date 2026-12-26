// SPDX-License-Identifier: GPL-2.0-or-later
// Adapted from Quake III Arena. Copyright (C) 1999-2005 Id Software, Inc.
package world

Intersections :: struct {
	front:[4096]bool,
	at:[4096]f32,
}

point_patch :: proc(t:^Work,p:^Patch,s:^Intersections) {
	for q,i in p.planes {
		d:=dot(t.offsets[q.signs],q.normal)
		a,b:=dot(t.start,q.normal)-q.dist+d,dot(t.end,q.normal)-q.dist+d
		s.front[i]=a>0
		s.at[i]=a==b ? 99999 : a/(a-b)
		if s.at[i]<=0 do s.at[i]=99999
	}
	for &f in p.facets {
		x:=s.at[f.surface]
		if !s.front[f.surface] || x>t.r.fraction do continue
		ok:=true
		for k,j in f.border[:f.n] {
			if s.front[k]!=f.inward[j] ? s.at[k]>x : s.at[k]<x { ok=false; break }
		}
		if !ok do continue
		q:=p.planes[f.surface]
		d:=dot(t.offsets[q.signs],q.normal)
		a,b:=dot(t.start,q.normal)-q.dist+d,dot(t.end,q.normal)-q.dist+d
		t.r.fraction=max(f32((f64(a)-0.125)/f64(a-b)),0)
		t.r.plane.normal,t.r.plane.dist=q.normal,q.dist
	}
}

clip_facet :: proc(t:^Work,p:^Patch,f:^Facet) {
	c:=Clip{-1,1,-2}
	best:Plane
	for i:= -1; i<f.n; i+=1 {
		q:=p.planes[i<0 ? f.surface : f.border[i]]
		if i>=0 && f.inward[i] {
			q.normal= -q.normal
			q.dist= -q.dist
		}
		a,b:=t.start,t.end
		if t.sphere.use {
			q.dist+=t.sphere.radius
			u:=t.sphere.offset
			if dot(q.normal,u)>0 { a-=u; b-=u } else { a+=u; b+=u }
		} else {
			d:=dot(t.offsets[q.signs],q.normal)
			q.dist+=i<0 ? -d : abs(d)
		}
		x:=dot(a,q.normal)-q.dist
		if t.still {
			if x>0 do return
		} else {
			if !clip_side(&c,x,dot(b,q.normal)-q.dist,i) do return
			if c.lead==i do best=q
		}
	}
	if t.still {
		solid(t,p.contents)
	} else if c.lead!=f.n-1 && c.enter<c.leave && c.enter>=0 && c.enter<t.r.fraction {
		t.r.fraction=c.enter
		t.r.plane.normal,t.r.plane.dist=best.normal,best.dist
	}
}

patch_trace :: proc(w:^World,t:^Work,p:^Patch) {
    if w.count do w.counters.patches+=1
	if !t.still && !intersects(t.bounds,p.bounds,0.125) do return
	before:=t.r.fraction
	if t.point {
		if !w.no_point_curves do point_patch(t,p,w.scratch)
	} else {
		for &f in p.facets {
			clip_facet(t,p,&f)
			if t.r.allsolid do return
		}
	}
	if t.r.fraction<before {
		if w.debug.watch do w.debug.hit=p
		t.r.surface_flags,t.r.contents=p.flags,p.contents
	}
}
