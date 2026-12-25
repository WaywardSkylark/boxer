// SPDX-License-Identifier: GPL-2.0-or-later
package input_sdl

import "core:testing"
import sdl "vendor:sdl3"
import shell ".."
import "../../core"

@(test)
wheel_steps :: proc(t:^testing.T) {
    h:=new(shell.Shell)
    defer free(h)
    e:core.Errors
    testing.expect(t,shell.init(h,&e)==.None)
    defer shell.destroy(h)
    shell.bind_key(h,shell.key_number("MWHEELUP"),"up")
    shell.bind_key(h,shell.key_number("MWHEELDOWN"),"down")
    ev:sdl.Event
    ev.type=.MOUSE_WHEEL
    nan:=transmute(f32)u32(0x7fc00000)
    inf:=transmute(f32)u32(0x7f800000)
    for delta in ([8]f32{2,0.25,nan,inf,-inf,0.25,0.5,-2}) {
        ev.wheel.y=delta
        event(h,&ev,1)
    }
    testing.expect(t,string(h.console.queue[:h.console.used])=="up\nup\nup\ndown\ndown\n" && h.any_down==0)
}

@(test)
gui_keys :: proc(t:^testing.T) {
    k:=shell.key_number(ODIN_OS==.Darwin ? "COMMAND" : "WINDOWS")
    testing.expect(t,k>=0 && translate(sdl.K_LGUI,sdl.Scancode(0))==k && translate(sdl.K_RGUI,sdl.Scancode(0))==k)
}
