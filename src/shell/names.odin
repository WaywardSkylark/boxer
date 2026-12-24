// SPDX-License-Identifier: GPL-2.0-or-later
// Numeric order follows the client keycodes.h ABI.
package shell

import "core:strconv"
import c "../console"

KEY_COUNT :: 372
KEY_NAMES := [KEY_COUNT]string{
    "0x00", "0x01", "0x02", "0x03", "0x04", "0x05",
    "0x06", "0x07", "0x08", "TAB", "0x0a", "0x0b",
    "0x0c", "ENTER", "0x0e", "0x0f", "0x10", "0x11",
    "0x12", "0x13", "0x14", "0x15", "0x16", "0x17",
    "0x18", "0x19", "0x1a", "ESCAPE", "0x1c", "0x1d",
    "0x1e", "0x1f", "SPACE", "!", "0x22", "#",
    "$", "%", "&", "'", "(", ")",
    "*", "+", ",", "-", ".", "/",
    "0", "1", "2", "3", "4", "5",
    "6", "7", "8", "9", ":", "SEMICOLON",
    "<", "=", ">", "?", "@", "A",
    "B", "C", "D", "E", "F", "G",
    "H", "I", "J", "K", "L", "M",
    "N", "O", "P", "Q", "R", "S",
    "T", "U", "V", "W", "X", "Y",
    "Z", "[", "\\", "]", "^", "_",
    "`", "a", "b", "c", "d", "e",
    "f", "g", "h", "i", "j", "k",
    "l", "m", "n", "o", "p", "q",
    "r", "s", "t", "u", "v", "w",
    "x", "y", "z", "{", "|", "}",
    "~", "BACKSPACE", "COMMAND", "CAPSLOCK", "POWER", "PAUSE",
    "UPARROW", "DOWNARROW", "LEFTARROW", "RIGHTARROW", "ALT", "CTRL",
    "SHIFT", "INS", "DEL", "PGDN", "PGUP", "HOME",
    "END", "F1", "F2", "F3", "F4", "F5",
    "F6", "F7", "F8", "F9", "F10", "F11",
    "F12", "F13", "F14", "F15", "KP_HOME", "KP_UPARROW",
    "KP_PGUP", "KP_LEFTARROW", "KP_5", "KP_RIGHTARROW", "KP_END", "KP_DOWNARROW",
    "KP_PGDN", "KP_ENTER", "KP_INS", "KP_DEL", "KP_SLASH", "KP_MINUS",
    "KP_PLUS", "KP_NUMLOCK", "KP_STAR", "KP_EQUALS", "MOUSE1", "MOUSE2",
    "MOUSE3", "MOUSE4", "MOUSE5", "MWHEELDOWN", "MWHEELUP", "JOY1",
    "JOY2", "JOY3", "JOY4", "JOY5", "JOY6", "JOY7",
    "JOY8", "JOY9", "JOY10", "JOY11", "JOY12", "JOY13",
    "JOY14", "JOY15", "JOY16", "JOY17", "JOY18", "JOY19",
    "JOY20", "JOY21", "JOY22", "JOY23", "JOY24", "JOY25",
    "JOY26", "JOY27", "JOY28", "JOY29", "JOY30", "JOY31",
    "JOY32", "AUX1", "AUX2", "AUX3", "AUX4", "AUX5",
    "AUX6", "AUX7", "AUX8", "AUX9", "AUX10", "AUX11",
    "AUX12", "AUX13", "AUX14", "AUX15", "AUX16", "WORLD_0",
    "WORLD_1", "WORLD_2", "WORLD_3", "WORLD_4", "WORLD_5", "WORLD_6",
    "WORLD_7", "WORLD_8", "WORLD_9", "WORLD_10", "WORLD_11", "WORLD_12",
    "WORLD_13", "WORLD_14", "WORLD_15", "WORLD_16", "WORLD_17", "WORLD_18",
    "WORLD_19", "WORLD_20", "WORLD_21", "WORLD_22", "WORLD_23", "WORLD_24",
    "WORLD_25", "WORLD_26", "WORLD_27", "WORLD_28", "WORLD_29", "WORLD_30",
    "WORLD_31", "WORLD_32", "WORLD_33", "WORLD_34", "WORLD_35", "WORLD_36",
    "WORLD_37", "WORLD_38", "WORLD_39", "WORLD_40", "WORLD_41", "WORLD_42",
    "WORLD_43", "WORLD_44", "WORLD_45", "WORLD_46", "WORLD_47", "WORLD_48",
    "WORLD_49", "WORLD_50", "WORLD_51", "WORLD_52", "WORLD_53", "WORLD_54",
    "WORLD_55", "WORLD_56", "WORLD_57", "WORLD_58", "WORLD_59", "WORLD_60",
    "WORLD_61", "WORLD_62", "WORLD_63", "WORLD_64", "WORLD_65", "WORLD_66",
    "WORLD_67", "WORLD_68", "WORLD_69", "WORLD_70", "WORLD_71", "WORLD_72",
    "WORLD_73", "WORLD_74", "WORLD_75", "WORLD_76", "WORLD_77", "WORLD_78",
    "WORLD_79", "WORLD_80", "WORLD_81", "WORLD_82", "WORLD_83", "WORLD_84",
    "WORLD_85", "WORLD_86", "WORLD_87", "WORLD_88", "WORLD_89", "WORLD_90",
    "WORLD_91", "WORLD_92", "WORLD_93", "WORLD_94", "WORLD_95", "WINDOWS",
    "COMPOSE", "MODE", "HELP", "PRINT", "SYSREQ", "SCROLLOCK",
    "BREAK", "MENU", "EURO", "UNDO", "PAD0_A", "PAD0_B",
    "PAD0_X", "PAD0_Y", "PAD0_BACK", "PAD0_GUIDE", "PAD0_START", "PAD0_LEFTSTICK_CLICK",
    "PAD0_RIGHTSTICK_CLICK", "PAD0_LEFTSHOULDER", "PAD0_RIGHTSHOULDER", "PAD0_DPAD_UP", "PAD0_DPAD_DOWN", "PAD0_DPAD_LEFT",
    "PAD0_DPAD_RIGHT", "PAD0_LEFTSTICK_LEFT", "PAD0_LEFTSTICK_RIGHT", "PAD0_LEFTSTICK_UP", "PAD0_LEFTSTICK_DOWN", "PAD0_RIGHTSTICK_LEFT",
    "PAD0_RIGHTSTICK_RIGHT", "PAD0_RIGHTSTICK_UP", "PAD0_RIGHTSTICK_DOWN", "PAD0_LEFTTRIGGER", "PAD0_RIGHTTRIGGER", "PAD0_MISC1",
    "PAD0_PADDLE1", "PAD0_PADDLE2", "PAD0_PADDLE3", "PAD0_PADDLE4", "PAD0_TOUCHPAD", "0xn3",
}

key_name :: proc(key:int) -> string {
    if key == -1 do return "<KEY NOT FOUND>"
    if key < 0 || key >= KEY_COUNT do return "<OUT OF RANGE>"
    return KEY_NAMES[key]
}

key_number :: proc(name:string) -> int {
    if len(name) == 1 {
        b := name[0]
        if b == 0 do return -1
        if 'A' <= b && b <= 'Z' do b += 32
        return int(b)
    }
    if len(name)>2 && name[:2]=="0x" {
        n,ok := strconv.parse_int(name[2:],16)
        if ok && n>=0 && n<KEY_COUNT do return n
    }
    for text,i in KEY_NAMES {
        if len(text)>1 && text[0]!='0' && c.same(name,text) do return i
    }
    return -1
}
