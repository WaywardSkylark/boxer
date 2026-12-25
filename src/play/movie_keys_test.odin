// SPDX-License-Identifier: GPL-2.0-or-later
package play

import "core:testing"
import sdl "vendor:sdl3"
import sh "../shell"

@(test)
movie_keys :: proc(t:^testing.T) {
    p:=new(Program)
    defer free(p)
    s:=&p.shell
    sh.init(s,&p.engine.errors)
    defer sh.destroy(s)
    if !sdl.InitSubSystem(sdl.INIT_EVENTS) { testing.expect(t,false); return }
    defer sdl.QuitSubSystem(sdl.INIT_EVENTS)
    display(p,false)
    defer close_display(p)
    p.fullscreen,p.movies[0]=1,new(Movie)
    defer close_movie(p,0)
    ev:sdl.Event
    ev.type=.KEY_DOWN
    ev.key.down=true
    ev.key.key=sdl.K_F1
    testing.expect(t,sdl.PushEvent(&ev))
    window_events(p)
    testing.expect(t,p.fullscreen==1)
    ev.key.key=sdl.K_SPACE
    ev.key.repeat=true
    testing.expect(t,sdl.PushEvent(&ev))
    window_events(p)
    testing.expect(t,p.fullscreen==1)
    ev.type=.MOUSE_BUTTON_DOWN
    ev.button.button=3
    ev.button.down=true
    testing.expect(t,sdl.PushEvent(&ev))
    window_events(p)
    testing.expect(t,p.fullscreen==1)
    ev={}
    ev.type=.KEY_DOWN
    ev.key.down=true
    ev.key.key=sdl.K_SPACE
    testing.expect(t,sdl.PushEvent(&ev))
    window_events(p)
    testing.expect(t,p.fullscreen==0)
}
