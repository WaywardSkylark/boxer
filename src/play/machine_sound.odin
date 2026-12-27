// SPDX-License-Identifier: GPL-2.0-or-later
package play

import "core:math/linalg"
import "core:slice"
import ms "../machine_sound"
import s "../sound"
import "../sound/output"
import "../things"
import "../walker"

// The walking machine's own sound, as three running streams of the mixer: each leg halfway between hip and foot, and the body. Made
// anew for each picture, exactly as much as the mixer takes, so what a step brings is at the front of what is mixed next.
Machine_Sound :: struct { sound:ms.Sound, heard:ms.Heard, running:bool }

// The last ones of their kind. The local walk has no voice chat and no game with objects of these numbers.
MACHINE_STREAM :: 126
MACHINE_ENTITY :: 1020

ride_sound :: proc(p:^Program) {
    a,walk:=&p.audio,&p.own.session
    if !p.own.walking || !a.enabled || walk.space.things==nil do return
    ride:=walk.space.things.ride
    if ride==nil do return
    s.listen(&a.mixer,0,ride.view.view_origin,ride.view.view_axis[1])
    still:=walk.page!=.Walk || !ride.here
    machine_sound(&a.mixer,&p.own.machine,ride.steps[:ride.count],&ride.design,a.cursor,output.wanted(&a.device,a.mixer.rate),still)
}

// Between the walk and pump. `steps` are those since the last picture, none is fine. `count` samples will be mixed. `still`: the
// game stands, then it falls silent without a click.
machine_sound :: proc(m:^s.Mixer,o:^Machine_Sound,steps:[]walker.Report,d:^walker.Design,cursor,count:int,still:=false) {
    if len(steps)>0 {
        r:=&steps[len(steps)-1]
        left:=linalg.cross(r.up,r.ahead)
        for place in ms.Place {
            at:=r.at
            if place!=.Body {
                i:=int(place)
                at=(at+left*(place==.Left ? d.apart : -d.apart)+r.feet[i].at)/2
            }
            s.position(m,MACHINE_ENTITY+int(place),{f32(at.x),f32(at.y),f32(at.z)}*things.METRE)
        }
    }
    if !o.running {
        if len(steps)==0 do return
        o.sound,o.running=ms.make(m.rate),true
    }
    if still {
        h:=o.heard
        h.compressor,h.oil=0,0
        for &leg in h.legs do leg={ground=leg.ground,push=leg.push,pressed=leg.pressed,locked=leg.locked}
        ms.step(&o.sound,h)
    }
    // What is still in the mixer from before comes first.
    n:=clamp(count-max(m.streams[MACHINE_STREAM].end-cursor,0),0,s.RING/2)
    done:=0
    for i in 0..<max(len(steps),1) {
        if i<len(steps) && !still {
            o.heard=ms.hear(&steps[i],d)
            ms.step(&o.sound,o.heard)
        }
        to:=n*(i+1)/max(len(steps),1)
        for done<to {
            part:[ms.Place][1024]i16
            k:=min(to-done,1024)
            ms.render(&o.sound,{.Left=part[.Left][:k],.Right=part[.Right][:k],.Body=part[.Body][:k]})
            for &pcm,place in part do s.raw(m,MACHINE_STREAM+int(place),cursor,m.rate,2,1,slice.to_bytes(pcm[:k]),1,MACHINE_ENTITY+int(place))
            done+=k
        }
    }
}
