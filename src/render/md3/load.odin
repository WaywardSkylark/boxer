// SPDX-License-Identifier: GPL-2.0-or-later
// Adapted from Quake III Arena qfiles.h and tr_model.c.
// Copyright (C) 1999-2005 Id Software, Inc.
package render_md3

import "core:strings"
import engine "../../core"
import models "../../lib/models/md3"

Vec :: models.Vec
Header :: models.Header
Frame :: models.Frame
Tag :: models.Tag
Surface_Header :: models.Surface_Header
Shader :: models.Shader
Point :: models.Point
UV :: models.UV
Surface :: models.Surface
Model :: models.Model
valid_vec :: models.valid_vec

// Registration owns both the backing file and the GL1 skin lookup keys.
destroy :: proc(m:^Model) {
	for &s in m.surfaces do delete(s.name)
	delete(m.data)
	models.destroy(m)
}

load :: proc(dst:^Model,bytes:[]byte,errors:^engine.Errors) -> engine.Kind {
	if len(bytes)>models.MAX_FILE do return engine.raise_error(errors,.Drop,"MD3 length")
	data:=make([]byte,len(bytes))
	copy(data,bytes)
	view,msg:=models.read(data)
	if msg!="" {
		delete(data)
		return engine.raise_error(errors,.Drop,msg)
	}
	for &s in view.surfaces {
		name:=s.name
		if len(name)>2 && name[len(name)-2]=='_' do name=name[:len(name)-2]
		s.name=strings.to_lower(name)
	}
	destroy(dst)
	dst^=view
	return .None
}

// R_LoadMD3 also enforces the smaller GL1 tessellation buffer limits.
// Oversized geometry is a missing model, not a malformed file.
drawable :: proc(m:^Model) -> bool {
	for &s in m.surfaces {
		if len(s.uv)>=1000 || len(s.indices)>=6000 {return false}
	}
	return true
}
