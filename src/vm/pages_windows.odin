// SPDX-License-Identifier: GPL-2.0-or-later
package vm

import w "core:sys/windows"

foreign import kernel "system:kernel32.lib"
foreign kernel {
    FlushInstructionCache :: proc "system" (process:w.HANDLE,base:rawptr,n:w.SIZE_T) -> w.BOOL ---
}

allocate_pages :: proc(n:int) -> []byte {
    p:=w.VirtualAlloc(nil,w.SIZE_T(n),w.MEM_COMMIT|w.MEM_RESERVE,w.PAGE_READWRITE)
    if p==nil do return nil
    return (cast([^]byte)p)[:n]
}

seal_pages :: proc(b:[]byte) -> bool {
    old:w.DWORD
    p,n:=raw_data(b),w.SIZE_T(len(b))
    return bool(w.VirtualProtect(p,n,w.PAGE_EXECUTE_READ,&old)) &&
           bool(FlushInstructionCache(w.GetCurrentProcess(),p,n))
}

free_pages :: proc(b:[]byte) {
    w.VirtualFree(raw_data(b),0,w.MEM_RELEASE)
}
