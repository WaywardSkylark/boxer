// SPDX-License-Identifier: GPL-2.0-or-later
// Adapted from Quake III Arena tr_image.c and tr_model.c.
// Copyright (C) 1999-2005 Id Software, Inc.
package render_md3

import "core:fmt"
import "core:strings"
import engine "../../core"
import fs "../../files"
import "../api"

Levels :: struct { models:[3]Model, count:int }

release :: proc(l:^Levels) {
	for &m in l.models do destroy(&m)
	l.count=0
}

// Keep a dense list of available detail levels, including when an
// intermediate suffix is absent. Each slot owns exactly one file.
register :: proc(l:^Levels,files:^fs.System,name:string) -> (found:bool,kind:engine.Kind) {
	if len(name)==0 || len(name)>=64 {return false,.None}
	stem:=name
	if len(name)>=4 && strings.equal_fold(name[len(name)-4:],".md3") do stem=name[:len(name)-4]
	tmp:Levels
	defer release(&tmp)
	for suffix in ([3]string{"","_1","_2"}) {
		buf:[72]byte
		path:=fmt.bprintf(buf[:],"%s%s.md3",stem,suffix)
		f,ok:=fs.open(files,path)
		if !ok {continue}
		defer fs.close(&f)
		bytes:=fs.read(files,&f) or_return
		defer delete(bytes)
		load(&tmp.models[tmp.count],bytes[:],files.errors) or_return
		if !drawable(&tmp.models[tmp.count]) {destroy(&tmp.models[tmp.count]);continue}
		tmp.count+=1
	}
	if tmp.count==0 {return false,.None}
	l^,tmp=tmp,l^
	return true,.None
}

Binding :: struct { surface,shader:string, handle:api.Handle }
Skin :: struct { entries:[dynamic]Binding }

free_skin :: proc(s:^Skin) {
	for b in s.entries {delete(b.surface);delete(b.shader)}
	delete(s.entries)
	s^={}
}

word :: proc(text:^string) -> string {
	s:=text^
	for len(s)>0 {
		if s[0]==0 {text^="";return ""}
		if s[0]<=' ' || s[0]==',' {s=s[1:];continue}
		if strings.has_prefix(s,"//") {
			end:=strings.index_byte(s,'\n')
			if end<0 {text^="";return ""}
			s=s[end+1:]
			continue
		}
		if strings.has_prefix(s,"/*") {
			end:=strings.index(s[2:],"*/")
			if end<0 {text^="";return ""}
			s=s[end+4:]
			continue
		}
		break
	}
	quoted:=len(s)>0 && s[0]=='"'
	if quoted do s=s[1:]
	n:=0
	for n<len(s) && s[n]!=0 {
		if quoted ? s[n]=='"' : (s[n]<=' ' || s[n]==',') {break}
		n+=1
	}
	text^=s[n:]
	if quoted && n<len(s) && s[n]=='"' do text^=s[n+1:]
	return s[:min(n,63)]
}

skin :: proc(s:^Skin,source:string) -> bool {
	free_skin(s)
	text:=source
	for len(s.entries)<256 {
		key:=word(&text)
		if key=="" {break}
		if strings.contains(key,"tag_") {continue}
		value:=word(&text)
		if value=="" {break}
		append(&s.entries,Binding{surface=strings.to_lower(key),shader=strings.clone(value)})
	}
	return len(s.entries)>0
}

// Embedded shader indices are resolved by the caller at registration.
select_shader :: proc(s:^Surface,e:^api.Entity,custom:^Skin) -> api.Handle {
	if e.custom_shader!=0 {return e.custom_shader}
	if custom!=nil {
		for b in custom.entries {
			if b.surface==s.name {return b.handle}
		}
		return 0
	}
	if len(s.shaders)==0 || e.skin_num<0 {return 0}
	return s.shaders[int(e.skin_num)%len(s.shaders)].index
}
