// SPDX-License-Identifier: GPL-2.0-or-later
package vm

import "core:sys/linux"

allocate_pages :: proc(n:int) -> []byte {
    p,err:=linux.mmap(0,uint(n),{.READ,.WRITE},{.PRIVATE,.ANONYMOUS})
    if err!=nil do return nil
    return (cast([^]byte)p)[:n]
}

seal_pages :: proc(b:[]byte) -> bool {
    return linux.mprotect(raw_data(b),uint(len(b)),{.READ,.EXEC})==nil
}

free_pages :: proc(b:[]byte) {
    linux.munmap(raw_data(b),uint(len(b)))
}
