// SPDX-License-Identifier: GPL-2.0-or-later
package play

import "core:testing"
import c "../console"
import sh "../shell"

@(test)
video_modes :: proc(t:^testing.T) {
    desktop:=[2]i32{1280,800}
    for wh,i in MODES {
        m:=choose_mode(i,0,0,0,desktop)
        testing.expect(t,m.width==wh.x && m.height==wh.y && m.pixel_aspect==1 && !m.desktop)
    }
    testing.expect(t,choose_mode(-2,1,2,3,desktop)==Video_Mode{1280,800,1,true})
    for i in ([]int{-3,-2,-1,12}) {
        testing.expect(t,choose_mode(i,0,0,0,{})==Video_Mode{640,480,1,false})
    }
    p:=new(Program)
    defer free(p)
    con:=&p.shell.console
    c.init(con,&p.engine.errors)
    defer c.destroy(con)
    mode_settings(con)
    testing.expect(t,number(p,"r_mode")== -2 && number(p,"r_customwidth")==1600 && number(p,"r_customheight")==1024)
    c.set(con,"r_mode","6")
    testing.expect(t,number(p,"r_mode")== -2)
    mode_settings(con)
    testing.expect(t,number(p,"r_mode")==6)
    // The UI sets the custom values directly before queuing vid_restart.
    c.set(con,"r_customwidth","1200",.Restricted)
    c.set(con,"r_customheight","800",.Restricted)
    c.set(con,"r_customPixelAspect","1.5",.Restricted)
    c.set(con,"r_mode","-1",.Restricted)
    display(p,false)
    defer close_display(p)
    d:=p.display
    d.mode=choose_mode(number(p,"r_mode"),i32(number(p,"r_customwidth")),i32(number(p,"r_customheight")),
        sh.value(&p.shell,"r_customPixelAspect"),desktop)
    set_pixels(d,d.mode.width,d.mode.height)
    sync_dimensions(p)
    testing.expect(t,p.modules.media.config.window_aspect==1)
    set_pixels(d,1500,800)
    sync_dimensions(p)
    testing.expect(t,p.modules.media.config.window_aspect==1.25)
}

@(test)
refresh_latch :: proc(t:^testing.T) {
    p:=new(Program)
    defer free(p)
    con:=&p.shell.console
    c.init(con,&p.engine.errors)
    defer c.destroy(con)
    mode_settings(con)
    c.set(con,"r_displayRefresh","144")
    testing.expect(t,number(p,"r_displayRefresh")==0)
    mode_settings(con)
    testing.expect(t,number(p,"r_displayRefresh")==144)
    c.set(con,"r_displayRefresh","240")
    mode_settings(con)
    testing.expect(t,number(p,"r_displayRefresh")==200)
    c.set(con,"r_displayRefresh","-1")
    mode_settings(con)
    testing.expect(t,number(p,"r_displayRefresh")==0)
}
