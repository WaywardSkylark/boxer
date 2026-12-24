// SPDX-License-Identifier: GPL-2.0-or-later
package mapscene

import "core:testing"
import world "../../world"
import "../api"
import "../md3"
import sh "../script"

@(test)
grid_edges :: proc(t:^testing.T) {
	models:=[1]world.Model{{bounds={{0,0,0},{2,0,0}}}}
	samples:=[3][8]byte{{10,20,30,1,2,3,0,0},{},{20,20,20,5,5,5,0,0}}
	w:=world.World{models=models[:],lightgrid=samples[:],entities="{ gridsize \"1 1 1\" }"}
	s:=Scene{grid=grid_for_world(&w)}
	md3.init_sines(&s.sines)
	l,ok:=sample_light(&s.grid,&s.sines,{0.5,0,0})
	testing.expect(t,ok && abs(l.ambient.x-24)<0.001 && l.directed.z==12 && l.direction.z>0.999)
	l,ok=sample_light(&s.grid,&s.sines,{42.5,2,0})
	testing.expect(t,ok && l.directed.x==20)
	e:=api.Entity{origin={2,0,0},axis={{0,0,1},{0,1,0},{1,0,0}},renderfx=api.RF_LIGHTING_ORIGIN}
	lights:=[1]Light{{origin={0,0,1},radius=16,color={1,0,0}}}
	input:=entity_inputs(&s,&e,lights[:],false)
	testing.expect(t,input.light.directed.x==20 && input.light.direction.x>0.999)
	w.lightgrid=samples[:2]
	testing.expect(t,len(grid_for_world(&w).samples)==0)
}

@(test)
dynamic_inputs :: proc(t:^testing.T) {
	e:=api.Entity{shader_rgba={1,2,3,4},shader_tex_coord={0.5,-1}}
	input:=Inputs{entity=&e,light={ambient=32,directed=240,direction={1,0,0}}}
	m:sh.Shader
	p:=&m.stages[0]
	p.rgb,p.alpha=.Entity,.Inverse_Entity
	p.mods[0].kind=.Entity
	p.mod_count=1
	c:Camera
	v:=Vertex{normal={1,0,0}}
	testing.expect(t,coordinates(p,&v,&c,0.25,&input)==UV{0.125,0.75})
	testing.expect(t,shade(&m,p,&v,&c,0,&input)==[4]byte{1,2,3,251})
	p.rgb=.Diffuse
	testing.expect(t,shade(&m,p,&v,&c,0,&input)[0]==255)
	l:=Light{radius=100,color={1,0,0},origin={0,0,75}}
	out,bits:=project_vertex(&v,l)
	testing.expect(t,bits==0 && out.color[0]==127)
	l.origin.x=70
	_,bits=project_vertex(&v,l)
	testing.expect(t,bits==2)
}
