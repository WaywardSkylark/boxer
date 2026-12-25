// SPDX-License-Identifier: GPL-2.0-or-later
package play

import "core:testing"
import sdl "vendor:sdl3"
import c "../console"
import sh "../shell"
import input "../shell/sdl"
import "../core"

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

@(test)
console_keys :: proc(t:^testing.T) {
    s:=new(sh.Shell)
    defer free(s)
    errors:core.Errors
    testing.expect(t,sh.init(s,&errors)==.None)
    defer sh.destroy(s)
    c.get(&s.console,"cl_consoleKeys","F2 0x60",c.ARCHIVE)
    testing.expect(t,input.console_key(s,sh.key_number("F2"),false))
    testing.expect(t,!input.console_key(s,96,false) && input.console_key(s,96,true))
    ev:sdl.Event
    ev.type=.KEY_DOWN
    ev.key.key,ev.key.down=sdl.K_F2,true
    testing.expect(t,input.event(s,&ev,1)==.None && s.catcher==1)
    ev.type=.TEXT_INPUT
    ev.text.text="`"
    testing.expect(t,input.event(s,&ev,2)==.None && s.catcher==1)
    ev.type=.KEY_UP
    ev.key.key,ev.key.down=sdl.K_F2,false
    input.event(s,&ev,3)
    ev.type=.TEXT_INPUT
    ev.text.text="`"
    testing.expect(t,input.event(s,&ev,4)==.None && s.catcher==0)
}
