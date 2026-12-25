// SPDX-License-Identifier: GPL-2.0-or-later
// Portions adapted from Quake III Arena. Copyright (C) 1999-2005 Id Software, Inc.
package bots

import "core:strings"

Variable :: struct {
    name,text: string,
    value: f32,
    modified: bool,
}

find :: proc(lib: ^Library,name: string) -> ^Variable {
    for v in lib.variables {
        if strings.equal_fold(v.name,name) do return v
    }
    return nil
}

set :: proc(lib: ^Library,name,text: string) -> ^Variable {
    v := find(lib,name)
    if v==nil {
        v = new(Variable)
        v.name = strings.clone(name)
        append(&lib.variables,v)
    }
    value := strings.clone(text)
    delete(v.text)
    v.text = value
    v.value,_ = decimal(value)
    v.modified = true
    return v
}

variable :: proc(lib: ^Library,name,initial: string) -> ^Variable {
    if v:=find(lib,name); v!=nil do return v
    return set(lib,name,initial)
}

add_define :: proc(lib: ^Library,definition: string) -> bool {
    text := strings.concatenate({"#define ",definition})
    s: Source
    defer destroy(&s)
    s.library = lib
    if strings.contains_any(definition,"\r\n") || !process(&s,text,0,false) {
        delete(text)
        return false
    }
    append(&lib.defines,text)
    return true
}

clear_defines :: proc(lib: ^Library) {
    for d in lib.defines do delete(d)
    delete(lib.defines)
    lib.defines = nil
}

shutdown :: proc(lib: ^Library) {
    free_ai(&lib.ai)
    unload(&lib.nav)
    for v in lib.variables {
        delete(v.name)
        delete(v.text)
        free(v)
    }
    delete(lib.variables)
    clear_defines(lib)
    lib^ = {}
}

// Route caches use non-reflected CCITT, distinct from the pak CRC32.
crc16 :: proc(data: []byte,initial := u16(0xffff)) -> u16 {
    value := initial
    for b in data {
        value ~= u16(b)<<8
        for _ in 0..<8 {
            top := value & 0x8000
            value <<= 1
            if top!=0 do value ~= 0x1021
        }
    }
    return value
}
