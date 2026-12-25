// SPDX-License-Identifier: GPL-2.0-or-later
package main

import "core:fmt"
import "core:os"
import "../../src/core"
import c "../../src/console"
import "../../src/play"
import sh "../../src/shell"

draws,reads:int
rect:[4]f32

startup :: proc(p:^play.Program,initial:sh.Media)->core.Kind {
    media:=initial
    args:[dynamic]string
    append(&args,"+set","fs_basepath",os.args[1],"+set","net_ip","127.0.0.1",
        "+set","net_port","0","+set","s_initsound","0")
    defer delete(args)
    append(&args,..os.args[6:])
    media.render.draw_stretch_pic=proc(_:rawptr,x,y,w,h,_,_,_,_:f32,id:i32)->core.Kind {
        if id==42 { draws+=1; rect={x,y,w,h} }
        return .None
    }
    p.upload=proc(_: ^play.Program,_:int,_:string,w,h:int,rgba:[]byte)->(i32,core.Kind) {
        assert(w*h>0 && len(rgba)==w*h*4)
        return 42,.None
    }
    play.init(p,args[:],os.args[2],media) or_return
    p.modules.product_key=proc(h:^sh.Modules,game:string)->string {
        reads+=1
        return play.product_key(h,game)
    }
    expected:=os.args[5]
    first:=expected=="first"
    if first do expected="video/idlogo.RoQ"
    for expected!="" {
        draws=0
        play.frame(p,16) or_return
        if p.fullscreen==0 || p.shell.catcher&2!=0 do return play.fail(p,"Startup movie hidden")
        movie:=p.movies[p.fullscreen-1]
        fmt.eprintln("Startup",movie.name,"frames",movie.frames)
        if movie.name!=expected || draws==0 do return play.fail(p,"Wrong or missing first draw")
        // Simulate a configure after the first upload, retaining the
        // recorder and the old module config until the movie ends.
        {
            before,slot:=movie.frames,p.fullscreen
            if p.display==nil {
                p.display=new(play.Display)
                play.set_pixels(p.display,1280,800)
                p.display.resize_at=p.wall+200
            } else if p.display.resize_at==0 || p.wall<p.display.resize_at {
                return play.fail(p,"Lost pending resize between movies")
            }
            draws=0
            play.frame(p,100) or_return
            if draws==0 || rect!=([4]f32{0,0,1280,800}) || p.fullscreen!=slot ||
               p.movies[slot-1]!=movie || movie.frames<=before { return play.fail(p,"Movie resize failed") }
        }
        if expected=="video/idlogo.RoQ" {
            for _ in 0..<300 {
                play.frame(p,50) or_return
                if p.fullscreen==0 do break
            }
            if p.fullscreen!=0 do return play.fail(p,"Logo did not finish")
        } else {
            play.end_movie(p) or_return
        }
        expected=first ? "video/intro.RoQ" : ""
        first=false
    }
    play.close_display(p)
    play.frame(p,16) or_return
    if p.fullscreen!=0 || p.shell.catcher&2==0 do return play.fail(p,"Menu did not take over")
    if os.args[5]=="" {
        if reads==0 || play.number(p,"ui_cdkeychecked")!=1 do return play.fail(p,"Missing key prompt")
        reads=0
        c.add(&p.shell.console,"vid_restart\n")
        play.frame(p,16) or_return
        if reads!=0 do return play.fail(p,"Repeated key prompt")
        p.events=proc(host:^play.Program)->core.Kind {
            host.events=nil
            return core.raise_error(&host.engine.errors,.Need_CD,"Test missing media")
        }
        play.frame(p,16) or_return
        if !p.need_cd do return play.fail(p,"Missing media error lost")
        play.frame(p,16) or_return
        if p.need_cd || p.shell.catcher&2==0 do return play.fail(p,"Missing media dialog not active")
    }
    return .None
}
