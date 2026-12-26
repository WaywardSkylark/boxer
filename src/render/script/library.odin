// SPDX-License-Identifier: GPL-2.0-or-later
// Adapted from Quake III Arena tr_shader.c and q_shared.c.
// Copyright (C) 1999-2005 Id Software, Inc.
package script

import "core:strings"
import fs "../../files"
import engine "../../core"
import material "../../lib/material/q3shader"

// Keep the renderer's existing shader vocabulary alongside its filesystem
// adapter. The library takes ownership of the buffers returned by fs.read.
CLAMP :: material.CLAMP
Cull :: material.Cull
DEPTH_OFF :: material.DEPTH_OFF
DEPTH_WRITE :: material.DEPTH_WRITE
Definition :: material.Definition
Deform :: material.Deform
Deform_Type :: material.Deform_Type
EQUAL :: material.EQUAL
Fog_Adjust :: material.Fog_Adjust
Library :: material.Library
MIP :: material.MIP
Mod_Type :: material.Mod_Type
PICMIP :: material.PICMIP
Shader :: material.Shader
Stage :: material.Stage
Wave :: material.Wave
destroy :: material.destroy
finish :: material.finish
implicit :: material.implicit
index_files :: material.index_files
lookup :: material.lookup
parse :: material.parse
GE128 :: material.GE128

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
