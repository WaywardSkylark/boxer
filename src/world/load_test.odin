// SPDX-License-Identifier: GPL-2.0-or-later
package world

import "core:testing"
import engine "../core"

// One split, two leaves, a six-sided brush in the front leaf.
fixture :: proc() -> []byte {
	h:=Header{magic={'I','B','S','P'},version=46}
	lengths:=[17]int{4,72,96,36,96,0,4,40,12,48,0,0,0,0,0,0,12}
	n:=size_of(Header)
	for size,i in lengths {
		h.lumps[i]={i32(n),i32(size)}
		n+=size
	}
	b:=make([]byte,n)
	copy(b,(cast([^]byte)&h)[:size_of(Header)])
	view(b[h.lumps[1].offset:],Shader)[0].contents=1
	for i in 0..<6 {
		p:=&view(b[h.lumps[2].offset:],Disk_Plane)[i]
		p.normal[i/2]=i%2==0 ? -1 : 1
		p.dist=1
		view(b[h.lumps[9].offset:],Side)[i].plane=i32(i)
	}
	view(b[h.lumps[3].offset:],Node)[0]=Node{plane=1,children={-1,-2}}
	leaves:=view(b[h.lumps[4].offset:],Leaf)
	leaves[0].brushes=1
	leaves[1].cluster=1
	leaves[1].area=1
	view(b[h.lumps[7].offset:],Model)[0].brushes=1
	view(b[h.lumps[8].offset:],Disk_Brush)[0].count=6
	vis:=view(b[h.lumps[16].offset:],i32)
	vis[0],vis[1]=2,2
	return b
}

@(test)
checked_lumps :: proc(t:^testing.T) {
	data:=fixture()
	defer delete(data)
	e:engine.Errors
	w:World
	defer destroy(&w)
	testing.expect(t,load(&w,data,&e)==.None)
	testing.expect(t,point_contents(&w,{1,0,0})==1)
	testing.expect(t,point_contents(&w,{1.01,0,0})==0)
	for n in 0..<len(data) {
		e={}
		testing.expect(t,load(&w,data[:n],&e)==.Drop && e.pending==.Drop)
	}
	h:=&view(data,Header)[0]
	for &l in h.lumps {
		old:=l
		l.offset=0x7fffffff
		e={}
		testing.expect(t,load(&w,data,&e)==.Drop)
		l=old
	}
	node:=&view(data[h.lumps[3].offset:],Node)[0]
	for child in ([3]i32{0,-2147483648,23}) {
		node.children[0]=child
		e={}
		testing.expect(t,load(&w,data,&e)==.Drop)
	}
	node.children[0]= -1
	for i in ([5]int{6,8,9,16,4}) {
		p:=&view(data[h.lumps[i].offset:],i32)[0]
		old:=p^
		p^=0x7fffffff
		e={}
		testing.expect(t,load(&w,data,&e)==.Drop)
		p^=old
	}
	testing.expect(t,point_contents(&w,{1,0,0})==1)
}
