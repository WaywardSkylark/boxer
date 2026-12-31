// SPDX-License-Identifier: GPL-2.0-or-later
package main

import "core:testing"
import "../../src/bodies"

@(test)
habits_stay_within_sense :: proc(t:^testing.T) {
    h:=WAYS
    for i in 0..<WAY_COUNT {
        usual:=habit(&h,i)^
        testing.expect_value(t,within(i,usual),usual) // what everybody starts with is allowed
        testing.expect(t,within(i,100*usual)<=2*usual && within(i,0)>=0.5*usual)
    }
    testing.expect(t,within(7,2)<1) // no leg more than straight
}

@(test)
practice_keeps_only_what_is_better :: proc(t:^testing.T) {
    kinds:=[]Section{.Level,.Wet}
    ride :: proc(seconds,joules:f64,end:=type_of(Tried{}.end).Through,extra:=0.0)->Outcome {
        return {tried={end=end,metres=100,seconds=seconds,joules=joules},work=joules,extra=extra}
    }
    kept:=Batch{kinds=kinds,starts=1,rides={ride(100,50000),ride(100,50000)}}
    try :: proc(kept:^Batch,rides:[]Outcome)->(bool,string) {
        b:=kept^
        b.rides=rides
        return better(kept,&b,0.01)
    }
    yes,why:=try(&kept,{ride(95,50000),ride(95,50000)})
    testing.expectf(t,yes,"faster for the same energy is better: %s",why)
    yes,_=try(&kept,{ride(100,47000),ride(100,47000)})
    testing.expect(t,yes) // as fast for less
    yes,_=try(&kept,{ride(100,49900),ride(100,49900)})
    testing.expect(t,!yes) // within the margin
    yes,why=try(&kept,{ride(50,20000),ride(50,20000,.Fell)})
    testing.expectf(t,!yes && why=="falls more on wet","a fall is never paid for by speed: %s",why)
    yes,_=try(&kept,{ride(80,30000,extra=4000),ride(80,30000)})
    testing.expect(t,!yes) // energy from nowhere is a fault, not a talent
    fell:=Batch{kinds=kinds,starts=1,rides={ride(100,50000),ride(100,50000,.Fell)}}
    yes,_=try(&fell,{ride(100,50000),ride(100,50000)})
    testing.expect(t,yes) // as fast and as dear, but it stays up
    yes,_=try(&fell,{ride(100,80000),ride(100,80000)})
    testing.expect(t,!yes) // staying up at any price is not
    // Two speeds at once: cheaper at one does not pay for a fall at the other, and worth is their mean.
    speeds_now={1,2}
    defer speeds_now=nil
    two:=Batch{kinds=kinds,starts=1,rides={ride(100,50000),ride(100,50000),ride(50,50000),ride(50,50000)}}
    yes,why=try(&two,{ride(100,30000),ride(100,30000),ride(50,50000),ride(50,50000,.Fell)})
    testing.expectf(t,!yes && why=="falls more on wet at 2.0 m/s","%s",why)
    yes,_=try(&two,{ride(100,48000),ride(100,48000),ride(50,50000),ride(50,50000)})
    testing.expect(t,yes) // 4 % cheaper at one speed is 2 % in the mean
    fell.aim=.Through
    yes,_=try(&fell,{ride(100,80000),ride(100,80000)})
    testing.expect(t,yes) // unless staying up is what it practises
    yes,_=try(&fell,{ride(90,50000),ride(90,50000,.Fell)})
    testing.expect(t,!yes) // then speed alone is nothing
}

@(test)
practised_habits_come_back_from_the_file :: proc(t:^testing.T) {
    h:=WAYS
    h.stays[0],h.clears,h.balance.minds=2.1,0.05,0.2
    text,ok:=with_habits(#load("../../assets/bodies/human.json5",string),h)
    testing.expect(t,ok)
    again,_:=with_habits(text,h) // a second time replaces, it doesn't add
    testing.expect_value(t,again,text)
    b:bodies.Body
    problem:=bodies.read(&b,transmute([]u8)text)
    defer bodies.destroy(&b)
    testing.expect_value(t,problem.text,"")
    testing.expect_value(t,b.plan.habits.stays[0],2.1)
    testing.expect_value(t,b.plan.habits.clears,0.05)
    testing.expect_value(t,b.plan.balance.minds,0.2)
    testing.expect_value(t,b.plan.balance.late,bodies.NATURE.late)
    testing.expect_value(t,b.plan.habits.rolls,bodies.HABITS.rolls) // what the line leaves as it was
}

@(test)
the_second_before_the_last_is_remembered :: proc(t:^testing.T) {
    k:=new(Plan_Ride)
    defer free(k)
    dt:=1.0/240
    // Five seconds: nothing missed, but a tenth in the second before the last, and all of it in the last (it is falling by then).
    for n in 0..<5*240 {
        part:f64=0.1 if n>=3*240 && n<4*240 else 1 if n>=4*240 else 0
        k.lately[k.steps%len(k.lately)]=f32(part*dt)
        k.steps+=1
    }
    testing.expect(t,abs(missed_before(k,dt)-0.1)<1e-4)
    k.steps=100
    testing.expect_value(t,missed_before(k,dt),0) // too young to say
}
