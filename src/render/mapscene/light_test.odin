// SPDX-License-Identifier: GPL-2.0-or-later
package mapscene

import "core:testing"
import world "../../world"
import "../api"
import md3 "../md3"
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
	v.normal={0,0,-1}
	_,bits=project_vertex(&v,l,false)
	testing.expect(t,bits==63)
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

@(test)
light_face_batches :: proc(t:^testing.T) {
	// Compare the world shortcut against projection of every triangle,
	// including contact at a clip boundary and a light with no hits.
	g:=Group{light_modes={7,8}}
	s:Scene
	defer destroy(&s)
	s.faces=make([]Face,5)
	s.light_bounds=make([]Light_Bounds,5)
	reserve(&s.output,64)
	reserve(&s.indices,96)
	reserve(&s.batches,8)
	s.lights=[]Light{
		{radius=2,color={1,0,0}},
		{origin={4,0,0},radius=4,color={0,1,0},additive=true},
		{origin={0,100,0},radius=4},
	}
	append(&s.indices,0,0,0)
	for &f,i in s.faces {
		x:=f32(i*3-5)
		base:=u32(len(s.scratch))
		append(&s.scratch,Vertex{pos={x,0,0}},Vertex{pos={x,1,0}},Vertex{pos={x+1,0,0}})
		append(&s.indices,base,base+1,base+2)
		f.next=i==len(s.faces)-1 ? -1 : i+1
		s.light_bounds[i].end_index=len(s.indices)
		s.light_bounds[i].box={{x,0,0},{x+1,1,0}}
	}
	n:=len(s.indices)
	s.light_left=64
	project_lights(&s,&g,3,n-3)
	vertices:=s.output
	indices:=s.indices
	batches:=s.batches
	s.output,s.indices,s.batches=nil,nil,nil
	defer delete(vertices)
	defer delete(indices)
	defer delete(batches)
	reserve(&s.output,64)
	reserve(&s.indices,96)
	reserve(&s.batches,8)
	append(&s.indices,..indices[:n])
	s.light_left=64
	project_lights(&s,&g,3,n-3,nil,0)
	testing.expect(t,len(s.output)==len(vertices) && len(s.indices)==len(indices) && len(s.batches)==len(batches) && len(batches)==2)
	for v,i in vertices do testing.expect(t,i<len(s.output) && s.output[i]==v)
	for v,i in indices do testing.expect(t,i<len(s.indices) && s.indices[i]==v)
	for v,i in batches do testing.expect(t,i<len(s.batches) && s.batches[i]==v)
}

@(test)
map_colour_controls :: proc(t:^testing.T) {
	testing.expect(t,lighting({7,9,3},1,0)==[4]byte{3,4,1,255})
	testing.expect(t,lighting({20,10,5},1,3)==[4]byte{80,40,20,255})
	testing.expect(t,lighting({255,0,0},1,1,1)==[4]byte{54,54,54,255})
}

@(test)
light_and_texture_grey :: proc(t:^testing.T) {
	rgba:=[8]byte{255,0,0,9,0,255,0,99}
	desaturate(rgba[:],1)
	testing.expect(t,rgba==[8]byte{54,54,54,9,182,182,182,99})
	testing.expect(t,lighting({255,0,0},0,0,-1)==[4]byte{54,54,54,255})
}
