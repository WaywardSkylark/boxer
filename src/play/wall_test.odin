// SPDX-License-Identifier: GPL-2.0-or-later
package play

import "core:testing"
import "core:strings"
import "../core"
import c "../console"
import ms "../render/mapscene"
import "../video"

@(test)
wall_movie_gaps :: proc(t:^testing.T) {
    p:=new(Program)
    defer free(p)
    p.display=new(Display)
    defer free(p.display)
    con:=&p.shell.console
    c.init(con,&p.engine.errors)
    defer c.destroy(con)
    _,_=c.get(con,"r_inGameVideo","1",0)
    v:=new(Movie)
    p.movies[0]=v
    defer close_movie(p,0)
    v.flags=2|8|16
    v.name=strings.clone("video/test.roq")
    p.upload=proc(program:^Program,id:int,name:string,w,h:int,pixels:[]byte)->(i32,core.Kind) {
        program.display.updates+=1
        return 1,.None
    }
    clip:=video.fixture()
    testing.expect(t,video.open(&v.decoder,clip[:],true))
    s:=&p.display.scene.scene
    defer delete(s.sources)
    defer delete(s.batches)
    append(&s.sources,ms.Source{name="test.roq",video=true})
    p.display.watched=1
    p.real=300
    update_wall_movies(p)
    testing.expect(t,v.frames==0)
    append(&s.batches,ms.Batch{picture=0},ms.Batch{picture=0})
    update_wall_movies(p)
    testing.expect(t,v.frames==1)
    p.real+=40
    update_wall_movies(p)
    testing.expect(t,v.frames==2 && p.display.updates==2)
    clear(&s.batches)
    p.real+=500
    update_wall_movies(p)
    testing.expect(t,v.frames==2 && p.display.updates==2)
    append(&s.batches,ms.Batch{picture=0})
    update_wall_movies(p)
    testing.expect(t,v.frames==2 && p.display.updates==2)
    p.real+=40
    update_wall_movies(p)
    testing.expect(t,v.frames==3 && p.display.updates==3)
}
