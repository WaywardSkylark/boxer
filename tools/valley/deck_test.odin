// SPDX-License-Identifier: GPL-2.0-or-later
package main

import "core:testing"

// Between two decks no hidden face is left, the aqueduct's two ends are closed. Else a foot stumbles on the level.
@(test)
decks_join :: proc(t:^testing.T) {
    context.allocator=context.temp_allocator
    l:Land
    l.n=512
    l.half=f64(l.n)*CELL/2
    l.height=make([]f64,(l.n+1)*(l.n+1))
    l.steps=make([]u8,l.n*l.n)
    spans:[dynamic]Placed
    blocks:[dynamic]Block
    aqueduct(&l,&spans,&blocks)
    decks,ends:=0,0
    last:Block
    for b in blocks {
        if b.hi.z-b.lo.z!=DECK do continue
        if decks>0 do testing.expect(t,last.hi.y==b.lo.y && last.joined[1] && b.joined[0])
        for joined in b.joined do ends+=int(!joined)
        mesh:Mesh
        box(&mesh,.Wall,b.lo,b.hi,GREY,true,b.joined)
        testing.expect_value(t,len(mesh[.Wall].indices),(6-int(b.joined[0])-int(b.joined[1]))*6)
        decks+=1
        last=b
    }
    testing.expect(t,decks>2)
    testing.expect_value(t,ends,2)
}
