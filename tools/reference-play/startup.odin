// SPDX-License-Identifier: GPL-2.0-or-later
package main

import "core:fmt"
import "core:os"
import "../../src/core"
import "../../src/play"
import sh "../../src/shell"

draws:int

startup :: proc(p:^play.Program,initial:sh.Media)->core.Kind {
    media:=initial
    args:[dynamic]string
    append(&args,"+set","fs_basepath",os.args[1],"+set","net_ip","127.0.0.1",
        "+set","net_port","0","+set","s_initsound","0")
    defer delete(args)
    append(&args,..os.args[6:])
    media.render.draw_stretch_pic=proc(_:rawptr,_,_,_,_,_,_,_,_:f32,id:i32)->core.Kind {
        if id==42 do draws+=1
        return .None
    }
    p.upload=proc(_: ^play.Program,_:int,_:string,w,h:int,rgba:[]byte)->(i32,core.Kind) {
        assert(w*h>0 && len(rgba)==w*h*4)
        return 42,.None
    }
    play.init(p,args[:],os.args[2],media) or_return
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
    play.frame(p,16) or_return
    if p.fullscreen!=0 || p.shell.catcher&2==0 do return play.fail(p,"Menu did not take over")
    return .None
}
