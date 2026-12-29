// SPDX-License-Identifier: GPL-2.0-or-later
package mapscene

import sh "../script"

PAGE :: 1<<18

// Both stages must address the very same fixed vertices. Keep the original
// passes for remaps, inline models and debug views. A group with fog may
// need a different adjustment in each pass.
page_mode :: proc(s:^Scene,g:^Group)->int {
	if g.fixed_count!=2 || g.program.count!=2 || g.program.sort!=3 || g.fog>=0 || len(s.modes)>=512 {return 0}
	a,b:=&g.program.stages[0],&g.program.stages[1]
	if b.state!=0x13 && b.state!=0x31 {return 0}
	if !((a.tc==.Texture && b.tc==.Lightmap) || (a.tc==.Lightmap && b.tc==.Texture)) {return 0}
	for p in g.passes[:2] do if p.pictures[0]<0 && p.pictures[0]!=ATLAS {return 0}
	m:=s.modes[g.passes[0].mode]
	if a.state&FINISH!=0 {
		if !s.finish_pages || a.tc!=.Texture || a.state!=sh.DEPTH_WRITE|FINISH || m.state!=a.state {return 0}
		if g.curved!=0 do m=s.modes[g.curved]
	} else {
		if a.state!=sh.DEPTH_WRITE || m.state &~ (SHINE | 127<<9) != sh.DEPTH_WRITE {return 0}
		if m.state&SHINE!=0 && a.tc!=.Texture {return 0}
	}
	m.state|=PAGE
	return mode(s,m)
}

// The debug controls can change between frames without reloading the map.
show_page :: proc(s:^Scene)->bool {
	return !s.settings.lightmap && !s.settings.no_bind && !s.settings.measure
}

// For PAGE only, Batch.picture indexes the group containing both images.
// The vertex offset of the second pass is constant across the whole group.
page_batch :: proc(s:^Scene,g:^Group,head:int,first,count:u32,resident:bool)->Batch {
	_,finish:=fixed_look(g,0)
	return Batch{finish=finish,picture=s.faces[head].picture,first=first,count=count,mode=g.page,
	             base=i32(g.passes[0].fixed-1),sort=g.program.sort,shader_order=g.shader_order,
	             fixed=true,resident=resident}
}
