// SPDX-License-Identifier: GPL-2.0-or-later
package main

import "core:fmt"
import "core:os"
import engine "../../../src/core"
import fs "../../../src/files"
import sh "../../../src/render/script"

number :: proc(x:f32) {fmt.printf(" %08x",transmute(u32)x)}
vector :: proc(v:[]f32) {for x in v do number(x)}
wave :: proc(w:sh.Wave) {
	fmt.printf(" %d",int(w.fn))
	number(w.base);number(w.amp);number(w.phase);number(w.freq)
}
box :: proc(name:string) {
	if name=="" {fmt.print(" -");return}
	v:=fmt.tprintf("%s_rt.tga",name)
	fmt.printf(" %s",v[:min(63,len(v))])
}
record :: proc(i:int,d:sh.Definition) {
	s:sh.Shader
	ok:=sh.parse(d.body,&s)
	fmt.printf("shader\t%d\t%s %d %d",i,d.name,int(d.winner),int(ok))
	if !ok {fmt.println();return}
	fmt.printf(" %d %d %d %d %d %d %d %d",s.surface,s.contents,int(s.cull),int(s.no_mips),int(s.no_picmip),int(s.offset),int(s.merge),int(s.sky))
	number(s.sort);number(s.clamp_time);number(s.portal_range)
	vector(s.fog[:]);number(s.depth);number(s.height)
	box(s.outer);box(s.inner);fmt.println()
	for &a,j in s.deforms[:s.deform_count] {
		fmt.printf("deform\t%d\t%d %d",i,j,int(a.kind))
		vector(a.move[:]);wave(a.wave);number(a.spread);vector(a.bulge[:]);fmt.println()
	}
	for &p,j in s.stages[:s.count] {
		fmt.printf("stage\t%d\t%d %d %d %d %d %d %d %d %d",i,j,p.state,int(p.rgb),int(p.alpha),int(p.tc),int(p.detail),int(p.lightmap),int(p.video),p.animation)
		number(p.speed)
		for x in p.color do fmt.printf(" %d",int(x))
		wave(p.rgb_wave);wave(p.alpha_wave)
		for &v in p.vectors do vector(v[:])
		for t,k in p.images {
			if t=="" {break}
			fmt.printf(" %s %d",t[:min(63,len(t))],p.flags[k])
		}
		fmt.println()
		for &m,k in p.mods[:p.mod_count] {
			fmt.printf("mod\t%d\t%d %d %d",i,j,k,int(m.kind))
			wave(m.wave);vector(m.transform[:]);vector(m.scale[:]);vector(m.scroll[:]);number(m.rotate);fmt.println()
		}
	}
}

run :: proc(root:string,raw:bool) -> engine.Kind {
	e:engine.Engine
	defer engine.destroy(&e)
	files:fs.System
	fs.init(&files,&e.errors,"")
	defer fs.destroy(&files)
	fs.add_game(&files,root,"baseq3") or_return
	lib:sh.Library
	defer sh.destroy(&lib)
	sh.load(&lib,&files,raw) or_return
	if raw {
		for data in lib.files do fmt.printf("%s\x00",string(data[:]))
	} else {
		fmt.eprintln(len(lib.files),"files,",len(lib.definitions),"definitions,",len(lib.index),"unique")
		for d,i in lib.definitions {
			record(i,d)
			free_all(context.temp_allocator)
		}
	}
	return .None
}
main :: proc() {
	if len(os.args)<2 || run(os.args[1],len(os.args)>2)!=.None do os.exit(1)
}
