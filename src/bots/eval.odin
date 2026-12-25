// SPDX-License-Identifier: GPL-2.0-or-later
// Portions adapted from Quake III Arena. Copyright (C) 1999-2005 Id Software, Inc.
package bots

import "core:fmt"

Value :: struct { i: i64, f: f32 }
Expression :: struct { tokens: []Token, floating: bool }

priority :: proc(op: string) -> int {
    switch op {
    case "*","/","%": return 15
    case "+","-": return 14
    case "<<",">>": return 13
    case ">=","<=",">","<": return 12
    case "==","!=": return 11
    case "&": return 10
    case "^": return 9
    case "|": return 8
    case "&&": return 7
    case "||": return 6
    case "?": return 5
    }
    return 0
}

truth :: proc(b: bool) -> Value {
    if b do return {1,1}
    return {}
}

binary :: proc(a,b: Value,op: string,fp: bool) -> (Value,bool) {
    x,y := a.i,b.i
    p,q := a.f,b.f
    switch op {
    case "+": return {x+y,p+q},true
    case "-": return {x-y,p-q},true
    case "*": return {x*y,p*q},true
    case "/":
        // The original keeps both accumulators, and checks both divisors.
        if y==0 || q==0 || x==min(i64) && y== -1 do return {},false
        return {x/y,p/q},true
    case "==": return truth(fp ? p==q : x==y),true
    case "!=": return truth(fp ? p!=q : x!=y),true
    case ">=": return truth(fp ? p>=q : x>=y),true
    case "<=": return truth(fp ? p<=q : x<=y),true
    case ">": return truth(fp ? p>q : x>y),true
    case "<": return truth(fp ? p<q : x<y),true
    case "&&": return truth(fp ? p!=0 && q!=0 : x!=0 && y!=0),true
    case "||": return truth(fp ? p!=0 || q!=0 : x!=0 || y!=0),true
    }
    if fp do return {},false
    switch op {
    case "%":
        if y==0 || x==min(i64) && y== -1 do return {},false
        return {x%y,p},true
    case "&": return {x&y,p},true
    case "|": return {x|y,p},true
    case "^": return {x~y,p},true
    case "<<",">>":
        if y<0 || y>=64 do return {},false
        return {op=="<<" ? x<<uint(y) : x>>uint(y),p},true
    }
    return {},false
}

consume :: proc(e: ^Expression,text: string) -> bool {
    if len(e.tokens)==0 || e.tokens[0].text!=text do return false
    e.tokens = e.tokens[1:]
    return true
}

expression :: proc(e: ^Expression,minimum,depth: int) -> (Value,bool) {
    if depth>=64 || len(e.tokens)==0 do return {},false
    first := e.tokens[0]
    e.tokens = e.tokens[1:]
    a: Value
    ok: bool
    switch first.text {
    case "(":
        a,ok = expression(e,1,depth+1)
        if !ok || !consume(e,")") do return {},false
    case "-","!","~":
        a,ok = expression(e,16,depth+1)
        if !ok do return {},false
        switch first.text {
        case "-": a = {-a.i,-a.f}
        case "!": a = truth(e.floating ? a.f==0 : a.i==0)
        case "~":
            if e.floating do return {},false
            a.i = ~a.i
        }
    case:
        if first.kind!=.Number do return {},false
        a = {i64(first.integer),first.number}
    }
    for len(e.tokens)>0 {
        op := e.tokens[0].text
        prec := priority(op)
        if prec<minimum do break
        e.tokens = e.tokens[1:]
        if op=="?" {
            left,valid := expression(e,1,depth+1)
            if !valid || !consume(e,":") do return {},false
            right,good := expression(e,1,depth+1)
            if !good do return {},false
            a = (e.floating ? a.f!=0 : a.i!=0) ? left : right
        } else {
            b,valid := expression(e,prec+1,depth+1)
            if !valid do return {},false
            a,ok = binary(a,b,op,e.floating)
            if !ok do return {},false
        }
    }
    return a,true
}

evaluate :: proc(s: ^Source,args: []Token,fp: bool) -> (Value,bool) {
    r := Stream{input=args}
    defer delete(r.pending)
    tokens: [dynamic]Token
    defer delete(tokens)
    for {
        t := take(&r)
        if t.kind==.Invalid do break
        if t.text=="defined" {
            name := take(&r)
            parens := name.text=="("
            if parens do name = take(&r)
            if name.kind!=.Name || parens && take(&r).text!=")" do return {},fail(s,"invalid defined")
            v := truth(name.text in s.macros)
            t = Token{kind=.Number,integer=u64(v.i),number=v.f}
        } else if t.kind==.Name {
            m,found := s.macros[t.text]
            if !found do return {},fail(s,"undefined expression name")
            if !expand(s,&r,m,t) do return {},false
            continue
        }
        if len(tokens)>=256 do return {},fail(s,"expression too long")
        append(&tokens,t)
    }
    e := Expression{tokens[:],fp}
    result,ok := expression(&e,1,0)
    if !ok || len(e.tokens)!=0 do return {},fail(s,"invalid expression")
    return result,true
}

emit_value :: proc(s: ^Source,args: []Token,fp: bool) -> bool {
    v,ok := evaluate(s,args,fp)
    if !ok do return false
    t := Token{kind=.Number,line=s.line,subtype=DECIMAL|LONG}
    buf: [80]byte
    if fp {
        t.subtype |= FLOAT
        t.number = abs(v.f)
        if !(t.number<18446744073709551616.0) do return fail(s,"float out of range")
        t.integer = u64(t.number)
        t.text = keep(s,fmt.bprintf(buf[:],"%.2f",t.number))
    } else {
        t.subtype |= INTEGER
        t.integer = u64(abs(v.i))
        t.number = f32(t.integer)
        t.text = keep(s,fmt.bprintf(buf[:],"%d",t.integer))
    }
    if s.problem!="" do return false
    if fp ? v.f<0 : v.i<0 do emit(s,Token{kind=.Punctuation,subtype=30,text="-",line=s.line})
    return emit(s,t)
}
