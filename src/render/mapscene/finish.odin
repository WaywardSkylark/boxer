// SPDX-License-Identifier: GPL-2.0-or-later
package mapscene

import "core:strconv"
import "core:strings"
import sh "../script"

// The pipeline depends on the presence of a finish, never on the image or
// the finish's settings. The low 16 bits hold the mask source plus one.
// The high bits travel with the draw in the existing vertex push constant.
FINISH :: 1<<19
FINISH_IMAGE :: 1<<21
// A finish with the surface's own normals in a second stream. Without
// FINISH the bit belongs to the strength of SHINE.
CURVED :: FINISH | 1<<9
Finish :: enum u32 {Paint, Metal, Glass, Glow}

finish_line :: proc(body:string)->(kind:Finish,rough:f32,mask:string,ok:bool) {
	text:=body
	if token(&text).kind!=.Open do return
	for {
		key:=token(&text)
		if key.kind!=.Word do return
		if key.text!="q3map_material" do continue
		if end:=strings.index_byte(text,'\n');end>=0 do text=text[:end]
		switch token(&text).text {
		case "paint":kind=.Paint
		case "metal":kind=.Metal
		case "glass":kind=.Glass
		case "glow":kind=.Glow
		case:return
		}
		value,valid:=strconv.parse_f32(token(&text).text)
		if !valid || !(value>=0 && value<=1) do return
		name:=token(&text)
		if name.kind==.Word do mask=name.text
		return kind,value,mask,true
	}
}

// Apply to the colour stage only. In particular leave lightmaps and
// secondary passes on the ordinary path.
prepare_finish :: proc(s:^Scene,g:^Group,body:string) {
	p:=&g.program
	if p.count==0 || p.sort==1 || p.sky do return
	stage:=&p.stages[0]
	if stage.lightmap || stage.video do return
	kind,rough,mask,ok:=finish_line(body)
	if !ok do return
	if kind==.Glass {
		if stage.state!=sh.DEPTH_WRITE && stage.state!=0x65 do return
		stage.state=0x65
		if p.sort<=3 do p.sort=9
	} else if stage.state!=sh.DEPTH_WRITE do return
	s.has_finish=true
	pass:=&g.passes[0]
	pass.finish=(u64(kind) | u64(rough*255+0.5)<<2)<<16
	if mask!="" {
		id:=source(s,mask,FINISH_IMAGE|sh.MIP|(stage.flags[0]&sh.CLAMP))
		pass.finish|=u64(id+1)
	}
	stage.state|=FINISH
	for &flags in stage.flags do flags|=FINISH_IMAGE
}

// The normals follow the group's own packed vertices, in the position of
// a Draw_Vertex. Bits 40 and up of the finish hold how far behind.
curved_mode :: proc(s:^Scene,g:^Group)->int {
	pass:=&g.passes[0]
	if g.program.count==0 || g.program.stages[0].state&FINISH==0 || pass.fixed==0 || len(s.modes)>=512 do return 0
	m:=s.modes[pass.mode]
	if m.state&FINISH==0 do return 0 // q3map_shine took its place
	m.state|=CURVED
	return mode(s,m)
}
curved_finish :: proc(finish:u64,behind:int)->u64 { return finish | 1<<28 | u64(behind)<<40 }

// Preserve the hue of the mean vertex light in the remaining 12 push
// bits. Intensity still varies per vertex. Keep black black via intensity.
finish_tint :: proc(sum:[3]u32)->u64 {
	peak:=max(sum.r,sum.g,sum.b)
	if peak==0 do return 0
	tint:u64
	for value,i in sum {
		level:=(u64(value)*15+u64(peak/2))/u64(peak)
		tint|=level<<u32(28+4*i)
	}
	return tint
}
