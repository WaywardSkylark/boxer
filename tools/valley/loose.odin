// SPDX-License-Identifier: GPL-2.0-or-later
package main

import "core:fmt"
import "core:math"
import "core:strings"

TRUNKS := [3]string{"cedar","broad_tree","fruit_tree"} // as model numbers them, and src/things names them
HEAP_APART :: 1024.0 // along the road

// The things of a cell, trees and those that can move, as src/things reads them: beside the road, halfway between two posts, by turns a heap of
// two crates and a barrel, or a lift. The trunks of
// its trees come last.
loose_text :: proc(l:^Land,trees:[]Thing,x,y:int)->(text:string,number:int) {
    out:strings.Builder
    put :: proc(out:^strings.Builder,number:^int,what:string,at:Point,more:string) {
        number^+=1
        fmt.sbprintf(out,"{{\n\"classname\" \"thing\"\n\"what\" \"%s\"\n\"number\" \"%d\"\n\"origin\" \"%.1f %.1f %.1f\"\n%s}}\n",
            what,number^,at.x,at.y,at.z,more)
    }
    // The highest ground under a square of that half side.
    over :: proc(l:^Land,p:Point,half:f64)->Point {
        z:=min(f64)
        for i in -2..=2 do for j in -2..=2 do z=max(z,ground(l,p.x+half*f64(i)/2,p.y+half*f64(j)/2))
        return {p.x,p.y,math.ceil(z)}
    }
    end:=l.path[len(l.path)-1].along
    for s,k:=512.0,0;s<end;s,k=s+HEAP_APART,k+1 {
        a,b:=along(l,s-8),along(l,s+8)
        d:=unit({b.x-a.x,b.y-a.y,0})
        side:f64=k%2==0 ? 176 : -176
        p:=along(l,s)+{-d.y*side,d.x*side,0}
        p.x,p.y=rounded(p.x),rounded(p.y)
        if int(math.floor(p.x/(SPAN*CELL)))!=x || int(math.floor(p.y/(SPAN*CELL)))!=y do continue
        if near,_:=nearest(l,p.x,p.y);near<150 do continue
        // The whole group stays in the cell.
        inside:=true
        for c in ([2]f64{p.x,p.y}) do inside&=abs(c-math.round(c/(SPAN*CELL))*SPAN*CELL)>64
        if !inside do continue
        if k%6==5 {
            at:=over(l,p,48)+{0,0,4}
            put(&out,&number,"lift",at,fmt.tprintf("\"to\" \"%.1f %.1f %.1f\"\n\"travel\" \"%d\"\n\"loops\" \"1\"\n",at.x,at.y,at.z+256,4+k%5))
            continue
        }
        for i in 0..<2 do put(&out,&number,"crate",over(l,p+{f64(i)*40-20,-20,0},16)+{0,0,18},"\"settle\" \"1\"\n")
        put(&out,&number,"barrel",over(l,p+{0,20,0},12)+{0,0,18},"\"settle\" \"1\"\n")
    }
    for t in trees {
        number+=1
        fmt.sbprintf(&out,"{{\n\"classname\" \"thing\"\n\"what\" \"%s\"\n\"number\" \"%d\"\n\"origin\" \"%.3f %.3f %.3f\"\n}}\n",
            TRUNKS[t.kind],number,t.at.x,t.at.y,t.at.z)
    }
    return strings.to_string(out),number
}
