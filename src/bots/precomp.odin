// SPDX-License-Identifier: GPL-2.0-or-later
// Portions adapted from Quake III Arena. Copyright (C) 1999-2005 Id Software, Inc.
package bots

import "core:strings"

Macro :: struct {
    body: [dynamic]Token, // parameter names followed by the replacement list
    params: int,
}

budget :: proc(s: ^Source, count := 1) -> bool {
    s.work += count
    return s.work <= 300_000 || fail(s,"token work limit")
}

define :: proc(s: ^Source, args: []Token) -> bool {
    if len(args)==0 || args[0].kind!=.Name do return fail(s,"expected macro name")
    name := args[0].text
    m: Macro
    saved := false
    defer if !saved do delete(m.body)
    i := 1
    if i<len(args) && args[i].text=="(" && !args[i].spaced {
        i += 1
        if i<len(args) && args[i].text!=")" {
            for {
                if i>=len(args) || args[i].kind!=.Name || m.params>=128 do return fail(s,"invalid parameter")
                for p in m.body {
                    if p.text==args[i].text do return fail(s,"duplicate parameter")
                }
                append(&m.body,args[i])
                m.params += 1
                i += 1
                if i>=len(args) || args[i].text!="," do break
                i += 1
            }
        }
        if i>=len(args) || args[i].text!=")" do return fail(s,"expected )")
        i += 1
    }
    if i<len(args) && (args[i].text=="##" || args[len(args)-1].text=="##") do return fail(s,"misplaced ##")
    for t in args[i:] {
        if t.text==name do return fail(s,"recursive definition")
        append(&m.body,t)
    }
    if old,ok:=s.macros[name]; ok do delete(old.body)
    s.macros[name] = m
    saved = true
    return true
}

merge :: proc(s: ^Source,a: ^Token,b: Token) -> bool {
    left,right := a.text,b.text
    if a.kind==.String && b.kind==.String {
        left,right = left[:len(left)-1],right[1:]
    } else if a.kind!=.Name || b.kind!=.Name && b.kind!=.Number do return fail(s,"invalid token paste")
    if len(left)+len(right)>=1024 do return fail(s,"merged token too long")
    buf: [1024]byte
    n := copy(buf[:],left)
    n += copy(buf[n:],right)
    a.text = keep(s,string(buf[:n]))
    return s.problem==""
}

// A replacement can consume arguments from the calling stream. Use a stack
// instead of recursing on the host stack or repeatedly copying the suffix.
Stream :: struct {
    input: []Token,
    pending: [dynamic]Token,
}

take :: proc(r: ^Stream) -> Token {
    if len(r.pending)>0 do return pop(&r.pending)
    if len(r.input)==0 do return {}
    t := r.input[0]
    r.input = r.input[1:]
    return t
}

expand :: proc(s: ^Source,r: ^Stream,m: Macro,at: Token) -> bool {
    if at.expansion>=64 do return fail(s,"macro depth limit")
    args: [128][dynamic]Token
    defer {
        for a in args[:m.params] do delete(a)
    }
    if m.params>0 {
        if take(r).text!="(" do return fail(s,"expected macro arguments")
        index,depth := 0,0
        for {
            t := take(r)
            if t.kind==.Invalid do return fail(s,"unfinished macro arguments")
            if depth==0 && t.text==")" do break
            if depth==0 && t.text=="," {
                index += 1
                if index>=m.params do return fail(s,"extra macro argument")
                continue
            }
            if t.text=="(" do depth += 1
            if t.text==")" do depth -= 1
            if depth>64 do return fail(s,"macro nesting limit")
            append(&args[index],t)
        }
        if index+1!=m.params do return fail(s,"missing macro argument")
    }
    result: [dynamic]Token
    defer delete(result)
    paste,quote := false,false
    if !budget(s,len(m.body)+1) do return false
    for t in m.body[m.params:] {
        if t.text=="##" {
            if paste || quote || len(result)==0 do return fail(s,"bad paste")
            paste = true
            continue
        }
        if t.text=="#" {
            if quote do return fail(s,"bad stringize")
            quote = true
            continue
        }
        param := -1
        for p,i in m.body[:m.params] {
            if t.text==p.text do param = i
        }
        start := len(result)
        if quote {
            if param<0 do return fail(s,"expected macro parameter")
            buf: [1024]byte
            buf[0] = '"'
            n := 1
            for a in args[param] {
                if n+len(a.text)>=1023 do return fail(s,"stringized token too long")
                n += copy(buf[n:],a.text)
            }
            buf[n] = '"'
            text := keep(s,string(buf[:n+1]))
            if s.problem!="" do return false
            append(&result,Token{text=text,kind=.String,line=t.line})
            quote = false
        } else if param>=0 {
            if !budget(s,len(args[param])) do return false
            append(&result,..args[param][:])
        } else do append(&result,t)
        if paste {
            if start==len(result) do return fail(s,"empty paste")
            if !merge(s,&result[start-1],result[start]) do return false
            ordered_remove(&result,start)
            paste = false
        }
    }
    if quote || paste do return fail(s,"missing replacement")
    if len(r.pending)+len(result)>16384 do return fail(s,"macro expansion limit")
    #reverse for &t in result {
        t.expansion = at.expansion+1
        t.line = at.line
        append(&r.pending,t)
    }
    return true
}

emit :: proc(s: ^Source,t: Token) -> bool {
    n := len(s.tokens)
    if n>0 && t.kind==.String && s.tokens[n-1].kind==.String do return merge(s,&s.tokens[n-1],t)
    append(&s.tokens,t)
    return true
}

Condition :: struct { parent, matched, had_else: bool }

valid_path :: proc(path: string) -> bool {
    if len(path)==0 || len(path)>=256 || path[0]=='/' || strings.contains(path,"..") do return false
    for i in 0..<len(path) {
        if path[i]<32 || path[i]==':' || path[i]=='\\' do return false
    }
    return true
}

include :: proc(s: ^Source,path: string,depth: int) -> bool {
    if depth>=len(s.stack) || s.includes>=256 do return fail(s,"include limit")
    if !valid_path(path) do return fail(s,"bad include path")
    for name in s.stack[:depth] {
        if strings.equal_fold(name,path) do return fail(s,"recursive include")
    }
    if s.library.read==nil do return fail(s,"missing script reader")
    data,ok := s.library.read(s.library.host,path)
    if !ok do return fail(s,"file not found")
    s.includes += 1
    s.stack[depth] = path
    old := s.file
    s.file = path
    if !process(s,data,depth,false) do return false
    s.file = old
    return true
}

directive :: proc(s: ^Source,line: []Token,depth: int,active: ^bool,conds: ^[dynamic]Condition) -> bool {
    if len(line)==0 do return fail(s,"empty directive")
    op,args := line[0].text,line[1:]
    switch op {
    case "if","ifdef","ifndef","elif":
        c := Condition{parent=active^}
        if op=="elif" {
            if len(conds)==0 do return fail(s,"unexpected elif")
            c = pop(conds)
            if c.had_else do return fail(s,"elif after else")
        }
        if len(conds)>=64 do return fail(s,"conditional depth limit")
        active^ = false
        if c.parent && !c.matched {
            if op=="ifdef" || op=="ifndef" {
                if len(args)!=1 || args[0].kind!=.Name do return fail(s,"expected name")
                active^ = (args[0].text in s.macros) == (op=="ifdef")
            } else {
                value,ok := evaluate(s,args,false)
                if !ok do return false
                active^ = value.i!=0
            }
            c.matched = active^
        }
        append(conds,c)
    case "else","endif":
        if len(conds)==0 do return fail(s,"unmatched conditional")
        c := pop(conds)
        active^ = c.parent
        if op=="else" {
            if c.had_else do return fail(s,"duplicate else")
            c.had_else = true
            active^ = active^ && !c.matched
            append(conds,c)
        }
    case:
        if !active^ do return true
        switch op {
        case "define": return define(s,args)
        case "undef":
            if len(args)!=1 || args[0].kind!=.Name do return fail(s,"bad undef")
            if m,ok:=s.macros[args[0].text]; ok {
                delete(m.body)
                delete_key(&s.macros,args[0].text)
            }
        case "include":
            if len(args)==1 && args[0].kind==.String {
                path := args[0].text
                return include(s,path[1:len(path)-1],depth+1)
            }
            if len(args)<3 || args[0].text!="<" || args[len(args)-1].text!=">" do return fail(s,"bad include")
            buf: [256]byte
            n := 0
            for t in args[1:len(args)-1] {
                if n+len(t.text)>=len(buf) do return fail(s,"include name too long")
                n += copy(buf[n:],t.text)
            }
            return include(s,keep(s,string(buf[:n])),depth+1)
        case "eval","evalfloat": return emit_value(s,args,op=="evalfloat")
        case "pragma":
        case "error": return fail(s,"#error")
        case: return fail(s,"unknown directive")
        }
    }
    return true
}

process :: proc(s: ^Source,data: string,depth: int,raw: bool) -> bool {
    if len(data)>4<<20 do return fail(s,"script too large")
    l := Lexer{src=s,text=keep(s,data),line=1}
    input: [dynamic]Token
    defer delete(input)
    t: Token
    for lex(&l,&t) {
        if !budget(s) do return false
        if raw do append(&s.tokens,t)
        else do append(&input,t)
    }
    if raw || s.problem!="" do return s.problem==""
    r := Stream{input=input[:]}
    defer delete(r.pending)
    conds: [dynamic]Condition
    defer delete(conds)
    active := true
    line: [dynamic]Token
    defer delete(line)
    for {
        token := take(&r)
        if token.kind==.Invalid do break
        s.line = token.line
        if token.text=="#" {
            clear(&line)
            end := token.line
            for {
                arg := take(&r)
                if arg.kind==.Invalid do break
                if arg.line>end {
                    append(&r.pending,arg)
                    break
                }
                if arg.text=="\\" do end += 1
                else do append(&line,arg)
            }
            if !directive(s,line[:],depth,&active,&conds) do return false
            continue
        }
        if !active do continue
        if token.text=="$" {
            op := take(&r).text
            if (op!="evalint" && op!="evalfloat") || take(&r).text!="(" do return fail(s,"bad dollar directive")
            clear(&line)
            level := 1
            for level>0 {
                arg := take(&r)
                if arg.kind==.Invalid do return fail(s,"unfinished expression")
                if arg.text=="(" do level += 1
                if arg.text==")" do level -= 1
                if level>0 do append(&line,arg)
            }
            if !emit_value(s,line[:],op=="evalfloat") do return false
            continue
        }
        if m,ok:=s.macros[token.text]; ok {
            if !expand(s,&r,m,token) do return false
        } else if !emit(s,token) do return false
    }
    return len(conds)==0 || fail(s,"missing endif")
}

// Tokens and diagnostics live until destroy, including text from includes.
load :: proc(s: ^Source,lib: ^Library,path: string,raw := false) -> bool {
    destroy(s)
    if !valid_path(path) do return fail(s,"bad script path")
    s.library,s.file = lib,keep(s,path)
    if s.problem!="" do return false
    if !raw {
        for d in lib.defines {
            if !process(s,d,0,false) do return false
        }
        return include(s,s.file,0)
    }
    if lib.read==nil do return fail(s,"missing script reader")
    text,ok := lib.read(lib.host,path)
    if !ok do return fail(s,"missing script")
    return process(s,text,0,true)
}
