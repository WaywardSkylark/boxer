// SPDX-License-Identifier: GPL-2.0-or-later
package shell

import p "../protocol"

// The pad key numbers are local to a seat. Keyboard and mouse belong only
// to the first seat and only when it isn't occupied by a controller.
Seat_Command :: struct {
    ahead,right,yaw,pitch:f32,
    held,pressed:[KEY_COUNT]bool,
}

Seat :: struct {
    held:[KEY_COUNT]bool,
    pending:[KEY_COUNT]u8,
    axes:[4]f32,
    raw:[4]i16,
}

Seats :: struct {
    active,two_pads,ready:bool,
    exclusive:bool, // the local game translates buttons, bypass the console bindings in play
    listen:bool, // retain local button edges without taking over device routing
    inputs:[2]Seat,
}

seat_key :: proc(seat:^Seat,key:int,down:bool) {
    if down && !seat.held[key] && seat.pending[key]<255 do seat.pending[key]+=1
    seat.held[key]=down
}

// Discard taps collected during a pause or before a restart. A held button
// must come up again to generate another press.
flush_seats :: proc(s:^Shell) {
    for &seat in s.seats.inputs do seat.pending={}
    s.mouse,s.previous={},{}
}

// Called exactly once for each occupied seat per simulation tick. Neither
// sampling a frame nor drawing a second view consumes a press.
seat_command :: proc(s:^Shell,slot:int,ms:i32,yaw,pitch:f32)->(cmd:Seat_Command) {
    if !s.seats.active || !s.seats.ready || s.catcher!=0 || ms<=0 do return
    cmd.yaw,cmd.pitch=yaw,pitch
    seat:=&s.seats.inputs[slot]
    cmd.held=seat.held
    for &n,i in seat.pending {
        if n==0 do continue
        cmd.pressed[i]=true
        n-=1
    }
    if slot==0 && !s.seats.two_pads {
        // Retain rebound movement keys and the ordinary mouse filter and
        // acceleration. Keyboard modifiers are left to the mode.
        cmd.ahead=f32(int(s.buttons[.Forward].active)-int(s.buttons[.Back].active))
        cmd.right=f32(int(s.buttons[.Moveright].active)-int(s.buttons[.Moveleft].active))
        old,elapsed:=s.angles,s.elapsed
        s.angles,s.elapsed={pitch,yaw,0},ms
        mouse:p.Command
        mouse_move(s,&mouse,false)
        cmd.pitch,cmd.yaw=s.angles.x,s.angles.y
        cmd.ahead=clamp(cmd.ahead+f32(mouse.forwardmove)/127,-1,1)
        s.angles,s.elapsed=old,elapsed
    } else if round_sticks(s) {
        motion:=stick_motion(s,seat.raw)
        cmd.right,cmd.ahead=motion.x,motion.y
        cmd.yaw+=f32(ms)*0.001*motion.z
        cmd.pitch+=f32(ms)*0.001*motion.w
    } else {
        cmd.right,cmd.ahead=seat.axes[0],-seat.axes[1]
        turn:=f32(ms)*0.001*32767
        cmd.yaw+=seat.axes[2]*turn*value(s,"j_yaw")
        cmd.pitch+=seat.axes[3]*turn*value(s,"j_pitch")
    }
    cmd.pitch=clamp(cmd.pitch,-87.890625,87.890625)
    return
}
