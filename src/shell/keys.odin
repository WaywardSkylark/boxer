// SPDX-License-Identifier: GPL-2.0-or-later
// Portions adapted from Quake III Arena. Copyright (C) 1999-2005 Id Software, Inc.
package shell

import "core:fmt"
import "core:strings"
import c "../console"
import "../core"
import "../client"

Button :: struct {
    keys: [2]int,
    since, held: i32,
    active, pressed: bool,
}

Action :: enum {
    Forward, Back, Left, Right, Moveleft, Moveright, Up, Down,
    Lookup, Lookdown, Speed, Strafe, Attack,
    Button1, Button2, Button3, Button4, Button5, Button6, Button7,
    Button8, Button9, Button10, Button11, Button12, Button13, Button14,
    Sideleft, Sideright, // local controls, after the fifteen network buttons
}

actions := [?]string{
    "forward","back","left","right","moveleft","moveright","moveup","movedown",
    "lookup","lookdown","speed","strafe","attack",
    "button1","button2","button3","button4","button5","button6","button7",
    "button8","button9","button10","button11","button12","button13","button14",
    "sideleft","sideright",
}

Shell :: struct {
    seats:Seats,
    owner: rawptr,
    console: c.Console,
    connection: ^client.Client,
    server: Server_Settings,
    modules: ^Modules,
    screen: Scroll,
    input,chat: Field,
    history: [32]Field,
    next, recalled, target: int,
    team, overwrite: bool,
    realtime: i32,
    clipboard: proc(s:^Shell)->string,
    chat_target: proc(s:^Shell,attacker:bool)->int,
    module_key: proc(s:^Shell,key:int,down:bool),
    module_mouse: proc(s:^Shell,dx,dy:i32),
    bindings: [KEY_COUNT]string,
    untrusted: [KEY_COUNT]bool, // bindings that a game module chose
    down: [KEY_COUNT]bool,
    console_key_down:bool,
    wheel:f32,
    any_down, catcher: int,
    disconnected, mlook: bool,
    buttons: [Action]Button,
    angles: [3]f32,
    delta_pitch: i32,
    now, elapsed: i32,
    mouse, previous: [2]i32,
    axes: [16]i32,
    sticks:[4]i16,
    triggers: [2]f64,
    zoom: f32,
    weapon: u8,
}

init :: proc(s:^Shell, errors:^core.Errors) -> core.Kind {
    con := &s.console
    c.init(con,errors)
    con.host = s
    s.zoom = 1
    for name in ([]string{"bind","unbind","unbindall","bindlist","centerview"}) do c.register(con,name,handle)
    for prefix in ([]string{"+","-"}) {
        for name in actions {
            buf: [32]byte
            c.register(con,fmt.bprintf(buf[:],"%s%s",prefix,name),handle)
        }
        c.register(con,prefix=="+" ? "+button0" : "-button0",handle)
        c.register(con,prefix=="+" ? "+mlook" : "-mlook",handle)
    }
    movement_settings(con) or_return
    server_settings_init(s) or_return
    return console_init(s)
}

destroy :: proc(s:^Shell) {
    restore_settings(s)
    for text in s.bindings do delete(text)
    c.destroy(&s.console)
    s^ = {}
}

bind_key :: proc(s:^Shell, key:int, text:string) {
    if key<0 || key>=KEY_COUNT do return
    from_module:=s.console.untrusted
    // The controls menu writes every key it shows, also the unchanged ones.
    if from_module && s.bindings[key]==text do return
    s.untrusted[key]=from_module
    c.replace(&s.bindings[key],text)
    s.console.modified |= c.ARCHIVE
}

binding_key :: proc(s:^Shell, text:string) -> int {
    for cmd,i in s.bindings {
        if cmd!="" && c.same(cmd,text) do return i
    }
    return -1
}

write_bindings :: proc(s:^Shell, out:^strings.Builder) {
    strings.write_string(out,"unbindall\n")
    for text,i in s.bindings {
        if text!="" do c.write_line(&s.console,out,s.untrusted[i],"bind",key_name(i),text)
    }
}

handle :: proc(con:^c.Console, args:[]string) -> core.Kind {
    s := cast(^Shell)con.host
    name := args[0]
    switch {
    case c.same(name,"unbindall"):
        for cmd,i in s.bindings {
            if cmd!="" do bind_key(s,i,"")
        }
    case c.same(name,"bindlist"):
        for cmd,i in s.bindings {
            if cmd!="" do c.say(con,"%s \"%s\"\n",key_name(i),cmd)
        }
    case c.same(name,"bind"), c.same(name,"unbind"):
        unbind := c.same(name,"unbind")
        if len(args)<2 || (unbind && len(args)!=2) {
            c.say(con,unbind ? "unbind <key> : remove commands from a key\n" : "bind <key> [command] : attach a command to a key\n")
            return .None
        }
        k := key_number(args[1])
        if k<0 {
            c.say(con,"\"%s\" isn't a valid key\n",args[1])
        } else if unbind {
            bind_key(s,k,"")
        } else if len(args)==2 {
            if s.bindings[k]=="" {
                c.say(con,"\"%s\" is not bound\n",key_name(k))
            } else {
                c.say(con,"\"%s\" = \"%s\"\n",key_name(k),s.bindings[k])
            }
        } else {
            value := strings.join(args[2:]," ")
            defer delete(value)
            bind_key(s,k,value)
        }
    case c.same(name,"centerview"):
        s.angles[0] = -f32(s.delta_pitch)*360/65536
    case:
        down := name[0]=='+'
        if c.same(name[1:],"mlook") {
            s.mlook = down
            if !down && c.find(con,"cl_freelook").integer==0 do s.angles[0] = -f32(s.delta_pitch)*360/65536
            return .None
        }
        key := len(args)>1 ? int(c.integer(args[1])) : -1
        time := len(args)>2 ? c.integer(args[2]) : 0
        for cmd,i in actions {
            if c.same(cmd,name[1:]) || (Action(i)==.Attack && c.same(name[1:],"button0")) {
                transition(s,&s.buttons[Action(i)],down,key,time)
                break
            }
        }
    }
    return .None
}

transition :: proc(s:^Shell,b:^Button,down:bool,key:int,time:i32) {
    if down {
        if b.keys[0]==key || b.keys[1]==key do return
        if b.keys[0]==0 {
            b.keys[0]=key
        } else if b.keys[1]==0 {
            b.keys[1]=key
        } else {
            c.say(&s.console,"Three keys down for a button!\n")
            return
        }
        if !b.active do b.since,b.active,b.pressed=time,true,true
    } else {
        if key == -1 {
            b.keys,b.active={},false
            return
        }
        for &k in b.keys {
            if k!=key do continue
            k=0
            if b.keys[0]==0 && b.keys[1]==0 {
                b.active=false
                b.held += time!=0 ? time-b.since : s.elapsed/2
            }
            break
        }
    }
}

clear_keys :: proc(s:^Shell) {
    if s.seats.active || s.seats.listen do flush_seats(s)
    for down,k in s.down {
        if down do key_event(s,k,false,0)
    }
    s.triggers={}
    s.any_down=0
}

set_catcher :: proc(s:^Shell, mask:int) {
    if mask!=s.catcher do clear_keys(s)
    s.catcher=mask
}

stops_playback :: proc(s:^Shell,k:int)->bool {
    if s.catcher!=0 || k<0 || (k>=128 && k!=key_number("MOUSE1")) do return false
    camera:=c.find(&s.console,"com_cameraMode")
    return k==27 || camera==nil || camera.number==0
}

key_event :: proc(s:^Shell,k:int,down:bool,time:i32) {
    if k<0 || k>=KEY_COUNT do return
    if (s.seats.active || s.seats.listen) && !s.seats.two_pads && (s.catcher==0 || !down) do seat_key(&s.seats.inputs[0],k,down)
    if down && !s.down[k] do s.any_down+=1
    if !down do s.any_down=max(0,s.any_down-1)
    s.down[k]=down
    if k==KEY_COUNT-1 || (k==27 && s.down[138]) {
        if down do toggle(s)
        return
    }
    if down && s.connection!=nil && s.connection.playback && stops_playback(s,k) {
        // Defer teardown until key dispatch has returned to the command loop.
        c.set(&s.console,"nextdemo","",.Engine)
        c.add(&s.console,"disconnect\n")
        return
    }
    if down && k==27 {
        if s.connection!=nil && s.connection.download.sink!=nil {
            c.add(&s.console,"disconnect\n")
        } else if s.catcher&4!=0 {
            message_key(s,k)
        } else if s.catcher&8!=0 {
            s.catcher &~= 8
            if h:=s.modules; h!=nil && h.cg.started do invoke(&h.cg.image,8,0) // CG_EVENT_HANDLING, NONE
        } else if s.module_key!=nil {
            s.module_key(s,k,true)
        }
        return
    }
    defer route_key(s,k,down)
    if s.seats.exclusive && s.catcher==0 && k!=key_number("PAD0_START") && !c.same(s.bindings[k],"toggleconsole") do return
    if s.disconnected && s.catcher==0 do return
    // The key also goes up while a module clears the keys.
    untrusted:=s.console.untrusted
    defer s.console.untrusted=untrusted
    s.console.untrusted=s.untrusted[k]
    text := s.bindings[k]
    text = text[:min(len(text),1023)]
    for text!="" {
        item,_ := strings.split_by_byte_iterator(&text,';')
        cmd := strings.trim_left(item," \t\n\r\v\f")
        if cmd=="" do continue
        if cmd[0]=='+' {
            if s.catcher==0 || (!down && !s.disconnected) {
                buf: [1024]byte
                c.add(&s.console,fmt.bprintf(buf[:],"%c%s %d %d\n",down ? '+' : '-',cmd[1:],k,time))
            }
        } else if down && (s.catcher==0 || (s.catcher&1==0 && (c.same(cmd,"toggleconsole") || c.same(cmd,"togglemenu")))) {
            c.add(&s.console,cmd)
            c.add(&s.console,"\n")
        }
    }
}

// Caller owns the returned config text.
config :: proc(s:^Shell) -> string {
    out: strings.Builder
    defer strings.builder_destroy(&out)
    write_bindings(s,&out)
    vars := c.archive(&s.console)
    defer delete(vars)
    strings.write_string(&out,vars)
    return strings.clone(strings.to_string(out))
}
