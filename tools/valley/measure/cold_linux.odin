// SPDX-License-Identifier: GPL-2.0-or-later
package main

import "core:os"

foreign import libc "system:c"
foreign libc {
    posix_fadvise :: proc "c" (fd:i32,offset,length:i64,advice:i32)->i32 ---
}

// Asks the system to forget what it keeps of a file in memory, so that the next read goes to the disk.
forget :: proc(path:string)->bool {
    f,err:=os.open(path)
    if err!=nil do return false
    defer os.close(f)
    DONTNEED :: 4
    return posix_fadvise(i32(os.fd(f)),0,0,DONTNEED)==0
}
