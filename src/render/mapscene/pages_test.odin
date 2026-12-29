// SPDX-License-Identifier: GPL-2.0-or-later
package mapscene

import "core:testing"
import sh "../script"
import world "../../world"

@(test)
page_joins_static_world_only :: proc(t:^testing.T) {
	w:=world.World{models=[]world.Model{{surfaces=1}},indices=[]i32{0,1,2},
	               surfaces=[]world.Surface{{indices=3,kind=3}}}
	s:=Scene{w=&w,tile_count=2,max_indices=3}
	defer destroy(&s)
	s.faces=make([]Face,1)
	s.faces[0]={count=3,next= -1}
	reserve(&s.batches,8)
	reserve(&s.indices,8)
	reserve(&s.output,8)
	for i in 0..<3 {
		append(&s.vertices,Vertex{pos={f32(i),0,0},uv={1,0},lm={0,1},tile=1})
	}
	append(&s.groups,Group{fog= -1,fog_mode= -1,program=sh.implicit("brick",1)})
	g:=&s.groups[0]
	g.passes[0].mode=mode(&s,{state=sh.DEPTH_WRITE})
	g.passes[0].pictures[0]=ATLAS
	g.passes[1].mode=mode(&s,{state=0x13})
	g.passes[1].pictures[0]=5
	s.settings.measure=true
	out:=pack_world(&s)
	s.settings.measure=false
	defer delete(out)
	testing.expect(t,len(out)==6 && g.page>0)
	testing.expect(t,out[0].uv==atlas_uv({0,1},1,2) && out[3].uv==UV{1,0})
	c:Camera
	emit(&s,&c,g,0)
	testing.expect(t,len(s.batches)==1 && s.batches[0].mode==g.page && s.batches[0].fixed)
	testing.expect(t,g.passes[1].fixed-g.passes[0].fixed==3)
	clear(&s.batches)
	clear(&s.indices)
	for path in 0..<2 {
		if path==1 {
			indices:=pack_indices(&s)
			delete(indices)
		}
		for settings in ([]Settings{{lightmap=true},{},{measure=true},{},{no_bind=true},{}}) {
			clear(&s.batches)
			clear(&s.indices)
			s.settings=settings
			emit(&s,&c,g,0)
			if settings.lightmap {
				testing.expect(t,len(s.batches)==1 && s.batches[0].picture==ATLAS)
			} else if settings.measure || settings.no_bind {
				testing.expect(t,len(s.batches)==2 && s.batches[1].picture==5)
			} else {
				testing.expect(t,len(s.batches)==1 && s.batches[0].mode==g.page && s.batches[0].resident==(path==1))
			}
		}
	}
	clear(&s.batches)
	clear(&s.indices)
	s.read_depth=true
	emit(&s,&c,g,0)
	testing.expect(t,len(s.batches)==2 && !s.batches[0].fixed && s.batches[0].picture==ATLAS)
}

@(test)
page_filter_and_shine :: proc(t:^testing.T) {
	s:Scene
	defer destroy(&s)
	g:=Group{program=sh.implicit("brick",1),fog= -1,fixed_count=2}
	g.passes[0].mode=mode(&s,{state=sh.DEPTH_WRITE|SHINE|0x3600})
	g.program.stages[0].tc=.Texture
	g.program.stages[1].tc=.Lightmap
	g.program.stages[1].state=0x31
	id:=page_mode(&s,&g)
	testing.expect(t,id>0 && s.modes[id].state==sh.DEPTH_WRITE|PAGE|SHINE|0x3600)
	s.modes[g.passes[0].mode].state|=1<<19
	testing.expect(t,page_mode(&s,&g)==0)
	s.modes[g.passes[0].mode].state&~=1<<19
	g.fog=0
	testing.expect(t,page_mode(&s,&g)==0)
	g.fog= -1
	g.fixed_count=1
	testing.expect(t,page_mode(&s,&g)==0)
	g.fixed_count=2
	g.program.stages[1].state=0x22
	testing.expect(t,page_mode(&s,&g)==0)
}

@(test)
finished_page :: proc(t:^testing.T) {
	w:=world.World{models=[]world.Model{{surfaces=1}},indices=[]i32{0,1,2},
		surfaces=[]world.Surface{{kind=3,indices=3}},leaf_surfaces=[]i32{0},leaves=[]world.Leaf{{surfaces=1}}}
	s:=Scene{w=&w,pack_unfogged=true,max_indices=3}
	defer destroy(&s)
	append(&s.leaf_order,0)
	s.faces=make([]Face,1)
	s.faces[0]={count=3,next= -1}
	reserve(&s.batches,4)
	for i in 0..<3 do append(&s.vertices,Vertex{pos={f32(i),0,0},normal={0,0,1},lm={0,1}})
	append(&s.groups,Group{fog= -1,fog_mode= -1})
	g:=&s.groups[0]
	body:="{\nq3map_material paint 0.4 mask\n{\n map base\n rgbGen exactVertex\n}\n{\n map page\n tcGen lightmap\n blendFunc filter\n}\n}"
	testing.expect(t,sh.parse(body,&g.program))
	sh.finish(&g.program,false)
	prepare_finish(&s,g,body)
	register(&s,&g.program,g,false)
	plain:=pack_world(&s)
	defer delete(plain)
	testing.expect(t,g.page==0 && g.curved!=0)
	s.finish_pages=true
	streams:=pack_world(&s)
	defer delete(streams)
	testing.expect(t,len(streams)==9 && streams[6].pos==Vec{0,0,1} && streams[3].uv==UV{0,1})
	testing.expect(t,g.page!=0 && s.modes[g.page].state==CURVED|PAGE|sh.DEPTH_WRITE)
	packed:=pack_indices(&s)
	defer delete(packed)
	testing.expect(t,len(packed)==3 && resident_group(&s,g,0))
	if len(s.batches)!=1 {testing.expect(t,false);return}
	b:=s.batches[0]
	testing.expect(t,b.mode==g.page && b.resident && b.finish==curved_finish(g.passes[0].finish,6) && b.finish&0xffff!=0)
	s.settings.measure=true
	testing.expect(t,!resident_group(&s,g,0))
	w.surfaces[0].kind=1
	flat:=pack_world(&s)
	defer delete(flat)
	testing.expect(t,len(flat)==6 && g.page!=0 && s.modes[g.page].state==FINISH|PAGE|sh.DEPTH_WRITE)
	original:=g.program.stages[0]
	for i in 0..<3 {
		g.program.stages[0]=original
		switch i {
		case 0:g.program.stages[0].state|=1<<28
		case 1:g.program.stages[0].animation=2
		case 2:g.program.stages[0].tc=.Environment
		}
		data:=pack_world(&s)
		delete(data)
		testing.expect(t,g.page==0)
	}
}
