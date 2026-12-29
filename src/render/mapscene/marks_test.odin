// SPDX-License-Identifier: GPL-2.0-or-later
package mapscene

import "core:testing"
import engine "../../core"
import fs "../../files"
import world "../../world"
import "../api"

@(test)
clip_mark_at_edge :: proc(t:^testing.T) {
	g:Game
	s:=&g.scene
	defer delete(s.groups)
	defer delete(s.vertices)
	s.w=&g.bsp
	s.w.models=[]world.Model{{},{surfaces=1}}
	s.w.surfaces=[]world.Surface{{kind=3,indices=6}}
	s.w.indices=[]i32{0,2,1,0,3,2}
	shaders:[1]world.Shader
	s.w.shaders=shaders[:]
	s.faces=[]Face{{count=4}}
	append(&s.groups,Group{program={sort=3}})
	for point in ([4]Vec{{-10,-10,0},{0,-10,0},{0,10,0},{-10,10,0}}) do append(&s.vertices,Vertex{pos=point,color={byte(100+point.x*10),70,50,255}})
	v:[48]api.Poly_Vertex
	for i in 0..<7 {
		shaders[0].contents=32 if i==2 else 0
		shaders[0].flags=4 if i==3 else 0
		s.groups[0].program.sort=9 if i==4 else 3
		s.groups[0].program.surface=32 if i==5 else 0
		n:=project_mark(&g,0 if i==1 else 1,{0,0,2 if i==6 else 0},{0,0,1},{1,0,0},{0,1,0},3,v[:])
		if i>0 {testing.expect_value(t,n,0);continue}
		testing.expect_value(t,n,6)
		for a in v[:n] {
			testing.expect(t,a.xyz.x<=0 && a.xyz.x>= -3.001 && abs(a.xyz.y)<=3.001)
			testing.expect(t,a.modulate=={byte(100+10*a.xyz.x+0.5),70,50,255})
			testing.expect(t,a.st.x<=0.5 && abs(a.st.x-0.5-a.xyz.x/6)<0.0001)
		}
	}
}

@(test)
one_batch_for_triangle_list :: proc(t:^testing.T) {
	err:engine.Errors
	files:fs.System
	fs.init(&files,&err,"")
	defer fs.destroy(&files)
	g:=Game{files=&files,config={width=640,height=480}}
	defer shutdown(&g)
	r:=calls(&g)
	cfg:api.Config
	testing.expect(t,r.begin_level(&g,&cfg)==.None)
	id,k:=r.register_shader_no_mip(&g,"$whiteimage")
	testing.expect(t,id!=0 && k==.None)
	testing.expect(t,r.end_level(&g)==.None)
	begin_frame(&g,100)
	v:[32*6]api.Poly_Vertex
	testing.expect(t,r.add_triangles(&g,id,v[:])==.None)
	d:=api.Refdef{width=640,height=480,view_axis={{1,0,0},{0,1,0},{0,0,1}},flags=api.RDF_NOWORLDMODEL,fov_x=90,fov_y=70}
	testing.expect(t,r.render_scene(&g,&d)==.None)
	testing.expect_value(t,len(g.scene.batches),1)
	testing.expect_value(t,len(g.scene.indices),len(v))
}

@(test)
mark_tree_preserves_fragments :: proc(t:^testing.T) {
	g:Game
	s:=&g.scene
	s.w=&g.bsp
	defer delete(s.groups)
	defer delete(s.vertices)
	defer delete(s.mark_bounds)
	s.w.models=[]world.Model{{surfaces=1}}
	indices:[3*95]i32
	s.w.surfaces=[]world.Surface{{kind=3,indices=len(indices)}}
	s.w.indices=indices[:]
	s.w.shaders=[]world.Shader{{}}
	s.faces=[]Face{{count=len(indices)}}
	append(&s.groups,Group{program={sort=3}})
	for &id,i in indices {
		id=i32(i)
		pos:=[3]Vec{{0,0,0},{0,4,0},{4,0,0}}
		append(&s.vertices,Vertex{pos=pos[i%3]+{f32(i/3)*5,0,0},color={100,128,190,255}})
	}
	bound_marks(s)
	tree:=s.mark_bounds
	for i in ([6]int{0,11,24,47,73,94}) {
		a,b:[48]api.Poly_Vertex
		p:=Vec{f32(i)*5,1,0}
		s.mark_bounds=nil
		n:=project_mark(&g,0,p,{0,0,1},{1,0,0},{0,1,0},7,a[:])
		s.mark_bounds=tree
		count:=project_mark(&g,0,p,{0,0,1},{1,0,0},{0,1,0},7,b[:])
		testing.expect(t,n>0 && n==count && a==b)
	}
}
