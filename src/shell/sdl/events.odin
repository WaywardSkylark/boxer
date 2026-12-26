// SPDX-License-Identifier: GPL-2.0-or-later
package input_sdl

import "core:math"
import "core:strings"
import "core:strconv"
import c "../../console"
import sdl "vendor:sdl3"
import shell ".."
import "../../core"

translate :: proc(k:sdl.Keycode, scan:sdl.Scancode) -> int {
    if scan>=._1 && scan<=._0 do return scan==._0 ? '0' : '1'+int(scan)-int(sdl.Scancode._1)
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
    case sdl.K_LGUI,sdl.K_RGUI: return shell.key_number(ODIN_OS==.Darwin ? "COMMAND" : "WINDOWS")
    }
    return -1
}

console_key :: proc(h:^shell.Shell,code:int,character:bool)->bool {
    setting:=c.find(&h.console,"cl_consoleKeys")
    if setting==nil do return code==96 || code==126
    tokens:[16]string
    for name in c.tokenize(setting.value,tokens[:]) {
        if strings.has_prefix(name,"0x") {
            if character {
                n,ok:=strconv.parse_int(name[2:],16)
                if ok && n==code do return true
            }
        } else if !character && code>0 && shell.key_number(name)==code do return true
    }
    return false
}

// The host supplies a timestamp in the same epoch as create_command.
event :: proc(h:^shell.Shell,e:^sdl.Event,time:i32) -> core.Kind {
    #partial switch e.type {
    case .KEY_DOWN,.KEY_UP:
        if e.key.repeat && h.catcher==0 do return .None
        k:=translate(e.key.key,e.key.scancode)
        if h.console.debug.keyboard!=0 {
            c.say(&h.console,"%s Scancode: 0x%02x(%s) Sym: 0x%02x(%s) mod: %v Q:0x%02x(%s)\n",
                e.key.down ? "+" : " ",int(e.key.scancode),string(sdl.GetScancodeName(e.key.scancode)),
                int(e.key.key),string(sdl.GetKeyName(e.key.key)),e.key.mod,k,shell.key_name(k))
        }
        if console_key(h,k,false) do k=shell.KEY_COUNT-1
        h.console_key_down=e.key.down && k==shell.KEY_COUNT-1
        shell.key_event(h,k,e.key.down,time)
        if e.key.down {
            if e.key.key==sdl.K_BACKSPACE do shell.char_event(h,8)
            if h.down[137] && e.key.key>='a' && e.key.key<='z' do shell.char_event(h,byte(e.key.key-'a'+1))
        }
    case .TEXT_INPUT:
        if h.console_key_down do return .None
        src:=string(e.text.text)
        for ch,i in src {
            if console_key(h,int(ch),true) {
                shell.key_event(h,shell.KEY_COUNT-1,true,time)
                shell.key_event(h,shell.KEY_COUNT-1,false,time)
            } else {
                shell.char_event(h,src[i])
                for j:=i+1;j<len(src) && src[j]&0xc0==0x80;j+=1 do shell.char_event(h,src[j])
            }
        }
    case .MOUSE_MOTION:
        shell.mouse_event(h,i32(e.motion.xrel),i32(e.motion.yrel))
    case .MOUSE_WHEEL:
        // High-resolution devices split one notch across several events.
        // Bound work per event without losing the previous fractional part.
        if math.is_nan(e.wheel.y) || math.is_inf(e.wheel.y) do return .None
        h.wheel+=clamp(e.wheel.y,-32,32)
        steps:=int(h.wheel)
        h.wheel-=f32(steps)
        if steps==0 do return .None
        k:=shell.key_number(steps>0 ? "MWHEELUP" : "MWHEELDOWN")
        for _ in 0..<abs(steps) {
            shell.key_event(h,k,true,time)
            shell.key_event(h,k,false,time)
        }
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
        h.console_key_down=false
        h.wheel=0
        shell.clear_keys(h)
    }
    return .None
}
