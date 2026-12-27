// SPDX-License-Identifier: GPL-2.0-or-later
package own

import sh "../shell"

Tool :: enum { Launcher, Grab }
Hand :: struct {
    grab:Grab_State,
    push_wait:int, // milliseconds until the next empty-hand push
    tool:Tool,
    mounted:bool,
    held,fire,second:bool, // held repeats, fire and second are rising edges
    range_step:int, // positive moves the thing away
    wheel:int,
    previous:[2]bool,
}

select_tool :: proc(s:^Session,tool:Tool) {
    if s.page!=.Walk do return
    s.hand.tool=tool
    s.hand.wheel=0
}

reach_button :: proc(s:^Session,step:int)->bool {
    if s.page!=.Walk || s.hand.tool!=.Grab do return false
    s.hand.wheel=clamp(s.hand.wheel+step,-32,32)
    return true
}

// The same mouse button drives the left leg while riding. The pad
// supplies analog triggers separately, with a small release dead band.
@(private)
hand_input :: proc(s:^Session,h:^sh.Shell,attack,second,mounted:bool) {
    a:=&s.hand
    a.mounted=mounted
    down:=[2]bool{attack || h.buttons[.Sideleft].active || h.buttons[.Sideleft].pressed,second}
    h.buttons[.Sideleft].pressed=false
    for &v,i in down do v=v || h.triggers[1-i]>(a.previous[i] ? 0.2 : 0.4)
    a.held= !mounted && down[0]
    a.fire=a.held && !a.previous[0]
    a.second= !mounted && down[1] && !a.previous[1]
    a.range_step=mounted ? 0 : a.wheel
    a.wheel=0
    a.previous=down
}
