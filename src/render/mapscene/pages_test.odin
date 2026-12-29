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
