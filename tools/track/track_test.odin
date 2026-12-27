// SPDX-License-Identifier: GPL-2.0-or-later
package main

import "core:math/linalg"
import "core:testing"

@(test)
a_point_of_the_way_is_on_it :: proc(t:^testing.T) {
    for c in ([]Course{{},{radius=40,run_up=10},{radius=150,run_up=150}}) do for along:=0.0;along<c.run_up+3.5*c.radius;along+=7 {
        q:=point_on(c,along)
        left,on:=where_on(c,q)
        testing.expectf(t,abs(left)<1e-9 && abs(on-along)<1e-9,"%v at %.1f: %.3f beside, %.3f along",c,along,left,on)
        // A metre to the left of it, by the direction of the way.
        way:=linalg.normalize(point_on(c,along+1e-4)-q)
        left,_=where_on(c,q+[2]f64{-way.y,way.x})
        testing.expectf(t,abs(left-1)<1e-3,"%v at %.1f: %.3f",c,along,left)
    }
}

@(test)
hare_is_counted :: proc(t:^testing.T) {
    how:=How{machine="hare",target=1.5,stick=1,grip=0.8,hz=60,sub=4}
    one,two:=run(how,1),run(how,1)
    testing.expect(t,one==two)
    testing.expectf(t,one.end==.Held && one.reached>1 && one.reached<15 && one.stop>0.2 && one.stop<10,"%v",one)
    testing.expect(t,one.pace>=1.4 && one.top>=one.pace && one.watts>500 && one.load>3000 && one.beside<1)
}

@(test)
a_bend_counts_from_where_it_begins :: proc(t:^testing.T) {
    how:=How{machine="hare",course={radius=15,run_up=10},target=0.5,stick=0.6,grip=0.8,hz=60,sub=4}
    r:=run(how,0)
    testing.expectf(t,r.bent && r.end==.Held && r.metres>10 && abs(r.held*r.pace-47)<5 && r.beside<2,"%v",r)
    // Too tight for its pull to the side at that speed.
    how.course.radius=3
    r=run(how,0)
    testing.expectf(t,r.end==.Wide,"%v",r)
    // One that is too slow for the way to it says so.
    how.course.radius,how.course.run_up=15,150
    r=run(how,0)
    testing.expectf(t,!r.bent && r.end==.Slow && r.top==0,"%v",r)
}
