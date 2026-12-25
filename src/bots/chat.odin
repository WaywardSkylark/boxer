// SPDX-License-Identifier: GPL-2.0-or-later
// Derived from be_ai_chat.c.
// Copyright (C) 1999-2005 Id Software, Inc.
package bots

import "core:strings"
import "core:fmt"

// All ranges borrow the preprocessed tokens. A failed reload leaves live ranges intact.
Line :: struct { encoded: [256]byte, until: f32 }
Group :: struct { name: string, first,count: int, keys: []Token, priority: f32 }
Book :: struct { source: Source, groups: [dynamic]Group, lines: [dynamic]Line }
Pattern :: struct { mask,kind,sub: int, parts: []Token }
Syn :: struct { text: string, weight: f32 }
Syn_Set :: struct { mask,first: int, total: f32, count: int }
Dialog :: struct {
    rnd,replies: Book,
    syn,match: Source,
    sets: [dynamic]Syn_Set,
    words: [dynamic]Syn,
    patterns: [dynamic]Pattern,
}
Console_Message :: struct { id,kind: int, time: f32, text: [256]byte }
Chat_State :: struct {
    book: Book,
    client,gender,serial: int,
    name: [32]byte,
    message: [256]byte,
    queue: [dynamic]Console_Message,
}
Variables :: [8]string
Match :: struct { kind,sub: int, vars: Variables }

free_book :: proc(b: ^Book) {
    destroy(&b.source)
    delete(b.groups)
    delete(b.lines)
    b^ = {}
}
free_dialog :: proc(d: ^Dialog) {
    free_book(&d.rnd)
    free_book(&d.replies)
    destroy(&d.syn)
    destroy(&d.match)
    delete(d.words)
    delete(d.sets)
    delete(d.patterns)
    d^ = {}
}
free_chat :: proc(cs: ^Chat_State) {
    free_book(&cs.book)
    delete(cs.queue)
    cs^ = {}
}

queue_message :: proc(lib: ^Library,cs: ^Chat_State,kind: int,text: string) {
    if len(cs.queue)>=1024 do return
    cs.serial = cs.serial%8192+1
    m := Console_Message{id=cs.serial,kind=kind,time=lib.nav.time}
    copy(m.text[:255],text)
    append(&cs.queue,m)
}
remove_message :: proc(cs: ^Chat_State,id: int) {
    for m,i in cs.queue {
        if m.id==id {
            ordered_remove(&cs.queue,i)
            return
        }
    }
}

until_token :: proc(s: ^Source,end: string) -> ([]Token,bool) {
    start := s.cursor
    for s.cursor<len(s.tokens) {
        if check(s,end) do return s.tokens[start:s.cursor-1],true
        s.cursor += 1
    }
    return nil,fail(s,"unfinished chat rule")
}
read_lines :: proc(b: ^Book,g: Group,keep: bool) -> bool {
    s := &b.source
    group := g
    group.first = len(b.lines)
    if !expect(s,"{") do return false
    for !check(s,"}") {
        parts,ok := until_token(s,";")
        if !ok || len(parts)==0 || len(parts)>512 do return false
        line := Line{until=-40}
        if len(parts)%2==0 do return false
        n := 0
        for t,i in parts {
            if i%2==1 {
                if t.text!="," do return false
                continue
            }
            buf: [256]byte
            value := inside(t)
            #partial switch t.kind {
            case .String:
            case .Name:
                if len(t.text)>252 do return false
                value = fmt.bprintf(buf[:],"\x01r%s\x01",t.text)
            case .Number:
                if t.subtype&INTEGER==0 || t.integer>=8 do return false
                value = fmt.bprintf(buf[:],"\x01v%d\x01",t.integer)
            case: return false
            }
            if n+len(value)>255 do return false
            n += copy(line.encoded[n:],value)
        }
        if keep {
            append(&b.lines,line)
            group.count += 1
        }
    }
    if keep do append(&b.groups,group)
    return true
}
load_chat :: proc(lib: ^Library,cs: ^Chat_State,path,name: string) -> bool {
    b: Book
    defer free_book(&b)
    s := &b.source
    if !load(s,lib,path) do return false
    for s.cursor<len(s.tokens) {
        if !expect(s,"chat") do return false
        who,ok := string_token(s)
        if !ok || !expect(s,"{") do return false
        keep := strings.equal_fold(who,name)
        for !check(s,"}") {
            if !expect(s,"type") do return false
            key,valid := string_token(s)
            if !valid || !read_lines(&b,Group{name=key},keep) do return false
        }
        if keep {
            cs.book,b = b,cs.book
            return true
        }
    }
    return false
}

read_sets :: proc(d: ^Dialog,mask,depth: int) -> bool {
    s := &d.syn
    if depth>32 do return false
    for s.cursor<len(s.tokens) {
        if depth>0 && check(s,"}") do return true
        if !check(s,"[") {
            n,ok := integer_token(s)
            if !ok || !expect(s,"{") || !read_sets(d,mask|n,depth+1) do return false
            continue
        }
        group := Syn_Set{mask=mask,first=len(d.words)}
        for {
            if !expect(s,"(") do return false
            text,ok := string_token(s)
            if !ok || !expect(s,",") do return false
            value,valid := float_token(s)
            if !valid || !expect(s,")") do return false
            append(&d.words,Syn{text,value})
            group.count += 1
            group.total += value
            if check(s,"]") do break
            if !expect(s,",") do return false
        }
        if group.count<2 do return false
        append(&d.sets,group)
    }
    return depth==0
}

load_dialog :: proc(lib: ^Library) -> bool {
    d: Dialog
    defer free_dialog(&d)
    if !load(&d.syn,lib,"syn.c") || !read_sets(&d,0,0) do return false
    s := &d.match
    if !load(s,lib,"match.c") do return false
    for s.cursor<len(s.tokens) {
        mask,ok := integer_token(s)
        if !ok || !expect(s,"{") do return false
        for !check(s,"}") {
            p,found := until_token(s,"=")
            if !found || !expect(s,"(") do return false
            kind,v := integer_token(s)
            if !v || !expect(s,",") do return false
            sub,u := integer_token(s)
            if !u || !expect(s,")") || !expect(s,";") do return false
            append(&d.patterns,Pattern{mask,kind,sub,p})
        }
    }
    s = &d.rnd.source
    if !load(s,lib,"rnd.c") do return false
    for s.cursor<len(s.tokens) {
        t,ok := next(s)
        if !ok || !expect(s,"=") || !read_lines(&d.rnd,Group{name=t.text},true) do return false
    }
    s = &d.replies.source
    if !load(s,lib,"rchat.c") do return false
    for s.cursor<len(s.tokens) {
        if !expect(s,"[") do return false
        keys,ok := until_token(s,"]")
        if !ok || !expect(s,"=") do return false
        priority,valid := float_token(s)
        if !valid || !read_lines(&d.replies,Group{keys=keys,priority=priority},true) do return false
    }
    lib.ai.dialog,d = d,lib.ai.dialog
    return true
}

inside :: proc(t: Token) -> string {
    if t.kind!=.String || len(t.text)<2 do return ""
    return t.text[1:len(t.text)-1]
}
contains_text :: proc(text,key: string,sensitive := false) -> int {
    for i in 0..=len(text)-len(key) {
        part := text[i:i+len(key)]
        if sensitive ? part==key : strings.equal_fold(part,key) do return i
    }
    return -1
}
delimiter :: proc(c: byte) -> bool { return c==' ' || c=='.' || c==',' || c=='!' }
word :: proc(text,key: string,reply := false) -> int {
    // Reply rules may match an empty word between delimiters. Synonym
    // replacement still needs a nonempty search term to make progress.
    if key=="" && !reply do return -1
    // The reference advances one byte before looking for the next
    // separator. Consecutive punctuation and space can skip a word.
    for i:=0; i+len(key)<=len(text); i+=1 {
        if i!=0 {
            for i<len(text) && !delimiter(text[i]) do i += 1
            i += 1
        }
        j := i+len(key)
        if j>len(text) do break
        if (j==len(text) || delimiter(text[j])) && strings.equal_fold(text[i:j],key) do return i
    }
    return -1
}

match_parts :: proc(parts: []Token,text: string,vars: ^Variables) -> bool {
    pos,last := 0,-1
    for i:=0; i<len(parts); {
        t := parts[i]
        if t.kind==.Number {
            if t.integer>=8 do return false
            last = int(t.integer)
            i += 1
        } else {
            found := false
            for {
                if i>=len(parts) || parts[i].kind!=.String do return false
                key := inside(parts[i])
                if !found {
                    index := contains_text(text[pos:],key)
                    if index==0 || (index>0 && last>=0) {
                        if last>=0 && key!="" {
                            vars[last] = text[pos:pos+index]
                            last = -1
                        }
                        pos += index+len(key)
                        found = true
                    }
                }
                i += 1
                if i>=len(parts) || parts[i].text!="|" do break
                i += 1
            }
            if !found do return false
        }
        if i<len(parts) && parts[i].text!="," do return false
        i += 1
    }
    if last>=0 do vars[last] = text[pos:]
    return last>=0 || pos==len(text)
}
find_match :: proc(lib: ^Library,message: string,mask: int) -> (Match,bool) {
    text := strings.trim_right(message[:min(len(message),255)],"\n")
    for p in lib.ai.dialog.patterns {
        m := Match{kind=p.kind,sub=p.sub}
        if p.mask&mask!=0 && match_parts(p.parts,text,&m.vars) do return m,true
    }
    return {},false
}

unify_spaces :: proc(buf: []byte) -> string {
    n := 0
    gap := false
    for c in buf {
        if c==0 do break
        if (c>='a' && c<='z') || (c>='A' && c<='Z') || (c>='0' && c<='9') || strings.index_byte("()?:'/,.[]-_+=",c)>=0 {
            if gap {
                buf[n] = ' '
                n += 1
                gap = false
            }
            buf[n] = c
            n += 1
        } else do gap = n>0
    }
    if n<len(buf) do buf[n] = 0
    return string(buf[:n])
}

synonyms :: proc(lib: ^Library,buf: []byte,size,mask: int,weighted := false) -> string {
    d := &lib.ai.dialog
    n := size
    for group in d.sets {
        if group.mask&mask==0 do continue
        words := d.words[group.first:group.first+group.count]
        pick := 0
        if weighted {
            weight := random(lib)*group.total
            if weight==0 do continue
            total := f32(0)
            pick = -1
            for v,i in words {
                total += v.weight
                if total>weight {
                    pick = i
                    break
                }
            }
            if pick<0 do continue
        }
        replacement := words[pick].text
        for v,i in words {
            if i==pick do continue
            for pos:=0; pos<n; {
                start := word(string(buf[pos:n]),v.text)
                if start<0 do break
                start += pos
                end := start+len(v.text)
                delta := len(replacement)-len(v.text)
                if n+delta>len(buf) do break
                // Don't turn an already expanded phrase into two copies.
                covered := false
                for from:=0; from<=start; {
                    k := word(string(buf[from:n]),replacement)
                    if k<0 do break
                    k += from
                    if k<=start && start<k+len(replacement) {
                        covered = true
                        break
                    }
                    from = k+1
                }
                if covered {
                    pos = start+len(replacement)
                    continue
                }
                copy(buf[end+delta:n+delta],buf[end:n])
                copy(buf[start:],replacement)
                n += delta
                pos = end+delta
            }
        }
    }
    if n<len(buf) do buf[n] = 0
    return string(buf[:n])
}

group_named :: proc(b: ^Book,key: string) -> Group {
    #reverse for g in b.groups {
        if strings.equal_fold(g.name,key) do return g
    }
    return {}
}

choose_line :: proc(lib: ^Library,b: ^Book,g: Group,reply: bool) -> ^Line {
    lines := b.lines[g.first:g.first+g.count]
    now := lib.nav.time
    oldest: ^Line
    n := 0
    #reverse for &line in lines {
        if line.until<=now do n += 1
        if oldest==nil || line.until<oldest.until do oldest = &line
    }
    if n==0 && !reply do return oldest
    choice := int(random(lib)*f32(n))
    #reverse for &line in lines {
        // The reply loop decrements before the recent-message check.
        if !reply && line.until>now do continue
        if choice==0 {
            if !reply do line.until = now+20
            return &line
        }
        choice -= 1
    }
    return nil
}

// Expand one layer per pass, so adjacent random phrases consume their
// draws before nested phrases and before the next synonym pass.
construct :: proc(lib: ^Library,cs: ^Chat_State,line: ^Line,mask,vmask: int,vars: Variables) -> bool {
    if line==nil do return false
    book := &lib.ai.dialog.rnd
    src := line.encoded
    for pass in 0..<10 {
        out: [256]byte
        n := 0
        pending := false
        for i:=0; i<255 && src[i]!=0; {
            if src[i]!=1 {
                if n>=255 do return false
                out[n] = src[i]
                n += 1
                i += 1
                continue
            }
            end := i+2
            for end<255 && src[end]!=1 do end += 1
            if end>=255 do return false
            key := string(src[i+2:end])
            buf: [256]byte
            value: string
            switch src[i+1] {
            case 'r':
                g := group_named(book,key)
                if g.count==0 do return false
                k := int(random(lib)*f32(g.count))
                if k>=g.count do return false
                value = cstring_view(book.lines[g.first+g.count-1-k].encoded[:])
                pending = true
            case 'v':
                if len(key)!=1 || key[0]<'0' || key[0]>'7' do return false
                m := copy(buf[:255],vars[key[0]-'0'])
                value = reply_synonyms(lib,buf[:255],m,vmask)
            case: return false
            }
            if n+len(value)>255 do return false
            n += copy(out[n:],value)
            i = end+1
        }
        result := synonyms(lib,out[:255],n,mask,true)
        if len(result)<255 do out[len(result)] = 0
        if !pending {
            cs.message = out
            return true
        }
        src = out
    }
    return false
}

initial_chat :: proc(lib: ^Library,cs: ^Chat_State,key: string,mask: int,vars: Variables={}) -> bool {
    line := choose_line(lib,&cs.book,group_named(&cs.book,key),false)
    return construct(lib,cs,line,mask,0,vars)
}
cstring_view :: proc(buf: []byte) -> string {
    for c,i in buf {
        if c==0 do return string(buf[:i])
    }
    return string(buf)
}
reply_keys :: proc(cs: ^Chat_State,keys: []Token,text: string,vars: ^Variables) -> bool {
    found := false
    name := cstring_view(cs.name[:])
    for i:=len(keys)-1; i>=0; i-=1 {
        t := keys[i]
        hit := false
        switch t.text {
        case ",": continue
        case "name": hit = contains_text(text,name)>=0
        case "it": hit = cs.gender==0
        case "female": hit = cs.gender==1
        case "male": hit = cs.gender==2
        case ")",">":
            end := i
            open := t.text==")" ? "(" : "<"
            for i>=0 && keys[i].text!=open do i -= 1
            if i<0 do return false
            if open=="(" do hit = match_parts(keys[i+1:end],text,vars)
            else {
                for v in keys[i+1:end] {
                    if v.kind==.String && contains_text(inside(v),name)>=0 do hit = true
                }
            }
        case: hit = word(text,inside(t),true)>=0
        }
        if i>0 && (keys[i-1].text=="&" || keys[i-1].text=="!") {
            i -= 1
            if hit!=(keys[i].text=="&") do return false
        } else if hit do found = true
    }
    return found
}

reply_chat :: proc(lib: ^Library,cs: ^Chat_State,text: string,mask,vmask: int,values: Variables={}) -> bool {
    b := &lib.ai.dialog.replies
    vars,best_vars: Variables
    priority := -1
    best: ^Line
    #reverse for g in b.groups {
        if reply_keys(cs,g.keys,text,&vars) && g.priority>f32(priority) {
            if line:=choose_line(lib,b,g,true); line!=nil {
                best,best_vars,priority = line,vars,int(g.priority)
            }
        }
    }
    if best==nil do return false
    best.until = lib.nav.time+20
    for v,i in values {
        if v!="" do best_vars[i] = v
    }
    return construct(lib,cs,best,mask,vmask,best_vars)
}

take_chat :: proc(cs: ^Chat_State,dst: []byte) -> string {
    n := 0
    for c in cs.message {
        if c==0 || n+1>=len(dst) do break
        if c!='~' {
            dst[n] = c
            n += 1
        }
    }
    if n<len(dst) do dst[n] = 0
    cs.message = {}
    return string(dst[:n])
}
enter_chat :: proc(lib: ^Library,cs: ^Chat_State,to,mode: int) {
    text: [256]byte
    buf: [300]byte
    msg := take_chat(cs,text[:])
    if msg=="" do return
    if mode==2 do command(lib,cs.client,fmt.bprintf(buf[:],"tell %d %s",to,msg))
    else do say(lib,cs.client,msg,mode==1)
}

reply_synonyms :: proc(lib: ^Library,buf: []byte,size,mask: int) -> string {
    n := size
    d := &lib.ai.dialog
    for i:=0; i<n; {
        for i<n && buf[i]<=' ' do i += 1
        sets: for g in d.sets {
            if g.mask&mask==0 do continue
            replacement := d.words[g.first].text
            for v in d.words[g.first+1:g.first+g.count] {
                if word(string(buf[i:n]),v.text)!=0 || word(string(buf[i:n]),replacement)==0 do continue
                delta := len(replacement)-len(v.text)
                if n+delta>len(buf) do break sets
                copy(buf[i+len(replacement):n+delta],buf[i+len(v.text):n])
                copy(buf[i:],replacement)
                n += delta
                break sets
            }
        }
        for i<n && buf[i]>' ' do i += 1
    }
    return string(buf[:n])
}
