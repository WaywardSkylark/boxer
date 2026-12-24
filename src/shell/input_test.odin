// SPDX-License-Identifier: GPL-2.0-or-later
package shell

import "core:strings"
import "core:testing"
import c "../console"
import "../core"

@(test)
bindings :: proc(t:^testing.T) {
    errors: core.Errors
    s := new(Shell)
    defer free(s)
    testing.expect(t,init(s,&errors)==.None)
    defer destroy(s)
    con := &s.console
    c.add(con,"bind W \"+forward; +attack; set test 1\"; bind SEMICOLON +button2; bind mouse1 +attack\n")
    testing.expect(t,c.execute(con)==.None)
    text := config(s)
    defer delete(text)
    testing.expect(t,strings.has_prefix(text,"unbindall\nbind SEMICOLON \"+button2\"\nbind w \"+forward; +attack; set test 1\"\nbind MOUSE1 \"+attack\"\n"))
    c.add(con,"unbind w; unbindall\n")
    testing.expect(t,c.execute(con)==.None && binding_key(s,"+attack")== -1)
    c.add(con,text)
    testing.expect(t,c.execute(con)==.None && binding_key(s,"+attack")==178)
    key_event(s,'w',true,10)
    key_event(s,'w',false,16)
    testing.expect(t,string(con.queue[:con.used])=="+forward 119 10\n+attack 119 10\nset test 1\n-forward 119 16\n-attack 119 16\n")
    testing.expect(t,c.execute(con)==.None)
    cmd := create_command(s,20,20,1040)
    testing.expect(t,cmd.forwardmove==38 && cmd.buttons==1 && cmd.serverTime==1040)
    testing.expect(t,create_command(s,40,20,1060).buttons==0)
}

@(test)
hold_and_release :: proc(t:^testing.T) {
    errors: core.Errors
    s := new(Shell)
    defer free(s)
    testing.expect(t,init(s,&errors)==.None)
    defer destroy(s)
    for k in "abc" do bind_key(s,int(k),"+forward")
    for k in "aabca" do key_event(s,int(k),true,5)
    key_event(s,'a',false,10)
    testing.expect(t,c.execute(&s.console)==.None)
    testing.expect(t,create_command(s,20,20,20).forwardmove==95)
    set_catcher(s,2)
    testing.expect(t,c.execute(&s.console)==.None)
    cmd := create_command(s,40,20,40)
    testing.expect(t,cmd.forwardmove==63 && cmd.buttons==2)
    testing.expect(t,create_command(s,60,20,60).forwardmove==0)
    testing.expect(t,joystick_event(s,16,0)==.Drop)
}
