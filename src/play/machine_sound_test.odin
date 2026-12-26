// SPDX-License-Identifier: GPL-2.0-or-later
package play

import "core:log"
import "core:testing"
import s "../sound"
import "../walker"

// Pictures at several rates, steps at sixty a second, and a foot that lands: it is heard with the first sample that is mixed after
// that step, on its own side, without a gap before or after.
@(test)
machine_sound_in_time :: proc(t:^testing.T) {
    d:=walker.HARE
    for rate in ([?]int{30,60,144,240}) do for side in 0..<2 {
        m:=new(s.Mixer)
        defer free(m)
        s.init(m)
        defer s.stop_all(m)
        o:=new(Machine_Sound)
        defer free(o)
        s.listen(m,0,{0,0,60},{0,1,0}) // looks along x
        cursor,step,landed:=0,0,-1
        quiet,loud:[2]int
        for picture in 0..<rate {
            reports:[4]walker.Report
            count:=0
            for step*rate<=picture*60 {
                r:=&reports[count]
                r^={step=u64(step+1),ahead={1,0,0},up={0,0,1},at={0,0,1.5}}
                for &foot,i in r.feet do foot.at={0,i==0 ? 0.35 : -0.35,0}
                for &leg in r.legs do leg.locked=true
                r.legs[side].joints[.Forward]={speed=3,effort=0.5}
                if step>=30 do r.feet[side].load=4500
                if step==30 { r.feet[side].landed,r.feet[side].hit,landed=true,1.2,cursor }
                r.feet[side].friction=0.8
                step+=1
                count+=1
            }
            n:=(picture+1)*22050/rate-picture*22050/rate
            machine_sound(m,o,reports[:count],&d,cursor,n)
            for place in 0..<3 do testing.expect_value(t,m.streams[MACHINE_STREAM+place].end,cursor+n)
            out:[1024]s.Frame
            s.mix(m,cursor,out[:n])
            for v,i in out[:n] do for x,k in v {
                if landed<0 do quiet[k]=max(quiet[k],abs(int(x)))
                // A hundredth of a second, after the steps that came before it in the same picture.
                else if cursor+i<landed+220+(rate<60 ? 368 : 0) do loud[k]=max(loud[k],abs(int(x)))
            }
            cursor+=n
        }
        log.infof("%v pictures: %v before, %v at the landing",rate,quiet,loud)
        near,off:=loud[side],loud[1-side]
        testing.expectf(t,near>3*quiet[side] && near>off,"%v a second, side %v: %v, before it %v",rate,side,loud,quiet)
        testing.expect(t,quiet[side]>50)
        // Standing still it goes on without a gap, silent.
        for _ in 0..<10 {
            machine_sound(m,o,nil,&d,cursor,367,true)
            out:[367]s.Frame
            s.mix(m,cursor,out[:])
            cursor+=367
            quiet=0
            for v in out do for x,k in v do quiet[k]=max(quiet[k],abs(int(x)))
        }
        testing.expectf(t,quiet[side]<200,"%v",quiet)
    }
}
