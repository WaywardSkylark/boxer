// SPDX-License-Identifier: GPL-2.0-or-later
package play

import "core:testing"
import c "../console"
import "../core"
import "../render/api"
import ms "../render/mapscene"

@(test)
monitor_bars :: proc(t:^testing.T) {
    p:=new(Program)
    defer free(p)
    c.init(&p.shell.console,&p.engine.errors)
    defer c.destroy(&p.shell.console)
    d:=&p.shell.console.debug
    d.height,d.scale,d.shift=32,2,-1
    sample(&p.monitor,0)
    sample(&p.monitor,4)
    testing.expect(t,bar(&p.monitor,d,0,32)==7 && bar(&p.monitor,d,1,32)==31)
    r:=&p.modules.media.render
    calls:int
    r.data=&calls
    r.set_color=proc(_:rawptr,_:^api.Color)->core.Kind { return .None }
    r.draw_stretch_pic=proc(d:rawptr,x,y,w,h,u,v,u2,v2:f32,_:i32)->core.Kind {
        (cast(^int)d)^+=1
        return .None
    }
    graph(p,4,100)
    testing.expect(t,calls==3)
    d.height=0
    graph(p,4,100)
    testing.expect(t,calls==3)
}

@(test)
read_only_lists :: proc(t:^testing.T) {
    p:=new(Program)
    defer free(p)
    p.shell.owner=p
    p.display=new(Display)
    defer free(p.display)
    con:=&p.shell.console
    con.host=&p.shell
    g:=&p.display.scene
    a:=ms.Material{name="first"}
    a.group.program.sort=5
    b:=ms.Material{name="second"}
    append(&g.materials,&a,&b)
    defer delete(g.materials)
    p.shell.console.print=proc(h:rawptr,line:string) {
        c.replace(&owner(h).script,line)
    }
    defer delete(p.script)
    resource_list(con,[]string{"shaderlist","sorted"})
    testing.expect(t,p.script=="2 total shaders\n" && g.materials[0]==&a)
    resource_list(con,[]string{"imagelist"})
    testing.expect(t,p.script=="0 total images\n")
}

@(test)
level_thumbnail :: proc(t:^testing.T) {
    pixels:=make([][4]byte,512*384)
    defer delete(pixels)
    for &pixel in pixels[:512*3] do pixel={1,2,3,255}
    pixels[512*383]={120,60,36,255}
    data:[dynamic]byte
    defer delete(data)
    testing.expect(t,thumbnail(pixels,512,384,false,&data))
    testing.expect(t,len(data)==18+128*128*3 && data[2]==2 && data[16]==24)
    testing.expect(t,data[18]==3 && data[19]==5 && data[20]==10)
    testing.expect(t,data[len(data)-1]==1)
    testing.expect(t,thumbnail(pixels,512,384,true,&data) && data[18]==10 && data[20]==3)
}
