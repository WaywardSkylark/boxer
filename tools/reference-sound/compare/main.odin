// SPDX-License-Identifier: GPL-2.0-or-later
package main

import s "../../../src/sound"
import "core:fmt"

store :: proc(data:[]byte,n:int) {
    for &b,i in data[:4] do b=byte(n>>uint(i*8))
}

cursor:int
block :: proc(m:^s.Mixer,n:int) {
    out:[5017]s.Frame
    s.mix(m,cursor,out[:n])
    for v,i in out[:n] do fmt.printf("mix\t%d\t%04x%04x\n",cursor+i,u16(v.x),u16(v.y))
    cursor+=n
}

main :: proc() {
    data:[44+8192]byte
    copy(data[:4],"RIFF")
    copy(data[8:],"WAVEfmt ")
    data[16],data[20],data[22]=16,1,1
    copy(data[36:],"data")
    for &b,i in data[44:] do b=byte(i*37+i/13)
    m:s.Mixer
    s.init(&m)
    defer s.stop_all(&m)
    m.master=0.73
    fx:[2]s.Effect
    defer s.release(&fx[0])
    defer s.release(&fx[1])
    for &e,i in fx {
        n:=4096*(i+1)
        store(data[4:],36+n)
        store(data[24:],i==0 ? 11025 : 32000)
        data[34]=byte((i+1)*8)
        store(data[40:],n)
        ok:bool
        e,ok=s.load(data[:44+n],m.rate)
        assert(ok)
        for x,j in e.pcm do fmt.printf("pcm%d\t%d\t%04x\n",i,j,u16(x))
    }
    origin,left,src:=s.Vec{13,9,4},s.Vec{0,1,0},s.Vec{320,-174,26}
    s.position(&m,1,src)
    s.start(&m,&fx[0],1,2,0)
    s.start(&m,&fx[1],0,1,0,local=true)
    s.listen(&m,0,origin,left)
    block(&m,113)
    s.add_loop(&m,2,&fx[0],{20,3,0},{240,38,0})
    s.add_loop(&m,3,&fx[1],src,{},true)
    s.add_loop(&m,4,&fx[1],origin,{})
    s.listen(&m,0,origin,left)
    for i in 0..<4 {
        w,c:=1+i/2,1+i%2
        s.raw(&m,i,cursor,12000+i*3000,w,c,data[44:44+512*w*c],0.4,i==1 ? 1 : -1)
    }
    block(&m,941)
    block(&m,5017)
    s.clear_loops(&m)
    s.listen(&m,0,src,left)
    block(&m,3251)
    for i in 0..<104 do s.start(&m,&fx[i%2],i%93,i%8,(i+1)*51,&src)
    for ch,i in m.channels do fmt.printf("slot\t%d\t%d %d\n",i,ch.entity,ch.allocated)
    s.listen(&m,0,origin,left)
    block(&m,200)
    wide,ok:=s.resample({data[44:44+8192],44100,2,2},m.rate)
    assert(ok)
    defer s.release(&wide)
    defer s.stop_all(&m)
    s.start(&m,&wide,0,1,105*51,local=true)
    s.add_loop(&m,5,&wide,{20,3,0},{})
    s.listen(&m,0,origin,left)
    m.master=0.05
    block(&m,3000)
    block(&m,3000)
}
