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

@(test)
overbright_lighting :: proc(t:^testing.T) {
	// Half-strength modulation should give 160 on screen, not the
	// window's clipped 128 or a second multiplication to 255.
	testing.expect(t,lighting({80,40,20},1)==[4]byte{160,80,40,255})
	testing.expect(t,lighting({160,80,40},1)==[4]byte{255,127,63,255})
	v:=vertex(world.Vertex{color={80,40,20,42}},0,2)
	testing.expect(t,v.color==[4]byte{80,40,20,42})
	s:Scene
	s.settings.overbright=1
	e:api.Entity
	l:=entity_inputs(&s,&e,nil,true).light
	testing.expect(t,l.ambient.x==91 && l.directed.x==75)
	s.grid={dim={1,1,1},samples=[][8]byte{{100,40,20,80,40,20,0,0}}}
	md3.init_sines(&s.sines)
	l=entity_inputs(&s,&e,[]Light{{origin={0,0,16},radius=16,color={1,0,0}}},false).light
	testing.expect(t,l.ambient.x==127 && l.ambient.z==40 && l.directed.x==176)
}

@(test)
overbright_stages :: proc(t:^testing.T) {
	v:=Vertex{color={255,100,1,79}}
	c:Camera
	m:=sh.implicit("hud",-4,false)
	p:=&m.stages[0]
	testing.expect(t,shade(&m,p,&v,&c,0,nil,1)==[4]byte{127,50,0,79})
	p.rgb=.Exact
	testing.expect(t,shade(&m,p,&v,&c,0,nil,1)==v.color)
	p.rgb=.Inverse_Vertex
	testing.expect(t,shade(&m,p,&v,&c,0,nil,1)==[4]byte{0,77,127,79})
	p.rgb,p.alpha=.Identity_Lighting,.Identity
	testing.expect(t,shade(&m,p,&v,&c,0,nil,1)==[4]byte{127,127,127,255})
	p.rgb=.Identity
	testing.expect(t,shade(&m,p,&v,&c,0,nil,1)[0]==255)
	p.rgb,p.rgb_wave=.Wave,{fn=.Sin,base=1.5}
	testing.expect(t,shade(&m,p,&v,&c,0,nil,1)[0]==191)
	p.rgb_wave.fn=.Noise
	testing.expect(t,shade(&m,p,&v,&c,0,nil,1)[0]==255)
}

@(test)
overbright_world :: proc(t:^testing.T) {
	w:=world.World{fogs=[]world.Fog{{visible= -1}}}
	copy(w.fogs[0].name[:],"mist")
	s:=Scene{w=&w,tile_count=1}
	defer destroy(&s)
	s.settings.overbright=1
	data:[dynamic]byte
	append(&data,"mist { fogparms ( 1 0.5 0.25 ) 64\n}")
	append(&s.library.files,data)
	sh.index_files(&s.library)
	read_fogs(&s)
	testing.expect(t,s.fogs[0].color==[4]byte{127,63,31,255})
	sky:=sh.Shader{outer="outer"}
	add_sky(&s,&sky)
	testing.expect(t,s.vertices[0].color==[4]byte{127,127,127,255})
	w.lightmaps=make([][128*128*3]byte,1)
	defer delete(w.lightmaps)
	w.lightmaps[0][0]=80
	pixels:=atlas(&s)
	defer delete(pixels)
	testing.expect(t,pixels[0]==160 && pixels[3]==255)
}

@(test)
lightmap_edge_interpolation :: proc(t:^testing.T) {
	// q3dm18 shaft. Clamping the top vertex to texel 127.5 before
	// interpolation shifts the gradient even halfway down the wall.
	w:=world.World{lightmaps=make([][128*128*3]byte,3)}
	defer delete(w.lightmaps)
	w.lightmaps[0][3*127*128]=20
	w.lightmaps[2][0]=60
	s:=Scene{w=&w,tile_count=2}
	pixels:=atlas(&s)
	defer delete(pixels)
	width:=260
	lo:=atlas_uv({0.5/128,0.5/128},0,2)
	hi:=atlas_uv({0.5/128,127.7601166/128},0,2)
	testing.expect(t,abs((hi.y-lo.y)*f32(width)-127.2601166)<0.0001)
	testing.expect(t,len(pixels)==width*width*4)
	if len(pixels)!=width*width*4 {return}
	for x in 0..=1 {
		testing.expect(t,pixels[4*(129*width+x)]==80)
		testing.expect(t,pixels[4*(130*width+x)]==240)
	}
}
