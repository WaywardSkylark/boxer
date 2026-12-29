// SPDX-License-Identifier: GPL-2.0-or-later
package own

import "core:fmt"
import "core:math"
import "core:slice"
import "core:strings"
import c "../console"
import "../core"
import "../files"
import "../render/api"
import ms "../render/mapscene"
import sh "../shell"
import "move"

Page :: enum { Main, Maps, Settings, Pause, Walk, Match } // Match: a mode's own page, which it draws itself
Map :: struct { name,title:string, shot:api.Handle }
Session :: struct {
    hand:Hand,
    launcher:Launcher,
    flare:api.Handle,
    barrels:[Tool]api.Handle,
    page:Page,
    play_label,setup_label:string,
    match:bool, // a mode has such a page. It is the first row of the main menu
    selected,first:int,
    maps:[dynamic]Map,
    background,font,white,cursor:api.Handle,
    solid,glow:api.Handle, // for coloured faces in the world: hiding what is behind them, and shining over it
    cue:int,
    sounds:[4]i32,
    x,y:f32,
    pointing:bool,
    message:string,
    path:string,
    player:move.State,
    pitch,yaw:f32,
    noclip:bool,
    figure:Figure,
    models:[dynamic]Brush,
    space:Space,
    valley:^Valley, // nil for a map in one piece
    time:i32,
    moment:Moment,
}

clear :: proc(s:^Session) {
    stop_cells(s)
    forget_moment(&s.moment)
    for m in s.maps { delete(m.name); delete(m.title) }
    delete(s.maps)
    delete(s.message)
    delete(s.path)
    delete(s.models)
    s^={}
}

has :: proc(fs:^files.System,path:string)->bool {
    f,found:=files.open(fs,path)
    if found do files.close(&f)
    return found
}

title :: proc(fs:^files.System,name:string)->(result:string,err:core.Kind) {
    file,found:=files.open(fs,fmt.tprintf("scripts/%s.arena",name))
    if !found do return strings.clone(name),.None
    defer files.close(&file)
    data:=files.read(fs,&file) or_return
    defer delete(data)
    src:=string(data[:])
    for {
        k:=ms.token(&src)
        if k.kind==.End do break
        if k.kind!=.Word || !c.same(k.text,"longname") do continue
        v:=ms.token(&src)
        if v.kind==.Word && len(v.text)>0 do return strings.clone(v.text),.None
    }
    return strings.clone(name),.None
}

catalog :: proc(s:^Session,fs:^files.System,r:^api.Calls)->core.Kind {
    names:=files.list(fs,"maps",".bsp",true)
    defer files.free_list(names)
    slice.sort(names[:])
    for filename in names {
        if len(filename)<=4 || !files.suffix(filename,".bsp") do continue
        name:=filename[:len(filename)-4]
        if !files.safe_path(name) || strings.contains_any(name,";\"\n\r") do continue
        // One cell of a map in cells is no map to choose.
        if i:=strings.last_index_byte(name,'/');i>0 && has(fs,fmt.tprintf("maps/%s.list",name[:i])) do continue
        label:=title(fs,name) or_return
        append(&s.maps,Map{name=strings.clone(name),title=label})
        if r.register_shader_no_mip!=nil {
            s.maps[len(s.maps)-1].shot=r.register_shader_no_mip(r.data,fmt.tprintf("levelshots/%s",name)) or_return
        }
    }
    if !has(fs,"gfx/2d/bigchars.tga") {
        s.message=strings.clone("Missing boxer-base.pk3. Add it to base and restart.")
    } else if len(s.maps)==0 {
        s.message=strings.clone("No maps found. Add boxer-testmaps.pk3 to base and restart.")
    }
    return .None
}

count :: proc(s:^Session)->int {
    switch s.page {
    case .Main: return 3+int(s.match)
    case .Pause: return 4
    case .Settings: return 6
    case .Maps: return len(s.maps)+1
    case .Walk,.Match: return 0
    }
    return 0
}

page :: proc(s:^Session,p:Page,row:=0) {
    s.page,s.first,s.selected=p,0,row
    s.pointing=false
}

ROWS :: 7
select_row :: proc(s:^Session,row:int) {
    n:=count(s)
    if n==0 do return
    next:=(row+n)%n
    if next!=s.selected do s.cue=1
    s.selected=next
    s.first=clamp(s.first,next-ROWS+1,next)
}

pointer :: proc(s:^Session,x,y:f32)->bool {
    s.x,s.y,s.pointing=x,y,true
    row:=int(math.floor((y-174)/61))
    if x<96 || x>636 || row<0 || row>=ROWS || s.first+row>=count(s) do return false
    select_row(s,s.first+row)
    return true
}

adjust :: proc(s:^Session,con:^c.Console,dir:int) {
    if s.page!=.Settings || s.selected>=count(s)-1 do return
    items:=[5]struct{name:string,lo,hi,step:f32}{{"sensitivity",0.5,20,0.5},{"cg_fov",60,130,5},{"s_volume",0,1,0.05},
        {"r_fullscreen",0,1,1},{"r_swapInterval",0,1,1}}
    item:=items[s.selected]
    v:=c.find(con,item.name)
    if v==nil do return
    value:=clamp(v.number+item.step*f32(dir),item.lo,item.hi)
    if s.selected==3 || s.selected==4 do value=v.integer==0 ? 1 : 0
    c.set_number(con,item.name,value)
    s.cue=1
}

key :: proc(s:^Session,con:^c.Console,k:int) {
    num :: sh.key_number
    back:=k==27 || k==num("PAD0_B") || k==num("MOUSE2")
    if s.page==.Walk {
        if k==27 || k==num("PAD0_START") do page(s,.Pause)
        return
    }
    switch {
    case back || k==num("PAD0_START") && s.page==.Pause:
        if s.page==.Pause { page(s,.Walk) }
        else if s.page!=.Main { page(s,.Main,int(s.match)+int(s.page==.Settings)) }
    case k==num("UPARROW") || k==num("MWHEELUP") || k==num("PAD0_DPAD_UP") || k==num("PAD0_LEFTSTICK_UP"):
        s.pointing=false
        select_row(s,s.selected-1)
    case k==num("DOWNARROW") || k==num("MWHEELDOWN") || k==num("PAD0_DPAD_DOWN") || k==num("PAD0_LEFTSTICK_DOWN"):
        s.pointing=false
        select_row(s,s.selected+1)
    case k==num("LEFTARROW") || k==num("PAD0_DPAD_LEFT") || k==num("PAD0_LEFTSTICK_LEFT"): adjust(s,con,-1)
    case k==num("RIGHTARROW") || k==num("PAD0_DPAD_RIGHT") || k==num("PAD0_LEFTSTICK_RIGHT"): adjust(s,con,1)
    case k==13 || k==32 || k==num("PAD0_A") || k==num("MOUSE1"):
        mouse:=k==num("MOUSE1")
        if mouse && !pointer(s,s.x,s.y) do return
        s.cue=2
        i:=s.selected
        switch s.page {
        case .Main:
            if s.match do i-=1
            if i<0 { page(s,.Match) } else if i==0 { page(s,.Maps) } else if i==1 { page(s,.Settings) } else { c.add(con,"quit\n") }
        case .Settings:
            if i==count(s)-1 { page(s,.Main,int(s.match)+1) } else { adjust(s,con,mouse && s.x<515 ? -1 : 1) }
        case .Maps:
            if i==len(s.maps) { page(s,.Main,int(s.match)) }
            else { c.add(con,fmt.tprintf("map \"%s\"\n",s.maps[i].name)) }
        case .Pause:
            switch i {
            case 0: page(s,.Walk)
            case 1: c.add(con,"map_restart 0\n")
            case 2: c.add(con,"disconnect\n")
            case 3: c.add(con,"quit\n")
            }
        case .Walk,.Match:
        }
    }
}
