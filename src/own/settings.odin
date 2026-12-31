// SPDX-License-Identifier: GPL-2.0-or-later
package own

import "core:fmt"
import "core:math"
import "core:strconv"
import "../render/api"
import "core:strings"
import c "../console"
import "../core"
import sh "../shell"

// Keys 0 and 1 are keyboard or mouse, keys 2 and 3 are pad buttons.
Action :: struct { label,name:string, keys:[4]string }
Setting :: struct { label,name,help:string, low,high,step:f32, labels:[2]string }
Options :: struct {
    version:string,
    actions:[]Action,
    game:[]Setting,
    sound:[]Setting, // optional replacement for the standard Sound tab
    style:^Style,
    sticks:bool,
    // The first actions are stick directions. An optional second
    // group at the end is for training outside a normal match.
    directions,practice:int,
}
Tab :: enum { Video, Sound, Keys, Pad, Game }
Settings :: struct {
    spec:Options,
    shell:^sh.Shell,
    from:Page,
    row:int,
    tab:Tab,
    column:int,
    capture,confirm:bool,
    notice:string,
    note:[128]byte,
    screen,draft:Screen,
    modes:[100][2]i32,
    count,choice,remaining:int,
    picking,drag,sticks:bool,
    pictures:[6+SPOTS]api.Handle,
}
@(rodata)
VIDEO := [?]Setting{
    {"Resolution","r_mode","Choose a screen size, then apply to try it for 10 seconds.",0,0,0,{}},
    {"Full screen","r_fullscreen","Switch between a window and full screen with Apply.",0,1,1,{}},
    {"Vertical sync","r_swapInterval","Match the screen refresh rate to prevent tearing.",0,1,1,{}},
    {"Frame limit","com_maxfps","Maximum frames per second. Zero removes the limit.",0,300,5,{}},
    {"Edge smoothing","r_ext_multisample","Smooth jagged edges. Auto follows frame times. Takes effect next map.",-1,4,1,{}},
    {"Field of view","cg_fov","A wider angle shows more at the sides.",60,130,5,{}},
    {"Brightness","r_gamma","Adjust brightness without changing the lighting.",0.5,3,0.05,{}},
    {"Glow and mist","r_night","Switch off for faster rendering. Takes effect next map.",0,1,1,{}},
    {"Apply changes","","Try the new display settings. They revert unless you keep them.",0,0,0,{}},
}
@(rodata)
SOUND := [?]Setting{
    {"Overall volume","s_volume","Adjust the volume of the entire mix.",0,1,0.05,{}},
    {"Music","s_musicvolume","Set the music level within the mix.",0,1,0.05,{}},
}
@(rodata)
MOUSE := [?]Setting{
    {"Mouse speed","sensitivity","Adjust how quickly the view follows your mouse.",1,10,0.5,{}},
    {"Invert mouse","m_pitch","Reverse vertical mouse movement.",0,1,1,{}},
}
@(rodata)
PAD := [?]Setting{
    {"Stick speed","j_yaw","Adjust how quickly the right stick turns your view.",1,10,1,{}},
    {"Invert stick","j_pitch","Reverse vertical stick movement.",0,1,1,{}},
    {"Dead zone","joy_threshold","Ignore small movements around the centre of each stick.",0,0.8,0.01,{}},
}
AIM_DEAD :: Setting{"Aim dead zone","j_aimDead","Raise until the resting dot sits inside the circle.",0,0.40,0.01,{}}
AIM_INVERT :: Setting{"Invert aim","j_aimInvert","Reverse vertical movement on the aim stick.",0,1,1,{}}
@(rodata)
STICKS := [?]Setting{
    {"Aim left / right","j_aimX","Horizontal speed at full tilt, in degrees per second.",1,10,1,{}},
    {"Aim up / down","j_aimY","Vertical speed at full tilt, in degrees per second.",1,10,1,{}},
    {"Aim curve","j_aimCurve","Soften small movements without slowing a full turn.",0,4,1,{}},
    AIM_DEAD,
    {"Move dead zone","j_moveDead","Raise until the resting dot sits inside the circle.",0,0.40,0.01,{}},
    AIM_INVERT,
}
@(rodata)
PAD_LINK := [?]Setting{{label="Sticks"},AIM_INVERT,AIM_DEAD}
@(rodata)
WALK_KEYS := [?]Action{
    {"Forward","+forward",{"w","","",""}},
    {"Back","+back",{"s","","",""}},
    {"Move left","+moveleft",{"a","","",""}},
    {"Move right","+moveright",{"d","","",""}},
    {"Jump","+moveup",{"SPACE","","PAD0_A",""}},
    {"Crouch","+movedown",{"CTRL","","PAD0_B",""}},
    {"Fire","+sideleft",{"MOUSE1","","PAD0_LEFTTRIGGER",""}},
    {"Alt fire","+sideright",{"MOUSE2","","PAD0_RIGHTTRIGGER",""}},
}

register_options :: proc(con:^c.Console,spec:Options)->core.Kind {
    if spec.sticks {
        defaults:=[len(STICKS)]string{"5","5","4","0.12","0.15","0"}
        for row,i in STICKS do c.get(con,row.name,defaults[i],c.ARCHIVE) or_return
    }
    if len(spec.actions)>0 do for name in BUTTONS do if name!="PAD0_START" do c.get(con,button_var(name),"",c.ARCHIVE) or_return
    for a in spec.actions do c.get(con,a.name,"",c.ARCHIVE) or_return
    return .None
}

option_rows :: proc(o:^Settings)->[]Setting {
    switch o.tab {
    case .Video:return VIDEO[:]
    case .Sound:
        if len(o.spec.sound)>0 do return o.spec.sound
        return SOUND[:]
    case .Keys:return MOUSE[:]
    case .Pad:
        if o.sticks do return STICKS[:]
        return PAD_LINK[:] if o.spec.sticks else PAD[:]
    case .Game:return o.spec.game
    }
    return nil
}

actions :: proc(o:^Settings)->[]Action {
    return o.spec.actions if len(o.spec.actions)>0 else WALK_KEYS[:]
}

option_count :: proc(o:^Settings)->int {
    n:=len(option_rows(o))
    if o.tab==.Keys do n+=len(actions(o))+1
    if o.tab==.Pad && !o.sticks do n+=SPOTS+1
    return n
}

open_settings :: proc(s:^Session,con:^c.Console) {
    o:=&s.settings
    o^={spec=o.spec,shell=o.shell,from=s.page,row=s.selected,pictures=o.pictures}
    read_screen(o,con)
    page(s,.Settings)
}

VISIBLE :: 9
choose_tab :: proc(s:^Session,i:int) {
    n:=4+int(len(s.settings.spec.game)>0)
    s.settings.sticks=false
    s.settings.tab=Tab((i+n)%n)
    s.first,s.selected,s.settings.column=0,0,0
    s.settings.notice=""
    if s.settings.tab==.Pad && !s.settings.spec.sticks do s.selected=len(PAD)
}

option_number :: proc(con:^c.Console,r:Setting)->f32 {
    v:=c.find(con,r.name)
    if v==nil do return r.low
    x:=v.number
    if r.name=="m_pitch" || r.name=="j_pitch" do return f32(int(x<0))
    if r.name=="j_yaw" do x=math.round(abs(x)/0.0044)
    return clamp(x,r.low,r.high) if x==x else r.low
}

short_key :: proc(code:int)->string {
    if code<=0 do return "-"
    name:=sh.key_name(code)
    if strings.has_prefix(name,"PAD0_") do name=name[5:]
    switch name {
    case "SPACE":return "Space"
    case "ENTER":return "Enter"
    case "MOUSE1":return "Left mouse"
    case "MOUSE2":return "Right mouse"
    case "MOUSE3":return "Middle mouse"
    case "SHIFT":return "Shift"
    case "CTRL":return "Ctrl"
    case "ALT":return "Alt"
    case "LEFTSTICK_CLICK":return "L3"
    case "RIGHTSTICK_CLICK":return "R3"
    case "LEFTTRIGGER":return "LT"
    case "RIGHTTRIGGER":return "RT"
    case "LEFTSHOULDER":return "LB"
    case "RIGHTSHOULDER":return "RB"
    case "MWHEELUP":return "Wheel up"
    case "MWHEELDOWN":return "Wheel down"
    }
    if len(name)==1 && name[0]>='a' && name[0]<='z' do return fmt.tprintf("%c",name[0]-32)
    return name
}

// Preview is read directly by the window. Even an automatic config save
// during the countdown therefore writes only the last accepted mode.
Screen :: struct { size:[2]i32, full:bool, smooth,night:int }

size_pair :: proc(w,h:int)->[2]i32 {
    if w<320 || h<200 || w>32768 || h>32768 do return {}
    return {i32(w),i32(h)}
}

parse_size :: proc(t:string)->[2]i32 {
    i:=strings.index_byte(t,'x')
    if i<=0 do return {}
    w,a:=strconv.parse_int(t[:i])
    h,b:=strconv.parse_int(t[i+1:])
    if !a || !b do return {}
    return size_pair(w,h)
}

add_size :: proc(o:^Settings,wh:[2]i32) {
    for m in o.modes[:o.count] do if wh==m do return
    if o.count<len(o.modes) {
        o.modes[o.count]=wh
        o.count+=1
    }
}

read_screen :: proc(o:^Settings,con:^c.Console) {
    get :: proc(cn:^c.Console,name:string)->int {
        if v:=c.find(cn,name); v!=nil do return int(v.integer)
        return 0
    }
    mode:=get(con,"r_mode")
    if mode== -1 { o.screen.size=size_pair(get(con,"r_customwidth"),get(con,"r_customheight")) }
    else if mode>=0 {
        if v:=c.find(con,"r_currentSize"); v!=nil do o.screen.size=parse_size(v.value)
    }
    o.screen.full=get(con,"r_fullscreen")!=0
    o.screen.night=int(get(con,"r_night")!=0)
    n:=get(con,"r_ext_multisample")
    o.screen.smooth= -1 if n<0 else 0 if n<2 else 2 if n<4 else 4
    o.draft=o.screen
    add_size(o,{})
    add_size(o,o.screen.size)
    if modes:=c.find(con,"r_availableModes"); modes!=nil {
        rest:=modes.value
        for rest!="" {
            part,_:=strings.split_by_byte_iterator(&rest,' ')
            add_size(o,parse_size(part))
        }
    }
    // Some compositors expose only one native mode. Offer smaller windows too.
    for wh in ([3][2]i32{{960,540},{1280,720},{1600,900}}) do add_size(o,wh)
}

signal_display :: proc(con:^c.Console) {
    if v:=c.find(con,"r_fullscreen"); v!=nil do v.modified=true
}

finish_preview :: proc(o:^Settings,con:^c.Console,keep:bool) {
    if keep {
        d:=o.draft
        if d.size!=o.screen.size {
            if d.size.x!=0 {
                c.set_number(con,"r_customwidth",f32(d.size.x))
                c.set_number(con,"r_customheight",f32(d.size.y))
                c.set_number(con,"r_customPixelAspect",1)
            }
            c.set_number(con,"r_mode",-2 if d.size.x==0 else -1)
        }
        if d.full!=o.screen.full do c.set_number(con,"r_fullscreen",f32(int(d.full)))
        if d.smooth!=o.screen.smooth do c.set_number(con,"r_ext_multisample",f32(d.smooth))
        if d.night!=o.screen.night do c.set_number(con,"r_night",f32(d.night))
        o.notice="Changes saved."
        if d.smooth!=o.screen.smooth || d.night!=o.screen.night do o.notice="Saved. Lighting and smoothing change on the next map."
        o.screen=d
    } else {
        o.draft=o.screen
        o.notice="Previous display restored."
        signal_display(con)
    }
    o.remaining=0
}

preview_tick :: proc(s:^Session,con:^c.Console,ms:int) {
    o:=&s.settings
    if o.remaining<=0 do return
    o.remaining-=max(ms,0)
    if o.remaining<=0 || s.page!=.Settings do finish_preview(o,con,false)
}

rotate :: proc($T:typeid,values:[]T,current:T,delta:int)->T {
    for v,i in values do if current==v do return values[(i+delta+len(values))%len(values)]
    return values[0]
}

slider :: proc(r:Setting)->bool {
    return r.step>0 && r.high-r.low>r.step && r.name!="com_maxfps" && r.name!="r_ext_multisample"
}

adjust :: proc(s:^Session,con:^c.Console,r:Setting,delta:int,mouse:=false) {
    o:=&s.settings
    d:=&o.draft
    v:=option_number(con,r)
    switch r.name {
    case "":
        if d^==o.screen do return
        if d.size!=o.screen.size || d.full!=o.screen.full {
            o.remaining=10000
            signal_display(con)
        } else { finish_preview(o,con,true) }
        return
    case "r_mode":d.size=rotate([2]i32,o.modes[:o.count],d.size,delta);return
    case "r_fullscreen":d.full=!d.full;return
    case "r_ext_multisample":d.smooth=rotate(int,[]int{-1,0,2,4},d.smooth,delta);return
    case "r_night":d.night=1-d.night;return
    case "com_maxfps":v=rotate(f32,[]f32{30,60,75,85,90,120,144,165,240,0},v,delta)
    case "m_pitch","j_pitch":
        mag:=abs(sh.value(o.shell,r.name)) if o.shell!=nil else f32(0.022)
        if !(mag>=0.001 && mag<=1) do mag=0.022
        v=mag if v==1 else -mag
    case:
        if slider(r) {
            if mouse { v=r.low+math.round(clamp((s.x-600)/350,0,1)*(r.high-r.low)/r.step)*r.step }
            else { v=clamp(v+f32(delta)*r.step,r.low,r.high) }
        } else { v=1 if v==0 else 0 }
        if r.name=="j_yaw" {
            v*=0.0044
            invert:=option_number(con,PAD[1])==1
            c.set_number(con,"j_pitch",-v if invert else v)
            v= -v
        }
    }
    c.set_number(con,r.name,v)
    if o.tab==.Sound do s.cue=1
}
