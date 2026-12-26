// SPDX-License-Identifier: GPL-2.0-or-later
package play

import "core:time"
import c "../console"
import "../core"
import "../render/api"

Monitor :: struct {
    values:[1024]f32,
    next:int,
    started,stamp:time.Tick,
    events,server,renderer:time.Duration,
    timed:bool,
}

sample :: proc(m:^Monitor,value:f32) {
    m.values[m.next]=value
    m.next=(m.next+1)%len(m.values)
}

bar :: proc(m:^Monitor,d:^c.Debug,x,h:int)->int {
    i:=(m.next-1-x)&1023
    v:=f64(m.values[i])*f64(d.scale)+f64(d.shift)
    if !(v>= -9.22e18 && v<9.22e18) do return 0
    if v<0 do v+=f64(h)*(1+f64(int(-v/f64(h))))
    return int(v)%h
}

graph :: proc(p:^Program,w,h:int)->core.Kind {
    m,d,r:=&p.monitor,&p.shell.console.debug,&p.modules.media.render
    if w<=0 || h<=0 || d.height<=0 do return .None
    height:=min(h,int(d.height))
    black:=api.Color{0,0,0,1}
    r.set_color(r.data,&black) or_return
    r.draw_stretch_pic(r.data,0,f32(h-height),f32(w),f32(height),0,0,0,0,p.overlay.white) or_return
    r.set_color(r.data,nil) or_return
    // Equal adjacent columns can share a quad.
    for x:=0;x<w; {
        n:=bar(m,d,x,height)
        start:=x
        x+=1
        for x<w && bar(m,d,x,height)==n do x+=1
        if n>0 do r.draw_stretch_pic(r.data,f32(w-x),f32(h-n),f32(x-start),f32(n),0,0,0,0,p.overlay.white) or_return
    }
    return .None
}

speed_report :: proc(p:^Program) {
    m:=&p.monitor
    all:=time.tick_since(m.started)
    client:=all-m.server-m.events-m.renderer
    c.say(&p.shell.console,"frame:%d all:%3d sv:%3d ev:%3d cl:%3d rf:%3d\n",
        p.frames,all/time.Millisecond,m.server/time.Millisecond,m.events/time.Millisecond,
        client/time.Millisecond,m.renderer/time.Millisecond)
}
