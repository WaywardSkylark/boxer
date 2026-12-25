// SPDX-License-Identifier: GPL-2.0-or-later
package play

import "core:testing"
import c "../console"
import sh "../shell"
import "../core"
import cl "../client"
import "../render/api"

@(test)
notify_intermission :: proc(t:^testing.T) {
    p:=new(Program)
    defer free(p)
    s:=&p.shell
    sh.init(s,&p.engine.errors)
    defer sh.destroy(s)
    c.set(&s.console,"cl_conXOffset","11",.Engine)
    sh.console_width(s,640)
    s.realtime=100
    sh.print_text(&s.screen,"X",100)
    snap:cl.Snapshot
    p.client.latest,p.client.state=&snap,.Active
    x:f32
    r:=&p.modules.media.render
    r.data=&x
    r.set_color=proc(_:rawptr,_:^api.Color)->core.Kind {return .None}
    r.draw_stretch_pic=proc(d:rawptr,x,y,w,h,u,v,u2,v2:f32,_:i32)->core.Kind {
        (cast(^f32)d)^=x
        return .None
    }
    s.catcher=2
    overlay(p)
    testing.expect(t,x==0)
    snap.ps.pm_type=5
    overlay(p)
    testing.expect(t,x==19)
}
