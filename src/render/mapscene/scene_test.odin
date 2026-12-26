// SPDX-License-Identifier: GPL-2.0-or-later
package mapscene

import "core:testing"
import world "../../world"
import sh "../script"

@(test)
curve_and_lod :: proc(t: ^testing.T) {
	g := new(Grid)
	defer free(g)
	for i in 0..<3 {
		for j in 0..<3 {
			g[i][j].pos = {f32(j*64),f32(i*64),j == 1 ? 64 : 0}
		}
	}
	p := Patch{width=3,height=3}
	subdivide(g,&p)
	testing.expect(t,p.width > 3 && p.height == 2)
	testing.expect(t,g[0][p.width/2].pos.z == 32)
	out: [dynamic]u32
	defer delete(out)
	patch_indices(&p,0,{}, {1,0,0},&out)
	testing.expect(t,len(out) == (p.width-1)*6)
	clear(&out)
	patch_indices(&p,0,{-100000,0,0},{1,0,0},&out)
	// C inserts control columns without moving the error table. The
	// central zero-error column survives even at this distance.
	testing.expect(t,p.errors[0][p.width/2] == 0 && len(out) == 12)
}

@(test)
camera_and_material :: proc(t: ^testing.T) {
	v := spawn(`{ "classname" "info_player_intermission" "origin" "1 2 3" "target" "a" }
	            { "targetname" "a" "origin" "1 4 3" }`)
	testing.expect(t,v.eye == Vec{1,2,3} && abs(v.yaw-90)<0.001)
	c := camera({},1.6)
	testing.expect(t,in_view(&c,{{8,-1,-1},{9,1,1}}))
	testing.expect(t,!in_view(&c,{{8,9,0},{8,10,1}}))
	testing.expect(t,!in_view(&c,{{-8,0,0},{-7,1,1}}))
	src := `{ /* test */ cull none { map $lightmap } { animMap 2 "art/a" art/b
	} }`
	m: sh.Shader
	testing.expect(t,sh.parse(src,&m) && m.stages[1].images[0] == "art/a" && m.cull == .Both)
	testing.expect(t,lighting({128,64,32}) == [4]byte{255,127,63,255})
}

@(test)
leaf_cluster_and_area :: proc(t: ^testing.T) {
	w: world.World
	w.nodes = []world.Node{{children={-1,-2}}}
	w.planes = []world.Plane{{normal={1,0,0}}}
	w.leaves = []world.Leaf{
		{cluster=0,area=0,bounds={{5,-1,-1},{9,1,1}},surfaces=1},
		{cluster=1,area=1,bounds={{6,-1,-1},{10,1,1}},first_surface=1,surfaces=2},
	}
	w.leaf_surfaces = []i32{0,0,1}
	w.surfaces = []world.Surface{{kind=3},{kind=3}}
	w.visibility = []byte{1,3}
	w.clusters,w.stride = 2,1
	w.flood = []i32{0,1}
	s := Scene{w=&w,cluster= -2,faces=[]Face{{},{}},heads=[]int{0}}
	defer delete(s.visible)
	defer delete(s.leaf_order)
	order_leaves(&s,0,[]bool{false,false})
	c := camera(View{eye={1,0,0}},1)
	mark(&s,&c)
	testing.expect(t,s.leaf == 0 && len(s.visible) == 1)
	s.settings.lock_pvs=true
	c=camera({},1)
	mark(&s,&c)
	testing.expect(t,s.cluster==0 && len(s.visible)==1)
	s.settings.lock_pvs=false
	s.settings.no_vis=true
	c=camera(View{eye={1,0,0}},1)
	mark(&s,&c)
	testing.expect(t,len(s.visible)==2)
	s.settings.no_vis=false
	mark(&s,&c)
	testing.expect(t,len(s.visible)==1)
	// Area zero is behind a door. The server's mask alone hides it.
	c = camera({},1)
	s.area_mask[0] = 1
	mark(&s,&c)
	testing.expect(t,s.leaf == 1 && s.stamp == s.faces[1].stamp && s.heads[0] == 0 && s.faces[0].next==1)
	s.area_mask[0] = 0
	mark(&s,&c)
	testing.expect(t,s.faces[0].next == 1 && s.faces[1].next == -1)
}

@(test)
projection_edges :: proc(t: ^testing.T) {
	c := camera(View{eye={10,20,30}},1.6)
	// Eight units ahead, at the right and upper edges of a 960x600 view.
	p := c.transform * [4]f32{18,12,35,1}
	testing.expect(t,p.w == 8 && p.x == p.w && abs(p.y+p.w)<0.0001)
	near := c.transform * [4]f32{14,20,30,1}
	testing.expect(t,abs(near.z)<0.0001 && near.w == 4)
}

@(test)
empty_entity_value :: proc(t: ^testing.T) {
	v := spawn(`{ "target" "" "classname" "info_player_intermission" "origin" "3 4 5" "angle" "90" }`)
	testing.expect(t,v.eye == Vec{3,4,5} && v.yaw == 90)
}

@(test)
quoted_braces :: proc(t: ^testing.T) {
	v := spawn(`{ "}" "{" "classname" "info_player_intermission" "origin" "6 7 8" }`)
	testing.expect(t,v.eye == Vec{6,7,8})
	src := `"}" "{" { }`
	testing.expect(t,token(&src).kind == .Word && token(&src).kind == .Word)
	testing.expect(t,token(&src).kind == .Open && token(&src).kind == .Close)
}

@(test)
stage_clock :: proc(t:^testing.T) {
	c:=camera({},1.6)
	s:sh.Shader
	testing.expect(t,sh.parse(`{ {
		animMap 2 a b c
		tcMod scroll 0.25 -0.5
		tcMod scale 2 1
		rgbGen wave triangle 0 1 0 1
		alphaGen vertex
	} }`,&s))
	sh.finish(&s)
	p:=&s.stages[0]
	v:=Vertex{uv={0.5,0},color={1,2,3,42}}
	testing.expect(t,coordinates(p,&v,&c,1)==UV{1.5,0.5})
	testing.expect(t,shade(&s,p,&v,&c,0.25)==[4]byte{255,255,255,42})
	testing.expect(t,animation(p,0.5)==1 && animation(p,1.5)==0)
	testing.expect(t,sample_wave({.Square,2,1,0,1},0.75)==1)
}

@(test)
deformed_positions :: proc(t:^testing.T) {
	c:=camera({},1.6)
	points:=[1]Vertex{{normal={0,0,1},pos={1,2,3}}}
	d:=sh.Deform{kind=.Move,move={1,2,3},wave={.Sin,2,0,0,0}}
	deform(points[:],&d,&c,1)
	testing.expect(t,points[0].pos==Vec{3,6,9})
	d.kind=.Wave
	deform(points[:],&d,&c,1)
	testing.expect(t,points[0].pos==Vec{3,6,11})
}

@(test)
fog_and_cloud :: proc(t:^testing.T) {
	c:=camera(View{eye={-8,0,0}},1.6)
	f:=Fog{normal={1,0,0},scale=1.0/128}
	testing.expect(t,fog_factor(fog_uv(&f,&c,{-1,0,0}))==0)
	testing.expect(t,fog_factor(fog_uv(&f,&c,{32,0,0}))==1)
	uv:=cloud_uv({0,0,512},512)
	testing.expect(t,abs(uv.x-1.5707963)<0.0001 && uv.x==uv.y)
	buf:=fog_pixels()
	defer delete(buf)
	testing.expect(t,buf[3]==0 && buf[len(buf)-1]==255)
}

@(test)
inline_poses :: proc(t:^testing.T) {
	w:world.World
	w.models=[]world.Model{{},{bounds={{-16,-16,0},{16,16,48}}}}
	w.entities=`{ "classname" "func_door" "model" "*1" "spawnflags" "1" "angle" "-1" }
	             { "classname" "func_plat" "model" "*1" "origin" "1 2 100" }`
	items:=instances(&w)
	defer delete(items)
	testing.expect(t,len(items)==2 && items[0].origin.z==40 && items[1].origin.z==60)
}

@(test)
triangle_vertex_light :: proc(t:^testing.T) {
	surf:=world.Surface{kind=3,lightmap= -1}
	p:=sh.implicit("test",lightmap_index(&surf))
	v:=Vertex{color={17,38,43,255}}
	c:=camera({},1)
	testing.expect(t,shade(&p,&p.stages[0],&v,&c,0)==v.color)
	surf.kind=1
	testing.expect(t,lightmap_index(&surf)== -1)
}

@(test)
reversed_curve_seam :: proc(t:^testing.T) {
	s:Scene
	defer destroy(&s)
	s.faces=make([]Face,2)
	append(&s.groups,Group{fog_mode= -1})
	s.groups[0].program.count=1
	for &f,i in s.faces {
		f.grid=new(Patch)
		f.grid.width=3-i
		f.grid.height=2
		f.start=u32(len(s.vertices))
		f.count=u32(f.grid.width*2)
		for y in 0..<2 {
			for x in 0..<f.grid.width {
				u:=i==0 ? x : 2-2*x
				append(&s.vertices,Vertex{pos={f32(u),f32(y+i),f32(int(i==0 && x==1))},uv={f32(u),0}})
			}
		}
	}
	s.faces[0].grid.errors[0][1]=0.5
	testing.expect(t,stitch(&s))
	testing.expect(t,s.stitches==1 && len(s.vertices)==12 && s.max_indices==6 && s.max_vertices==2)
	testing.expect(t,s.vertices[7].pos==s.vertices[4].pos && s.vertices[7].uv.x==1)
	testing.expect(t,s.vertices[10].pos.z==0 && s.faces[1].grid.errors[0][1]==0.5)
	for d in ([2]f32{100,1000}) {
		for f in s.faces {
			clear(&s.indices)
			patch_indices(f.grid,0,{d,0,0},{1,0,0},&s.indices)
			testing.expect(t,len(s.indices)==(d==100 ? 12 : 6))
		}
	}
}

@(test)
cross_axis_lod :: proc(t:^testing.T) {
	a:=Patch{width=3,height=2}
	b:=Patch{width=2,height=3}
	va,vb:[6]Vertex
	for &v,i in va do v.pos={f32(i%3),f32(i/3),0}
	for &v,i in vb do v.pos={f32(i/2),f32(i%2+1),0}
	one,two:=Seam{grid=&a,points=va[:]},Seam{grid=&b,points=vb[:]}
	edges(&one);edges(&two)
	a.errors[0][1]=0.125
	testing.expect(t,share_errors(&one,&two) && b.errors[1][1]==0.125)
	testing.expect(t,!stitch_pair(&one,&two))
}

@(test)
lightmap_batch_identity :: proc(t:^testing.T) {
	w:=world.World{shaders=[]world.Shader{{}}}
	copy(w.shaders[0].name[:],"wall")
	s:=Scene{w=&w}
	defer destroy(&s)
	a:=group(&s,0,4,-1)
	b:=group(&s,0,3,-1)
	testing.expect(t,a!=b && group(&s,0,4,-1)==a)
	testing.expect(t,len(s.order)==2 && s.order[0]==a && s.order[1]==b)
	testing.expect(t,len(s.sources)==1)
}

@(test)
plain_world_passes :: proc(t:^testing.T) {
	program:=sh.implicit("wall",6)
	c:Camera
	src:=[2]Vertex{{pos={1,2,3},uv={2,-1},lm={-1,2},tile=6},{lm={0.3,0.9},tile=9}}
	dst:[2]Draw_Vertex
	for &stage,i in program.stages[:2] {
		image:=i==0 ? ATLAS : 5
		testing.expect(t,plain_stage(dst[:],src[:],&stage,image,4))
		for &v,j in src {
			uv:=coordinates(&stage,&v,&c,0)
			if image==ATLAS {
				for &u,k in uv {
					cell:=k==0 ? v.tile%4 : v.tile/4
					u=(f32(cell*130+1)+clamp(u*128,-0.5,128.5))*(1.0/520)
				}
			}
			testing.expect(t,dst[j]==Draw_Vertex{v.pos,uv,shade(&program,&stage,&v,&c,0)})
		}
		stage.mod_count=1
		testing.expect(t,!plain_stage(dst[:],src[:],&stage,image,4))
	}
}

@(test)
visible_flare_sources :: proc(t:^testing.T) {
	w:world.World
	w.nodes=[]world.Node{{children={-1,-1}}}
	w.planes=[]world.Plane{{}}
	w.clusters,w.stride,w.visibility=1,1,[]byte{1}
	w.leaves=[]world.Leaf{{cluster=0,bounds={{5,-1,-1},{9,1,1}},surfaces=2}}
	w.leaf_surfaces=[]i32{1,1}
	w.surfaces=[]world.Surface{{kind=4},{kind=4}}
	s:=Scene{w=&w,cluster= -2,faces=[]Face{{picture=FLARE_FACE},{picture=FLARE_FACE}},
	         lights=[]Light{{origin={7,0,0},radius=50,color=1}}}
	defer delete(s.visible)
	defer delete(s.leaf_order)
	order_leaves(&s,0,[]bool{false})
	c:=camera({},1)
	mark(&s,&c)
	// Only the linked BSP surface, once. No flare for a dynamic light.
	testing.expect(t,s.flare_head==1 && s.faces[1].next== -1)
	s.area_mask[0]=1
	mark(&s,&c)
	testing.expect(t,s.flare_head== -1)

	g:=Game{fade=make([]Flare,4),frame=1}
	defer delete(g.fade)
	main:=flare_for(&g,1,false,100)
	main.visible=true
	testing.expect(t,!flare_for(&g,1,true,100).visible)
	g.view_number=1
	testing.expect(t,!flare_for(&g,1,false,100).visible)
	g.view_number=0
	g.frame+=1
	testing.expect(t,flare_for(&g,1,false,116).visible)
	g.frame+=2
	testing.expect(t,!flare_for(&g,1,false,148).visible)
}

@(test)
sky_visibility_per_view :: proc(t:^testing.T) {
	// An enclosed leaf and an outdoor leaf see only their own cluster.
	w:world.World
	w.nodes=[]world.Node{{children={-1,-2}}}
	w.planes=[]world.Plane{{normal={1,0,0}}}
	w.leaves=[]world.Leaf{
		{cluster=0,bounds={{0,-8,-8},{10,8,8}}},
		{cluster=1,bounds={{-20,-8,-8},{0,8,8}},surfaces=1},
	}
	w.leaf_surfaces=[]i32{0}
	w.surfaces=[]world.Surface{{kind=1,vertices=3,indices=3}}
	w.indices=[]i32{0,1,2}
	w.vertices=[]world.Vertex{{xyz={-15,-5,-5}},{xyz={-15,5,-5}},{xyz={-15,0,5}}}
	w.shaders=[]world.Shader{{flags=SKY|NODRAW}}
	copy(w.shaders[0].name[:],"skybox")
	w.models=[]world.Model{{surfaces=1}}
	w.visibility=[]byte{1,2}
	w.clusters,w.stride=2,1
	w.no_areas=true
	s:Scene
	defer destroy(&s)
	data:[dynamic]byte
	append(&data,"skybox { skyparms outer 512 -\n { map clouds }\n}")
	append(&s.library.files,data)
	sh.index_files(&s.library)
	testing.expect(t,build(&s,&w,nil,true)==.None)
	c:=camera(View{eye={-1,0,0},yaw=180},1)
	collect(&s,&c)
	testing.expect(t,s.sky_visible && len(s.batches)==2 && len(s.indices)==2*4*4*6 && len(s.output)==2*5*5)
	// The sky material defaults to front-sided even though the cloud
	// pass draws both sides. Preserve the original eight-unit tolerance.
	w.surfaces[0].axes[2]={-1,0,0}
	collect(&s,&c)
	testing.expect(t,!s.sky_visible && len(s.batches)==0)
	near:=camera(View{eye={-7,0,0},yaw=180},1)
	collect(&s,&near)
	testing.expect(t,s.sky_visible && len(s.batches)==2)
	s.sky_materials[0].cull=.Both
	collect(&s,&c)
	testing.expect(t,s.sky_visible)
	s.sky_materials[0].cull=.Back
	w.surfaces[0].axes[2]={1,0,0}
	collect(&s,&c)
	testing.expect(t,!s.sky_visible)
	w.surfaces[0].axes[2]={}
	// A bottom-only view has an outer face but no cloud stage.
	clear(&s.output)
	clear(&s.indices)
	clear(&s.batches)
	clear_sky(&s.sky_bounds)
	draw_outer(&s)
	draw_clouds(&s,&c)
	testing.expect(t,len(s.batches)==0 && len(s.output)==0 && len(s.indices)==0)
	s.sky_bounds[5]={{-1,-1},{1,1}}
	draw_outer(&s)
	draw_clouds(&s,&c)
	testing.expect(t,len(s.batches)==1 && len(s.indices)==6*8*8 && len(s.output)==81)
	inside:=Vec{1,0,0}
	s.pvs_origin=&inside
	collect(&s,&c)
	testing.expect(t,!s.sky_visible && len(s.indices)==0 && len(s.output)==0)
	s.pvs_origin=nil
	c=camera(View{eye={-10,0,0}},1)
	collect(&s,&c)
	testing.expect(t,!s.sky_visible && len(s.batches)==0)
	c=camera(View{eye=inside,yaw=180},1)
	collect(&s,&c)
	testing.expect(t,!s.sky_visible && len(s.batches)==0)
}

@(test)
outside_pvs_origin :: proc(t:^testing.T) {
	// A portal or mirror can have a different PVS origin from the player
	// whose snapshot supplied the area mask. R_MarkLeaves bypasses both
	// area and cluster tests outside the map, then resumes them inside.
	w:world.World
	w.nodes=[]world.Node{{children={-1,-2}}}
	w.planes=[]world.Plane{{normal={1,0,0}}}
	w.leaves=[]world.Leaf{{cluster=0,area=1,bounds={{5,-1,-1},{9,1,1}},surfaces=1},{cluster= -1,area= -1}}
	w.clusters,w.stride=1,1
	w.visibility=[]byte{1}
	w.leaf_surfaces=[]i32{0}
	w.surfaces=[]world.Surface{{kind=3}}
	s:=Scene{w=&w,cluster= -2,faces=[]Face{{}},heads=[]int{0},leaf_order=make([dynamic]int,2)}
	defer delete(s.visible)
	defer delete(s.leaf_order)
	s.leaf_order[1]=1
	s.area_mask[0]=2
	c:=camera(View{eye={1,0,0}},1)
	mark(&s,&c)
	testing.expect(t,s.heads[0]== -1)
	outside:=Vec{-1,0,0}
	s.pvs_origin=&outside
	mark(&s,&c)
	testing.expect(t,s.cluster== -1 && s.heads[0]==0)
	s.pvs_origin=nil
	mark(&s,&c)
	testing.expect(t,s.heads[0]== -1)
}

@(test)
sky_clip :: proc(t:^testing.T) {
	box:Sky_Bounds
	clear_sky(&box)
	mask:=proc(b:Sky_Bounds)->(sides:int) {
		for side,i in b {
			r:=sky_cells(side)
			if r.left<r.right && r.top<r.bottom do sides|=1<<uint(i)
		}
		return
	}
	testing.expect(t,mask(box)==0)
	clip_sky(&box,[]Vec{{10,-1,1},{10,-2,1},{10,-1,2}})
	testing.expect(t,mask(box)==1 && sky_cells(box[0])==Sky_Cells{4,3,5,4})
	clear_sky(&box)
	clip_sky(&box,[]Vec{{10,8,0},{8,10,0},{10,10,2}})
	testing.expect(t,mask(box)==(1|4))
	clear_sky(&box)
	clip_sky(&box,[]Vec{{10,8,8},{8,10,8},{8,8,10}})
	testing.expect(t,mask(box)==(1|4|16))
	// Looking down +X, the opposite side must project onto -X only.
	clear_sky(&box)
	clip_sky(&box,[]Vec{{-10,1,1},{-10,2,1},{-10,1,2}})
	testing.expect(t,mask(box)==2 && sky_cells(box[1])==Sky_Cells{4,3,5,4})
}
