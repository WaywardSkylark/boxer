// SPDX-License-Identifier: GPL-2.0-or-later
package server

import "core:sync"
import w "core:sys/windows"
import "core:fmt"

interrupted: i32

install_signal :: proc() {
    w.SetConsoleCtrlHandler(interrupt,true)
}
restore_signal :: proc() {
    w.SetConsoleCtrlHandler(interrupt,false)
}

interrupt :: proc "system" (event: w.DWORD) -> w.BOOL {
    if event > 1 do return false
    sync.atomic_store(&interrupted,1)
    return true
}

// Console readiness includes mouse and focus events. Read records, never
// a cooked line, which could wait indefinitely for a carriage return.
read_input :: proc(dst: []byte) -> int {
    h := w.GetStdHandle(w.STD_INPUT_HANDLE)
    n: w.DWORD
    if w.GetConsoleMode(h,&n) {
        events: [128]w.INPUT_RECORD
        if !w.GetNumberOfConsoleInputEvents(h,&n) do return -1
        if n == 0 do return 0
        if !w.ReadConsoleInputW(h,&events[0],min(n,len(events)),&n) do return -1
        used := 0
        for ev in events[:n] {
            if ev.EventType != .KEY_EVENT || !ev.Event.KeyEvent.bKeyDown do continue
            ch := ev.Event.KeyEvent.uChar.UnicodeChar
            if ch == 0 do continue
            if ch == 26 || ch == 4 { sync.atomic_store(&interrupted,1); break }
            if ch == 13 { fmt.println(); ch = 10 }
            else if ch == 8 { fmt.print("\b \b") }
            else if ch >= 32 && ch < 127 { fmt.printf("%c",ch) }
            else { continue }
            dst[used] = byte(ch)
            used += 1
        }
        return used
    }
    count := w.DWORD(len(dst))
    if w.GetFileType(h) == w.FILE_TYPE_PIPE {
        if !w.PeekNamedPipe(h,nil,0,nil,&n,nil) do return -1
        count = min(count,n)
        if count == 0 do return 0
    }
    if !w.ReadFile(h,raw_data(dst),count,&n,nil) || n == 0 do return -1
    return int(n)
}
