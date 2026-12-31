// SPDX-License-Identifier: GPL-2.0-or-later
package play

import "core:fmt"
import "core:os"
import "core:strings"
import sdl "vendor:sdl3"
import "../files"
import "../upgrade"
import u "../lib/updates"

Meter :: struct {
    window:^sdl.Window,
    renderer:^sdl.Renderer,
    percent:int,
    session:^upgrade.Session,
}

progress :: proc(done,total:int,user:rawptr)->bool {
    bar:=cast(^Meter)user
    if total==0 {
        sdl.DestroyRenderer(bar.renderer)
        sdl.DestroyWindow(bar.window)
        sdl.Quit()
        bar^={}
        return true
    }
    if bar.window==nil {
        if !sdl.Init({.VIDEO}) do return false
        bar.window=sdl.CreateWindow(fmt.ctprint(bar.session.title),560,108,{})
        if bar.window==nil do return false
        bar.renderer=sdl.CreateRenderer(bar.window,"software")
        if bar.renderer==nil do return false
        sdl.SetRenderScale(bar.renderer,2,2)
        bar.percent=-1
    }
    event:sdl.Event
    for sdl.PollEvent(&event) {
        if event.type==.QUIT || event.type==.WINDOW_CLOSE_REQUESTED do return false
    }
    n:=done*100/total
    if n==bar.percent do return true
    bar.percent=n
    r:=bar.renderer
    sdl.SetRenderDrawColor(r,249,247,238,255)
    sdl.RenderClear(r)
    sdl.SetRenderDrawColor(r,33,39,71,255)
    label:=fmt.ctprintf("Installing update %.14s",bar.session.destination)
    if n==100 do label="Checking update"
    sdl.RenderDebugText(r,12,13,label)
    sdl.SetRenderDrawColor(r,211,215,218,255)
    track:=sdl.FRect{12,32,256,8}
    sdl.RenderFillRect(r,&track)
    track.w*=f32(n)/100
    sdl.SetRenderDrawColor(r,18,119,184,255)
    sdl.RenderFillRect(r,&track)
    return sdl.RenderPresent(r)
}

inform :: proc(note:string) {
    if note=="" do return
    fmt.eprintln(note)
    sdl.ShowSimpleMessageBox({.INFORMATION},"Game update",fmt.ctprint(note),nil)
}

check_update :: proc(s:^upgrade.Session,args:[]string)->bool {
    path,e:=os.get_executable_path(context.temp_allocator)
    if e!=nil do return false
    meter:=Meter{session=s}
    stop,note:=upgrade.check(s,path,args,progress,&meter)
    if meter.renderer!=nil do sdl.DestroyRenderer(meter.renderer)
    if meter.window!=nil { sdl.DestroyWindow(meter.window);sdl.Quit() }
    inform(note)
    if stop do return true
    g:u.Game
    if u.open_game(&g,path) {
        s.version=strings.clone(g.version)
        u.close_game(&g)
    }
    return false
}

first_frame :: proc(s:^upgrade.Session) {
    if s==nil || s.pid==0 || s.ready do return
    inform(upgrade.presented(s))
    if s.installed do files.renamed_program=s.game
}
