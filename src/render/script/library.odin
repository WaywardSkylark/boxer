// SPDX-License-Identifier: GPL-2.0-or-later
// Adapted from Quake III Arena tr_shader.c and q_shared.c.
// Copyright (C) 1999-2005 Id Software, Inc.
package script

import "core:strings"
import fs "../../files"
import engine "../../core"

Definition :: struct { name, body: string, winner: bool }
Library :: struct {
	files: [dynamic][dynamic]byte,
	definitions: [dynamic]Definition,
	index: map[string]int,
}

destroy :: proc(lib: ^Library) {
	for data in lib.files do delete(data)
	for k in lib.index do delete(k)
	delete(lib.index)
	delete(lib.files)
	delete(lib.definitions)
	lib^ = {}
}

Cursor :: struct { rest: string, lower: [64]byte }
skip_line :: proc(c: ^Cursor) {
	i := strings.index_byte(c.rest,'\n')
	c.rest = i < 0 ? "" : c.rest[i+1:]
}

word :: proc(c: ^Cursor, multiline := false) -> string {
	s := c.rest
	defer c.rest = s
	for len(s)>0 {
		lines := false
		for len(s)>0 && s[0]<=32 {
			if s[0]=='\n' do lines=true
			s=s[1:]
		}
		if len(s)==0 || (!multiline && lines) { return "" }
		if strings.has_prefix(s,"//") {
			i:=strings.index_byte(s,'\n')
			s=i<0 ? "" : s[i:]
			continue
		}
		if strings.has_prefix(s,"/*") {
			i:=strings.index(s[2:],"*/")
			s=i<0 ? "" : s[i+4:]
			continue
		}
		if s[0]=='"' {
			s=s[1:]
			i:=strings.index_byte(s,'"')
			if i<0 do i=len(s)
			v:=s[:min(1023,i)]
			s=s[min(i+1,len(s)):]
			return v
		}
		i:=1
		for i<len(s) && s[i]>32 do i+=1
		v:=s[:min(i,1023)]
		s=s[i:]
		return v
	}
	return ""
}

// Only for immediate keyword dispatch. Names borrow the script itself.
key :: proc(c: ^Cursor, multiline := false) -> string {
	v:=word(c,multiline)
	if len(v)>len(c.lower) { return v }
	for i in 0..<len(v) {
		b:=v[i]
		c.lower[i]=b>='A' && b<='Z' ? b+32 : b
	}
	return string(c.lower[:len(v)])
}

section :: proc(c: ^Cursor) -> bool {
	if word(c,true)!="{" {return false}
	depth:=1
	for depth>0 {
		switch word(c,true) {
		case "": return false
		case "{": depth+=1
		case "}": depth-=1
		}
	}
	return true
}

compress :: proc(data: []byte) -> string {
	n:=0
	space:byte
	for i:=0; i<len(data); {
		b:=data[i]
		i+=1
		if b=='/' && i<len(data) {
			if data[i]=='/' {
				for i<len(data) && data[i]!='\n' do i+=1
				continue
			}
			if data[i]=='*' {
				j:=strings.index(string(data[i+1:]),"*/")
				i=j<0 ? len(data) : i+j+3
				continue
			}
		}
		if b=='\n' || b=='\r' {space='\n';continue}
		if b==' ' || b=='\t' {if space==0 do space=' ';continue}
		if space!=0 {data[n]=space;n+=1;space=0}
		data[n]=b;n+=1
		if b=='"' {
			for i<len(data) {
				data[n]=data[i];n+=1;i+=1
				if data[n-1]=='"' {break}
			}
		}
	}
	return string(data[:n])
}

// A single broken section discards its entire file. Reverse file order,
// then first definition within a file, matches ScanAndLoadShaderFiles.
index_files :: proc(lib: ^Library) {
	#reverse for data in lib.files {
		c:=Cursor{rest=string(data[:])}
		ok:=true
		for word(&c,true)!="" {
			if !section(&c) {ok=false;break}
		}
		if !ok {continue}
		c.rest=compress(data[:])
		for {
			name:=word(&c,true)
			if name=="" {break}
			start:=c.rest
			if !section(&c) {break}
			k:=strings.to_lower(name)
			winner:=!(k in lib.index)
			if winner {lib.index[k]=len(lib.definitions)} else {delete(k)}
			append(&lib.definitions,Definition{name,start[:len(start)-len(c.rest)],winner})
		}
	}
}

lookup :: proc(lib:^Library,name:string) -> (string,bool) {
	k:=strings.to_lower(name)
	defer delete(k)
	i,ok:=lib.index[k]
	if !ok {return "",false}
	return lib.definitions[i].body,true
}

load :: proc(lib:^Library, files:^fs.System, raw:=false) -> engine.Kind {
	names:=fs.list(files,"scripts",".shader")
	defer fs.free_list(names)
	for name in names[:min(len(names),4096)] {
		path:=strings.concatenate({"scripts/",name})
		defer delete(path)
		f,ok:=fs.open(files,path[:min(len(path),63)])
		if !ok {return engine.raise_error(files.errors,.Drop,"Cannot open shader script")}
		defer fs.close(&f)
		data:=fs.read(files,&f) or_return
		if i:=strings.index_byte(string(data[:]),0);i>=0 do resize(&data,i)
		append(&lib.files,data)
	}
	if !raw do index_files(lib)
	return .None
}
