// SPDX-License-Identifier: GPL-2.0-or-later
// Adapted from Quake III Arena qfiles.h and tr_model.c.
// Copyright (C) 1999-2005 Id Software, Inc.
package md3

import "core:strings"
import engine "../../core"
import world "../../world"
import "../api"

Vec :: api.Vec
Header :: struct {
	magic:[4]byte,
	version:i32,
	name:[64]byte,
	flags,frames,tags,surfaces,skins:i32,
	frame_at,tag_at,surface_at,end:i32,
}
Frame :: struct { bounds:api.Bounds, origin:Vec, radius:f32, name:[16]byte }
Tag :: struct { name:[64]byte, pose:api.Orientation }
Surface_Header :: struct {
	magic:[4]byte,
	name:[64]byte,
	flags,frames,shaders,vertices,triangles:i32,
	index_at,shader_at,uv_at,point_at,end:i32,
}
Shader :: struct { name:[64]byte, index:i32 }
Point :: struct { xyz:[3]i16, normal:u16 }
UV :: [2]f32
#assert(ODIN_ENDIAN==.Little && size_of(Header)==108 && size_of(Frame)==56)
#assert(size_of(Tag)==112 && size_of(Surface_Header)==108 && size_of(Point)==8)

Surface :: struct {
	name:string,
	shaders:[]Shader,
	indices:[]i32,
	uv:[]UV,
	points:[]Point,
}
Model :: struct {
	data:[]byte,
	frames:[]Frame,
	tags:[]Tag,
	tag_count:int,
	surfaces:[]Surface,
}

destroy :: proc(m:^Model) {
	for &s in m.surfaces do delete(s.name)
	delete(m.surfaces)
	delete(m.data)
	m^={}
}

Range :: struct { lo,hi:int }
Regions :: struct { limit:int, spans:[4]Range, used:int }

// Bound the count by division before multiplying. Unordered lumps are
// allowed, but no nonempty range can overlap the header or another lump.
region :: proc(r:^Regions,data:[]byte,off:i32,count:int,$T:typeid) -> ([]T,bool) {
	a:=int(off)
	if count<0 || a<0 || a>r.limit || count>(r.limit-a)/size_of(T) {return nil,false}
	if count==0 {return nil,true}
	if a<108 || a%align_of(T)!=0 || r.used>=len(r.spans) {return nil,false}
	b:=a+count*size_of(T)
	for p in r.spans[:r.used] {
		if a<p.hi && p.lo<b {return nil,false}
	}
	r.spans[r.used]={a,b}
	r.used+=1
	return (cast([^]T)raw_data(data[a:b]))[:count],true
}

finite :: proc(v:f32) -> bool {return abs(v)<=1e20}
valid_vec :: proc(v:Vec) -> bool {return finite(v.x) && finite(v.y) && finite(v.z)}

decode :: proc(m:^Model,bytes:[]byte) -> string {
	if len(bytes)<size_of(Header) || len(bytes)>64*1024*1024 {return "MD3 length"}
	m.data=make([]byte,len(bytes))
	copy(m.data,bytes)
	h:=cast(^Header)raw_data(m.data)
	if string(h.magic[:])!="IDP3" || h.version!=15 || h.end<108 || int(h.end)>len(bytes) {return "MD3 header"}
	if h.frames<1 || h.frames>1024 || h.tags<0 || h.tags>16 || h.surfaces<0 || h.surfaces>1024 ||
	   h.skins<0 || h.skins>256 {return "MD3 counts"}
	r:=Regions{limit=int(h.end)}
	ok:bool
	m.frames,ok=region(&r,m.data,h.frame_at,int(h.frames),Frame)
	if !ok {return "MD3 frames"}
	for &f in m.frames {
		if !valid_vec(f.bounds[0]) || !valid_vec(f.bounds[1]) || !valid_vec(f.origin) ||
		   !finite(f.radius) || f.radius<0 {return "Invalid MD3 frame"}
	}
	m.tag_count=int(h.tags)
	m.tags,ok=region(&r,m.data,h.tag_at,int(h.tags)*int(h.frames),Tag)
	if !ok {return "MD3 tags"}
	for &tag in m.tags {
		_,terminated:=world.name(tag.name[:])
		if !terminated || !valid_vec(tag.pose.origin) {return "Invalid MD3 tag"}
		for axis in tag.pose.axis {
			if !valid_vec(axis) {return "Invalid MD3 tag axis"}
		}
	}
	if h.surface_at<108 || h.surface_at>h.end || h.surface_at%4!=0 {return "MD3 surface offset"}
	data,valid:=region(&r,m.data,h.surface_at,int(h.end-h.surface_at),byte)
	if !valid {return "MD3 surface overlap"}
	m.surfaces=make([]Surface,int(h.surfaces))
	for &s in m.surfaces {
		if len(data)<108 {return "Missing MD3 surface"}
		v:=cast(^Surface_Header)raw_data(data)
		if string(v.magic[:])!="IDP3" || v.frames!=h.frames || v.end<108 || int(v.end)>len(data) || v.end%4!=0 {
			return "Invalid MD3 surface header"
		}
		if v.vertices<0 || v.vertices>4096 || v.triangles<0 || v.triangles>8192 || v.shaders<0 || v.shaders>256 {
			return "MD3 surface counts"
		}
		name,terminated:=world.name(v.name[:])
		if !terminated {return "MD3 surface name"}
		if len(name)>2 && name[len(name)-2]=='_' do name=name[:len(name)-2]
		s.name=strings.to_lower(name)
		lumps:=Regions{limit=int(v.end)}
		s.indices,ok=region(&lumps,data,v.index_at,3*int(v.triangles),i32)
		if !ok {return "MD3 triangles"}
		for index in s.indices {
			if index<0 || index>=v.vertices {return "MD3 vertex index"}
		}
		s.shaders,ok=region(&lumps,data,v.shader_at,int(v.shaders),Shader)
		if !ok {return "MD3 shaders"}
		for &shader in s.shaders {
			if _,found:=world.name(shader.name[:]);!found {return "MD3 shader name"}
		}
		s.uv,ok=region(&lumps,data,v.uv_at,int(v.vertices),UV)
		if !ok {return "MD3 texture coordinates"}
		for uv in s.uv {
			if !finite(uv.x) || !finite(uv.y) {return "Invalid MD3 texture coordinates"}
		}
		s.points,ok=region(&lumps,data,v.point_at,int(v.frames)*int(v.vertices),Point)
		if !ok {return "MD3 positions"}
		data=data[v.end:]
	}
	return ""
}

load :: proc(dst:^Model,bytes:[]byte,errors:^engine.Errors) -> engine.Kind {
	m:Model
	if msg:=decode(&m,bytes);msg!="" {
		destroy(&m)
		return engine.raise_error(errors,.Drop,msg)
	}
	destroy(dst)
	dst^=m
	return .None
}

// R_LoadMD3 also enforces the smaller GL1 tessellation buffer limits.
// Oversized geometry is a missing model, not a malformed file.
drawable :: proc(m:^Model) -> bool {
	for &s in m.surfaces {
		if len(s.uv)>=1000 || len(s.indices)>=6000 {return false}
	}
	return true
}
