// SPDX-License-Identifier: GPL-2.0-or-later
package own

import "core:log"
import "core:testing"
import "../lib/physics"
import "move"

// A crate of 20 kg and 40 cm flies against the player's middle.
@(private="file")
throw :: proc(t:^testing.T,o:^Things,from,speed:move.Vec,mass:f32=20,half:f32=6.4)->physics.Handle {
    shapes:=[1]physics.Shape{{solid=physics.Box{half},place={turn=1},density=mass/(8*half*half*half),friction=0.5}}
    body,err:=physics.create(&o.world.bodies,{number=1<<62,kind=.Free,place={from,1},speed=speed,gravity=1,shapes=shapes[:]})
    testing.expect_value(t,err,physics.Error.None)
    return body
}

// The player and the crate have together what the crate had, and end at the speed both share.
@(test)
struck_by_a_crate :: proc(t:^testing.T) {
    for fast in ([2]f32{3,6}) {
        r,h:=ride_begin(t)
        defer ride_end(r,h)
        s:=&r.s
        o:=s.space.things
        s.player={pos={2600,2600,24.125}}
        ride_on(t,s,h,10)
        testing.expect(t,s.player.velocity=={})
        crate:=throw(t,o,s.player.pos+{-40,0,3},{fast*METRE,0,0})
        got:move.Vec
        off:=f32(0) // the largest sum of both momenta's changes in a picture
        ended:=false
        for _ in 0..<90 {
            was,_,_:=physics.motion_of(&o.world.bodies,crate)
            ride_on(t,s,h,1)
            now,_,_:=physics.motion_of(&o.world.bodies,crate)
            if o.struck.blow=={} { ended|=got!={}; continue }
            if ended do continue // the ground has had its part since
            got+=o.struck.blow
            off=max(off,abs(PLAYER_MASS*o.struck.blow.x+20*(now.x-was.x))/METRE)
        }
        log.infof("crate %v m/s: player gets %.2f m/s and moves %.2f m; of %v kg m/s are lost %.2f",fast,got.x/METRE,(s.player.pos.x-2600)/METRE,20*fast,off)
        testing.expect(t,off<0.02*20*fast && got.x/METRE>fast*0.2 && got.x/METRE<fast*0.4)
        testing.expect(t,s.player.velocity=={}) // and stands again
    }
}

// A lift that comes along slantwise gives no more than its own speed.
@(test)
struck_by_a_lift :: proc(t:^testing.T) {
    r,h:=ride_begin(t)
    defer ride_end(r,h)
    s:=&r.s
    o:=s.space.things
    s.player={pos={2600,2600,24.125}}
    ride_on(t,s,h,10)
    shapes:=[1]physics.Shape{{solid=physics.Box{{16,48,30}},place={turn=1},friction=0.8}}
    lift,_:=physics.create(&o.world.bodies,{number=1<<62,kind=.Driven,place={{2540,2600,31},1},speed={80,0,0},shapes=shapes[:]})
    fastest:f32
    for _ in 0..<120 { ride_on(t,s,h,1); fastest=max(fastest,s.player.velocity.x) }
    place,_:=physics.place_of(&o.world.bodies,lift)
    log.infof("lift 2.5 m/s: player at most %.2f m/s, %.1f m before it",fastest/METRE,(s.player.pos.x-place.at.x-16)/METRE)
    testing.expect(t,fastest>40 && fastest<80*1.6 && s.player.pos.x-place.at.x>28)
}

// Between a fixed thing and 600 kg the player goes in no deeper than a few units (a wall of the map lets nobody in at all), isn't thrown up, and walks out at the side.
@(test)
squeezed :: proc(t:^testing.T) {
    r,h:=ride_begin(t)
    defer ride_end(r,h)
    s:=&r.s
    o:=s.space.things
    s.player={pos={2600,2600,24.125}}
    ride_on(t,s,h,10)
    shapes:=[1]physics.Shape{{solid=physics.Box{{20,100,60}},place={turn=1},friction=0.5}}
    _,err:=physics.create(&o.world.bodies,{number=1<<63,kind=.Fixed,place={{2640,2600,60},1},shapes=shapes[:]})
    testing.expect_value(t,err,physics.Error.None)
    block:=throw(t,o,{2500,2600,33},{5*METRE,0,0},600,32)
    high,deep:f32
    for _ in 0..<200 {
        physics.push(&o.world.bodies,block,{600*METRE*0.3,0,0},{2500,2600,33})
        ride_on(t,s,h,1)
        high=max(high,s.player.pos.z)
        deep=max(deep,s.player.pos.x-(2620-15))
    }
    from:=s.player.pos
    s.yaw=90
    ride_on(t,s,h,90,forward=127)
    log.infof("squeezed: at most %.2f units into the wall, %.2f m up, then walks %.1f m out",deep,(high-24)/METRE,(s.player.pos.y-from.y)/METRE)
    testing.expect(t,deep<4 && high<24+2*METRE && s.player.pos.y-from.y>2*METRE)
}

// Close beside a heap and on top of it, for ten seconds: nobody stirs.
@(test)
at_rest_nothing_stirs :: proc(t:^testing.T) {
    r,h:=ride_begin(t)
    defer ride_end(r,h)
    s:=&r.s
    o:=s.space.things
    crate:=throw(t,o,{2600,2600,17},{},655,16)
    for at in ([2]move.Vec{{2568.8,2600,24.125},{2600,2600,60}}) {
        s.player={pos=at}
        ride_on(t,s,h,120)
        stood:=s.player
        lay,_:=physics.place_of(&o.world.bodies,crate)
        for _ in 0..<600 { ride_on(t,s,h,1); testing.expect(t,o.struck.blow=={}) }
        now,_:=physics.place_of(&o.world.bodies,crate)
        testing.expectf(t,s.player==stood && now==lay,"%v, then %v; crate %v, then %v",stood,s.player,lay,now)
    }
}
