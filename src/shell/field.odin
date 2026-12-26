// SPDX-License-Identifier: GPL-2.0-or-later
// Portions adapted from Quake III Arena. Copyright (C) 1999-2005 Id Software, Inc.
package shell

import "core:strings"
import "core:slice"
import "../client"
import "../files"
import sv "../server"
import c "../console"

Field :: struct {
    data: [256]byte,
    length,cursor,offset,width:int,
}

text :: proc(f:^Field) -> string {
    return string(f.data[:f.length])
}

position :: proc(f:^Field,i:int) {
    f.cursor=clamp(i,0,f.length)
    f.offset=clamp(f.offset,max(0,f.cursor-f.width+1),f.cursor)
}

erase :: proc(f:^Field,i:int) {
    if i<0 || i>=f.length do return
    copy(f.data[i:],f.data[i+1:f.length])
    f.length-=1
    f.data[f.length]=0
    position(f,min(i,f.cursor))
}

type_char :: proc(f:^Field,ch:byte,overwrite:bool) {
    switch ch {
    case 1: position(f,0)
    case 3: f^=Field{width=f.width}
    case 5: position(f,f.length)
    case 8: erase(f,f.cursor-1)
    case:
        if ch<32 || f.cursor>=len(f.data)-2 do return
        if !overwrite {
            if f.length>=len(f.data)-2 do return
            copy(f.data[f.cursor+1:],f.data[f.cursor:f.length])
        }
        if !overwrite || f.cursor==f.length do f.length+=1
        f.data[f.cursor]=ch
        position(f,f.cursor+1)
    }
}

edit_key :: proc(f:^Field,k:int,overwrite:^bool) {
    switch key_name(k) {
    case "DEL": erase(f,f.cursor)
    case "RIGHTARROW": position(f,f.cursor+1)
    case "LEFTARROW": position(f,f.cursor-1)
    case "HOME": position(f,0)
    case "END": position(f,f.length)
    case "INS": overwrite^= !overwrite^
    }
}

player_count :: proc(x:^client.Client)->int {
    if x==nil || x.state<.Primed do return 0
    return clamp(int(c.integer(client.field(x.config[0],"sv_maxclients"))),0,64)
}

// Match the console's escaped representation for spaces in player names.
player_name :: proc(x:^client.Client,i:int,buf:[]byte,escaped:bool)->string {
    clean:[32]byte
    name:=sv.clean(client.field(x.config[544+i],"n"),clean[:])
    n:=0
    for j in 0..<len(name) {
        if escaped && name[j]==' ' {
            n+=copy(buf[n:],"\\0x20")
        } else if n<len(buf) {
            buf[n]=name[j]
            n+=1
        }
    }
    return string(buf[:n])
}

complete :: proc(con:^c.Console,f:^Field,autochat:bool) {
    if f.length==0 do return
    if autochat && f.data[0]!='\\' {
        if f.data[0]!='/' {
            if f.length==len(f.data)-1 do return
            copy(f.data[1:],f.data[:f.length])
            f.length+=1
        }
        f.data[0]='\\'
        position(f,f.length)
    }
    src:=text(f)
    if j:=strings.last_index_byte(src,';'); j>=0 do src=src[j+1:]
    src=strings.trim_left(src," \"/\\")
    head,_:=strings.split_by_byte_iterator(&src,' ')
    demos:=c.same(head,"demo") && (len(src)>0 || strings.has_suffix(text(f)," "))
    args:=demos || (head!="" && len(src)>0)
    keys:=args && (c.same(head,"bind") || c.same(head,"unbind"))
    prefix:=head
    if args {
        prefix=strings.trim_left(src," ")
        if strings.index_byte(prefix,' ')>=0 do return
    }
    if !demos && (prefix=="" || strings.has_suffix(text(f)," ")) do return
    matches:[dynamic]string
    defer delete(matches)
    players:[64][160]byte
    names:[dynamic]string
    defer files.free_list(names)
    if demos {
        if con.host==nil do return
        x:=(cast(^Shell)con.host).connection
        if x==nil || x.fs==nil do return
        names=files.list(x.fs,"demos","",true)
        for name in names {
            if len(name)<len(prefix) || !c.same(name[:len(prefix)],prefix) do continue
            if strings.contains_any(name,";\"\r\n") do continue
            if strings.contains(strings.to_lower(name,context.temp_allocator),".dm_") do append(&matches,name)
        }
        slice.sort(matches[:])
    } else if args && c.same(head,"sayto") {
        if con.host==nil do return
        x:=(cast(^Shell)con.host).connection
        for i in 0..<player_count(x) {
            if i==int(x.number) do continue
            name:=player_name(x,i,players[i][:],true)
            if len(name)>=len(prefix) && c.same(name[:len(prefix)],prefix) do append(&matches,name)
        }
        slice.sort(matches[:])
    } else if keys {
        for name in KEY_NAMES {
            if len(name)>=len(prefix) && c.same(name[:len(prefix)],prefix) do append(&matches,name)
        }
    } else {
        if !args || c.same(head,"rcon") {
            for cmd in con.commands {
                if len(cmd.name)>=len(prefix) && c.same(cmd.name[:len(prefix)],prefix) do append(&matches,cmd.name)
            }
        }
        for v:=con.first; v!=nil; v=v.next {
            if con.remote && v.host_only do continue
            if len(v.name)>=len(prefix) && c.same(v.name[:len(prefix)],prefix) do append(&matches,v.name)
        }
    }
    if len(matches)==0 do return
    common:=matches[0]
    for name in matches[1:] {
        n:=min(len(common),len(name))
        for n>0 && !c.same(common[:n],name[:n]) do n-=1
        common=common[:n]
    }
    f.length-=len(prefix)
    f.length+=copy(f.data[f.length:len(f.data)-1],common)
    if len(matches)==1 && f.length<len(f.data)-1 {
        f.data[f.length]=' '
        f.length+=1
    } else if len(matches)>1 {
        c.say(con,"]%s\n",text(f))
        for name in matches do c.say(con,"    %s\n",name)
    }
    position(f,f.length)
}

field_char :: proc(s:^Shell,f:^Field,ch:byte) {
    if ch!=22 {
        type_char(f,ch,s.overwrite)
        return
    }
    if s.clipboard==nil do return
    contents:=s.clipboard(s)
    for i in 0..<len(contents) {
        if contents[i]==0 do break
        // Never interpret clipboard bytes as another paste request.
        type_char(f,contents[i],s.overwrite)
    }
}

field_key :: proc(s:^Shell,f:^Field,k:int) {
    if s.down[138] && (key_name(k)=="INS" || key_name(k)=="KP_INS") {
        field_char(s,f,22)
        return
    }
    edit_key(f,k,&s.overwrite)
}
