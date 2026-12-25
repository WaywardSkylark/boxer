// SPDX-License-Identifier: GPL-2.0-or-later
package network

import w "core:sys/windows"

wait_readable :: proc(s:^Socket,ms:int,terminal:=false)->bool {
    fd:=w.WSA_POLLFD{fd=w.SOCKET(s.handle),events=w.POLLRDNORM}
    // WSAPoll accepts sockets only. Keep console and control events responsive.
    return w.WSAPoll(&fd,1,i32(terminal ? min(ms,50) : ms))>0 && fd.revents&w.POLLRDNORM!=0
}
