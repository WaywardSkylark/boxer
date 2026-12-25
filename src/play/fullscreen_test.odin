// SPDX-License-Identifier: GPL-2.0-or-later
package play

import "core:testing"
import sdl "vendor:sdl3"
import c "../console"

@(test)
alt_enter :: proc(t:^testing.T) {
    p:=new(Program)
    defer free(p)
    testing.expect(t,display(p,false)==.None)
    defer close_display(p)
    con:=&p.shell.console
    c.init(con,&p.engine.errors)
    defer c.destroy(con)
    c.get(con,"r_fullscreen","0",c.ARCHIVE)
    c.get(con,"in_nograb","0",c.ARCHIVE)
    key:=sdl.KeyboardEvent{key=sdl.K_RETURN,down=true}
    testing.expect(t,!fullscreen_key(p,&key))
    key.mod={.LALT}
    testing.expect(t,fullscreen_key(p,&key) && want_fullscreen(p))
    key.repeat=true
    testing.expect(t,fullscreen_key(p,&key) && want_fullscreen(p))
    key.down,key.repeat,key.mod=false,false,{}
    testing.expect(t,fullscreen_key(p,&key))
    key.down,key.mod=true,{.RALT}
    testing.expect(t,fullscreen_key(p,&key) && !want_fullscreen(p))
    c.set_number(con,"r_fullscreen",1)
    c.set_number(con,"in_nograb",1)
    testing.expect(t,!want_fullscreen(p) && number(p,"r_fullscreen")==0)
}
