// SPDX-License-Identifier: GPL-2.0-or-later
// Portions adapted from Quake III Arena. Copyright (C) 1999-2005 Id Software, Inc.
package bots

import "core:strings"

Kind :: enum { Invalid, String, Literal, Number, Name, Punctuation }
DECIMAL :: 8
HEX :: 0x100
OCTAL :: 0x200
BINARY :: 0x400
FLOAT :: 0x800
INTEGER :: 0x1000
LONG :: 0x2000
UNSIGNED :: 0x4000

Token :: struct {
    text: string,
    kind: Kind,
    subtype: int,
    integer: u64,
    number: f32,
    line: int,
    spaced: bool,
    expansion: int,
}

Read :: #type proc(host: rawptr, path: string) -> (string, bool)
Library :: struct {
    ai: AI,
    physics: Physics,
    physics_ready: bool,
    nav: Navigation,
    imports: Imports,
    host: rawptr,
    read: Read, // relative to botfiles, borrowed until the next read
    variables: [dynamic]^Variable,
    defines: [dynamic]string,
}

Source :: struct {
    library: ^Library,
    tokens: [dynamic]Token,
    cursor: int,
    problem, file: string,
    line: int,
    owned: [dynamic]string,
    macros: map[string]Macro,
    stack: [32]string,
    bytes, work, includes: int,
}

destroy :: proc(s: ^Source) {
    for v in s.owned do delete(v)
    for _,m in s.macros do delete(m.body)
    delete(s.macros)
    delete(s.owned)
    delete(s.tokens)
    s^ = {}
}

fail :: proc(s: ^Source, message: string) -> bool {
    if s.problem == "" do s.problem = message
    return false
}

keep :: proc(s: ^Source, text: string) -> string {
    if len(text) == 0 do return ""
    if len(text) > (16<<20)-s.bytes {
        fail(s,"script storage limit")
        return ""
    }
    s.bytes += len(text)
    v := strings.clone(text)
    append(&s.owned,v)
    return v
}

digit :: proc(c: byte) -> int {
    if c >= '0' && c <= '9' do return int(c-'0')
    if c >= 'a' && c <= 'z' do return int(c-'a')+10
    if c >= 'A' && c <= 'Z' do return int(c-'A')+10
    return 36
}

decimal :: proc(text: string) -> (f32,bool) {
    value, divisor := f32(0),f32(0)
    for i in 0..<len(text) {
        if text[i] == '.' && divisor == 0 {
            divisor = 10
            continue
        }
        n := digit(text[i])
        if n >= 10 do return 0,false
        if divisor == 0 {
            value = f32(f64(value)*10+f64(n))
        } else {
            value += f32(n)/divisor
            divisor *= 10
        }
        if value >= 3.4028234e38 do return 0,false
    }
    return value,true
}

Lexer :: struct {
    src: ^Source,
    text: string,
    pos, line: int,
}

peek :: proc(l: ^Lexer, offset := 0) -> byte {
    if l.pos+offset >= len(l.text) do return 0
    return l.text[l.pos+offset]
}

space :: proc(l: ^Lexer) -> bool {
    for l.pos < len(l.text) {
        c := peek(l)
        if c == 0 do return fail(l.src,"embedded NUL")
        if c <= ' ' {
            if c == '\n' do l.line += 1
            l.pos += 1
        } else if c == '/' && peek(l,1) == '/' {
            for l.pos < len(l.text) && peek(l) != '\n' do l.pos += 1
        } else if c == '/' && peek(l,1) == '*' {
            l.pos += 2
            for peek(l) != '*' || peek(l,1) != '/' {
                if l.pos >= len(l.text) do return fail(l.src,"unfinished comment")
                if peek(l) == '\n' do l.line += 1
                l.pos += 1
            }
            l.pos += 2
        } else do break
    }
    return true
}

escape :: proc(l: ^Lexer) -> byte {
    c := peek(l)
    if c == 0 do return 0
    l.pos += 1
    switch c {
    case '\\','\'','"','?': return c
    case 'n': return '\n'
    case 'r': return '\r'
    case 'a': return '\a'
    case 't': return '\t'
    case 'v': return '\v'
    case 'b': return '\b'
    case 'f': return '\f'
    }
    base := 10
    if c == 'x' do base = 16
    else do l.pos -= 1
    v := 0
    for digit(peek(l)) < base {
        v = min(255,v*base+digit(peek(l)))
        l.pos += 1
    }
    return byte(v)
}

quoted :: proc(l: ^Lexer,t: ^Token) -> bool {
    buf: [1024]byte
    quote := peek(l)
    buf[0] = quote
    n := 1
    l.pos += 1
    for {
        if n >= 1022 do return fail(l.src,"string too long")
        c := peek(l)
        if c == 0 || c == '\n' do return fail(l.src,"unfinished quote")
        l.pos += 1
        if c == quote {
            save := l^
            if !space(l) do return false
            if peek(l) == quote {
                l.pos += 1
                continue
            }
            l^ = save
            break
        }
        if c == '\\' {
            c = escape(l)
            if c == 0 do return fail(l.src,"invalid escape")
        }
        buf[n] = c
        n += 1
    }
    buf[n] = quote
    t.text = keep(l.src,string(buf[:n+1]))
    t.kind = quote == '"' ? .String : .Literal
    t.subtype = n+1
    return l.src.problem == ""
}

numeric :: proc(l: ^Lexer,t: ^Token) -> bool {
    start := l.pos
    t.kind = .Number
    base := 10
    if peek(l) == '0' {
        switch peek(l,1) {
        case 'x','X': base = 16
        case 'b','B': base = 2
        case: base = 8
        }
    }
    if base == 16 || base == 2 {
        l.pos += 2
        for digit(peek(l)) < base do l.pos += 1
        if l.pos == start+2 do return fail(l.src,"empty numeric prefix")
        t.subtype = base == 16 ? HEX : BINARY
    } else {
        for digit(peek(l)) < 10 || peek(l) == '.' {
            if peek(l) == '.' do t.subtype |= FLOAT
            else if digit(peek(l)) >= 8 do base = 10
            l.pos += 1
        }
        t.subtype |= base == 8 ? OCTAL : DECIMAL
    }
    if l.pos-start >= 1023 do return fail(l.src,"number too long")
    t.text = l.text[start:l.pos]
    if t.subtype & FLOAT != 0 {
        value,ok := decimal(t.text)
        if !ok || value >= 18446744073709551616.0 do return fail(l.src,"bad float")
        t.number,t.integer = value,u64(value)
    } else {
        t.subtype |= INTEGER
        first := base == 16 || base == 2 ? start+2 : start
        for i in first..<l.pos {
            d := u64(digit(l.text[i]))
            if t.integer>(max(u64)-d)/u64(base) do return fail(l.src,"integer out of range")
            t.integer = t.integer*u64(base)+d
        }
        t.number = f32(t.integer)
    }
    for _ in 0..<2 {
        c := peek(l)
        if (c == 'l' || c == 'L') && t.subtype & LONG == 0 do t.subtype |= LONG
        else if (c == 'u' || c == 'U') && t.subtype & (UNSIGNED|FLOAT) == 0 do t.subtype |= UNSIGNED
        else do break
        l.pos += 1
    }
    return true
}

lex :: proc(l: ^Lexer,t: ^Token) -> bool {
    before := l.pos
    if !space(l) || l.pos == len(l.text) do return false
    l.src.line = l.line
    start := l.pos
    t^ = Token{line=l.line, spaced=start!=before}
    c := peek(l)
    if c == '"' || c == '\'' do return quoted(l,t)
    if digit(c)<10 || c == '.' && digit(peek(l,1))<10 do return numeric(l,t)
    if digit(c)<36 || c == '_' {
        for digit(peek(l))<36 || peek(l)=='_' do l.pos += 1
        if l.pos-start >= 1023 do return fail(l.src,"name too long")
        t.kind,t.text,t.subtype = .Name,l.text[start:l.pos],l.pos-start
        return true
    }
    punct := [?]string{
        ">>=","<<=","...","##","&&","||",">=","<=","==","!=","*=","/=","%=","+=","-=","++","--",
        "&=","|=","^=",">>","<<","->","::",".*","*","/","%","+","-","=","&","|","^","~","!",">","<",
        ".",",",";",":","?","(",")","{","}","[","]","\\","#","$",
    }
    for p,i in punct {
        if strings.has_prefix(l.text[start:],p) {
            t.kind,t.text,t.subtype = .Punctuation,p,i+1
            l.pos += len(p)
            return true
        }
    }
    return fail(l.src,"unknown punctuation")
}
