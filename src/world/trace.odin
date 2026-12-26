// SPDX-License-Identifier: GPL-2.0-or-later
// Adapted from Quake III Arena. Copyright (C) 1999-2005 Id Software, Inc.
package world

Trace :: struct {
	allsolid,startsolid:bool,
	fraction:f32,
	endpos:Vec,
	plane:Plane,
	surface_flags,contents,entity:i32,
}

Sphere :: struct { use:bool, radius,half:f32, offset:Vec }
Work :: struct {
	start,end,origin:Vec,
	size,bounds:Bounds,
	offsets:[8]Vec,
	sphere:Sphere,
	mask:i32,
	point,still:bool,
	visited:int,
	r:Trace,
}

intersects :: proc(a,b:Bounds,epsilon:f64)->bool {
	for i in 0..<3 {
		if f64(a[1][i])<f64(b[0][i])-epsilon || f64(a[0][i])>f64(b[1][i])+epsilon do return false
	}
	return true
}

solid :: proc(t:^Work, contents:i32) {
	t.r.startsolid=true
	t.r.allsolid=true
	t.r.fraction=0
	t.r.contents=contents
}

// SURFACE_CLIP_EPSILON in the original is a double. Round only after division.
Clip :: struct { enter,leave:f32, lead:int }
clip_side :: proc(c:^Clip,a,b:f32,i:int)->bool {
	if a>0 && (b>=0.125 || b>=a) do return false
	if a<=0 && b<=0 do return true
	if a>b {
		f:=max(f32((f64(a)-0.125)/f64(a-b)),0)
		if f>c.enter { c.enter=f; c.lead=i }
	} else {
		c.leave=min(c.leave,f32((f64(a)+0.125)/f64(a-b)))
	}
	return true
}

brush_trace :: proc(w:^World,t:^Work,br:^Brush,box:=false) {
    if w.count do w.counters.brushes+=1
	if br.contents&t.mask==0 || !intersects(t.bounds,br.bounds,t.still ? 0 : 0.125) do return
	c:=Clip{-1,1,-1}
	outside,escape:=false,false
	for side,i in br.sides {
		if t.still && i<6 do continue
		p:=w.planes[side.plane]
		a,b:=t.start,t.end
		d:=p.dist
		if t.sphere.use {
			d+=t.sphere.radius
			u:=t.sphere.offset
			if dot(p.normal,u)>0 { a-=u; b-=u } else { a+=u; b+=u }
		} else {
			d-=dot(t.offsets[p.signs],p.normal)
		}
		x,y:=dot(a,p.normal)-d,dot(b,p.normal)-d
		outside=outside || x>0
		escape=escape || y>0
		if !clip_side(&c,x,y,i) do return
	}
	if !outside {
		t.r.startsolid=true
		if !escape do solid(t,br.contents)
	} else if c.enter<c.leave && c.lead>=0 && c.enter<t.r.fraction {
		s:=br.sides[c.lead]
		t.r.fraction=c.enter
		t.r.plane=w.planes[s.plane]
		t.r.surface_flags=box ? 0 : w.shaders[s.shader].flags
		t.r.contents=br.contents
	}
}

visit :: proc(w:^World,t:^Work,l:Leaf,inline_model:=false) {
	for i in l.first_brush..<l.first_brush+l.brushes {
		br:=&w.brushes[inline_model ? i : w.leaf_brushes[i]]
		if br.stamp==w.stamp do continue
		br.stamp=w.stamp
		brush_trace(w,t,br)
		if t.r.fraction==0 do return
	}
	if w.no_curves do return
	for i in l.first_surface..<l.first_surface+l.surfaces {
		p:=w.patches[inline_model ? i : w.leaf_surfaces[i]]
		if p==nil || p.stamp==w.stamp do continue
		p.stamp=w.stamp
		if p.contents&t.mask!=0 do patch_trace(w,t,p)
		if t.r.fraction==0 do return
	}
}

box_side :: proc(b:Bounds,p:Plane)->int {
	if p.kind<3 {
		if p.dist<=b[0][p.kind] do return 1
		if p.dist>=b[1][p.kind] do return 2
		return 3
	}
	d:[2]f32
	for x,i in p.normal {
		k:=(p.signs>>uint(i))&1
		d[k]+=x*b[1][i]
		d[k~1]+=x*b[0][i]
	}
	return int(d[0]>=p.dist)+2*int(d[1]<p.dist)
}

position :: proc(w:^World,t:^Work,n:i32,b:Bounds) {
	if t.visited>=1024 || t.r.allsolid do return
	if n<0 {
		t.visited+=1
		visit(w,t,w.leaves[-1-n])
		return
	}
	node:=w.nodes[n]
	s:=box_side(b,w.planes[node.plane])
	if s&1!=0 do position(w,t,node.children[0],b)
	if s&2!=0 do position(w,t,node.children[1],b)
}

sweep :: proc(w:^World,t:^Work,n:i32,lo,hi:f32,a,b:Vec) {
	if t.r.fraction<=lo do return
	if n<0 { visit(w,t,w.leaves[-1-n]); return }
	node:=w.nodes[n]
	p:=w.planes[node.plane]
	x,y:=distance(p,a),distance(p,b)
	r:f32=0
	if !t.point do r=p.kind<3 ? t.size[1][p.kind] : 2048
	if x>=r+1 && y>=r+1 { sweep(w,t,node.children[0],lo,hi,a,b); return }
	if x< -r-1 && y< -r-1 { sweep(w,t,node.children[1],lo,hi,a,b); return }
	near,far:f32=1,0
	side:=0
	if x!=y {
		inv:=f64(f32(1/f64(x-y)))
		if x<y {
			side=1
			far=f32((f64(x+r)+0.125)*inv)
			near=f32((f64(x-r)+0.125)*inv)
		} else {
			far=f32((f64(x-r)-0.125)*inv)
			near=f32((f64(x+r)+0.125)*inv)
		}
	}
	near,far=clamp(near,0,1),clamp(far,0,1)
	sweep(w,t,node.children[side],lo,lo+(hi-lo)*near,a,a+(b-a)*near)
	sweep(w,t,node.children[1-side],lo+(hi-lo)*far,hi,a+(b-a)*far,b)
}

sphere_for :: proc(v:Vec,use:bool)->Sphere {
	r:=min(v.x,v.z)
	return {use,r,v.z,{0,0,v.z-r}}
}

// Query stamps and temporary hulls are per world. Serialize queries on one instance.
trace :: proc(w:^World,start,end:Vec,size:Bounds,model:int,mask:i32,capsule:=false,origin:=Vec{},sphere:^Sphere=nil)->Trace {
    if w.count do w.counters.traces+=1
	t:Work
	t.r.fraction=1
	if len(w.nodes)==0 do return t.r
	w.stamp+=1
	offset:=(size[0]+size[1])*0.5
	t.size={size[0]-offset,size[1]-offset}
	t.start,t.end=start+offset,end+offset
	t.origin,t.mask=origin,mask
	t.still=start==end
	t.point=!t.still && t.size[0]==(Vec{})
	t.sphere=sphere_for(t.size[1],capsule)
	if sphere!=nil do t.sphere=sphere^
	for &v,i in t.offsets {
		for &x,j in v do x=t.size[(i>>uint(j))&1][j]
	}
	for i in 0..<3 {
		a,b:=min(t.start[i],t.end[i]),max(t.start[i],t.end[i])
		if t.sphere.use {
			u,r:=abs(f64(t.sphere.offset[i])),f64(t.sphere.radius)
			t.bounds[0][i]=f32(f64(a)-u-r)
			t.bounds[1][i]=f32(f64(b)+u+r)
		} else {
			t.bounds[0][i]=a+t.size[0][i]
			t.bounds[1][i]=b+t.size[1][i]
		}
	}
	if model==0 {
		if t.still {
			position(w,&t,0,{t.start+t.size[0]-1,t.start+t.size[1]+1})
		} else {
			sweep(w,&t,0,0,1,t.start,t.end)
		}
	} else if model==BOX {
		brush_trace(w,&t,&w.box,true)
	} else if model==CAPSULE {
		capsule_trace(w,&t)
	} else if model>0 && model<len(w.models) {
		m:=w.models[model]
		visit(w,&t,{first_brush=m.first_brush,brushes=m.brushes,first_surface=m.first_surface,surfaces=m.surfaces},true)
	}
	t.r.endpos=t.r.fraction==1 ? end : start+(end-start)*t.r.fraction
	return t.r
}
