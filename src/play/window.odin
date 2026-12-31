// SPDX-License-Identifier: GPL-2.0-or-later
package play

import "core:strings"
import "core:fmt"
import sdl "vendor:sdl3"
import "../core"
import c "../console"
import "../render"
import ms "../render/mapscene"
import sh "../shell"
import input "../shell/sdl"
import "../sound/output"

Display :: struct {
    window:^sdl.Window,
    interactive:bool,
    mode,windowed:Video_Mode,
    requested_refresh:int,
    pad:Pad,
    gpu:render.Renderer,
    scene:ms.Game,
    textures:render.Texture_Settings,
    shot:Screenshot,
    shot_numbers:map[string][2]int,
    paste:string,
    watched:int,
    last_cluster:int,
    cluster_shown:bool,
    updates,shown:int,
    resize_at:int,
    relative,alt_enter:bool,
}

// CPU scene submission also runs in the headless integration check.
display :: proc(p:^Program,window:bool)->core.Kind {
    p.display=new(Display)
    d:=p.display
    d.scene.files=&p.fs
    d.scene.config={width=960,height=600,window_aspect=1.6,color_bits=32,depth_bits=24,stencil_bits=8,max_texture_size=4096,device_supports_gamma=1}
    p.upload=video_frame
    if !window do return .None
    if !sdl.Init({.VIDEO,.GAMEPAD}) do return core.raise_error(&p.engine.errors,.Fatal,string(sdl.GetError()))
    d.interactive=true
    return .None
}

// Startup configs and command-line overrides must precede window creation.
open_window :: proc(p:^Program)->core.Kind {
    d:=p.display
    id:=sdl.GetPrimaryDisplay()
    available_modes(p,id) or_return
    d.mode=requested_mode(p,id)
    d.windowed=d.mode
    title:=game_name(p.game)
    if style:=p.game.options.style; style!=nil && style.title!="" {
        if p.game.name=="" do title=style.title
        if style.subtitle!="" do title=fmt.tprintf("%s: %s",title,style.subtitle)
    }
    caption:=strings.clone_to_cstring(title)
    defer delete(caption)
    d.window=sdl.CreateWindow(caption,d.mode.width,d.mode.height,{.VULKAN,.RESIZABLE,.HIGH_PIXEL_DENSITY})
    if d.window==nil do return core.raise_error(&p.engine.errors,.Fatal,string(sdl.GetError()))
    // Wait for the window manager's first configure without consuming
    // keyboard, controller or quit events intended for the frame loop.
    _=sdl.SyncWindow(d.window)
    until:=sdl.GetTicks()+200
    for {
        sdl.PumpEvents()
        if sdl.HasEvent(.WINDOW_PIXEL_SIZE_CHANGED) || sdl.HasEvent(.WINDOW_EXPOSED) || sdl.GetTicks()>=until do break
        sdl.Delay(1)
    }
    _=sdl.StartTextInput(d.window)
    p.events=window_events
    p.shell.clipboard=clipboard
    return .None
}

close_display :: proc(p:^Program) {
    d:=p.display
    if d==nil do return
    render.shutdown(&d.gpu)
    ms.shutdown(&d.scene)
    if p.shell.seats.active do close_seats(p)
    if d.pad.device!=nil do sdl.CloseGamepad(d.pad.device)
    if d.window!=nil do sdl.DestroyWindow(d.window)
    delete(d.paste)
    for game in d.shot_numbers do delete(game)
    delete(d.shot_numbers)
    free(d)
    p.display=nil
}

clipboard :: proc(s:^sh.Shell)->string {
    d:=owner(s).display
    text:=sdl.GetClipboardText()
    if text==nil do return ""
    defer sdl.free(text)
    delete(d.paste)
    d.paste=strings.clone(string(cast(cstring)text))
    return d.paste
}

size :: proc(d:^Display) {
    if d.window==nil do return
    w,h:i32
    if sdl.GetWindowSizeInPixels(d.window,&w,&h) do set_pixels(d,w,h)
}

set_pixels :: proc(d:^Display,w,h:i32) {
    if w>0 && h>0 {
        d.scene.config.width,d.scene.config.height=w,h
        aspect:=d.mode.pixel_aspect
        if aspect<=0 do aspect=1
        d.scene.config.window_aspect=f32(w)/(f32(h)*aspect)
    }
}

// Called at registration boundaries, outside the debounced resize path.
sync_dimensions :: proc(p:^Program) {
    d,m:=p.display,&p.modules.media.config
    if d!=nil {
        if d.window!=nil do sdl.PumpEvents()
        size(d)
        cfg:=&d.scene.config
        m.fullscreen,m.display_frequency=cfg.fullscreen,cfg.display_frequency
        m.width,m.height,m.window_aspect=cfg.width,cfg.height,cfg.window_aspect
        d.resize_at=0
    }
    sh.console_width(&p.shell,max(1,int(m.width)/8-2))
}

fullscreen_key :: proc(p:^Program,key:^sdl.KeyboardEvent)->bool {
    if key.key!=sdl.K_RETURN do return false
    d:=p.display
    if !key.down {
        handled:=d.alt_enter
        d.alt_enter=false
        return handled
    }
    if key.mod&sdl.KMOD_ALT=={} do return d.alt_enter
    if !key.repeat && !d.alt_enter {
        d.alt_enter=true
        if p.own.session.settings.remaining>0 do return true
        c.set_number(&p.shell.console,"r_fullscreen",number(p,"r_fullscreen")==0 ? 1 : 0)
    }
    return true
}

want_fullscreen :: proc(p:^Program)->bool {
    o:=&p.own.session.settings
    full:=number(p,"r_fullscreen")!=0
    if o.remaining>0 do full=o.draft.full
    if !full do return false
    if number(p,"in_nograb")==0 do return true
    c.say(&p.shell.console,"Fullscreen not allowed with in_nograb 1\n")
    c.set_number(&p.shell.console,"r_fullscreen",0)
    return false
}

apply_mode :: proc(p:^Program)->core.Kind {
    d:=p.display
    if d==nil || d.window==nil do return .None
    mode:=c.find(&p.shell.console,"r_fullscreen")
    wanted:=want_fullscreen(p)
    mode.modified=false
    actual:=.FULLSCREEN in sdl.GetWindowFlags(d.window)
    select_resolution(p,wanted,actual)
    if actual!=wanted {
        // Initial registration precedes device creation. Later switches
        // invalidate the live swapchain before the next presentation.
        if d.gpu.window!=nil {
            render.set_fullscreen(&d.gpu,wanted) or_return
        } else if !sdl.SetWindowFullscreen(d.window,wanted) {
            c.say(&p.shell.console,"Fullscreen switch failed: %s\n",string(sdl.GetError()))
        }
        _=sdl.SyncWindow(d.window)
        sdl.PumpEvents()
        actual=.FULLSCREEN in sdl.GetWindowFlags(d.window)
        if !actual && !wanted do select_resolution(p,false,false)
        if actual!=wanted {
            c.set_number(&p.shell.console,"r_fullscreen",actual ? 1 : 0) or_return
            mode.modified=false
        }
    }
    d.scene.config.fullscreen=i32(actual)
    d.scene.config.display_frequency=0
    if actual {
        if active:=sdl.GetWindowFullscreenMode(d.window); active!=nil {
            d.scene.config.display_frequency=i32(active.refresh_rate+0.5)
        }
    }
    return .None
}

window_events :: proc(p:^Program)->core.Kind {
    d:=p.display
    rescan:=false
    ev:sdl.Event
    for sdl.PollEvent(&ev) {
        if (ev.type==.KEY_DOWN || ev.type==.KEY_UP) && fullscreen_key(p,&ev.key) do continue
        #partial switch ev.type {
        case .QUIT,.WINDOW_CLOSE_REQUESTED:
            p.quit=true
            return save_config(p)
        case .GAMEPAD_ADDED,.GAMEPAD_REMOVED,.GAMEPAD_REMAPPED: rescan=true
        case .GAMEPAD_AXIS_MOTION,.GAMEPAD_BUTTON_DOWN,.GAMEPAD_BUTTON_UP:
            if p.shell.seats.active do seat_event(p,&ev)
            continue
        case .JOYSTICK_AXIS_MOTION,.JOYSTICK_BUTTON_DOWN,.JOYSTICK_BUTTON_UP:
            // Poll only the selected controller once. SDL also emits raw
            // joystick events for the same physical buttons and axes.
            continue
        case .WINDOW_FOCUS_LOST: p.audio.focused=false; d.alt_enter=false
        case .WINDOW_FOCUS_GAINED: p.audio.focused=true
        case .AUDIO_DEVICE_REMOVED: output.lost(&p.audio.device,ev.adevice.which)
        case .KEY_DOWN,.MOUSE_BUTTON_DOWN:
            if ev.type==.KEY_DOWN && ev.key.repeat && p.shell.catcher==0 do continue
            if p.fullscreen!=0 {
                key:= -1
                if ev.type==.KEY_DOWN { key=input.translate(ev.key.key,ev.key.scancode) }
                else if ev.button.button==1 { key=sh.key_number("MOUSE1") }
                if sh.stops_playback(&p.shell,key) { end_movie(p) or_return; continue }
            }
        case .WINDOW_PIXEL_SIZE_CHANGED,.WINDOW_RESTORED,.WINDOW_ENTER_FULLSCREEN,.WINDOW_LEAVE_FULLSCREEN:
            d.gpu.dirty=true
            size(d)
            // The modules cache glconfig. Re-register once the resize settles.
            if ev.type==.WINDOW_PIXEL_SIZE_CHANGED && (p.modules.ui.started || local_game(p)) &&
               (p.modules.media.config.width!=d.scene.config.width || p.modules.media.config.height!=d.scene.config.height) {
                d.resize_at=p.wall+200
            }
        }
        if local_game(p) do own_pointer(p,&ev)
        input.event(&p.shell,&ev,i32(p.wall)) or_return
    }
    if rescan do scan_pads(p) or_return
    poll_pad(p)
    relative:=p.audio.focused && p.shell.catcher&1==0 && number(p,"in_nograb")==0
    if local_game(p) do relative=own_mouse_mode(p) && relative
    if relative!=d.relative && sdl.SetWindowRelativeMouseMode(d.window,relative) do d.relative=relative
    return .None
}

video_frame :: proc(p:^Program,id:int,name:string,w,h:int,rgba:[]byte)->(i32,core.Kind) {
    return ms.video_frame(&p.display.scene,id,name,w,h,rgba)
}

begin_level :: proc(p:^Program)->core.Kind {
    d,m:=p.display,&p.modules.media
    if d!=nil {
        render.shutdown(&d.gpu)
        apply_mode(p) or_return
        d.watched,d.updates,d.shown=0,0,0
        if m.update_screen==nil do m.update_screen=loading_screen
        m.render=ms.calls(&d.scene)
    }
    sync_dimensions(p)
    r:=&m.render
    if r.begin_level!=nil do r.begin_level(r.data,&m.config) or_return
    if d!=nil {
        level_settings(p)
        live_settings(p) or_return
        if d.window!=nil {
            render.start(&d.gpu,&p.engine.errors,d.window,number(p,"r_swapInterval")!=0,number(p,"r_validation")!=0,d.textures) or_return
            render.set_gamma(&d.gpu,sh.value(&p.shell,"r_gamma"))
            render.device_config(&d.gpu,&d.scene.config)
            m.config=d.scene.config
        }
    }
    return load_overlay(p)
}

end_level :: proc(p:^Program)->core.Kind {
    d,r:=p.display,&p.modules.media.render
    if r.end_level!=nil do r.end_level(r.data) or_return
    if d!=nil && d.window!=nil {
        update_wall_movies(p,true)
        render.attach_map(&d.gpu,&d.scene.scene,&p.fs) or_return
        render.sync_video(&d.gpu,&d.scene) or_return
        if d.updates>0 && number(p,"developer")!=0 {
            c.say(&p.shell.console,"Loading screen: %d presented, %d updates\n",d.shown,d.updates)
        }
    }
    return .None
}

begin_frame :: proc(p:^Program)->core.Kind {
    d:=p.display
    if d==nil do return .None
    live_settings(p) or_return
    ms.begin_frame(&d.scene,i32(p.real))
    return .None
}

// Prime registered video maps during load and pick up late registrations.
update_wall_movies :: proc(p:^Program,prime:=false) {
    d:=p.display
    if number(p,"r_inGameVideo")==0 {
        if d.watched!=0 {
            for v,i in p.movies {if v!=nil && v.flags&16!=0 do close_movie(p,i)}
            d.watched=0
        }
        return
    }
    sources:=d.scene.scene.sources
    for d.watched<len(sources) {
        src:=sources[d.watched]
        d.watched+=1
        if src.video do open_movie(p,src.name,{},2|8|16)
    }
    for movie,i in p.movies {
        if movie==nil || movie.flags&16==0 {continue}
        // Prime once at registration. During play the completed draw list
        // includes portal views, animated stages and the 2D overlay.
        if prime || movie_submitted(&d.scene.scene,movie.name) do advance_movie(p,i)
    }
}

present :: proc(p:^Program)->core.Kind {
    overlay(p) or_return
    if p.display!=nil do update_wall_movies(p)
    if p.draw!=nil do p.draw(p) or_return
    d:=p.display
    if d!=nil && d.window!=nil {
        d.gpu.capture=d.shot.pending
        when BENCH do mark(.Draw)
        drawn:=render.game_frame(&d.gpu,&d.scene) or_return
        when BENCH do mark(.Submit)
        if drawn do first_frame(p.game.update)
        if drawn do graphics_stats(p)
        if drawn do watch_smoothing(p) or_return
        if drawn && d.shot.pending do save_shot(p)
        if !drawn do sdl.Delay(8)
        if c.find(&p.shell.console,"r_fullscreen").modified {
            apply_mode(p) or_return
            size(d)
            if d.scene.config.fullscreen!=p.modules.media.config.fullscreen do d.resize_at=p.wall+200
        }
    }
    return .None
}

// Pump the native queue even on a minimized window. Leave input and
// commands queued until the outer frame can safely change sessions.
loading_screen :: proc(host:rawptr,call:^sh.Media_Call)->i32 {
    p:=cast(^Program)host
    d:=p.display
    if d==nil || d.scene.loading || p.engine.errors.pending!=.None do return 0
    if d.window!=nil do sdl.PumpEvents()
    if d.scene.ready do return 0
    // The enclosing VM call checks the engine's error latch on return.
    _=loading_view(p,call.ui)
    return 0
}

loading_view :: proc(p:^Program,ui:bool)->core.Kind {
    d,h:=p.display,&p.modules
    g:=&d.scene
    ms.begin_loading(g,i32(p.real))
    defer g.loading=false
    if ui {
        sh.invoke(&h.ui.image,5,p.shell.realtime) or_return
    } else {
        // CG_DrawActiveFrame draws the levelshot, progress text and icons
        // while CG_Init has a loading string. Do not run the client loop.
        sh.invoke(&h.cg.image,3,p.clock.time,0,i32(p.client.playback)) or_return
    }
    if len(g.scene.batches)==0 do return .None
    d.updates+=1
    if d.window!=nil {
        drawn:=render.loading_frame(&d.gpu,g) or_return
        if drawn do d.shown+=1
    }
    return .None
}
