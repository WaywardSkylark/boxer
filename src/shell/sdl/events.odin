// SPDX-License-Identifier: GPL-2.0-or-later
package input_sdl

import sdl "vendor:sdl3"
import shell ".."
import "../../core"

translate :: proc(k:sdl.Keycode, scan:sdl.Scancode) -> int {
    if scan>=._1 && scan<=._0 do return scan==._0 ? '0' : '1'+int(scan)-int(sdl.Scancode._1)
    if k==sdl.K_GRAVE do return shell.KEY_COUNT-1
    if k>=32 && k<127 do return int(k)
    switch k {
    case sdl.K_PAGEUP: return shell.key_number("PGUP")
    case sdl.K_KP_9: return shell.key_number("KP_PGUP")
    case sdl.K_PAGEDOWN: return shell.key_number("PGDN")
    case sdl.K_KP_3: return shell.key_number("KP_PGDN")
    case sdl.K_KP_7: return shell.key_number("KP_HOME")
    case sdl.K_HOME: return shell.key_number("HOME")
    case sdl.K_KP_1: return shell.key_number("KP_END")
    case sdl.K_END: return shell.key_number("END")
    case sdl.K_KP_4: return shell.key_number("KP_LEFTARROW")
    case sdl.K_LEFT: return shell.key_number("LEFTARROW")
    case sdl.K_KP_6: return shell.key_number("KP_RIGHTARROW")
    case sdl.K_RIGHT: return shell.key_number("RIGHTARROW")
    case sdl.K_KP_2: return shell.key_number("KP_DOWNARROW")
    case sdl.K_DOWN: return shell.key_number("DOWNARROW")
    case sdl.K_KP_8: return shell.key_number("KP_UPARROW")
    case sdl.K_UP: return shell.key_number("UPARROW")
    case sdl.K_ESCAPE: return shell.key_number("ESCAPE")
    case sdl.K_KP_ENTER: return shell.key_number("KP_ENTER")
    case sdl.K_RETURN: return shell.key_number("ENTER")
    case sdl.K_TAB: return shell.key_number("TAB")
    case sdl.K_F1: return shell.key_number("F1")
    case sdl.K_F2: return shell.key_number("F2")
    case sdl.K_F3: return shell.key_number("F3")
    case sdl.K_F4: return shell.key_number("F4")
    case sdl.K_F5: return shell.key_number("F5")
    case sdl.K_F6: return shell.key_number("F6")
    case sdl.K_F7: return shell.key_number("F7")
    case sdl.K_F8: return shell.key_number("F8")
    case sdl.K_F9: return shell.key_number("F9")
    case sdl.K_F10: return shell.key_number("F10")
    case sdl.K_F11: return shell.key_number("F11")
    case sdl.K_F12: return shell.key_number("F12")
    case sdl.K_F13: return shell.key_number("F13")
    case sdl.K_F14: return shell.key_number("F14")
    case sdl.K_F15: return shell.key_number("F15")
    case sdl.K_BACKSPACE: return shell.key_number("BACKSPACE")
    case sdl.K_KP_PERIOD: return shell.key_number("KP_DEL")
    case sdl.K_DELETE: return shell.key_number("DEL")
    case sdl.K_PAUSE: return shell.key_number("PAUSE")
    case sdl.K_LSHIFT,sdl.K_RSHIFT: return shell.key_number("SHIFT")
    case sdl.K_LCTRL,sdl.K_RCTRL: return shell.key_number("CTRL")
    case sdl.K_LALT,sdl.K_RALT: return shell.key_number("ALT")
    case sdl.K_KP_5: return shell.key_number("KP_5")
    case sdl.K_INSERT: return shell.key_number("INS")
    case sdl.K_KP_0: return shell.key_number("KP_INS")
    case sdl.K_KP_MULTIPLY: return shell.key_number("KP_STAR")
    case sdl.K_KP_PLUS: return shell.key_number("KP_PLUS")
    case sdl.K_KP_MINUS: return shell.key_number("KP_MINUS")
    case sdl.K_KP_DIVIDE: return shell.key_number("KP_SLASH")
    case sdl.K_MODE: return shell.key_number("MODE")
    case sdl.K_HELP: return shell.key_number("HELP")
    case sdl.K_PRINTSCREEN: return shell.key_number("PRINT")
    case sdl.K_SYSREQ: return shell.key_number("SYSREQ")
    case sdl.K_MENU: return shell.key_number("MENU")
    case sdl.K_APPLICATION: return shell.key_number("MENU")
    case sdl.K_POWER: return shell.key_number("POWER")
    case sdl.K_UNDO: return shell.key_number("UNDO")
    case sdl.K_SCROLLLOCK: return shell.key_number("SCROLLOCK")
    case sdl.K_NUMLOCKCLEAR: return shell.key_number("KP_NUMLOCK")
    case sdl.K_CAPSLOCK: return shell.key_number("CAPSLOCK")
    case sdl.K_LGUI,sdl.K_RGUI: return shell.key_number(ODIN_OS==.Darwin ? "COMMAND" : "SUPER")
    }
    return -1
}

// The host supplies a timestamp in the same epoch as create_command.
event :: proc(h:^shell.Shell,e:^sdl.Event,time:i32) -> core.Kind {
    #partial switch e.type {
    case .KEY_DOWN,.KEY_UP:
        if e.key.repeat && h.catcher==0 do return .None
        shell.key_event(h,translate(e.key.key,e.key.scancode),e.key.down,time)
        if e.key.down {
            if e.key.key==sdl.K_BACKSPACE do shell.char_event(h,8)
            if h.down[137] && e.key.key>='a' && e.key.key<='z' do shell.char_event(h,byte(e.key.key-'a'+1))
        }
    case .TEXT_INPUT:
        src:=string(e.text.text)
        for i in 0..<len(src) {
            if src[i]!='`' && src[i]!='~' do shell.char_event(h,src[i])
        }
    case .MOUSE_MOTION:
        shell.mouse_event(h,i32(e.motion.xrel),i32(e.motion.yrel))
    case .MOUSE_WHEEL:
        if e.wheel.y==0 do return .None
        k := shell.key_number(e.wheel.y>0 ? "MWHEELUP" : "MWHEELDOWN")
        shell.key_event(h,k,true,time)
        shell.key_event(h,k,false,time)
    case .MOUSE_BUTTON_DOWN,.MOUSE_BUTTON_UP:
        b := int(e.button.button)
        if b==0 do return .None
        k := shell.key_number("AUX1")+(b-4)%16
        if b<=5 do k=shell.key_number("MOUSE1")+(b==2 ? 2 : (b==3 ? 1 : b-1))
        shell.key_event(h,k,e.button.down,time)
    case .JOYSTICK_AXIS_MOTION:
        return shell.joystick_event(h,int(e.jaxis.axis),i32(e.jaxis.value))
    case .JOYSTICK_BUTTON_DOWN,.JOYSTICK_BUTTON_UP:
        if e.jbutton.button<32 do shell.key_event(h,shell.key_number("JOY1")+int(e.jbutton.button),e.jbutton.down,time)
    case .GAMEPAD_AXIS_MOTION:
        return shell.joystick_event(h,int(e.gaxis.axis),i32(e.gaxis.value))
    case .GAMEPAD_BUTTON_DOWN,.GAMEPAD_BUTTON_UP:
        b := int(e.gbutton.button)
        if b<=20 do shell.key_event(h,shell.key_number("PAD0_A")+b+(b>=15 ? 10 : 0),e.gbutton.down,time)
    case .WINDOW_FOCUS_LOST:
        shell.clear_keys(h)
    }
    return .None
}
