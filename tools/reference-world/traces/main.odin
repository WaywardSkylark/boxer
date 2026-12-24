// SPDX-License-Identifier: GPL-2.0-or-later
package main

import w "../../../src/world"
import engine "../../../src/core"
import files "../../../src/files"
import "core:os"
import "core:fmt"
import "core:mem"
import "core:strconv"

Out :: struct { data: [65536]byte, n: int }

flush :: proc(o: ^Out) {
	i:=0
	for i<o.n {
		n,err:=os.write(os.stdout,o.data[i:o.n])
		assert(err==nil && n>0)
		i+=n
	}
	o.n=0
}

put :: #force_inline proc(o: ^Out, s: string) {
	if o.n+len(s)>len(o.data) do flush(o)
	o.n+=copy(o.data[o.n:],s)
}

hex :: #force_inline proc(o: ^Out, x: u32, width:=8) {
	digits:="0123456789abcdef"
	if o.n+width>len(o.data) do flush(o)
	for i in 0..<width do o.data[o.n+i]=digits[(x>>uint((width-1-i)*4))&15]
	o.n+=width
}

decimal :: proc(o: ^Out,x:int) {
	buf:[24]byte
	i:=len(buf)
	n:=abs(x)
	for {
		i-=1
		buf[i]='0'+byte(n%10)
		n/=10
		if n==0 do break
	}
	if x<0 { i-=1; buf[i]='-' }
	put(o,string(buf[i:]))
}

coordinate :: proc(seed:^u32,low,high:f32)->f32 {
	seed^=seed^*1664525+1013904223
	return low+(high-low)*(f32(seed^>>8)*(1.0/16777216.0))
}

points :: proc(m:^w.World,o:^Out,seed:^u32,count:int) {
	fmt.printf("map\t0\t%08x %d %d %d\n",files.block_checksum(m.data),len(m.models),m.clusters,m.areas)
	put(o,"entities\t0\t")
	for i in 0..<len(m.entities) do hex(o,u32(m.entities[i]),2)
	put(o,"\n")
	for i in 0..<count {
		model:=i%2==1 ? (i/2)%len(m.models) : 0
		b:=w.model_bounds(m,model)
		p:w.Vec
		for &x,j in p do x=coordinate(seed,b[0][j],b[1][j])
		l:=w.point_leaf(m,p)
		put(o,"point\t"); decimal(o,i); put(o,"\t"); decimal(o,l)
		put(o," "); decimal(o,int(m.leaves[l].cluster))
		put(o," "); decimal(o,int(m.leaves[l].area))
		put(o," "); hex(o,u32(w.point_contents(m,p,model))); put(o,"\n")
		leaves:[8]i32
		n,last,_:=w.box_leafnums(m,{p-24,p+24},leaves[:])
		record(o,"leaves",i)
		decimal(o,last)
		for leaf in leaves[:n] { put(o," "); decimal(o,int(leaf)) }
		put(o,"\n")
	}
}

main :: proc() {
	if os.args[1]=="geometry" {
		tracker:mem.Tracking_Allocator
		mem.tracking_allocator_init(&tracker,context.allocator)
		defer mem.tracking_allocator_destroy(&tracker)
		context.allocator=mem.tracking_allocator(&tracker)
		run()
		assert(len(tracker.allocation_map)==0 && len(tracker.bad_free_array)==0)
	} else {
		run()
	}
}

run :: proc() {
	data,err:=os.read_entire_file(os.stdin,context.allocator)
	assert(err==nil)
	defer delete(data)
	m:w.World
	defer w.destroy(&m)
	e:engine.Errors
	if w.load(&m,data,&e)!=.None {
		fmt.eprintln(string(e.message[:e.length]))
		os.exit(1)
	}
	s,_:=strconv.parse_int(os.args[2],10)
	n,_:=strconv.parse_int(os.args[3],10)
	seed:=u32(s)
	o:Out
	switch os.args[1] {
	case "points": points(&m,&o,&seed,n)
	case "geometry": geometry(&m,&o)
	case "suite": suite(&m,&o,&seed,n)
	}
	flush(&o)
}

record :: proc(o:^Out,name:string,i:int) {
	put(o,name); put(o,"\t"); decimal(o,i); put(o,"\t")
}

vector :: proc(o:^Out,v:w.Vec) {
	for x in v { put(o," "); hex(o,transmute(u32)x) }
}

result :: proc(o:^Out,name:string,i:int,r:w.Trace) {
	record(o,name,i)
	hex(o,u32(r.allsolid)); put(o," "); hex(o,u32(r.startsolid))
	put(o," "); hex(o,transmute(u32)r.fraction)
	vector(o,r.endpos); vector(o,r.plane.normal)
	put(o," "); hex(o,transmute(u32)r.plane.dist)
	put(o," "); hex(o,u32(r.plane.kind))
	put(o," "); hex(o,u32(r.plane.signs))
	put(o," "); hex(o,u32(r.surface_flags))
	put(o," "); hex(o,u32(r.contents))
	put(o," "); hex(o,u32(r.entity))
	put(o,"\n")
}

geometry :: proc(m:^w.World,o:^Out) {
	for p,i in m.patches {
		if p==nil do continue
		record(o,"patch",i)
		decimal(o,len(p.planes)); put(o," "); decimal(o,len(p.facets))
		vector(o,p.bounds[0]); vector(o,p.bounds[1]); put(o,"\n")
		for q,j in p.planes {
			record(o,"plane",j)
			hex(o,transmute(u32)q.normal.x)
			put(o," "); hex(o,transmute(u32)q.normal.y)
			put(o," "); hex(o,transmute(u32)q.normal.z)
			put(o," "); hex(o,transmute(u32)q.dist); put(o,"\n")
		}
		for &f,j in p.facets {
			record(o,"facet",j); decimal(o,f.surface)
			for b,k in f.border[:f.n] { put(o," "); decimal(o,b*2+int(f.inward[k])) }
			put(o,"\n")
		}
	}
	for j:= -1; j<=m.clusters; j+=1 {
		record(o,"pvs",j)
		for x in w.cluster_pvs(m,j) do hex(o,u32(x),2)
		put(o,"\n")
	}
}

suite :: proc(m:^w.World,o:^Out,seed:^u32,count:int) {
	world:=w.model_bounds(m,0)
	size:=w.Bounds{{-15,-15,-24},{15,15,32}}
	temp:=w.Bounds{{-19,-19,-30},{19,19,40}}
	origin,angles:=w.Vec{31,-18,7},w.Vec{15,30,45}
	patches:=[dynamic]^w.Patch{}
	defer delete(patches)
	for p in m.patches {
		if p!=nil do append(&patches,p)
	}
	moving:=[3]string{"ray","box","capsule"}
	still:=[3]string{"fixed","fixedBox","fixedCapsule"}
	names:=[4]string{"boxBox","capBox","boxCap","capCap"}
	fixed:=[4]string{"bb","cb","bc","cc"}
	e:engine.Errors
	for i in 0..<count {
		a,b:w.Vec
		range_box:=world
		if len(patches)>0 && i%2==1 {
			range_box=patches[(i/2)%len(patches)].bounds
			range_box[0]-=48
			range_box[1]+=48
		}
		for j in 0..<3 {
			a[j]=coordinate(seed,range_box[0][j],range_box[1][j])
			b[j]=coordinate(seed,range_box[0][j],range_box[1][j])
		}
		for k in 0..<3 {
			h:=k==0 ? w.Bounds{} : size
			result(o,moving[k],i,w.trace(m,a,b,h,0,0x10001,k==2))
			result(o,still[k],i,w.trace(m,a,a,h,0,0x10001,k==2))
		}
		model:=len(m.models)>1 ? 1+i%(len(m.models)-1) : 0
		v:=w.model_bounds(m,model)
		for j in 0..<3 {
			a[j]=coordinate(seed,v[0][j]-48,v[1][j]+48)
			b[j]=coordinate(seed,v[0][j]-48,v[1][j]+48)
		}
		result(o,"inline",i,w.trace(m,a,b,size,model,-1,i%2==1))
		result(o,"turned",i,w.transformed_trace(m,a,b,size,model,-1,origin,angles,i%2==1))
		record(o,"local",i); hex(o,u32(w.transformed_contents(m,a,model,origin,angles))); put(o,"\n")
		for j in 0..<3 {
			a[j]=coordinate(seed,-80,80)
			b[j]=coordinate(seed,-80,80)
		}
		for k in 0..<4 {
			id:=w.temp_model(m,temp,k>=2)
			result(o,names[k],i,w.trace(m,a,b,size,id,-1,k%2==1))
			id=w.temp_model(m,temp,k>=2)
			result(o,fixed[k],i,w.trace(m,a,a,size,id,-1,k%2==1))
		}
		if m.areas>0 {
			x:=(i/4)%m.areas
			y:=(x+1)%m.areas
			status:=w.adjust_portal(m,x,y,i%4<2,&e)
			assert(status==.None)
			buf:[32]byte
			n:=w.write_area_bits(m,buf[:],x)
			ok,_:=w.areas_connected(m,x,y,&e)
			record(o,"area",i); decimal(o,int(ok)); put(o," ")
			for f in buf[:n] do hex(o,u32(f),2)
			put(o,"\n")
		}
	}
}
