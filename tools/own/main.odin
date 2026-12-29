// SPDX-License-Identifier: GPL-2.0-or-later
package main

import "core:fmt"
import "core:mem"
import "core:os"
import sdl "vendor:sdl3"
import c "../../src/console"
import "../../src/core"
import "../../src/own"
import "../../src/play"
import "../../src/render"
import sh "../../src/shell"

press :: proc(p:^play.Program,k:int) {
    sh.key_event(&p.shell,k,true,i32(p.wall))
    sh.key_event(&p.shell,k,false,i32(p.wall))
}

shot :: proc(p:^play.Program,name:string)->core.Kind {
    for _ in 0..<3 do play.frame(p,16) or_return
    if len(os.args)<5 do return .None
    d:=p.display
    gpu:=&d.gpu
    if gpu.level.scene==nil {
        gamma:=gpu.gamma
        render.start(gpu,&p.engine.errors,nil,false,false,d.textures) or_return
        render.set_gamma(gpu,gamma)
        render.attach_map(gpu,&d.scene.scene,&p.fs) or_return
        render.resize(gpu,{u32(d.scene.config.width),u32(d.scene.config.height)}) or_return
        render.sync_video(gpu,&d.scene) or_return
    }
    _=render.game_frame(gpu,&d.scene) or_return
    return render.save_png(gpu,fmt.tprintf("%s/%s.png",os.args[4],name))
}

run :: proc(p:^play.Program)->core.Kind {
    pictures:=len(os.args)>4
    play.display(p,false) or_return
    if len(os.args)>5 && os.args[5]=="1080" {
        play.set_pixels(p.display,1920,1080)
    } else {
        play.set_pixels(p.display,1280,720)
    }
    args:=[]string{"+set","fs_basepath",os.args[1],"+set","s_initsound","0","+set","r_fullscreen","0",
        "+set","r_mode","-1","+set","r_customwidth","1280","+set","r_customheight","720",
        "+set","r_swapInterval","1"}
    if os.args[3]!="override" do args=args[:len(args)-3]
    play.init(p,args,os.args[2],{}) or_return
    h,s:=&p.shell,&p.own.session
    assert(p.own.menu && play.base_game(p)=="base" && p.server.game==nil)
    if os.args[3]=="empty" do assert(sh.enabled(h,"in_joystick") && sh.enabled(h,"r_swapInterval"))
    if os.args[3]=="saved" do assert(!sh.enabled(h,"r_swapInterval"))
    if os.args[3]=="override" do assert(sh.enabled(h,"r_swapInterval"))
    if os.args[3]=="course" do assert(!sh.enabled(h,"in_joystick"))
    fmt.println("menu",len(s.maps),s.message)
    shot(p,os.args[3]) or_return
    press(p,sh.key_number("PAD0_DPAD_DOWN"))
    press(p,sh.key_number("PAD0_A"))
    assert(s.page==.Settings)
    press(p,9)
    press(p,9)
    old:=sh.value(h,"sensitivity")
    press(p,sh.key_number("RIGHTARROW"))
    assert(sh.value(h,"sensitivity")!=old)
    if os.args[3]=="empty" {
        for _ in 0..<2 do press(p,sh.key_number("PAD0_LEFTSHOULDER"))
        for _ in 0..<2 do press(p,sh.key_number("PAD0_DPAD_DOWN"))
        press(p,sh.key_number("PAD0_A"))
        assert(s.page==.Settings && !sh.enabled(h,"r_swapInterval"))
        play.frame(p,16) or_return
        press(p,27)
        assert(s.page==.Main)
        return .None
    }
    if os.args[3]=="main" do shot(p,"settings") or_return
    press(p,27)
    own.pointer(s,234,200)
    press(p,sh.key_number("MOUSE1"))
    assert(s.page==.Maps)
    if len(s.maps)==0 {
        assert(s.message!="")
        press(p,13)
        assert(s.page==.Main)
        return .None
    }
    if os.args[3]=="main" do shot(p,"maps") or_return
    press(p,13)
    play.frame(p,16) or_return
    reason:string
    switch os.args[3] {
    case "bad": reason="the map file is damaged. Choose another map."
    case "nostart": reason="the map has no player start."
    case "big": reason="the file is too big, 129 MB. The limit is 128 MB."
    case "many": reason="it has 299 kinds of objects. The limit is 255."
    case "corners": reason="too many corners, 2000001 in the file. The limit is 2000000."
    case "triangles": reason="it has more than 4000000 triangles, the limit."
    }
    if reason!="" {
        assert(s.page==.Main)
        assert(s.message==fmt.tprintf("Cannot load %s: %s",s.maps[0].name,reason))
        fmt.println("map error",s.message)
        return shot(p,"error")
    }
    assert(p.own.walking && p.server.game==nil)
    c.execute_line(&h.console,"showmove 1") or_return
    shot(p,"walk") or_return
    before:=s.player.pos
    sh.key_event(h,'w',true,0)
    for _ in 0..<20 do play.frame(p,16) or_return
    sh.key_event(h,'w',false,0)
    assert(s.player.pos!=before)
    press(p,27)
    assert(s.page==.Pause)
    pos:=s.player.pos
    shot(p,"pause") or_return
    assert(pos==s.player.pos)
    press(p,sh.key_number("PAD0_START"))
    play.frame(p,16) or_return
    assert(s.page==.Walk && h.catcher==0)
    press(p,27)
    press(p,sh.key_number("DOWNARROW"))
    press(p,13)
    play.frame(p,16) or_return
    assert(p.own.walking && s.page==.Walk)
    c.execute_line(&h.console,"noclip") or_return
    assert(s.noclip)
    c.execute_line(&h.console,"disconnect") or_return
    assert(!p.own.walking && s.page==.Main)
    for i in 0..<len(s.maps) {
        line:=fmt.tprintf("devmap %s",s.maps[i].name)
        c.execute_line(&h.console,line) or_return
        play.frame(p,16) or_return
        assert(p.own.walking)
        fmt.println("loaded",s.path,s.player.pos)
        if pictures do shot(p,s.path) or_return
        c.execute_line(&h.console,"disconnect") or_return
    }
    return .None
}

main :: proc() {
    tracker:mem.Tracking_Allocator
    original:=context.allocator
    mem.tracking_allocator_init(&tracker,original)
    context.allocator=mem.tracking_allocator(&tracker)
    p:=new(play.Program)
    result:=run(p)
    if result!=.None {
        for e in ([2]^core.Errors{&p.engine.errors,&p.local.errors}) do fmt.eprintln(result,e.pending,string(e.message[:e.length]))
    }
    play.destroy(p)
    free(p)
    sdl.Quit()
    context.allocator=original
    for _,a in tracker.allocation_map do fmt.eprintln("unreleased",a.location)
    ok:=result==.None && len(tracker.allocation_map)==0
    mem.tracking_allocator_destroy(&tracker)
    if !ok do os.exit(1)
}
