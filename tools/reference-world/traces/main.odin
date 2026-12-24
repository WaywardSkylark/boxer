// SPDX-License-Identifier: GPL-2.0-or-later
package main

import w "../../../src/world"
import engine "../../../src/core"
import files "../../../src/files"
import "core:os"
import "core:fmt"
import "core:strconv"

Out :: struct { data: [65536]byte, n: int }

flush :: proc(o: ^Out) {
	i:=0
	for i<o.n {
		n,err:=os.write(os.stdout,o.data[i:o.n])
		assert(err==nil && n>0)
		i+=n
	}
	o.n=0
}

put :: #force_inline proc(o: ^Out, s: string) {
	if o.n+len(s)>len(o.data) do flush(o)
	o.n+=copy(o.data[o.n:],s)
}

hex :: #force_inline proc(o: ^Out, x: u32, width:=8) {
	digits:="0123456789abcdef"
	if o.n+width>len(o.data) do flush(o)
	for i in 0..<width do o.data[o.n+i]=digits[(x>>uint((width-1-i)*4))&15]
	o.n+=width
}

decimal :: proc(o: ^Out,x:int) {
	buf:[24]byte
	i:=len(buf)
	n:=abs(x)
	for {
		i-=1
		buf[i]='0'+byte(n%10)
		n/=10
		if n==0 do break
	}
	if x<0 { i-=1; buf[i]='-' }
	put(o,string(buf[i:]))
}

coordinate :: proc(seed:^u32,low,high:f32)->f32 {
	seed^=seed^*1664525+1013904223
	return low+(high-low)*(f32(seed^>>8)*(1.0/16777216.0))
}

points :: proc(m:^w.World,o:^Out,seed:^u32,count:int) {
	fmt.printf("map\t0\t%08x %d %d %d\n",files.block_checksum(m.data),len(m.models),m.clusters,m.areas)
	put(o,"entities\t0\t")
	for i in 0..<len(m.entities) do hex(o,u32(m.entities[i]),2)
	put(o,"\n")
	for i in 0..<count {
		model:=i%2==1 ? (i/2)%len(m.models) : 0
		b:=w.model_bounds(m,model)
		p:w.Vec
		for &x,j in p do x=coordinate(seed,b[0][j],b[1][j])
		l:=w.point_leaf(m,p)
		put(o,"point\t"); decimal(o,i); put(o,"\t"); decimal(o,l)
		put(o," "); decimal(o,int(m.leaves[l].cluster))
		put(o," "); decimal(o,int(m.leaves[l].area))
		put(o," "); hex(o,u32(w.point_contents(m,p,model))); put(o,"\n")
	}
}

main :: proc() {
	data,err:=os.read_entire_file(os.stdin,context.allocator)
	assert(err==nil)
	defer delete(data)
	m:w.World
	defer w.destroy(&m)
	e:engine.Errors
	if w.load(&m,data,&e)!=.None {
		fmt.eprintln(string(e.message[:e.length]))
		os.exit(1)
	}
	s,_:=strconv.parse_int(os.args[2],10)
	n,_:=strconv.parse_int(os.args[3],10)
	seed:=u32(s)
	o:Out
	points(&m,&o,&seed,n)
	flush(&o)
}
