// SPDX-License-Identifier: GPL-2.0-or-later
package mapscene

import "core:strings"
import "core:testing"
import "../api"
import md3 "../md3"
import models "../../lib/models/md3"
import "../../world"
import sh "../script"

@(test)
surface_finish :: proc(t:^testing.T) {
	for kind,i in ([]string{"paint","metal","glass","glow"}) {
		s:Scene
		defer {
			for item in s.sources do delete(item.name)
			delete(s.sources)
			delete(s.modes)
		}
		g:Group
		body:=strings.concatenate({"{\nq3map_material ",kind," 0.5 textures/a.tga\n{\n map textures/b.tga\n}\n}"})
		defer delete(body)
		testing.expect(t,sh.parse(body,&g.program))
		sh.finish(&g.program,false)
		prepare_finish(&s,&g,body)
		register(&s,&g.program,&g,false)
		pass:=g.passes[0]
		testing.expect(t,s.has_finish && pass.finish==((u64(i)|128<<2)<<16|1))
		testing.expect(t,len(s.sources)==2 && s.sources[0].name=="textures/a.tga")
		testing.expect(t,(s.modes[pass.mode].state&FINISH)!=0)
		testing.expect(t,(g.program.sort>3)==(kind=="glass"))
	}
	kind,rough,mask,ok:=finish_line("{\nq3map_material paint 0\ncull none\n{ map a }\n}")
	testing.expect(t,ok && kind==.Paint && rough==0 && mask=="")
	for body in ([]string{"{}","{ q3map_material oil 1 }","{ q3map_material glow -1 }","{ { q3map_material metal 1 } }"}) {
		_,_,_,found:=finish_line(body)
		testing.expect(t,!found)
	}
}

@(test)
finish_on_wall_and_model :: proc(t:^testing.T) {
	g:Game
	defer shutdown(&g)
	s:=&g.scene
	s.w=&g.bsp
	s.w.shaders=[]world.Shader{{}}
	copy(s.w.shaders[0].name[:],"panel")
	script:[dynamic]byte
	append(&script,`panel
{
 q3map_material paint 0.25 chips.tga
 {
  map enamel.tga
  rgbGen exactVertex
 }
}`)
	append(&s.library.files,script)
	sh.index_files(&s.library)
	wall:=group(s,0,-1,-1)
	id,err:=register_material(&g,"panel",-1,true)
	testing.expect(t,err==.None && id>0)
	if id==0 do return
	m:=material(&g,id)
	pass:=m.group.passes[0]
	testing.expect(t,s.has_finish && pass.finish==s.groups[wall].passes[0].finish)
	testing.expect(t,pass.finish&65535==1 && len(s.sources)==2)
	testing.expect(t,s.sources[0].name=="chips.tga" && s.sources[1].name=="enamel.tga")
	testing.expect(t,s.modes[pass.mode].state==FINISH|sh.DEPTH_WRITE)
	reserve(&s.batches,4)
	reserve(&s.output,6)
	resize(&s.scratch,3)
	for &v in s.scratch do v={normal={1,0,0},color={80,120,160,255}}
	append(&s.indices,0,1,2)
	c:=Camera{}
	e:=api.Entity{axis={{0,1,0},{-1,0,0},{0,0,1}}}
	input:=Inputs{entity=&e}
	submit(&g,&c,m,&input,0,true)
	submit(&g,&c,m,&input,0,true,-1,true)
	testing.expect_value(t,len(s.batches),2)
	testing.expect_value(t,s.batches[0].finish,pass.finish|1<<26|0xfb8<<28)
	testing.expect_value(t,s.batches[1].finish,pass.finish)
	testing.expect_value(t,s.output[0].color,[4]byte{0,255,248,160})
	testing.expect_value(t,s.output[3].color,[4]byte{80,120,160,255})

	// A red lamp must not become white. Compare the ordinary MD3 draw
	// to the per-vertex diffuse calculation used by copies.vert.
	clear(&s.output)
	clear(&s.batches)
	input.light={ambient={22,9,3},directed={203,32,8},direction={1,0,0}}
	m.group.program.stages[0].rgb=.Diffuse
	submit(&g,&c,m,&input,0,true)
	light:=input.light.ambient+input.light.directed
	tint:=s.batches[0].finish>>28
	for value,i in light {
		level:=(tint>>u32(i*4))&15
		approx:=f32(s.output[0].color.a)*f32(level)/15
		testing.expect(t,abs(approx-value)<=8)
	}
}

@(test)
polished_mesh :: proc(t:^testing.T) {
	s:Scene
	defer destroy(&s)
	md3.init_sines(&s.sines)
	m:=md3.Surface{}
	m.uv=make([]UV,3)
	m.points=make([]models.Point,6)
	indices:=[3]i32{0,2,1}
	m.indices=indices[:]
	defer delete(m.uv)
	defer delete(m.points)
	for rise,i in ([]i16{2,10}) {
		m.points[i*3+1].xyz={100,0,rise}
		m.points[i*3+2].xyz={0,100,0}
	}
	// First frame slopes just over one degree, second over five.
	ns:=finish_normals(&s,&m)
	testing.expect(t,abs(ns[0].x+.020)<.001)
	testing.expect(t,abs(ns[3].x)<.001)
	testing.expect(t,raw_data(finish_normals(&s,&m))==raw_data(ns))
	for v in ([]Vec{{1,0,0},{0,-1,0},{0,0,-1},{1,-2,-3},{4,5,6},{-3,-5,7}}) {
		p:=finish_direction(unit(v),201)
		x:=f32(int(p.x)+int(p.z&15)*256)/2047.5-1
		y:=f32(int(p.y)+int(p.z>>4)*256)/2047.5-1
		d:=Vec{x,y,1-abs(x)-abs(y)}
		if d.z<0 {
			d.x+=d.z if x>=0 else -d.z
			d.y+=d.z if y>=0 else -d.z
		}
		delta:=unit(v)-unit(d)
		testing.expect(t,world.dot(delta,delta)<0.000002 && p.w==201)
	}
}

@(test)
curved_wall :: proc(t:^testing.T) {
	// A flat group, then one that mixes a flat face and a curve.
	w:=world.World{models=[]world.Model{{surfaces=3}},surfaces=[]world.Surface{{kind=1},{kind=1},{kind=2}}}
	s:=Scene{w=&w,tile_count=1}
	defer destroy(&s)
	s.faces=make([]Face,3)
	for &f,i in s.faces {
		f={start=u32(i*2),count=2,next= -1,picture=min(i,1)}
		for j in 0..<2 do append(&s.vertices,Vertex{pos={f32(i),f32(j),0},normal={0,f32(i),f32(j)},color={9,8,7,255}})
	}
	for _ in 0..<2 {
		g:=Group{fog= -1,fog_mode= -1}
		g.program.count=2
		g.program.stages[0]={tc=.Texture,rgb=.Vertex,state=FINISH|sh.DEPTH_WRITE}
		g.program.stages[1]={tc=.Lightmap,rgb=.Identity}
		g.passes[0]={mode=mode(&s,{state=FINISH|sh.DEPTH_WRITE}),finish=1|5<<16}
		append(&s.groups,g)
	}
	packed:=pack_world(&s)
	defer delete(packed)
	testing.expect(t,s.groups[0].curved==0 && len(packed)==2*2+3*4)
	look,finish:=fixed_look(&s.groups[0],0)
	testing.expect(t,look==s.groups[0].passes[0].mode && finish==1|5<<16)
	g:=&s.groups[1]
	look,finish=fixed_look(g,0)
	testing.expect(t,s.modes[look].state==CURVED|sh.DEPTH_WRITE && s.modes[g.passes[0].mode].state==FINISH|sh.DEPTH_WRITE)
	testing.expect(t,finish&0xfffffff==1|5<<16 && finish>>28&0xfff==1)
	at:=g.passes[0].fixed-1
	behind:=int(finish>>40)
	for v,k in s.vertices[2:6] {
		testing.expect(t,packed[at+k].pos==v.pos && packed[at+k].color==v.color)
		testing.expect(t,packed[at+behind+k].pos==v.normal)
	}
	look,finish=fixed_look(g,1)
	testing.expect(t,look==g.passes[1].mode && finish==0)
}
