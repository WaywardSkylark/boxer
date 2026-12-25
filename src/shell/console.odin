// SPDX-License-Identifier: GPL-2.0-or-later
// Portions adapted from Quake III Arena. Copyright (C) 1999-2005 Id Software, Inc.
package shell

import "core:fmt"
import "core:strings"
import c "../console"
import "../core"
import "../client"

console_init :: proc(s:^Shell) -> core.Kind {
    con:=&s.console
    con.forward=forward
    c.get(con,"cl_conXOffset","0",0) or_return
    resize(&s.screen,78)
    s.input.width=s.screen.width
    for pair in ([][2]string{{"con_notifytime","3"},{"con_notifylines","3"},{"con_autoclear","1"},{"con_autochat","1"},{"cl_noprint","0"}}) {
        v:=c.get(con,pair[0],pair[1],pair[0]=="cl_noprint" ? 0 : c.ARCHIVE) or_return
        if v.name=="con_notifylines" do c.check_range(con,v,1,16,true)
    }
    con.print=proc(host:rawptr,msg:string) {
        s:=cast(^Shell)host
        if !enabled(s,"cl_noprint") do print_text(&s.screen,msg,s.realtime)
    }
    for name in ([]string{"toggleconsole","togglemenu","clear","messagemode","messagemode2","messagemode3","messagemode4"}) {
        c.register(con,name,console_cmd)
    }
    return .None
}

toggle :: proc(s:^Shell) {
    if s.disconnected && s.catcher==1 do return
    if enabled(s,"con_autoclear") do s.input=Field{width=s.screen.width}
    s.screen.times={}
    set_catcher(s,s.catcher~1)
}

console_cmd :: proc(con:^c.Console,args:[]string) -> core.Kind {
    s:=cast(^Shell)con.host
    name:=args[0]
    switch {
    case c.same(name,"toggleconsole"): toggle(s)
    case c.same(name,"togglemenu"):
        key_event(s,27,true,s.realtime)
        key_event(s,27,false,s.realtime)
    case c.same(name,"clear"): clear(&s.screen)
    case:
        s.target= -1
        if c.same(name,"messagemode3") || c.same(name,"messagemode4") {
            if s.chat_target==nil do return .None
            s.target=s.chat_target(s,c.same(name,"messagemode4"))
            if s.target<0 || s.target>=64 {
                s.target= -1
                return .None
            }
        }
        s.team=c.same(name,"messagemode2")
        s.chat=Field{width=s.team ? 25 : 30}
        set_catcher(s,s.catcher~4)
    }
    return .None
}

route_key :: proc(s:^Shell,k:int,down:bool) {
    switch {
    case down && s.catcher&1!=0: console_key(s,k)
    case s.catcher&(2|8)!=0:
        if s.module_key!=nil do s.module_key(s,k,down)
    case down && s.catcher&4!=0: message_key(s,k)
    case down && s.disconnected: console_key(s,k)
    }
}

char_event :: proc(s:^Shell,ch:byte) {
    switch {
    case s.catcher&1!=0: field_char(s,&s.input,ch)
    case s.catcher&(2|8)!=0:
        if s.module_key!=nil do s.module_key(s,int(ch)|1024,true)
    case s.catcher&4!=0: field_char(s,&s.chat,ch)
    case s.disconnected: field_char(s,&s.input,ch)
    }
}

message_key :: proc(s:^Shell,k:int) {
    enter:=k==13 || key_name(k)=="KP_ENTER"
    if !enter && k!=27 {
        field_key(s,&s.chat,k)
        return
    }
    if enter && s.chat.length>0 && s.connection!=nil && s.connection.state==.Active {
        buf:[1024]byte
        cmd:=fmt.bprintf(buf[:],s.team ? "say_team \"%s\"\n" : "say \"%s\"\n",text(&s.chat))
        if s.target>=0 do cmd=fmt.bprintf(buf[:],"tell %d \"%s\"\n",s.target,text(&s.chat))
        if !client.queue(s.connection,cmd) do core.raise_error(s.console.errors,.Drop,"Client command overflow")
    }
    set_catcher(s,s.catcher &~ 4)
    s.chat={}
}

submit :: proc(s:^Shell) {
    f,con:=&s.input,&s.console
    auto:=enabled(s,"con_autochat")
    if auto && (s.disconnected || (s.connection!=nil && s.connection.state!=.Active)) &&
       f.length>0 && f.data[0]!='/' && f.data[0]!='\\' {
        f.length=min(f.length+1,len(f.data)-1)
        copy(f.data[1:f.length],f.data[:f.length-1])
        f.data[0]='\\'
        position(f,f.cursor+1)
    }
    cmd:=text(f)
    c.say(con,"]%s\n",cmd)
    if cmd=="" do return
    if cmd[0]=='/' || cmd[0]=='\\' {
        cmd=cmd[1:]
    } else if auto {
        c.add(con,"cmd say ")
    }
    c.add(con,cmd)
    c.add(con,"\n")
    s.history[s.next%len(s.history)]=f^
    s.next+=1
    s.recalled=s.next
    f^=Field{width=s.screen.width}
}

console_key :: proc(s:^Shell,k:int) {
    name:=key_name(k)
    ctrl,shift:=s.down[137],s.down[138]
    switch {
    case ctrl && k=='l': c.add(&s.console,"clear\n")
    case k==13 || name=="KP_ENTER": submit(s)
    case k==9: complete(&s.console,&s.input,enabled(s,"con_autochat"))
    case name=="UPARROW",name=="KP_UPARROW",ctrl && k=='p',shift && name=="MWHEELUP":
        if s.recalled>max(0,s.next-len(s.history)) do s.recalled-=1
        if s.recalled<s.next do s.input=s.history[s.recalled%len(s.history)]
    case name=="DOWNARROW",name=="KP_DOWNARROW",ctrl && k=='n',shift && name=="MWHEELDOWN":
        s.recalled=min(s.next,s.recalled+1)
        s.input=Field{width=s.screen.width}
        if s.recalled<s.next do s.input=s.history[s.recalled%len(s.history)]
    case name=="PGUP",name=="MWHEELUP": scroll(&s.screen,ctrl && name=="MWHEELUP" ? -6 : -2)
    case name=="PGDN",name=="MWHEELDOWN": scroll(&s.screen,ctrl && name=="MWHEELDOWN" ? 6 : 2)
    case ctrl && name=="HOME": scroll(&s.screen,-s.screen.rows)
    case ctrl && name=="END": scroll(&s.screen,s.screen.rows)
    case: field_key(s,&s.input,k)
    }
}

console_width :: proc(s:^Shell,width:int) {
    resize(&s.screen,width)
    s.input.width=s.screen.width
    position(&s.input,s.input.cursor)
}

notifications :: proc(s:^Shell,out:[]int,intermission:=false) -> []int {
    if !intermission && s.catcher&(2|8)!=0 do return nil
    return notify_rows(&s.screen,s.realtime,int(value(s,"con_notifylines")),value(s,"con_notifytime"),out)
}

forward :: proc(host:rawptr,line:string,args:[]string) {
    s:=cast(^Shell)host
    if len(args)==0 || len(args[0])==0 do return
    if s.modules!=nil && module_command(s.modules,line) do return
    cl:=s.connection
    if cl==nil || cl.state<.Connected || cl.playback || args[0][0]=='+' || args[0][0]=='-' {
        c.say(&s.console,"Unknown command \"%s\"\n",args[0])
        return
    }
    owned:string
    defer delete(owned)
    cmd:=line
    if c.same(args[0],"cmd") {
        if cl.state!=.Active || len(args)<2 do return
        owned=strings.join(args[1:]," ")
        cmd=owned
    }
    if !client.queue(cl,cmd) do core.raise_error(s.console.errors,.Drop,"Client command overflow")
}
