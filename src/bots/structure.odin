// SPDX-License-Identifier: GPL-2.0-or-later
// Portions adapted from Quake III Arena. Copyright (C) 1999-2005 Id Software, Inc.
package bots

// Layouts describe engine-owned records. Offsets, strides and array counts
// come from the caller, never from the script.
Field :: struct {
    name: string,
    kind: enum { Char, Int, Float, String, Struct },
    offset: int,
    count: int, // zero for a scalar
    unsigned, bounded: bool,
    low, high: f32,
    fields: []Field,
    size: int, // nested record size
}

next :: proc(s: ^Source) -> (Token,bool) {
    if s.problem!="" || s.cursor>=len(s.tokens) do return {},false
    t := s.tokens[s.cursor]
    s.cursor += 1
    s.line = t.line
    return t,true
}

check :: proc(s: ^Source,text: string) -> bool {
    if s.cursor>=len(s.tokens) || s.tokens[s.cursor].text!=text do return false
    _,ok := next(s)
    return ok
}

expect :: proc(s: ^Source,text: string) -> bool {
    return check(s,text) || fail(s,"unexpected token")
}

read_field :: proc(s: ^Source,f: Field,dst: []byte,depth: int) -> bool {
    if f.kind==.Struct do return read_structure(s,f.fields,dst,depth+1)
    neg := check(s,"-")
    t,ok := next(s)
    if !ok || neg && f.unsigned do return fail(s,"invalid field")
    if f.kind==.String {
        if neg || t.kind!=.String do return fail(s,"expected string")
        n := copy(dst[:79],t.text[1:len(t.text)-1])
        dst[n] = 0
        return true
    }
    if f.kind==.Char && !neg && t.kind==.Literal && len(t.text)==3 {
        dst[0] = t.text[1]
        return true
    }
    if t.kind!=.Number do return fail(s,"expected number")
    number := neg ? -t.number : t.number
    if f.bounded && (number<f.low || number>f.high) do return fail(s,"field outside bounds")
    if f.kind==.Float {
        bytes := transmute([4]byte)number
        copy(dst,bytes[:])
        return true
    }
    if t.subtype&FLOAT!=0 do return fail(s,"expected integer")
    // l_struct stores four bytes for FT_INT but limits the input to 16 bits.
    limit := f.kind==.Char ? u64(256) : u64(65536)
    if !f.unsigned do limit /= 2
    if t.integer>limit || !neg && t.integer==limit do return fail(s,"integer outside bounds")
    v := neg ? -i32(t.integer) : i32(t.integer)
    if f.kind==.Char {
        dst[0] = byte(v)
    } else {
        bytes := transmute([4]byte)v
        copy(dst,bytes[:])
    }
    return true
}

read_structure :: proc(s: ^Source,fields: []Field,dst: []byte,depth := 0) -> bool {
    if depth>=32 do return fail(s,"structure nesting limit")
    if !expect(s,"{") do return false
    for !check(s,"}") {
        name,ok := next(s)
        if !ok do return fail(s,"missing field name")
        index := -1
        for f,i in fields {
            if f.name==name.text {
                index = i
                break
            }
        }
        if index<0 do return fail(s,"unknown field")
        f := fields[index]
        stride := 4
        switch f.kind {
        case .Char: stride = 1
        case .Int,.Float:
        case .String: stride = 80
        case .Struct: stride = f.size
        }
        if f.offset<0 || f.offset>len(dst) || f.count<0 || stride<=0 ||
           max(1,f.count)>(len(dst)-f.offset)/stride {
            return fail(s,"invalid field layout")
        }
        if f.count==0 {
            if !read_field(s,f,dst[f.offset:f.offset+stride],depth) do return false
            continue
        }
        if !expect(s,"{") do return false
        for i:=0; !check(s,"}"); i+=1 {
            if i>=f.count do return fail(s,"too many array entries")
            start := f.offset+i*stride
            if !read_field(s,f,dst[start:start+stride],depth) do return false
            if check(s,"}") do break
            if !expect(s,",") do return false
        }
    }
    return true
}
