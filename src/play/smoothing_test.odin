// SPDX-License-Identifier: GPL-2.0-or-later
package play

import "core:testing"

// At 60 pictures a second for 20 seconds.
@(test)
smoothing_by_proof :: proc(t:^testing.T) {
    budget:=f32(1000)/60
    for v in ([]struct{samples:int,last:bool,late:int,slow:f32,want:int,done:bool}{
        {0,false,12,1,2,false},{0,false,13,1,0,true}, // however fast the card, 2 comes first
        {2,false,12,11.9,4,false},{2,false,12,12,2,false},{2,false,0,0,2,false}, // room, too little, no clock
        {2,false,13,1,0,true},{4,false,12,16,4,false},{4,false,13,1,2,true},
        {2,true,0,1,2,true},{2,true,13,1,0,true}, // after a step back never up, but down
    }) {
        got,done:=decide(v.samples,v.last,1200,v.late,v.slow,budget)
        testing.expectf(t,got==v.want && done==v.done,"%v: %d %v",v,got,done)
    }
}

@(test)
smoothing_is_kept :: proc(t:^testing.T) {
    size:=[2]int{1600,900}
    for v in ([]struct{text:string,views,want:int,last,ok:bool}{
        {proof(4,false,size,60,1),1,4,false,true},
        {proof(2,true,size,60,2),2,2,true,true},
        {proof(2,false,size,60,2),1,2,false,true}, // what holds for two views holds for one
        {proof(0,true,size,60,2),2,0,true,true},
        {proof(0,true,size,60,1),2,0,true,true}, // too much for one is too much for two
        {"0 1600x900@60 1",1,0,false,true},
        {proof(4,false,size,60,1),2,0,false,false},
        {proof(2,false,{1920,1080},60,2),2,0,false,false},
        {proof(2,false,size,144,2),2,0,false,false},
        {"",1,0,false,false},{"4",1,0,false,false},{"64 1600x900@60 2",1,0,false,false},{"4 1600x900@60 2 ",1,0,false,false},
    }) {
        n,last,ok:=proven(v.text,size,60,v.views)
        testing.expectf(t,n==v.want && last==v.last && ok==v.ok,"%v: %d %v %v",v,n,last,ok)
    }
}
