// SPDX-License-Identifier: GPL-2.0-or-later
package main

import "core:fmt"
import s "../../../src/shell"
import c "../../../src/console"
import "../../../src/core"

main :: proc() {
    for k in 0..<s.KEY_COUNT {
        name := s.key_name(k)
        fmt.printf("key\t%d\t%s %d\n",k,name,s.key_number(name))
    }
    h := new(s.Shell)
    defer free(h)
    errors: core.Errors
    assert(s.init(h,&errors)==.None)
    defer s.destroy(h)
    names := [?]string{"+forward","+forward","+back","+moveup","+movedown","+left","+right",
        "+moveleft","+moveright","+strafe","+speed","+lookup","+lookdown","+attack","+button14"}
    for cmd,k in names do s.bind_key(h,'a'+k,cmd)
    s.bind_key(h,'z',"+button2")
    con := &h.console
    c.change(con,c.find(con,"j_up"),"0.5",false)
    for i in 0..<1024 {
        delta := i32(i%37==0 ? 290 : 8+i%23)
        k := 'a'+i%15
        s.key_event(h,k,!h.down[k],h.now+3)
        if i%7==1 {
            s.key_event(h,'z',true,h.now+4)
            s.key_event(h,'z',false,h.now+5)
        }
        assert(c.execute(con)==.None)
        c.find(con,"cl_run").integer=i32(i/35%2)
        c.find(con,"m_filter").integer=i32(i/41%2)
        c.find(con,"m_pitch").number=i/57%2!=0 ? -0.022 : 0.022
        c.find(con,"cl_freelook").integer=i32(i/61%2)
        h.mlook=i/51%2!=0
        c.find(con,"cl_mouseAccel").number=f32(i/80%3)
        c.find(con,"cl_mouseAccelStyle").integer=i32(i/33%2)
        h.zoom=i%4!=0 ? 1 : 0.5
        h.weapon=u8(i%10)
        s.mouse_event(h,i32(i%37-18),i%91==0 ? 1200 : i32(i%31-15))
        assert(s.joystick_event(h,i%5,i32(i*37%1200-600))==.None)
        cmd := s.create_command(h,h.now+delta,delta,h.now+delta+700)
        fmt.printf("cmd\t%d\t%d %d %d %d %d %d %d %d %d\n",i,cmd.serverTime,cmd.angles[0],
            cmd.angles[1],cmd.angles[2],cmd.buttons,cmd.weapon,cmd.forwardmove,cmd.rightmove,cmd.upmove)
    }
}
