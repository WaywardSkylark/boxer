// SPDX-License-Identifier: GPL-2.0-or-later
package server

import b "../bots"
import "../core"
import "../vm"

Bot_Token :: struct { kind,subtype,integer: i32, number: f32, text: [1024]byte }
bot_parser :: proc(s: ^Server,m: ^vm.Module,a: [16]i32) -> (result: i32,err: core.Kind) {
    op,x,y,z := a[0],a[1],a[2],a[3]
    pool := &s.bots.sources
    if op==578 {
        name := guest_string(m,x) or_return
        id := b.allocate(pool)
        if id!=0 {
            if b.load(pool[id],&s.bots.lib,name) do return i32(id),.None
            b.destroy(pool[id])
            b.release(pool,id)
        }
        return 0,.None
    }
    src := b.lookup(pool,int(x))
    if src==nil do return 0,.None
    switch op {
    case 579:
        b.destroy(src)
        b.release(pool,int(x))
    case 580:
        out := pointer(m,y,Bot_Token) or_return
        t,ok := b.next(src)
        if !ok do return 0,.None
        out^ = {kind=i32(t.kind),subtype=i32(t.subtype),integer=i32(t.integer),number=t.number}
        copy(out.text[:1023],t.kind==.String ? b.inside(t) : t.text)
    case 581:
        line := pointer(m,z,i32) or_return
        line^ = i32(src.line)
        put_text(m,y,i32(len(src.file)+1),src.file) or_return
    }
    return 1,.None
}

Bot_Message :: struct { id: i32, time: f32, kind: i32, text: [256]byte }
Bot_Match :: struct {
    text: [256]byte, kind,sub: i32,
    vars: [8]struct { offset: i8, length: i32 },
}
#assert(size_of(Bot_Match)==328)

chat_service :: proc(s: ^Server,m: ^vm.Module,a: [16]i32,lib: ^b.Library) -> (result: i32,err: core.Kind) {
    op,x,y,z := a[0],a[1],a[2],a[3]
    pool := &lib.ai.chats
    cs := b.lookup(pool,int(x))
    switch op {
    case 507: return i32(b.allocate(pool)),.None
    case 508: b.release(pool,int(x))
    case 517:
        text := guest_string(m,x) or_return
        key := guest_string(m,y) or_return
        return i32(b.contains_text(text,key,z!=0)),.None
    case 518:
        text := guest_string(m,x) or_return
        out := pointer(m,y,Bot_Match) or_return
        match,ok := b.find_match(lib,text,int(z))
        if !ok do return 0,.None
        value := Bot_Match{kind=i32(match.kind),sub=i32(match.sub)}
        n := copy(value.text[:255],text)
        for n>0 && value.text[n-1]=='\n' { n-=1; value.text[n]=0 }
        for v,i in match.vars {
            value.vars[i].offset = -1
            if v=="" do continue
            index := uintptr(raw_data(v))-uintptr(raw_data(text))
            if index<=127 do value.vars[i] = {i8(index),i32(len(v))}
        }
        out^ = value
        return 1,.None
    case 519:
        match := pointer(m,x,Bot_Match) or_return
        text := ""
        if y>=0 && y<8 {
            v := match.vars[y]
            start := int(v.offset)
            if start>=0 && v.length>=0 && start+int(v.length)<=256 do text = string(match.text[start:start+int(v.length)])
        }
        return 0,put_text(m,z,a[4],text)
    case 520,521:
        text := guest_string(m,x) or_return
        if op==520 {
            buf := vm.span(m,x,len(text)+1) or_return
            b.unify_spaces(buf)
        } else {
            buf: [256]byte
            n := copy(buf[:255],text)
            val := b.synonyms(lib,buf[:255],n,int(y))
            put_text(m,x,i32(len(val)+1),val) or_return
        }
    case:
        if cs==nil do return 0,.None
        switch op {
        case 509:
            text := guest_string(m,z) or_return
            b.queue_message(lib,cs,int(y),text)
        case 510: b.remove_message(cs,int(y))
        case 511:
            if len(cs.queue)==0 do return 0,.None
            out := pointer(m,y,Bot_Message) or_return
            entry := cs.queue[0]
            out^ = {i32(entry.id),entry.time,i32(entry.kind),entry.text}
            return out.id,.None
        case 512: return i32(len(cs.queue)),.None
        case 513,514:
            text := guest_string(m,y) or_return
            vars: b.Variables
            for &v,i in vars {
                addr := a[i+(op==513 ? 4 : 5)]
                if addr!=0 do v = guest_string(m,addr) or_return
            }
            if op==513 do b.initial_chat(lib,cs,text,int(z),vars)
            else do return i32(b.reply_chat(lib,cs,text,int(z),int(a[4]),vars)),.None
        case 515: return i32(len(b.cstring_view(cs.message[:]))),.None
        case 516: b.enter_chat(lib,cs,int(y),int(z))
        case 522:
            path := guest_string(m,y) or_return
            name := guest_string(m,z) or_return
            return i32(!b.load_chat(lib,cs,path,name)),.None
        case 523: cs.gender = int(y)
        case 524:
            name := guest_string(m,y) or_return
            cs.client,cs.name = int(z),{}
            copy(cs.name[:31],name)
        case 569:
            key := guest_string(m,y) or_return
            return i32(b.group_named(&cs.book,key).count),.None
        case 570:
            buf: [256]byte
            return 0,put_text(m,y,z,b.take_chat(cs,buf[:]))
        }
    }
    return 0,.None
}
