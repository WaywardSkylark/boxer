// SPDX-License-Identifier: GPL-2.0-or-later
package play

import "core:fmt"
import "core:mem"
import "core:os"
import "core:strings"
import sdl "vendor:sdl3"
import c "../console"
import "../core"
import "../files"
import "../own"
import "../render"
import ms "../render/mapscene"
import sh "../shell"
import "../sound"
import "../world"

Local :: struct {
    menu,walking,missing_game,hidden:bool,
    session:own.Session,
    playing:bool,
    machine:Machine_Sound,
    smoothing:Smoothing,
    key:proc(^sh.Shell,int,bool),
}

base_game :: proc(p:^Program)->string {
    game:=get(p,"com_basegame")
    return game=="" ? "baseq3" : game
}

choose_base :: proc(p:^Program)->core.Kind {
    con:=&p.shell.console
    root:=get(p,"fs_basepath")
    name:=get(p,"com_basegame")
    if name=="" {
        name="baseq3"
        if files.attached() || os.is_directory(fmt.tprintf("%s/base",root)) {
            name="base"
        } else if dir,err:=os.get_executable_directory(context.temp_allocator); err==nil && os.is_directory(fmt.tprintf("%s/base",dir)) {
            name="base"
            c.set(con,"fs_basepath",dir,.Engine) or_return
        }
    }
    if !files.safe_path(name) || strings.contains_any(name,"/\\") do return fail(p,"Invalid com_basegame directory")
    c.get(con,"com_basegame","baseq3",c.INIT|c.PROTECTED) or_return
    c.set(con,"com_basegame",name,.Engine) or_return
    return .None
}

local_game :: proc(p:^Program)->bool {
    return p.own.walking || (p.own.menu && p.server.game==nil && p.client.state==.Offline)
}

check_modules :: proc(p:^Program) {
    p.own.menu=!own.has(&p.fs,"vm/ui.qvm")
    p.own.missing_game=files.which(&p.fs,"vm/qagame.qvm")=="" && files.which(&p.fs,"vm/cgame.qvm")==""
}

own_settings :: proc(p:^Program)->core.Kind {
    con:=&p.shell.console
    c.get(con,"cg_fov","90",c.ARCHIVE) or_return
    c.get(con,"cg_thirdPerson","0",c.ARCHIVE) or_return
    c.get(con,"showmove","0",0) or_return
    place:=c.get(con,"startplace","",0) or_return
    c.describe(place,"Where to begin on a map with several starts, by name. Empty is the map's first")
    c.get(con,"r_smoothing","",c.ARCHIVE) or_return
    if p.game.settings!=nil do p.game.settings(con) or_return
    own.register_options(con,p.game.options) or_return
    range:=c.get(con,"cg_rideRange","6.5",c.ARCHIVE) or_return
    c.check_range(con,range,2,15,false)
    c.describe(range,"Metres from the camera to the machine you ride, in third person")
    own.gauge_settings(con) or_return
    own.ride_settings(con) or_return
    // Before default.cfg and the saved profile, with command-line overrides
    // still to be reapplied. A saved zero must survive the next launch.
    if p.own.menu {
        for pair in ([][2]string{{"r_swapInterval","1"},
            {"in_joystick","1"},{"in_joystickUseAnalog","1"},
            {"j_forward","-0.003876"},{"j_side","0.003876"}}) {
            v:=c.find(con,pair[0])
            c.replace(&v.initial,pair[1])
            if v.changes==1 do c.set(con,v.name,pair[1],.Engine) or_return
        }
        for d in OWN_GRAPHICS {
            v:=c.find(con,d.name)
            c.replace(&v.initial,d.now)
            if v.changes==1 do c.set(con,v.name,d.now,.Engine) or_return
        }
    }
    if !p.own.missing_game do return .None
    own.grab_settings(con) or_return
    for name in ([]string{"launcher","holdtool","nexttool","closer","farther"}) {
        c.register(con,name,proc(con:^c.Console,args:[]string)->core.Kind {
            s:=&owner(con.host).own.session
            if s.hand.mounted do return .None
            switch {
            case c.same(args[0],"closer"): own.reach_button(s,-1)
            case c.same(args[0],"farther"): own.reach_button(s,1)
            case c.same(args[0],"holdtool") || c.same(args[0],"nexttool") && s.hand.tool==.Launcher: own.select_tool(s,.Grab)
            case: own.select_tool(s,.Launcher)
            }
            return .None
        })
    }
    c.register(con,"ride",proc(con:^c.Console,args:[]string)->core.Kind {
        own.ride_button(&owner(con.host).own.session)
        return .None
    })
    c.register(con,"callride",proc(con:^c.Console,args:[]string)->core.Kind {
        s:=&owner(con.host).own.session
        if p:=owner(con.host); p.own.playing {
            p.game.retry(p)
            return .None
        }
        if len(args)==1 { own.call_button(s); return .None }
        if len(args)==2 && own.call_button(s,strings.to_lower(args[1],context.temp_allocator)) do return .None
        c.say(con,"Usage: callride [hare|loader|finch|mule|plan name]\n")
        return .None
    })
    c.register(con,"shiftgear",proc(con:^c.Console,args:[]string)->core.Kind {
        own.shift_button(&owner(con.host).own.session)
        return .None
    })
    c.register(con,"nextride",proc(con:^c.Console,args:[]string)->core.Kind {
        if owner(con.host).own.playing do return .None
        own.call_button(&owner(con.host).own.session,"next")
        return .None
    })
    c.register(con,"paddown",proc(con:^c.Console,args:[]string)->core.Kind {
        s:=&owner(con.host).own.session
        if s.hand.mounted || !own.reach_button(s,1) do own.shift_button(s)
        return .None
    })
    c.register(con,"padup",proc(con:^c.Console,args:[]string)->core.Kind {
        if owner(con.host).own.playing do return .None
        s:=&owner(con.host).own.session
        if s.hand.mounted || !own.reach_button(s,-1) do own.call_button(s,"next")
        return .None
    })
    c.register(con,"noclip",proc(con:^c.Console,args:[]string)->core.Kind {
        p:=owner(con.host)
        if p.own.walking { p.own.session.noclip=!p.own.session.noclip }
        else { c.say(con,"Load a map first.\n") }
        return .None
    })
    c.register(con,"savemoment",proc(con:^c.Console,args:[]string)->core.Kind {
        p:=owner(con.host)
        if p.own.playing do return .None
        why:=p.own.walking ? own.save_moment(&p.own.session) : "load a map first"
        if why=="" { c.say(con,"Moment saved.\n") }
        else { c.say(con,"Moment not saved: %s.\n",why) }
        return .None
    })
    c.register(con,"gotomoment",proc(con:^c.Console,args:[]string)->core.Kind {
        p:=owner(con.host)
        if p.own.playing do return .None
        s:=&p.own.session
        why:="load a map first"
        if p.own.walking do why=own.go_back(s,&p.engine.errors) or_return
        if why!="" { c.say(con,"Cannot go back: %s.\n",why) }
        else { p.shell.angles={s.pitch,s.yaw,0} }
        return .None
    })
    return .None
}

// Fill holes in the package defaults. A user's later unbind stays unbound.
// `since`: only the keys that came with this one of KEYS or later.
own_bindings :: proc(h:^sh.Shell,since:=0) {
    came_with :: proc(cmd:string)->int {
        switch cmd {
        case "savemoment","gotomoment","ride": return 1
        case "launcher","holdtool","nexttool","closer","farther","+button3","padup","paddown": return 6
        case "shiftgear": return 5
        case "nextride": return 4
        case "callride","+sideleft","+sideright": return 3
        }
        return 0
    }
    for pair in ([][2]string{
        {"1","launcher"},{"2","holdtool"},{"PAD0_RIGHTSHOULDER","nexttool"},
        {"MOUSE3","+button3"},{"MWHEELUP","closer"},{"MWHEELDOWN","farther"},
        {"w","+forward"},{"s","+back"},{"a","+moveleft"},{"d","+moveright"},
        {"SPACE","+moveup"},{"CTRL","+movedown"},{"SHIFT","+speed"},
        {"UPARROW","+lookup"},{"DOWNARROW","+lookdown"},{"LEFTARROW","+left"},{"RIGHTARROW","+right"},
        {"F5","savemoment"},{"F9","gotomoment"},{"PAD0_DPAD_LEFT","savemoment"},{"PAD0_DPAD_RIGHT","gotomoment"},
        {"PAD0_START","togglemenu"},{"PAD0_BACK","toggle cg_thirdPerson"},{"PAD0_A","+moveup"},{"PAD0_B","+movedown"},
        {"PAD0_LEFTTRIGGER","+sideleft"},{"PAD0_RIGHTTRIGGER","+sideright"},
        {"MOUSE1","+sideleft"},{"MOUSE2","+sideright"},
        {"g","shiftgear"},{"PAD0_DPAD_DOWN","paddown"},
        {"t","nextride"},{"PAD0_DPAD_UP","padup"},
        {"e","ride"},{"PAD0_X","ride"},{"r","callride"},{"PAD0_Y","callride"},
        {"PAD0_LEFTSTICK_UP","+forward"},{"PAD0_LEFTSTICK_DOWN","+back"},
        {"PAD0_LEFTSTICK_LEFT","+moveleft"},{"PAD0_LEFTSTICK_RIGHT","+moveright"},
        {"PAD0_RIGHTSTICK_UP","+lookup"},{"PAD0_RIGHTSTICK_DOWN","+lookdown"},
        {"PAD0_RIGHTSTICK_LEFT","+left"},{"PAD0_RIGHTSTICK_RIGHT","+right"},
    }) {
        if came_with(pair[1])<since do continue
        k:=sh.key_number(pair[0])
        old:=h.bindings[k]
        if old!="" {
            switch pair[0] {
            // The package's defaults have jump on the right button too.
            case "PAD0_DPAD_UP": if !c.same(old,"nextride") do continue
            case "PAD0_DPAD_DOWN": if !c.same(old,"shiftgear") do continue
            case "PAD0_LEFTTRIGGER","MOUSE2": if !c.same(old,"+zoom") && !(pair[0]=="MOUSE2" && c.same(old,"+moveup")) do continue
            case "PAD0_RIGHTTRIGGER","MOUSE1": if !c.same(old,"+attack") do continue
            case: continue
            }
        }
        sh.bind_key(h,k,pair[1])
    }
}

// Quake III's defaults were made for the cards of its day. Ours: pictures in full size, and sharp floors far out.
// The number is the version of r_knownDefaults that brought it.
OWN_GRAPHICS := [?]struct{name,before,now:string,since:int}{{"r_picmip","1","0",1},
    {"r_ext_texture_filter_anisotropic","0","1",1},{"r_ext_max_anisotropy","2","8",1},{"r_ext_multisample","0","-1",2}}
KNOWN :: 2

// A profile holds every setting, also those nobody touched. So one from before these defaults gets them once, where it
// still has the old ones. From then on what the player sets stays.
new_graphics :: proc(p:^Program)->core.Kind {
    con:=&p.shell.console
    c.get(con,"r_knownDefaults","0",c.ARCHIVE) or_return
    known:=number(p,"r_knownDefaults")
    for d in OWN_GRAPHICS do if d.since>known {
        v:=c.find(con,d.name)
        if (v.latched ? v.pending : v.value)==d.before do c.set(con,d.name,d.now,.Engine) or_return
    }
    if known>=KNOWN do return .None
    return c.set_number(con,"r_knownDefaults",KNOWN)
}

// A saved profile unbinds all keys first, so what is new since it was written would have none.
KEYS :: "6"
new_bindings :: proc(p:^Program)->core.Kind {
    con:=&p.shell.console
    c.get(con,"in_knownKeys","0",c.ARCHIVE) or_return
    if get(p,"in_knownKeys")==KEYS do return .None
    own_bindings(&p.shell,number(p,"in_knownKeys")+1)
    _,kind:=c.set(con,"in_knownKeys",KEYS,.Engine)
    return kind
}

own_input :: proc(p:^Program) {
    p.own.session.settings.spec=p.game.options
    p.own.session.settings.shell=&p.shell
    h:=&p.shell
    h.disconnected=false
    h.module_key=proc(h:^sh.Shell,k:int,down:bool) {
        if !down do return
        if h.catcher&1!=0 {
            if k==27 do sh.toggle(h)
            return
        }
        // The shell also sends togglemenu through the command queue.
        // A typed letter comes with 1024 added and has no binding.
        start:=owner(h).own.session.page==.Match && k==sh.key_number("PAD0_START")
        if !start && k!=27 && k<len(h.bindings) && c.same(h.bindings[k],"togglemenu") do return
        s:=&owner(h).own.session
        if s.page==.Match do owner(h).game.key(owner(h),k)
        else do own.key(s,&h.console,k)
        sh.set_catcher(h,s.page==.Walk ? 0 : 2)
    }
    s:=&p.own.session
    sh.set_catcher(h,s.page==.Walk ? 0 : 2)
    h.angles={s.pitch,s.yaw,0}
    h.mouse,h.previous,h.buttons={},{},{}
    h.now=i32(p.wall)
}

own_assets :: proc(p:^Program)->core.Kind {
    s,r:=&p.own.session,&p.modules.media.render
    s.font=p.overlay.font
    if r.register_shader_no_mip!=nil {
        for name,tool in ([own.Tool]string{.Launcher="gfx/launcher",.Grab="gfx/grab"}) {
            if own.has(&p.fs,fmt.tprintf("%s.tga",name)) do s.barrels[tool]=r.register_shader_no_mip(r.data,name) or_return
        }
        s.white=r.register_shader_no_mip(r.data,"$whiteimage") or_return
        if own.has(&p.fs,"menu/background.tga") do s.background=r.register_shader_no_mip(r.data,"menu/background") or_return
        if own.has(&p.fs,"menu/cursor.tga") do s.cursor=r.register_shader_no_mip(r.data,"menu/cursor") or_return
        if p.upload!=nil && !own.has(&p.fs,"gfx/2d/bigchars.tga") {
            s.font=p.upload(p,15,"fallback",256,256,own.emergency_font()) or_return
            p.overlay.font=s.font
            p.overlay.background,p.overlay.white=s.white,s.white
        }
    }
    if s.background==0 do s.background=s.white
    if r.register_shader!=nil {
        s.solid=r.register_shader(r.data,"solid") or_return
        s.glow=r.register_shader(r.data,"glow") or_return
    }
    if s.solid==0 do s.solid=s.white
    if r.register_shader!=nil && own.has(&p.fs,"gfx/blast.tga") do s.flare=r.register_shader(r.data,"gfx/blast") or_return
    for path,i in ([4]string{"menu/move.wav","menu/select.wav","tool/fire.wav","tool/burst.wav"}) {
        if own.has(&p.fs,path) do s.sounds[i]=register_sound(p,path)
    }
    own_input(p)
    return .None
}

own_menu :: proc(p:^Program)->core.Kind {
    own.clear(&p.own.session)
    own_assets(p) or_return
    s:=&p.own.session
    own.catalog(s,&p.fs,&p.modules.media.render) or_return
    if p.game.menu!=nil do p.game.menu(p)
    if msg:=get(p,"com_errorMessage"); msg!="" {
        c.replace(&s.message,msg)
        c.set(&p.shell.console,"com_errorMessage","",.Engine) or_return
    }
    if s.message!="" do c.say(&p.shell.console,"%s\n",s.message)
    return end_level(p)
}

// After a failed load: the limit the map is over, or nothing. It never refuses a map itself. The
// menu shows at most 132 letters with the map's name.
over_limit :: proc(p:^Program,path,reason:string)->string {
    FILE :: 128<<20 // the map reader's own limit
    f,found:=files.open(&p.fs,path)
    if !found do return ""
    defer files.close(&f)
    if f.size>FILE {
        return fmt.tprintf("the file is too big, %d MB. The limit is %d MB.",(f.size+(1<<20)-1)>>20,FILE>>20)
    }
    if strings.contains(reason,"BSP lump range or size") {
        data,err:=files.read(&p.fs,&f)
        defer delete(data)
        if err!=.None || len(data)<size_of(world.Header) do return ""
        header:world.Header
        copy(mem.ptr_to_bytes(&header),data[:])
        // The first model is the map itself.
        if n:=int(header.lumps[7].size)/size_of(world.Model); n>256 && int(header.lumps[7].offset)+int(header.lumps[7].size)<=len(data) {
            return fmt.tprintf("it has %d kinds of objects. The limit is 255.",n-1)
        }
    }
    if strings.contains(reason,"BSP patch limit") do return "its curved surfaces are too detailed."
    if p.display==nil do return ""
    s:=&p.display.scene.scene
    // These counts stop at the surface that went over, so they say "more than".
    switch reason {
    case "Map geometry budget exceeded":
        if len(s.vertices)>2_000_000 {
            return fmt.tprintf("too many corners, %d in the file. The limit is 2000000.",max(len(p.display.scene.bsp.vertices),len(s.vertices)))
        }
        if s.max_vertices>4_000_000 do return "its materials draw more than 4000000 corners, the limit."
        return "it has more than 4000000 triangles, the limit."
    case "Map exceeds pipeline or shader limit":
        if len(s.groups)>4096 do return "it has more than 4096 kinds of surface, the limit."
        return "its materials need more than 256 ways of drawing, the limit."
    }
    return ""
}

own_map :: proc(p:^Program,name:string)->core.Kind {
    path:=fmt.aprintf("maps/%s.bsp",name)
    defer delete(path)
    if !files.safe_path(name) || !own.has(&p.fs,path) do return fail(p,fmt.tprintf("Map not found: %s",name))
    p.own.walking=true
    started:=sdl.GetTicks()
    begin_level(p) or_return
    if d:=p.display; d!=nil && d.window!=nil && p.game.loading!=nil {
        g:=&d.scene
        ms.begin_loading(g,i32(p.real))
        defer g.loading=false
        p.game.loading(p,name) or_return
        if len(g.scene.batches)>0 do render.loading_page(&d.gpu,g,started) or_return
    }
    r:=&p.modules.media.render
    if r.load_world==nil do return fail(p,"Map display unavailable")
    s:=&p.own.session
    s.path=strings.clone(name)
    w:=&p.modules.collision
    defer {
        e:=&p.engine.errors
        text:=string(e.message[:e.length])
        if e.pending==.Drop {
            why:=over_limit(p,path,text)
            if why=="" && strings.contains(text,"BSP ") do why="the map file is damaged. Choose another map."
            if why!="" {
                c.say(&p.shell.console,"%s: %s\n",path,text)
                msg:=fmt.tprintf("Cannot load %.28s: %s",name,why)
                e.length=copy(e.message[:],msg)
                e.message[e.length]=0
            }
        }
    }
    r.load_world(r.data,path) or_return
    if d:=p.display; d!=nil {
        render.show_page(&d.gpu) or_return
        w=&d.scene.bsp
        d.scene.scene.reverse_depth=true
        d.scene.scene.pack_unfogged=true
    }
    else { sh.load_world(&p.modules,path) or_return }
    wanted:=""
    if v:=c.find(&p.shell.console,"startplace");v!=nil do wanted=v.value
    own.start(s,w,r,&p.engine.errors,wanted) or_return
    if s.no_such_start do c.say(&p.shell.console,"%s has no start named %s, this is its first\n",name,wanted)
    if d:=p.display; d!=nil { own.start_cells(s,&p.fs,&p.engine.errors,false,&d.scene,&d.gpu,maker=p.game.maker) or_return }
    else { own.start_cells(s,&p.fs,&p.engine.errors,maker=p.game.maker) or_return }
    own_assets(p) or_return
    if d:=p.display; d!=nil do render.show_page(&d.gpu) or_return
    if p.game.open!=nil {
        p.game.open(p,name) or_return
        p.own.playing=s.match
    }
    c.set(&p.shell.console,"mapname",name,.Engine) or_return
    return end_level(p)
}

own_frame :: proc(p:^Program,elapsed:int)->core.Kind {
    s,h,m:=&p.own.session,&p.shell,&p.modules.media
    own.preview_tick(s,&h.console,elapsed)
    own.pad_assets(s,p.game.options,&p.fs,&m.render) or_return
    p.real+=elapsed
    h.realtime=i32(p.real)
    if d:=p.display; d!=nil && d.resize_at!=0 {
        sync_dimensions(p)
    }
    if s.cue!=0 {
        id:=s.sounds[s.cue-1]
        if id>0 do sound.start(&p.audio.mixer,effect(&p.audio,id),0,1,p.real,nil,true)
        s.cue=0
    }
    animate_console(p,elapsed)
    begin_frame(p) or_return
    if p.own.walking {
        if p.own.playing {
            step_game(p,elapsed) or_return
        } else {
            own.move_cells(s,&p.engine.errors) or_return
            own.tick(s,h,i32(p.wall),elapsed)
            own.view(s,&m.render,&m.config,h) or_return
        }
    }
    if !p.own.playing || s.page!=.Walk {
        own.draw(own.canvas(&m.render,s,m.config.width,m.config.height),h,elapsed) or_return
        own.draw_ride_text(own.canvas(&m.render,s,m.config.width,m.config.height),h) or_return
    }
    if s.page==.Match do p.game.overlay(p) or_return
    present(p) or_return
    ride_sound(p)
    if p.game.sound!=nil do p.game.sound(p)
    menu_song(p)
    pump(p)
    return .None
}

own_pointer :: proc(p:^Program,ev:^sdl.Event) {
    s:=&p.own.session
    if s.page==.Walk || p.shell.catcher&1!=0 do return
    x,y:f32
    if ev.type==.MOUSE_MOTION { x,y=ev.motion.x,ev.motion.y }
    else if ev.type==.MOUSE_BUTTON_DOWN { x,y=ev.button.x,ev.button.y }
    else { return }
    w,h:i32
    if !sdl.GetWindowSize(p.display.window,&w,&h) || w<=0 || h<=0 do return
    d:=own.canvas(nil,s,w,h)
    x,y=(x-d.left)/d.scale,(y-d.top)/d.scale
    if s.page==.Match do p.game.pointer(p,x,y)
    else do own.pointer(s,x,y)
}

own_mouse_mode :: proc(p:^Program)->bool {
    s:=&p.own.session
    hide:=p.audio.focused && s.cursor!=0 && s.pointing && p.shell.catcher&1==0
    if hide!=p.own.hidden {
        if hide { _=sdl.HideCursor() } else { _=sdl.ShowCursor() }
        p.own.hidden=hide
    }
    return s.page==.Walk
}

end_own :: proc(p:^Program) {
    if !p.own.menu && !p.own.walking do return
    if p.own.hidden { _=sdl.ShowCursor(); p.own.hidden=false }
    p.shell.module_key=p.own.key
    own.clear(&p.own.session)
    p.own.walking=false
    if p.shell.seats.listen do p.shell.seats={}
    if p.game.close!=nil do p.game.close(p)
    p.own.playing=false
    p.own.machine={}
}
