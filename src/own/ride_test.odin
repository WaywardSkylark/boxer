// SPDX-License-Identifier: GPL-2.0-or-later
package own

import "core:hash"
import "core:log"
import "core:math"
import "core:math/linalg"
import "core:mem"
import "core:testing"
import c "../console"
import "../core"
import "../lib/physics"
import "../protocol"
import "../render/api"
import sh "../shell"
import "../things"
import "move"
import "../walker"

// The player walks or rides for so many pictures of 16 ms, as tick does it.
@(private)
ride_on :: proc(t:^testing.T,s:^Session,h:^sh.Shell,pictures:int,forward:i8=0,right:i8=0,turn:f32=0,button:=false,up:i8=0) {
    if button do ride_button(s)
    for _ in 0..<pictures {
        if m:=s.space.things.ride;m!=nil do m.count=0 // as tick does
        s.yaw+=turn
        cmd:=protocol.Command{forwardmove=forward,rightmove=right,upmove=up}
        if ride(s,h,cmd,16) {
            testing.expect(t,s.space.things.ride.count<=2)
            continue
        }
        input:=move.Input{ms=16,yaw=s.yaw,axes={f32(forward),f32(right),0}}
        if following(s) do input.axes={}
        carry(s.space.things,&s.player,collision(&s.space))
        s.player=move.advance(s.player,input,collision(&s.space))
        testing.expect_value(t,after(s.space.things,&s.player,input),things.Error.None)
    }
}
@(private)
ride_begin :: proc(t:^testing.T)->(r:^Trial,h:^sh.Shell) {
    r=open_trial(t,"trial",CRATES)
    testing.expect_value(t,start_cells(&r.s,&r.fs,&r.errors,true),core.Kind.None)
    for until_ground(t,r);r.s.valley.report.waiting>0; do until_ground(t,r)
    h=new(sh.Shell)
    c.init(&h.console,&r.errors)
    c.get(&h.console,"cg_thirdPerson","1",0)
    r.s.player.pos={1000,1000,24.125}
    ride_on(t,&r.s,h,60)
    return
}
@(private)
ride_end :: proc(r:^Trial,h:^sh.Shell) {
    c.destroy(&h.console)
    free(h)
    close_trial(r)
}
@(private)
clear_of_it :: proc(t:^testing.T,s:^Session) {
    hit:=trace(&s.space,s.player.pos,s.player.pos,{-15,-15,-24},{15,15,32})
    testing.expectf(t,!hit.solid && abs(s.player.pos.z-24)<1,"the player stands in something at %v",s.player.pos)
}

@(test)
rides_there_and_back :: proc(t:^testing.T) {
    sums:[2]u64
    for &sum in sums {
        r,h:=ride_begin(t)
        defer ride_end(r,h)
        s:=&r.s
        m:=s.space.things.ride
        testing.expect(t,m!=nil && m.here && !m.on && m.report.stands)
        // Too far away the button does nothing.
        ride_on(t,s,h,2,button=true)
        testing.expect(t,!m.on)
        // The walk stops at it, and doesn't knock it over.
        s.player.pos=m.now[0].at-{120,0,0}
        s.player.pos.z=24.125
        ride_on(t,s,h,120,forward=127)
        testing.expectf(t,s.player.pos.x<m.now[0].at.x && !m.down,"through it: %v, it is at %v",s.player.pos,m.now[0].at)
        ride_on(t,s,h,1,button=true)
        testing.expect(t,m.on && move.length(s.player.pos-m.now[0].at)<4)

        from:=s.player.pos
        ride_on(t,s,h,600,forward=127)
        testing.expectf(t,m.on && !m.down && s.player.pos.x-from.x>11*METRE,"rode %.1f m",(s.player.pos.x-from.x)/METRE)
        // A quarter to the left, at half speed: the view goes ahead and the machine comes after.
        ride_on(t,s,h,180,forward=64,turn=0.5)
        ride_on(t,s,h,420,forward=64)
        // It swings with each step, so this is the middle of two seconds.
        nose:=0.0
        for _ in 0..<120 {
            ride_on(t,s,h,1,forward=64)
            nose+=math.to_degrees(math.atan2(m.report.ahead.y,m.report.ahead.x))/120
        }
        testing.expectf(t,!m.down && abs(nose-90)<4,"looks to %.0f degrees",nose)
        ride_on(t,s,h,900)
        testing.expect(t,m.report.stands)
        // Quickly round: the view waits for the machine.
        ride_on(t,s,h,30,turn=6)
        nose=math.to_degrees(math.atan2(m.report.ahead.y,m.report.ahead.x))
        testing.expect(t,abs(math.remainder(f64(s.yaw)-nose,360))<LEAD+3)

        ride_on(t,s,h,1,button=true)
        testing.expect(t,!m.on)
        ride_on(t,s,h,60) // it still trod on the spot, and that speed is the player's
        clear_of_it(t,s)
        ride_on(t,s,h,600)
        testing.expect(t,!m.down)
        sum=hash.crc64_xz(mem.ptr_to_bytes(&m.machine))
    }
    testing.expect_value(t,sums[0],sums[1])
    log.infof("checksum %x",sums[0])
}

@(test)
falls_and_is_set_up :: proc(t:^testing.T) {
    r,h:=ride_begin(t)
    defer ride_end(r,h)
    s:=&r.s
    m:=s.space.things.ride
    for riding in ([2]bool{false,true}) {
        s.player.pos=m.now[0].at+{0,-70,0}
        s.player.pos.z=24.125
        if riding do ride_on(t,s,h,30,button=true)
        chassis,_:=physics.find(&s.space.things.world.bodies,MACHINE)
        physics.push(&s.space.things.world.bodies,chassis,{0,2500*METRE,0},m.now[0].at+{0,0,30})
        ride_on(t,s,h,400)
        testing.expect(t,m.down && !m.on)
        // A leg may lie on their head. They get away from under it.
        away:=s.player.pos-m.now[0].at
        s.yaw=math.atan2(away.y,away.x)*math.DEG_PER_RAD
        ride_on(t,s,h,60,forward=127)
        clear_of_it(t,s)
        ride_on(t,s,h,600)
        s.player.pos=m.now[0].at+{0,-80,0}
        s.player.pos.z=24.125
        ride_on(t,s,h,1,button=true)
        testing.expect(t,!m.down && !m.on)
        ride_on(t,s,h,240)
        testing.expect(t,m.here && !m.down && m.report.stands)
        clear_of_it(t,s)
    }
}

// Between crates on all sides there is no place beside it: the player stays on.
@(test)
comes_when_called :: proc(t:^testing.T) {
    r,h:=ride_begin(t)
    defer ride_end(r,h)
    s:=&r.s
    m:=s.space.things.ride
    near :: proc(s:^Session,m:^Ride)->bool { return move.length(m.now[0].at-s.player.pos)<=NEAR_IT }
    call :: proc(t:^testing.T,s:^Session,h:^sh.Shell) { call_button(s); ride_on(t,s,h,90) }
    testing.expect(t,!near(s,m))
    // From where it stands, from where it lies, and from so far off that it is only a save.
    for how in 0..<3 {
        if how==1 {
            m.down=true
            ride_on(t,s,h,120)
        } else if how==2 {
            s.player.pos.x+=FAR_OFF*1.3
            ride_on(t,s,h,2)
            testing.expect(t,!m.here && m.kept!=nil)
            s.player.pos.x-=FAR_OFF*1.3-200
        }
        s.yaw+=40
        call(t,s,h)
        testing.expectf(t,m.here && !m.down && !m.on && m.report.stands && m.kept==nil && near(s,m),
            "%v: here %v, down %v, on %v, stands %v, %v from %v",how,m.here,m.down,m.on,m.report.stands,m.now[0].at,s.player.pos)
        clear_of_it(t,s)
    }
    // One can get right on, and it doesn't take the seat away.
    ride_on(t,s,h,30,button=true)
    testing.expect(t,m.on)
    was:=m.now[0].at
    call(t,s,h)
    testing.expect(t,m.on && !m.down && move.length(m.now[0].at-was)<METRE)
}

@(test)
no_room_to_get_off :: proc(t:^testing.T) {
    r,h:=ride_begin(t)
    defer ride_end(r,h)
    s:=&r.s
    m:=s.space.things.ride
    s.player.pos=m.now[0].at+{0,-70,0}
    s.player.pos.z=24.125
    ride_on(t,s,h,2,button=true)
    testing.expect(t,m.on)
    wall:=[4]physics.Shape{}
    for &p,i in wall {
        far,half:=[3]f32{},[3]f32{160,160,200}
        far[i/2]=i%2==0 ? 192 : -192
        half[i/2]=150
        p={solid=physics.Box{half},place={far,1},friction=0.5}
    }
    body,err:=physics.create(&s.space.things.world.bodies,{number=2,kind=.Fixed,place={m.now[0].at,1},shapes=wall[:]})
    testing.expect_value(t,err,physics.Error.None)
    m.pressed=true
    ride(s,h,{},0)
    testing.expectf(t,m.on && m.refused>0,"on %v, player at %v, machine at %v",m.on,s.player.pos,m.now[0].at)
    physics.remove(&s.space.things.world.bodies,body)
    ride_on(t,s,h,1,button=true)
    testing.expect(t,!m.on)
    clear_of_it(t,s)
}

// Its ground goes when the player is far. It stands where it was left when they come back.
@(test)
waits_for_the_player :: proc(t:^testing.T) {
    r,h:=ride_begin(t)
    defer ride_end(r,h)
    s:=&r.s
    m:=s.space.things.ride
    left:=m.now[0].at
    battery:=m.machine.power.battery
    s.player={pos={-22000,-22000,24.125}}
    for _ in 0..<2000 {
        until_ground(t,r)
        ride_on(t,s,h,1)
        if s.valley.report.waiting==0 && !m.here do break
    }
    testing.expect(t,!m.here && m.kept!=nil)
    s.player={pos={1000,1000,24.125}}
    for until_ground(t,r);s.valley.report.waiting>0; do until_ground(t,r)
    ride_on(t,s,h,300)
    testing.expectf(t,m.here && !m.down && m.report.stands && move.length(m.now[0].at-left)<3,"at %v, left at %v",m.now[0].at,left)
    testing.expect(t,m.machine.power.battery<battery)
}

// A moment in the middle of a ride: the same sticks afterwards end in the same bits, as often as wanted.
@(test)
rides_on_from_a_moment :: proc(t:^testing.T) {
    r,h:=ride_begin(t)
    defer ride_end(r,h)
    s:=&r.s
    s.player.pos=s.space.things.ride.now[0].at+{0,-70,0}
    s.player.pos.z=24.125
    ride_on(t,s,h,200,forward=127,button=true)
    testing.expect_value(t,save_moment(s),"")
    ends:[3]u64
    for &end,i in ends {
        if i>0 {
            why,kind:=go_back(s,&r.errors)
            testing.expect(t,why=="" && kind==.None && s.space.things.ride.on)
        }
        ride_on(t,s,h,300,forward=127,turn=0.1)
        m:=s.space.things.ride
        m.pressed=false
        end=hash.crc64_xz(mem.ptr_to_bytes(&m.machine))+hash.crc64_xz(mem.ptr_to_bytes(&m.now))
        ride_on(t,s,h,30,button=true) // off, and the next round begins on it again
        testing.expect(t,!m.on)
    }
    testing.expect(t,ends[0]==ends[1] && ends[1]==ends[2])
}

@(test)
hold_moveup_then_land :: proc(t:^testing.T) {
    r,h:=ride_begin(t)
    defer ride_end(r,h)
    s:=&r.s
    m:=s.space.things.ride
    s.player.pos=m.now[0].at+{0,-70,0}
    s.player.pos.z=24.125
    ride_on(t,s,h,30,button=true)
    testing.expect(t,m.on && m.report.stands)
    floor:=m.report.feet[0].at.z
    for _ in 0..<65 {
        m.count=0
        testing.expect(t,ride(s,h,{upmove=127},16))
    }
    testing.expect(t,m.report.load>0.5 && m.report.legs[0].caught && m.report.legs[1].caught)
    high:=0.0
    for _ in 0..<240 {
        ride_on(t,s,h,1)
        high=max(high,min(m.report.feet[0].at.z,m.report.feet[1].at.z)-floor)
    }
    testing.expectf(t,high>0.1 && m.on && !m.down && m.report.stands,"rise %.3f, riding %v, down %v",high,m.on,m.down)
    testing.expect(t,m.report.load==0 && !m.report.legs[0].caught && !m.report.legs[1].caught)
    ride_on(t,s,h,400,forward=127)
    testing.expect(t,m.on && !m.down && m.machine.gait.walks)
}

@(test)
leave_loaded_ride :: proc(t:^testing.T) {
    total :: proc(m:^Ride)->f64 {
        p:=&m.machine.power
        sum:=walker.stored(p,&m.design.power)+p.book.motors+p.book.legs+p.book.rounding-p.book.dynamo
        for lost in p.book.lost do sum+=lost
        return sum
    }
    for thrown in ([2]bool{false,true}) {
        r,h:=ride_begin(t)
        defer ride_end(r,h)
        s:=&r.s
        m:=s.space.things.ride
        s.player.pos=m.now[0].at+{0,-70,0}
        s.player.pos.z=24.125
        ride_on(t,s,h,30,button=true)
        for _ in 0..<65 {
            m.count=0
            testing.expect(t,ride(s,h,{upmove=127},16))
        }
        testing.expect(t,m.on && m.report.legs[0].caught && m.report.load>0.5)
        // Keep the machine upright to isolate the ejection from the impact.
        if thrown do m.down=true
        first:=total(m)
        floor,hips:=m.report.feet[0].at.z,m.report.at.z
        peak,rise:=0.0,0.0
        struck,stood:=f32(0),s.player.pos
        // Losing the rider opens the catches. Measure the hop early, before
        // the legs of an unpowered machine can fold up during its fall.
        for i in 0..<120 {
            ride_on(t,s,h,1,button=i==0 && !thrown)
            struck+=move.length(s.space.things.struck.blow)
            if i<30 {
                peak=max(peak,min(m.report.feet[0].at.z,m.report.feet[1].at.z)-floor)
                rise=max(rise,m.report.at.z-hips)
            }
        }
        clear_of_it(t,s)
        log.infof("thrown %v, feet %.3f m, hips %.3f m; blows on the player %.2f m/s, they moved %.1f m",thrown,peak,rise,struck/METRE,move.length(s.player.pos-stood)/METRE)
        testing.expect(t,!m.on && peak>0.05 && rise>0.1)
        testing.expect(t,abs(total(m)-first)<first*1e-9)
        for leg in m.report.legs do testing.expect(t,!leg.caught)
        if thrown {
            ride_on(t,s,h,1,button=true)
            ride_on(t,s,h,240)
        }
        testing.expect(t,m.here && !m.down && m.report.stands && m.report.load==0)
        ride_on(t,s,h,1,button=true)
        testing.expect(t,m.on)
    }
}

@(test)
side_input :: proc(t:^testing.T) {
    r,h:=ride_begin(t)
    defer ride_end(r,h)
    s:=&r.s
    m:=s.space.things.ride
    s.player.pos=m.now[0].at+{0,-70,0}
    s.player.pos.z=24.125
    h.triggers={0.25,0.5}
    testing.expect(t,!ride(s,h,{},0) && m.wish.side=={})
    ride_button(s)
    testing.expect(t,ride(s,h,{},0) && m.wish.side==h.triggers)
    h.buttons[.Sideright].active=true
    testing.expect(t,ride(s,h,{},0) && m.wish.side==[2]f64{0.25,1})
    saved,ok:=copy_ride(m)
    testing.expect(t,ok)
    defer drop_ride(&saved)
    h.triggers={}
    h.buttons[.Sideright].active=false
    testing.expect(t,ride(s,h,{},0) && m.wish.side=={} && saved.wish.side==[2]f64{0.25,1})
}

// Running against it on foot from eight sides: it stays on its legs, and doesn't push back.
@(test)
running_into_the_machine :: proc(t:^testing.T) {
    r,h:=ride_begin(t)
    defer ride_end(r,h)
    s:=&r.s
    m:=s.space.things.ride
    for k in 0..<8 {
        axis:=move.axes(f32(k)*45,0)
        lean:=f64(1)
        met,held:=0,0 // pictures in which they touch it, and in which it is in their way
        for beside in ([5]f32{-24,-12,0,12,24}) {
            foot:=m.report.feet[k%2].at // under its middle there is room to run through
            s.player={pos=move.Vec{f32(foot.x),f32(foot.y),0}*METRE+{0,0,24.125}-axis[0]*150+axis[1]*beside}
            s.yaw=f32(k)*45
            for i in 0..<70 {
                ride_on(t,s,h,1,forward=127)
                lean=min(lean,m.report.up.z)
                if i>25 && move.length(s.player.velocity)<250 do held+=1
                bodies:=&s.space.things.world.bodies
                found:[16]physics.Touching
                for c in found[:min(physics.touching(bodies,s.space.things.player,found[:]),len(found))] {
                    if number,_:=physics.number_of(bodies,c.other);number>=MACHINE && number<MACHINE+walker.BODIES { met+=1; break }
                }
            }
            testing.expectf(t,!m.down,"it falls, from side %v, %v beside",k,beside)
            s.player={pos={600,600,24.125}}
            ride_on(t,s,h,100)
            testing.expect(t,m.report.stands)
        }
        testing.expectf(t,met+held>0,"side %v misses it",k)
        log.infof("side %v: touches it in %v pictures, held up in %v, it leans %.2f degrees",k,met,held,math.to_degrees(math.acos(min(lean,1))))
    }
}

// It walks into a standing player at 2 m/s.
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
    // They may have come down on one of its legs, but not in it: from there they can walk.
    testing.expect(t,!trace(&s.space,s.player.pos,s.player.pos,{-15,-15,-24},{15,15,32}).solid && !in_machine(s.space.things,s.player.pos))
    ride_on(t,s,h,60,forward=127)
    clear_of_it(t,s)
}

// It hops with somebody under it, close to a foot and further off: never into the ground, never faster than a blow may make them.
@(test)
struck_by_a_hop :: proc(t:^testing.T) {
    any,sum:=false,u64(0)
    for off in ([5]move.Vec{{0,0,0},{20,0,0},{-20,0,0},{0,40,0},{60,0,0}}) {
        r,h:=ride_begin(t)
        defer ride_end(r,h)
        s:=&r.s
        o:=s.space.things
        m:=o.ride
        s.player={pos={m.now[0].at.x+off.x,m.now[0].at.y+off.y,24.125}}
        from:=s.player.pos
        got,most,high:=f32(0),f32(0),f32(0)
        hips,rise:=m.now[0].at.z,f32(0)
        for i in 0..<240 {
            m.count=0
            m.wish={load=i<65 ? 1 : 0}
            carry(o,&s.player,collision(&s.space))
            s.player=move.advance(s.player,{ms=16},collision(&s.space))
            testing.expect_value(t,after(o,&s.player,{ms=16}),things.Error.None)
            got+=move.length(o.struck.blow)
            most=max(most,move.length(s.player.velocity))
            high=max(high,s.player.pos.z-from.z)
            rise=max(rise,m.now[0].at.z-hips)
            testing.expect(t,s.player.pos.z>23)
        }
        any|=got>0
        sum=hash.crc64_xz(mem.ptr_to_bytes(&s.player.pos),sum)+hash.crc64_xz(mem.ptr_to_bytes(&m.now))
        log.infof("hop of %.2f m, player %v off: blows %.2f m/s, fastest %.2f m/s, up %.2f m, moved %.2f m, machine down %v",rise/METRE,off,got/METRE,most/METRE,high/METRE,move.length(s.player.pos-from)/METRE,m.down)
        testing.expect(t,most<=MOST_FROM_BLOWS+1 && high<2*METRE)
    }
    testing.expect(t,any)
    log.infof("checksum %x",sum)
}

// Off a machine at rest nothing moves. Off one with loaded legs, or thrown from it, whoever is beside a foot gets the hop.
@(test)
off_and_struck :: proc(t:^testing.T) {
    for load in ([2]int{0,65}) do for thrown in ([2]bool{false,true}) do for beside in ([2]bool{false,true}) {
        if load==0 && (thrown || beside) do continue
        r,h:=ride_begin(t)
        defer ride_end(r,h)
        s:=&r.s
        o:=s.space.things
        m:=o.ride
        s.player.pos=m.now[0].at+{0,-70,0}
        s.player.pos.z=24.125
        ride_on(t,s,h,120,button=true)
        for _ in 0..<load { m.count=0; testing.expect(t,ride(s,h,{upmove=127},16)) }
        testing.expect(t,m.on)
        if thrown do m.down=true
        got,most:=f32(0),f32(0)
        first:= -1
        from:=s.player.pos
        for i in 0..<240 {
            ride_on(t,s,h,1,button=i==0 && !thrown)
            if i==0 {
                testing.expect(t,!m.on && !o.struck.apart && o.player!=0) // in the world again at once
                foot:=m.report.feet[0].at
                if beside do s.player.pos,s.player.velocity=move.Vec{f32(foot.x),f32(foot.y),0}*METRE+{20,0,24.125},{}
                from=s.player.pos
            }
            blow:=move.length(o.struck.blow)
            if blow>0 && first<0 do first=i
            got+=blow
            most=max(most,move.length(s.player.velocity))
            testing.expect(t,s.player.pos.z>23)
        }
        log.infof("off: loaded %v, thrown %v, 0.6 m beside a foot %v: blows %.2f m/s, the first in picture %v, fastest %.2f m/s, moved %.2f m, machine down %v",load>0,thrown,beside,got/METRE,first,most/METRE,move.length(s.player.pos-from)/METRE,m.down)
        if load==0 do testing.expect(t,got==0 && s.player.pos==from && !m.down)
        if beside do testing.expect(t,got>0.3*METRE && most<=MOST_FROM_BLOWS+1)
    }
}

// The view follows the leg's share of the turn, including the time it
// takes to straighten. Looking with the stick stays independent.
@(test)
steer_with_a_foot :: proc(t:^testing.T) {
    r,h:=ride_begin(t)
    defer ride_end(r,h)
    s:=&r.s
    m:=s.space.things.ride
    s.player.pos=m.now[0].at-{64,0,0}
    s.player.pos.z=24.125
    ride_on(t,s,h,1,button=true)
    testing.expect(t,m.on)
    from:=s.yaw
    ride_on(t,s,h,360,forward=76)
    testing.expect_value(t,s.yaw,from)
    testing.expect_value(t,m.machine.assist.turn,0)
    h.triggers={0,1}
    a:=h.angles.y
    ride_on(t,s,h,150,forward=76)
    testing.expect(t,s.yaw-from>25 && abs(h.angles.y-a-(s.yaw-from))<0.01)
    h.triggers={}
    ride_on(t,s,h,150,forward=76)
    bent:=s.yaw
    ride_on(t,s,h,120,forward=76)
    testing.expect(t,m.on && !m.down && abs(s.yaw-bent)<0.01)
    nose:=math.to_degrees(math.atan2(m.machine.gait.heading.y,m.machine.gait.heading.x))
    testing.expectf(t,abs(nose-f64(bent))<1,"view %.3f, heading %.3f",bent,nose)
    ride_on(t,s,h,60,forward=76,turn=-0.25)
    testing.expect(t,abs(s.yaw-bent+15)<0.01)
}

// A fallen machine can put the centre of the chassis below a street brush.
@(test)
buried_ride_eye :: proc(t:^testing.T) {
    r,h:=ride_begin(t)
    defer ride_end(r,h)
    c.get(&h.console,"cg_rideRange","6.5",0)
    s:=&r.s
    m:=s.space.things.ride
    m.on=true
    s.player.pos.z= -7
    m.seat=s.player.pos
    for pitch in ([3]f32{0,-30,30}) {
        eye:=ride_eye(s,h,move.axes(0,pitch))
        testing.expectf(t,eye.z>=5,"camera below the street at %v",eye)
    }
}

@(test)
ride_uses_machine_part_or_crate :: proc(t:^testing.T) {
    trial,h:=ride_begin(t)
    defer ride_end(trial,h)
    s:=&trial.s
    Seen :: struct { expected:api.Handle, count:int, wrong:bool }
    seen:Seen
    calls:=api.Calls{data=&seen,add_entity=proc(data:rawptr,e:^api.Entity)->core.Kind {
        log:=cast(^Seen)data
        log.count+=1
        if e.model!=log.expected do log.wrong=true
        return .None
    }}
    for pair in ([4][2]api.Handle{{7,2},{7,0},{0,2},{0,0}}) {
        s.valley.look.machine_part,s.valley.look.models[0]=pair[0],pair[1]
        seen={expected=pair[0]!=0 ? pair[0] : pair[1]}
        testing.expect_value(t,draw_ride(s,&calls,false),core.Kind.None)
        testing.expect(t,!seen.wrong && (seen.count>0)==(seen.expected!=0))
    }
}

@(test)
call_each_ride :: proc(t:^testing.T) {
    trial,h:=ride_begin(t)
    defer ride_end(trial,h)
    s:=&trial.s
    r:=s.space.things.ride
    w:=&s.space.things.world.bodies
    testing.expect(t,!call_button(s,"unknown") && !r.called)
    for kind in ([4]Ride_Kind{.Loader,.Finch,.Mule,.Hare}) {
        testing.expect(t,call_button(s,"next"))
        ride_on(t,s,h,90)
        testing.expectf(t,r.here && r.kind==kind && !r.down && !r.on,"wanted %v got %v, down %v",kind,r.kind,r.down)
        _,found:=physics.find(w,MACHINE+walker.BODIES)
        testing.expect(t,found==(kind==.Loader))
        if kind==.Loader {
            home:=s.player
            s.player.pos.x+=FAR_OFF*1.3
            ride_on(t,s,h,2)
            _,still:=physics.find(w,MACHINE+walker.BODIES)
            testing.expect(t,!still && !r.here && r.kept!=nil)
            s.player=home
            ride_on(t,s,h,10)
            _,back:=physics.find(w,MACHINE+walker.BODIES)
            testing.expect(t,back && r.here && r.kept==nil)
            testing.expect_value(t,save_moment(s),"")
        }
    }
    why,kind:=go_back(s,&trial.errors)
    testing.expect(t,why=="" && kind==.None)
    r=s.space.things.ride
    ride_on(t,s,h,5)
    _,restored:=physics.find(w,MACHINE+walker.BODIES)
    testing.expect(t,r.kind==.Loader && restored && r.report.flow.mass==200)
}

@(test)
rides_loader :: proc(t:^testing.T) {
    trial,h:=ride_begin(t)
    defer ride_end(trial,h)
    s:=&trial.s
    testing.expect(t,call_button(s,"loader"))
    ride_on(t,s,h,70)
    ride_on(t,s,h,2,button=true)
    r:=s.space.things.ride
    testing.expect(t,r.on && !call_button(s,"next"))
    z:=r.report.at.z
    ride_on(t,s,h,170,up=127)
    testing.expectf(t,r.on && z-r.report.at.z>0.3,"crouched %.3f",z-r.report.at.z)
    ride_on(t,s,h,150)
    testing.expectf(t,r.on && abs(r.report.at.z-z)<0.04 && !r.tucked,"extended %.3f, tucked %v",r.report.at.z,r.tucked)
    start:=r.report.at
    ride_on(t,s,h,160,forward=127)
    ride_on(t,s,h,35,forward=127,up=-127)
    testing.expect(t,r.on && r.report.flow.mass==200 && r.report.flow.height>0.04)
    testing.expect_value(t,save_moment(s),"")
    ends:[2]u64
    for &sum,i in ends {
        if i==1 {
            why,kind:=go_back(s,&trial.errors)
            testing.expect(t,why=="" && kind==.None)
            r=s.space.things.ride
        }
        ride_on(t,s,h,160,forward=127,up=-127)
        testing.expectf(t,r.on && !r.down && r.report.at.x-start.x>1 && r.report.flow.height>0.35,
            "on %v down %v, moved %v, raised %.3f",r.on,r.down,r.report.at-start,r.report.flow.height)
        sum=hash.crc64_xz(mem.ptr_to_bytes(&r.oil))+hash.crc64_xz(mem.ptr_to_bytes(&r.now))
        ride_on(t,s,h,220)
        testing.expect(t,r.on && r.report.flow.height<0.01)
        ride_on(t,s,h,1,button=true)
        testing.expect(t,!r.on)
    }
    testing.expect_value(t,ends[0],ends[1])
}

@(test)
rides_finch :: proc(t:^testing.T) {
    trial,h:=ride_begin(t)
    defer ride_end(trial,h)
    s:=&trial.s
    testing.expect(t,call_button(s,"finch"))
    ride_on(t,s,h,120)
    ride_on(t,s,h,1,button=true)
    r:=s.space.things.ride
    z:=r.report.at.z
    floor:=r.report.feet[0].at.z
    ride_on(t,s,h,95,up=127)
    testing.expectf(t,r.on && z-r.report.at.z>0.24,"crouched %.3f on %v",z-r.report.at.z,r.on)
    high:=0.0
    for _ in 0..<190 {
        ride_on(t,s,h,1)
        high=max(high,min(r.report.feet[0].at.z,r.report.feet[1].at.z)-floor)
    }
    testing.expectf(t,r.on && high>0.2 && r.report.stands,"leap %.3f on %v",high,r.on)
    h.triggers[0]=1
    ride_on(t,s,h,90)
    testing.expect(t,r.machine.placed.up[0])
    ride_on(t,s,h,70,turn=1)
    ride_on(t,s,h,90)
    h.triggers[0]=0
    ride_on(t,s,h,160)
    yaw:=math.to_degrees(math.atan2(r.report.ahead.y,r.report.ahead.x))
    testing.expectf(t,r.on && r.report.stands && abs(yaw-70)<12,"on %v stands %v turned %.1f",r.on,r.report.stands,yaw)
}

@(test)
recall_refills :: proc(t:^testing.T) {
    trial,h:=ride_begin(t)
    defer ride_end(trial,h)
    s:=&trial.s
    for name in ([]string{"mule","hare","finch","loader"}) {
        testing.expect(t,call_button(s,name))
        ride(s,h,{},16)
        r:=s.space.things.ride
        m:=ride_machine(r)
        m.shaft.fuel=0
        m.power.battery=0
        if r.kind==.Loader do r.oil.oil.shaft=0
        // Recall on foot and check before the next step can use any energy.
        testing.expect(t,call_button(s))
        ride(s,h,{},16)
        m=ride_machine(r)
        testing.expect(t,r.here && r.refused==0)
        testing.expect(t,m.power.battery==r.design.power.battery)
        if r.kind==.Mule do testing.expect(t,m.shaft.fuel==r.design.shaft.fuel && m.shaft.fuel>0)
        if r.kind==.Loader do testing.expect(t,r.oil.oil.shaft==r.hydraulics.energy)
    }
}

@(test)
rides_mule :: proc(t:^testing.T) {
    trial,h:=ride_begin(t)
    defer ride_end(trial,h)
    s:=&trial.s
    testing.expect(t,call_button(s,"mule"))
    ride_on(t,s,h,100)
    ride_on(t,s,h,1,button=true)
    r:=s.space.things.ride
    testing.expect(t,r.on && r.kind==.Mule)
    start:=r.report.at
    ride_on(t,s,h,300,forward=127)
    testing.expectf(t,r.on && !r.down && r.report.at.x-start.x>1,"on %v down %v, moved %v",r.on,r.down,r.report.at-start)
    ride_on(t,s,h,240)
    testing.expect(t,r.on && !r.down)
    ride_on(t,s,h,1,button=true)
    testing.expect(t,!r.on)
}

@(test)
shift_while_walking :: proc(t:^testing.T) {
    trial,h:=ride_begin(t)
    defer ride_end(trial,h)
    s:=&trial.s
    testing.expect(t,call_button(s,"mule"))
    ride_on(t,s,h,100)
    ride_on(t,s,h,1,button=true)
    r:=s.space.things.ride
    ride_on(t,s,h,180,forward=76)
    testing.expect(t,r.on && r.machine.shaft.gear==1)
    for _ in 0..<r.design.shaft.usable {
        old:=r.machine.shaft.gear
        shift_button(s)
        testing.expect(t,r.machine.shaft.gear==old && r.machine.order.gear!=old)
        ride_on(t,s,h,120,forward=76)
        testing.expect(t,r.on && !r.down && r.machine.shaft.gear==r.machine.order.gear)
    }
    testing.expect(t,r.machine.shaft.gear==1)
}

@(test)
loader_balances_on_a_grade :: proc(t:^testing.T) {
    for grade in ([2]f32{-5,5}) {
        world:things.World
        w:=&world.bodies
        testing.expect_value(t,physics.init(w,{gravity={0,0,-9.8*METRE},metre=METRE}),physics.Error.None)
        defer physics.destroy(w)
        turn:=linalg.quaternion_angle_axis_f32(-math.to_radians(grade),{0,1,0})
        floor:=[1]physics.Shape{{solid=physics.Box{{4096,4096,METRE}},friction=0.8,
            place={at=linalg.quaternion_mul_vector3(turn,[3]f32{0,0,-METRE}),turn=turn}}}
        _,err:=physics.create(w,{number=1<<32,kind=.Fixed,place=physics.HERE,shapes=floor[:]})
        testing.expect_value(t,err,physics.Error.None)
        r:=Ride{here=true,kind=.Loader,hydraulics=walker.loader(true)}
        r.design=r.hydraulics.frame
        height:=walker.height_over_ground(&r.design,r.design.stands-r.design.ankle)
        place:=physics.Place{at={0,0,f32(height)*METRE},turn=1}
        testing.expect_value(t,walker.build_loader(&r.oil,w,&r.hydraulics,MACHINE,place,METRE),physics.Error.None)
        o:=Things{world=&world,ride=&r}
        // Wait unattended, then lift and lower the pallet without moving the stick.
        for second in 0..<10 {
            r.on=second>=5
            r.lift=r.hydraulics.stroke if second>=5 && second<8 else 0
            for _ in 0..<things.STEPS_A_SECOND {
                r.count=0
                ride_before(&o)
                testing.expect_value(t,physics.step(w,1.0/things.STEPS_A_SECOND),physics.Error.None)
                ride_after(&o)
                if r.down do break
            }
            testing.expectf(t,!r.down,"grade %v, fell in second %v",grade,second+1)
            if r.down do break
            if second==7 || second==9 do testing.expectf(t,abs(r.report.flow.height-r.lift)<0.01,"grade %v, lift %.3f, wanted %.3f",grade,r.report.flow.height,r.lift)
        }
    }
}
