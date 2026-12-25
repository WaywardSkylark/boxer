// SPDX-License-Identifier: GPL-2.0-or-later
package network

import "core:sys/posix"

// Wake on a datagram, terminal input or a signal. Drop stdin after EOF.
wait_readable :: proc(s:^Socket,ms:int,terminal:=false)->bool {
    fds:=[2]posix.pollfd{{fd=posix.FD(s.handle),events={.IN}},{fd=0,events={.IN}}}
    return posix.poll(&fds[0],terminal ? 2 : 1,i32(ms))>0 && .IN in fds[0].revents
}
