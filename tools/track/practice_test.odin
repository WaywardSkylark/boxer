// SPDX-License-Identifier: GPL-2.0-or-later
package main

import "core:testing"
import "../../src/bodies"

@(test)
habits_stay_within_sense :: proc(t:^testing.T) {
    h:=bodies.HABITS
    for i in 0..<HABIT_COUNT {
        usual:=habit(&h,i)^
        testing.expect_value(t,within(i,usual),usual) // what everybody starts with is allowed
        testing.expect(t,within(i,100*usual)<=1.5*usual && within(i,0)>=0.6*usual)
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
}

@(test)
practised_habits_come_back_from_the_file :: proc(t:^testing.T) {
    h:=bodies.HABITS
    h.stays[0],h.clears=2.1,0.05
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
    testing.expect_value(t,b.plan.habits.rolls,bodies.HABITS.rolls) // what the line leaves as it was
}
