// SPDX-License-Identifier: GPL-2.0-or-later
package server

import "core:sync"
import "core:sys/posix"
import "core:c/libc"

interrupted: i32

old_signal,old_term: proc "c" (libc.int)
install_signal :: proc() {
    old_term = libc.signal(libc.SIGTERM,interrupt)
    old_signal = libc.signal(libc.SIGINT,interrupt)
}
restore_signal :: proc() {
    libc.signal(libc.SIGINT,old_signal)
    libc.signal(libc.SIGTERM,old_term)
}

interrupt :: proc "c" (event: libc.int) {
    sync.atomic_store(&interrupted,1)
}

read_input :: proc(dst: []byte) -> int {
    fd := posix.pollfd{events={.IN}}
    if posix.poll(&fd,1,0) <= 0 do return 0
    n := posix.read(0,raw_data(dst),uint(len(dst)))
    return n > 0 ? int(n) : -1
}
