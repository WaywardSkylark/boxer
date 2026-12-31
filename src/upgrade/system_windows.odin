// SPDX-License-Identifier: GPL-2.0-or-later
package upgrade

import "core:fmt"
import "core:strings"
import "core:hash"
import w "core:sys/windows"

Lock :: w.HANDLE
lock :: proc(path:string)->Lock {
    key:=strings.to_lower(path,context.temp_allocator)
    name:=fmt.tprintf("Local\\Pakdin-%08x",hash.crc32(transmute([]byte)key))
    event:=w.CreateEventW(nil,false,false,wide(name))
    if event!=nil && w.GetLastError()==w.ERROR_ALREADY_EXISTS { w.CloseHandle(event);return nil }
    return event
}
unlock :: proc(l:Lock) { w.CloseHandle(l) }
wide :: proc(path:string)->cstring16 {
    return cstring16(raw_data(w.utf8_to_utf16(path,context.temp_allocator)))
}
parent_gone :: proc(pid:int)->bool {
    h:=w.OpenProcess(w.SYNCHRONIZE,false,u32(pid))
    if h==nil do return w.GetLastError()==w.ERROR_INVALID_PARAMETER
    defer w.CloseHandle(h)
    return w.WaitForSingleObject(h,2000)==w.WAIT_OBJECT_0
}
replace :: proc(from,to:string)->bool {
    // MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH. Same volume only.
    return bool(w.MoveFileExW(wide(from),wide(to),9))
}
SUFFIX :: ".installing.exe"
