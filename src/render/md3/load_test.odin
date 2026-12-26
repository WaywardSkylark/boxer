// SPDX-License-Identifier: GPL-2.0-or-later
package render_md3

import "core:testing"
import engine "../../core"
import "../api"

Fixture :: struct {
	h:Header, f:[2]Frame, t:[2]Tag,
	s:Surface_Header, indices:[3]i32, shader:Shader, uv:[3]UV, p:[6]Point,
}
fixture :: proc() -> (v:Fixture) {
	v.h={version=15,frames=2,tags=1,surfaces=1,frame_at=108,tag_at=220,surface_at=444,end=size_of(Fixture)}
	copy(v.h.magic[:],"IDP3")
	v.s={magic=v.h.magic,frames=2,shaders=1,vertices=3,triangles=1,index_at=108,
	     shader_at=120,uv_at=188,point_at=212,end=size_of(Fixture)-444}
	copy(v.s.name[:],"Test_1")
	v.indices={0,1,2}
	v.p[3].xyz.x=128
	for &tag,i in v.t {
		copy(tag.name[:],"tag")
		tag.pose.origin.y=f32(i)*2
		tag.pose.axis[0][i]=1
	}
	return
}
data :: proc(v:^Fixture) -> []byte {return (cast([^]byte)v)[:size_of(Fixture)]}

@(test)
validate :: proc(t:^testing.T) {
	v:=fixture()
	m:Model
	defer destroy(&m)
	err:engine.Errors
	testing.expect(t,load(&m,data(&v),&err)==.None)
	testing.expect(t,m.surfaces[0].name=="test")
	for i in 0..<size_of(Fixture) {
		err={}
		testing.expect(t,load(&m,data(&v)[:i],&err)==.Drop)
	}
	for i in 0..<16 {
		b:=v
		switch i {
		case 0:b.h.tag_at=108
		case 1:b.h.frame_at=109
		case 2:b.h.end=0x7fffffff
		case 3:b.h.surface_at=4
		case 4:b.h.frames=0
		case 5:b.h.tags=0x7fffffff
		case 6:b.s.triangles= -1
		case 7:b.s.shaders=257
		case 8:b.s.vertices=4097
		case 9:b.s.point_at=216
		case 10:b.s.index_at=100
		case 11:b.s.shader_at=116
		case 12:b.s.uv_at= -4
		case 13:b.s.end=0
		case 14:b.indices[2]=3
		case 15:b.t[1].name=1
		}
		err={}
		testing.expect(t,load(&m,data(&b),&err)==.Drop)
		testing.expect(t,len(m.frames)==2)
	}
}
@(test)
pose :: proc(t:^testing.T) {
	v:=fixture()
	m:Model
	defer destroy(&m)
	err:engine.Errors
	testing.expect(t,load(&m,data(&v),&err)==.None)
	o,ok:=lerp_tag(&m,0,20,0.5,"tag")
	testing.expect(t,ok && o.origin.y==1 && abs(o.axis[0].x-0.707107)<1e-5)
	o,ok=lerp_tag(&m,0,1,0.5,"TAG")
	testing.expect(t,!ok && o.axis[1].y==1)
	e:=api.Entity{frame=3,backlerp=0.25,renderfx=api.RF_WRAP_FRAMES}
	a,b,f:=frames(&m,&e)
	table:Sines
	init_sines(&table)
	x,n:=vertex(&table,&m.surfaces[0],0,a,b,f)
	testing.expect(t,x.x==1.5 && n.z>0.998)
	testing.expect(t,lod({{-10,0,0},{}},3,100,1,5,0)==1)
	testing.expect(t,lod({{-10,0,0},{}},3,-1,1,5,1)==1)
}
@(test)
skins :: proc(t:^testing.T) {
	s:Skin
	defer free_skin(&s)
	testing.expect(t,skin(&s,"// a\ntag_head,\nHead, /*b*/ \"a/b\"\nbody,c/d"))
	testing.expect(t,len(s.entries)==2 && s.entries[0].shader=="a/b")
	s.entries[0].handle=42
	shaders:=[2]Shader{{index=7},{index=8}}
	surface:=Surface{name="head",shaders=shaders[:]}
	e:=api.Entity{skin_num=3}
	testing.expect(t,select_shader(&surface,&e,nil)==8)
	testing.expect(t,select_shader(&surface,&e,&s)==42)
	e.custom_shader=5
	testing.expect(t,select_shader(&surface,&e,&s)==5)
}
