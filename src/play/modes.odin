// SPDX-License-Identifier: GPL-2.0-or-later
// Adapted from Quake III Arena. Copyright (C) 1999-2005 Id Software, Inc.
package play

import "core:fmt"
import "core:strings"
import sdl "vendor:sdl3"
import c "../console"
import "../core"
import sh "../shell"

MODES :: [?][2]i32{
    {320,240},{400,300},{512,384},{640,480},{800,600},{960,720},
    {1024,768},{1152,864},{1280,1024},{1600,1200},{2048,1536},{856,480},
}

Video_Mode :: struct {
    width,height:i32,
    pixel_aspect:f32,
    desktop:bool,
}

choose_mode :: proc(index:int,w,h:i32,aspect:f32,desktop:[2]i32)->Video_Mode {
    modes:=MODES
    if index>=0 && index<len(modes) do return {modes[index][0],modes[index][1],1,false}
    if index== -2 && desktop.x>0 && desktop.y>0 do return {desktop.x,desktop.y,1,true}
    if index== -1 && w>0 && h>0 && w<=32768 && h<=32768 && aspect>0 && aspect<=max(f32) {
        return {w,h,aspect,false}
    }
    return {640,480,1,false}
}

mode_list :: proc(con:^c.Console,_:[]string)->core.Kind {
    c.say(con,"Mode -2: desktop\nMode -1: custom\n")
    for wh,i in MODES do c.say(con,"Mode %2d: %dx%d%s\n",i,wh.x,wh.y,i==11 ? " (wide)" : "")
    return .None
}

mode_settings :: proc(con:^c.Console)->core.Kind {
    graphics_settings(con) or_return
    refresh:=c.get(con,"r_displayRefresh","0",c.LATCH) or_return
    c.check_range(con,refresh,0,200,true)
    for pair in ([][2]string{{"r_mode","-2"},{"r_customwidth","1600"},{"r_customheight","1024"},{"r_customPixelAspect","1"}}) {
        c.get(con,pair[0],pair[1],c.ARCHIVE|c.LATCH) or_return
    }
    return .None
}

requested_mode :: proc(p:^Program,id:sdl.DisplayID)->Video_Mode {
    desktop:[2]i32
    if m:=sdl.GetDesktopDisplayMode(id); m!=nil do desktop={m.w,m.h}
    if o:=&p.own.session.settings; o.remaining>0 {
        wh:=o.draft.size
        return choose_mode(-2 if wh.x==0 else -1,wh.x,wh.y,1,desktop)
    }
    return choose_mode(number(p,"r_mode"),i32(number(p,"r_customwidth")),i32(number(p,"r_customheight")),
        sh.value(&p.shell,"r_customPixelAspect"),desktop)
}

available_modes :: proc(p:^Program,id:sdl.DisplayID)->core.Kind {
    n:i32
    modes:=sdl.GetFullscreenDisplayModes(id,&n)
    if modes==nil do return .None
    defer sdl.free(modes)
    b:strings.Builder
    defer strings.builder_destroy(&b)
    previous:[2]i32
    for m in modes[:n] {
        if m.w==previous.x && m.h==previous.y do continue
        if len(strings.to_string(b))>960 do break
        if len(strings.to_string(b))>0 do strings.write_byte(&b,' ')
        fmt.sbprintf(&b,"%dx%d",m.w,m.h)
        previous={m.w,m.h}
    }
    m:=requested_mode(p,id)
    if !m.desktop do c.set(&p.shell.console,"r_currentSize",fmt.tprintf("%dx%d",m.width,m.height),.Engine) or_return
    c.set(&p.shell.console,"r_availableModes",strings.to_string(b),.Engine) or_return
    return .None
}

// Once a resize settles, the renderer can be recreated without forcing
// the original request back onto a user-resized or tiled window.
select_resolution :: proc(p:^Program,wanted,actual:bool) {
    d:=p.display
    id:=sdl.GetDisplayForWindow(d.window)
    mode:=requested_mode(p,id)
    refresh:=wanted ? number(p,"r_displayRefresh") : 0
    if d.mode==mode && d.requested_refresh==refresh && wanted==actual && (wanted || d.windowed==mode) do return
    d.requested_refresh=refresh
    if wanted {
        closest:sdl.DisplayMode
        if (!mode.desktop || refresh>0) && sdl.GetClosestFullscreenDisplayMode(id,mode.width,mode.height,f32(refresh),false,&closest) &&
           closest.w==mode.width && closest.h==mode.height {
            if !sdl.SetWindowFullscreenMode(d.window,closest) {
                c.say(&p.shell.console,"SDL_SetWindowFullscreenMode failed: %s\n",string(sdl.GetError()))
            }
        } else {
            if refresh>0 {
                c.say(&p.shell.console,"No fullscreen mode for %dx%d at %d Hz. Using desktop mode.\n",mode.width,mode.height,refresh)
            }
            if sdl.GetWindowFullscreenMode(d.window)!=nil {
                // SDL uses a null mode for borderless desktop fullscreen.
                clear:=cast(proc "c" (^sdl.Window,^sdl.DisplayMode)->bool)sdl.SetWindowFullscreenMode
                _=clear(d.window,nil)
            }
        }
    } else if !actual && d.windowed!=mode {
        d.windowed=mode
        if !sdl.SetWindowSize(d.window,mode.width,mode.height) {
            c.say(&p.shell.console,"Window size change failed: %s\n",string(sdl.GetError()))
        }
    }
    if !actual || wanted do d.mode=mode
    _=sdl.SyncWindow(d.window)
    sdl.PumpEvents()
}
