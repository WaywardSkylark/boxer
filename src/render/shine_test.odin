// SPDX-License-Identifier: GPL-2.0-or-later
package render

import "core:mem"
import "core:testing"

@(test)
reflection_header :: proc(t:^testing.T) {
	data:=make([]byte,SHINE_SIZE)
	defer delete(data)
	valid:=Room{{-10,-20,-30,0},{20,40,60,0},{0,0,10,0}}
	copy(data[4:],mem.slice_to_bytes(valid[:]))
	_,ok:=room_box(data)
	testing.expect(t,!ok)
	copy(data,"SHN1")
	_,ok=room_box(data[:len(data)-1])
	testing.expect(t,!ok)
	box,found:=room_box(data)
	testing.expect(t,found && box==valid)
	valid[2][0]=21
	copy(data[4:],mem.slice_to_bytes(valid[:]))
	_,ok=room_box(data)
	testing.expect(t,!ok)
}
