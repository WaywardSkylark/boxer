// SPDX-License-Identifier: GPL-2.0-or-later
package launch

import w "core:sys/windows"
import "core:strings"

// GUI builds have no console. Respect redirected output, otherwise show a
// scrollable read-only system control without starting the game or writing files.
show_notices :: proc(data:[]byte) {
    out:=w.GetStdHandle(w.STD_OUTPUT_HANDLE)
    if out!=nil && out!=w.INVALID_HANDLE_VALUE {
        n:u32
        if w.WriteFile(out,raw_data(data),u32(len(data)),&n,nil) && int(n)==len(data) { return }
    }
    a:=context.temp_allocator
    title:=w.utf8_to_utf16("Credits and licenses",a)
    panel:=w.utf8_to_utf16("STATIC",a)
    edit:=w.utf8_to_utf16("EDIT",a)
    text,_:=strings.replace_all(string(data),"\r\n","\n",a)
    crlf,_:=strings.replace_all(text,"\n","\r\n",a)
    body:=w.utf8_to_utf16(crlf,a)
    win:=w.CreateWindowExW(0,cstring16(raw_data(panel)),cstring16(raw_data(title)),
        w.WS_CAPTION|w.WS_SYSMENU|w.WS_VISIBLE,80,50,740,540,nil,nil,nil,nil)
    if win==nil do return
    child:=w.CreateWindowExW(0,cstring16(raw_data(edit)),cstring16(raw_data(body)),
        w.WS_CHILD|w.WS_VISIBLE|w.WS_VSCROLL|w.ES_MULTILINE|w.ES_READONLY,
        0,0,720,480,win,nil,nil,nil)
    if child==nil do return
    w.SetFocus(child)
    msg:w.MSG
    for w.IsWindow(win) && w.GetMessageW(&msg,nil,0,0)>0 {
        w.TranslateMessage(&msg)
        w.DispatchMessageW(&msg)
    }
}
