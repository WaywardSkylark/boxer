// SPDX-License-Identifier: GPL-2.0-or-later
// Adapted from Quake III Arena. Copyright (C) 1999-2005 Id Software, Inc.
package world

import "core:math"

BOX :: 255
CAPSULE :: 254
BODY :: 0x2000000

// Temporary hulls share one slot, as in CM_TempBoxModel.
temp_model :: proc(w:^World,b:Bounds,capsule:bool)->int {
	w.temp=b
	if capsule do return CAPSULE
	w.box=Brush{bounds=b,sides=w.box_sides[:],contents=BODY}
	for &s,i in w.box_sides {
		a:=i/2
		s.plane=i32(len(w.planes)-6+i)
		p:=&w.planes[s.plane]
		if i%2==0 {
			p.normal[a]=1
			p.dist=b[1][a]
			p.kind=u8(a)
		} else {
			p.normal[a]= -1
			p.dist= -b[0][a]
			p.kind=u8(3+a)
			p.signs=1<<uint(a)
		}
	}
	return BOX
}

rotation :: proc(angles:Vec)->[3]Vec {
	s,c:Vec
	for v,i in angles {
		a:=f64(f32(f64(v)*(2*math.PI/360)))
		s[i],c[i]=f32(math.sin(a)),f32(math.cos(a))
	}
	sp,sy,sr:=s.x,s.y,s.z
	cp,cy,cr:=c.x,c.y,c.z
	return {{cp*cy,cp*sy,-sp},
	        {-(-sr*sp*cy-cr*(-sy)),-(-sr*sp*sy-cr*cy),-(-sr*cp)},
	        {cr*sp*cy-sr*(-sy),cr*sp*sy-sr*cy,cr*cp}}
}

rotate :: proc(m:[3]Vec,p:Vec)->Vec {
	return {dot(m[0],p),dot(m[1],p),dot(m[2],p)}
}

transformed_contents :: proc(w:^World,p:Vec,model:int,origin,angles:Vec)->i32 {
	a:=p-origin
	if model!=BOX && angles!=(Vec{}) {
		a=rotate(rotation(angles),a)
	}
	return point_contents(w,a,model)
}

transformed_trace :: proc(w:^World,start,end:Vec,b:Bounds,model:int,mask:i32,origin,angles:Vec,capsule:=false)->Trace {
	offset:=(b[0]+b[1])*0.5
	size:=Bounds{b[0]-offset,b[1]-offset}
	a,z:=start+offset-origin,end+offset-origin
	s:=sphere_for(size[1],capsule)
	m:[3]Vec
	turned:=model!=BOX && angles!=(Vec{})
	if turned {
		m=rotation(angles)
		a,z=rotate(m,a),rotate(m,z)
		s.offset=Vec{m[0].z,-m[1].z,m[2].z}*s.offset.z
	}
	r:=trace(w,a,z,size,model,mask,capsule,origin,&s)
	if turned && r.fraction!=1 {
		n:=r.plane.normal
		r.plane.normal=m[0]*n.x+m[1]*n.y+m[2]*n.z
	}
	r.endpos=start+(end-start)*r.fraction
	return r
}

norm2 :: proc(x:Vec)->f32 { return dot(x,x) }

normalize :: proc(x:^Vec)->f32 {
	d:=norm2(x^)
	if d==0 do return 0
	k:=1/f32(math.sqrt(f64(d)))
	x^*=k
	return d*k
}

segment_distance2 :: proc(p,a,b,dir:Vec)->f32 {
	q:=a+dir*dot(p-a,dir)
	for x,j in q {
		if x>max(a[j],b[j]) || x<min(a[j],b[j]) {
			return norm2(p-(abs(x-a[j])<abs(x-b[j]) ? a : b))
		}
	}
	return norm2(p-q)
}

root :: proc(d:f32)->f32 {
	bits:=u32(0x5f3759df)-((transmute(u32)d)>>1)
	y:=transmute(f32)bits
	for _ in 0..<2 do y*=1.5-(d*0.5*y*y)
	return d*y
}

// With positive height the quadratic is solved in XY and clipped in Z.
round_hit :: proc(t:^Work,center,start,end:Vec,r,h:f32) {
	a,b,o:=start,end,center
	if h>0 { a.z,b.z,o.z=0,0,0 }
	from:=a-o
	if (h==0 || (start.z<=center.z+h && start.z>=center.z-h)) && norm2(from)<r*r {
		t.r.fraction=0
		t.r.startsolid=true
		if norm2(b-o)<r*r do t.r.allsolid=true
		return
	}
	dir:=b-a
	length:=normalize(&dir)
	pad:=f64(r)+0.125
	if segment_distance2(o,a,b,dir)>=r*r && f64(norm2(b-o))>pad*pad do return
	k:=2*dot(dir,from)
	d:=k*k-4*(norm2(from)-(r+1)*(r+1))
	if d<=0 do return
	f:=(-k-root(d))*0.5
	f=f<0 ? 0 : f/length
	if !(f<t.r.fraction) do return
	q:=start+(end-start)*f
	if h>0 && (q.z>center.z+h || q.z<center.z-h) do return
	n:=q-center
	if h>0 do n.z=0
	t.r.fraction=f
	t.r.plane.normal=n*(1/(r+1))
	t.r.plane.dist=dot(t.r.plane.normal,t.origin+q)
	t.r.contents=BODY
}

capsule_trace :: proc(w:^World,t:^Work) {
	c:=(w.temp[0]+w.temp[1])*0.5
	s:=sphere_for(w.temp[1]-c,true)
	if !t.sphere.use {
		t.start-=c
		t.end-=c
		t.sphere=s
		temp_model(w,t.size,false)
		brush_trace(w,t,&w.box,true)
		return
	}
	r:=s.radius+t.sphere.radius
	top,base:=c+s.offset,c-s.offset
	u:=t.sphere.offset
	a,b:=t.start+u,t.start-u
	if t.still {
		if norm2(top-a)<r*r || norm2(top-b)<r*r || norm2(base-a)<r*r || norm2(base-b)<r*r {
			solid(t,0)
		}
		if (a.z>=top.z && a.z<=base.z) || (b.z>=top.z && b.z<=base.z) {
			a.z,top.z=0,0
			if norm2(a-top)<r*r do solid(t,0)
		}
		return
	}
	if !intersects(t.bounds,w.temp,1) do return
	h:=s.half+t.sphere.half-r
	if h>0 && (t.start.x!=t.end.x || t.start.y!=t.end.y) do round_hit(t,c,t.start,t.end,r,h)
	round_hit(t,top,b,t.end-u,r,0)
	round_hit(t,base,a,t.end+u,r,0)
}
