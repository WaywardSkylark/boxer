// SPDX-License-Identifier: GPL-2.0-or-later
package mapscene

import "core:fmt"
import "core:strings"
import engine "../../core"
import "../api"
import sh "../script"

VIDEO :: -5
Video :: struct {
	handle:api.Handle,
	name:[256]byte,
	length,width,height:int,
	pixels:[]byte,
	dirty:bool,
}

video_name :: proc(name:string) -> string {
	if len(name)>=6 && strings.equal_fold(name[:6],"video/") {return name[6:]}
	return name
}

// Slot numbers follow the cinematic handles. The decoded bytes are copied
// before returning so the caller may advance or close the decoder at once.
video_frame :: proc(g:^Game,slot:int,name:string,width,height:int,rgba:[]byte) -> (id:api.Handle,kind:engine.Kind) {
	if slot<0 || slot>=len(g.video) || width<=0 || height<=0 || width>8192 || height>8192 ||
	   width*height>512*512 || len(rgba)!=width*height*4 || len(name)>255 {
		return 0,bad(g,"Invalid cinematic frame")
	}
	v:=&g.video[slot]
	if v.handle==0 {
		if len(g.materials)>=16384 {return 0,bad(g,"Shader limit")}
		m:=new(Material)
		m.name=fmt.aprintf("*scratch%d",slot)
		m.lm= -4
		m.group.program=sh.implicit("$whiteimage",-4,false)
		register(&g.scene,&m.group.program,&m.group,false)
		m.group.passes[0].pictures[0]=VIDEO-slot
		m.group.fog_mode= -1
		append(&g.materials,m)
		v.handle=api.Handle(len(g.materials))
		if g.portals do update_mirrors(g)
		v.pixels=make([]byte,512*512*4)
	}
	v.width,v.height=width,height
	v.length=copy(v.name[:],video_name(name))
	copy(v.pixels,rgba)
	v.dirty=true
	return v.handle,.None
}

