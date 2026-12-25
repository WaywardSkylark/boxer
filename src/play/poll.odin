#+build !windows
// SPDX-License-Identifier: GPL-2.0-or-later
package play

import net "../net"

import "core:sys/posix"

readable :: proc(s:^net.Socket,ms:i32)->bool {
    fd:=posix.pollfd{fd=posix.FD(s.handle),events={.IN}}
    return posix.poll(&fd,1,ms)>0 && .IN in fd.revents
}
