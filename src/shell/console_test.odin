// SPDX-License-Identifier: GPL-2.0-or-later
package shell

import "core:testing"
import c "../console"
import "../client"
import "../core"

@(test)
scrollback :: proc(t:^testing.T) {
    b:Scroll
    resize(&b,8)
    print_text(&b,"^2one two three",50)
    testing.expect(t,line(&b,b.current-1)[4]==Cell{'t',2})
    testing.expect(t,line(&b,b.current)[4]==Cell{'e',2})
    scroll(&b,-2)
    pos:=b.display
    print_text(&b,"\r^1!\n",100)
    testing.expect(t,b.display==pos && line(&b,b.current-1)[0]==Cell{'!',1})
    rows:[17]int
    testing.expect(t,len(notify_rows(&b,200,3,3,rows[:]))==3)
    testing.expect(t,len(notify_rows(&b,3200,3,3,rows[:]))==0)
    print_text(&b,"[skipnotify]quiet\n",200)
    testing.expect(t,b.times[(b.current-1)%17]==0)
    resize(&b,4)
    testing.expect(t,line(&b,b.current-1)[3].glyph=='e' && b.display==b.current)
    for i in 0..<b.rows+2 do print_text(&b,"ok\n",300)
    testing.expect(t,line(&b,b.current-b.rows)==nil)
    testing.expect(t,line(&b,b.current-1)[1].glyph=='k')
}

@(test)
editing :: proc(t:^testing.T) {
    s:=new(Shell)
    defer free(s)
    errors:core.Errors
    testing.expect(t,init(s,&errors)==.None)
    defer destroy(s)
    toggle(s)
    for ch in "sensit" do char_event(s,byte(ch))
    key_event(s,9,true,5)
    testing.expect(t,text(&s.input)=="\\sensitivity ")
    char_event(s,'3')
    key_event(s,13,true,6)
    testing.expect(t,c.execute(&s.console)==.None && value(s,"sensitivity")==3)
    key_event(s,key_number("UPARROW"),true,8)
    testing.expect(t,text(&s.input)=="\\sensitivity 3")
    char_event(s,8)
    testing.expect(t,text(&s.input)=="\\sensitivity ")
    toggle(s)
    s.connection=new(client.Client)
    defer free(s.connection)
    s.connection.state=.Active
    testing.expect(t,c.execute_line(&s.console,"messagemode2")==.None)
    for ch in "test" do char_event(s,byte(ch))
    key_event(s,13,true,10)
    testing.expect(t,s.catcher==0 && client.text(&s.connection.outgoing[1])=="say_team \"test\"\n")
}

@(test)
paste :: proc(t:^testing.T) {
    s:=new(Shell)
    defer free(s)
    errors:core.Errors
    testing.expect(t,init(s,&errors)==.None)
    defer destroy(s)
    s.clipboard=proc(s:^Shell)->string {return "ab\x16cd"}
    toggle(s)
    char_event(s,22)
    testing.expect(t,text(&s.input)=="abcd")
    toggle(s)
    testing.expect(t,c.execute_line(&s.console,"messagemode")==.None)
    key_event(s,key_number("SHIFT"),true,1)
    key_event(s,key_number("INS"),true,2)
    testing.expect(t,text(&s.chat)=="abcd")
}
