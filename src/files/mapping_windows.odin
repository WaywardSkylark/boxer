// SPDX-License-Identifier: GPL-2.0-or-later
package files

import "core:os"
import w "core:sys/windows"

map_program :: proc(f:^os.File,n:int)->[]byte {
    h:=w.CreateFileMappingW(w.HANDLE(os.fd(f)),nil,w.PAGE_READONLY,0,0,nil)
    if h==nil do return nil
    defer w.CloseHandle(h)
    p:=w.MapViewOfFile(h,w.FILE_MAP_READ,0,0,0)
    if p==nil do return nil
    return (cast([^]byte)p)[:n]
}

unmap_program :: proc(b:[]byte) {
    w.UnmapViewOfFile(raw_data(b))
}
