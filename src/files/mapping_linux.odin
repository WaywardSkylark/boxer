// SPDX-License-Identifier: GPL-2.0-or-later
package files

import "core:os"
import "core:sys/linux"

map_program :: proc(f:^os.File,n:int)->[]byte {
    p,e:=linux.mmap(0,uint(n),{.READ},{.PRIVATE},linux.Fd(os.fd(f)))
    if e!=nil do return nil
    return (cast([^]byte)p)[:n]
}

unmap_program :: proc(b:[]byte) {
    linux.munmap(raw_data(b),uint(len(b)))
}
