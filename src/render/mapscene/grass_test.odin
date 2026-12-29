// SPDX-License-Identifier: GPL-2.0-or-later
package mapscene

import "core:testing"
import "../api"
import world "../../world"

@(test)
grass_thins :: proc(t:^testing.T) {
	c:=camera({},1)
	patch:=Patch_Grass{count=3000}
	scale:=blade_scale(&c,1600)
	n:=u32(3000)
	for x in ([]f32{50,125,220,330,450}) {
		patch.centre.x=x
		m:=grass_count(&c,patch,scale)
		testing.expect(t,m<n && m%3==0)
		n=m
	}
	testing.expect(t,n==0)
	patch.centre.x= -100
	testing.expect(t,grass_count(&c,patch,scale)==0)
}

@(test)
grass_only_on_named_ground :: proc(t:^testing.T) {
	w:=world.World{
		shaders=[]world.Shader{{}},
		models=[]world.Model{{surfaces=1}},
		surfaces=[]world.Surface{{kind=3,indices=3,vertices=3}},
		indices=[]i32{0,1,2},
	}
	w.shaders[0].name[0]='g'
	s:=Scene{w=&w,faces=[]Face{{count=3}}}
	defer delete(s.vertices)
	defer delete(s.modes)
	cover:Grass
	defer delete(cover.patches)
	for p in ([]Vec{{0,0,0},{8,0,0},{0,8,0}}) {
		append(&s.vertices,Vertex{pos=p,uv={p.x,p.y},normal={0,0,1},color={64,85,29,255}})
	}
	s.night.grass="other"
	testing.expect(t,len(plant(&s,&cover))==0)
	s.night.grass="g"
	for &v in s.vertices do v.normal.z= -1
	testing.expect(t,len(plant(&s,&cover))==0)
	for &v in s.vertices do v.normal.z=1
	points:=plant(&s,&cover)
	defer delete(points)
	testing.expect(t,len(points)>0 && len(points)%3==0 && len(cover.patches)==1)
	for i:=0;i<len(points);i+=3 {
		root:=(points[i].pos+points[i+1].pos)*.5
		testing.expect(t,root.x>=0 && root.y>=0 && root.x+root.y<=8 && root.z<0)
		testing.expect(t,points[i].uv==points[i+2].uv && abs(root.x-points[i].uv.x)<.001)
		testing.expect(t,points[i+2].pos.z>=2 && points[i+2].pos.z<=4 && points[i+2].color[1]>points[i].color[1])
	}
}

@(test)
grass_follows_projected_size :: proc(t:^testing.T) {
	c:=camera({},1)
	patch:=Patch_Grass{centre={96,0,0},count=3000}
	full:=grass_count(&c,patch,blade_scale(&c,1600))
	half:=grass_count(&c,patch,blade_scale(&c,800))
	testing.expect(t,half>0 && half<full)
	// The same width on screen selects the same prefix.
	for i in 0..<3 do c.sky[0,i]*=2
	testing.expect_value(t,grass_count(&c,patch,blade_scale(&c,800)),full)
	testing.expect_value(t,grass_count(&c,patch,blade_scale(&c,0)),u32(0))
}

@(test)
grass_matches_full_view :: proc(t:^testing.T) {
	def:=api.Refdef{width=1600,height=900,fov_x=90,fov_y=58.72,
		view_axis={{1,0,0},{0,1,0},{0,0,1}}}
	c:=view_camera(&def)
	scale:=blade_scale(&c,f32(def.width))
	testing.expect_value(t,scale,f32(1))
	patch:=Patch_Grass{count=3600}
	for i in 0..=1800 {
		x:=f32(i)*.25
		patch.centre.x=x
		d2:=x*x
		old:=min(1,7100/max(1,d2))*max(0,1-d2/(440*440))
		testing.expect_value(t,grass_count(&c,patch,scale),3*u32(f32(patch.count/3)*old))
	}
}
