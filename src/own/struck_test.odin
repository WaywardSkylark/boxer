// SPDX-License-Identifier: GPL-2.0-or-later
package own

import "core:log"
import "core:math"
import "core:testing"
import "../lib/physics"
import sh "../shell"
import "../things"
import "../walker"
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

// Running against it on foot from eight sides: it stays on its legs, and doesn't push back.
@(test)
running_into_the_machine :: proc(t:^testing.T) {
    r,h:=ride_begin(t)
    defer ride_end(r,h)
    s:=&r.s
    m:=s.space.things.ride
    for k in 0..<8 {
        way:=move.axes(f32(k)*45,0)[0]
        foot:=m.report.feet[k%2].at // under its middle there is room to run through
        s.player={pos=move.Vec{f32(foot.x),f32(foot.y),0}*METRE+{0,0,24.125}-way*200}
        s.yaw=f32(k)*45
        lean:=f64(1)
        for _ in 0..<150 { ride_on(t,s,h,1,forward=127); lean=min(lean,m.report.up.z) }
        testing.expectf(t,!m.down,"it falls, from side %v",k)
        log.infof("side %v: leans %.1f degrees, player at %.1f m",k,math.to_degrees(math.acos(min(lean,1))),move.length(s.player.pos-m.now[0].at)/METRE)
        s.player={pos={600,600,24.125}}
        ride_on(t,s,h,200)
        testing.expect(t,m.report.stands)
    }
}

// It walks into a standing player at 2 m/s, and drops onto one from above.
@(test)
struck_by_the_machine :: proc(t:^testing.T) {
  for alone in ([2]bool{true,false}) {
    r,h:=ride_begin(t)
    defer ride_end(r,h)
    s:=&r.s
    o:=s.space.things
    m:=o.ride

    // Someone else has the sticks: the ride's own wish, set before each picture as ride() leaves it.
    s.player={pos={m.now[0].at.x+f32(m.report.ahead.x)*160,m.now[0].at.y+f32(m.report.ahead.y)*160+10,24.125}}
    if alone do s.player.pos.y+=600
    hips:=m.now[0].at
    from:=s.player.pos
    got:move.Vec
    most:f32
    for _ in 0..<500 {
        m.count=0
        m.wish={move={1,0}}
        carry(o,&s.player,collision(&s.space))
        s.player=move.advance(s.player,{ms=16},collision(&s.space))
        testing.expect_value(t,after(o,&s.player,{ms=16}),things.Error.None)
        got+=o.struck.blow
        most=max(most,move.length(s.player.velocity))
    }
    log.infof("it went %.1f m",move.length(m.now[0].at-hips)/METRE)
    log.infof("walked into: blows together %.2f m/s, fastest %.2f m/s, moved %.1f m, machine down %v",move.length(got)/METRE,most/METRE,move.length(s.player.pos-from)/METRE,m.down)
    // It may fall over a player in the way of its legs: nobody makes it walk without a rider yet.
    if alone { testing.expect(t,!m.down); continue }
    testing.expect(t,most>0.5*METRE && most<=MOST_FROM_BLOWS+1 && move.length(s.player.pos-from)>METRE/2)
    testing.expect(t,abs(s.player.pos.z-24)<60)
  }

}

// Who gets off a walking machine goes on at its speed.
@(test)
keeps_the_seat_speed :: proc(t:^testing.T) {
    r,h:=ride_begin(t)
    defer ride_end(r,h)
    s:=&r.s
    m:=s.space.things.ride
    s.player.pos=m.now[0].at+{0,-70,0}
    s.player.pos.z=24.125
    ride_on(t,s,h,400,forward=127,button=true)
    testing.expect(t,m.on)
    seat:=m.report.speed
    ride_on(t,s,h,1,button=true)
    log.infof("seat %.2f m/s, player %.2f m/s at height %.1f m",math.sqrt(seat.x*seat.x+seat.y*seat.y),move.length({s.player.velocity.x,s.player.velocity.y,0})/METRE,s.player.pos.z/METRE)
    testing.expect(t,!m.on && move.length({s.player.velocity.x,s.player.velocity.y,0})>1.4*METRE)
    ride_on(t,s,h,120)
    testing.expect(t,s.player.velocity=={})
    clear_of_it(t,s)
    // Thrown off by a push that it can't stand.
    ride_on(t,s,h,200)
    if m.down do return
    s.player.pos=m.now[0].at+{0,-70,0}
    s.player.pos.z=24.125
    ride_on(t,s,h,60,button=true)
    testing.expect(t,m.on)
    chassis,_:=physics.find(&s.space.things.world.bodies,MACHINE)
    physics.push(&s.space.things.world.bodies,chassis,{0,2500*METRE,0},m.now[0].at+{0,0,30})
    for _ in 0..<200 { ride_on(t,s,h,1); if !m.on do break }
    log.infof("thrown: %.2f m/s at height %.1f m",move.length(s.player.velocity)/METRE,s.player.pos.z/METRE)
    testing.expect(t,!m.on && m.down && move.length(s.player.velocity)>METRE)
    ride_on(t,s,h,240)
    clear_of_it(t,s)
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
