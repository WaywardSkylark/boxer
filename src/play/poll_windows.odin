// SPDX-License-Identifier: GPL-2.0-or-later
package play

import net "../net"

import w "core:sys/windows"

readable :: proc(s:^net.Socket,ms:i32)->bool {
    fd:=w.WSA_POLLFD{fd=w.SOCKET(s.handle),events=w.POLLRDNORM}
    return w.WSAPoll(&fd,1,ms)>0 && fd.revents&w.POLLRDNORM!=0
}
