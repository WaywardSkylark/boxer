// SPDX-License-Identifier: GPL-2.0-or-later
package main

import "core:math"
import "core:math/linalg"
import "core:testing"

// The list is whole, and each kind comes with all three manners.
@(test)
places_kept :: proc(t:^testing.T) {
    places:=read_places(#load("places.txt",string))
    defer delete(places)
    count:[Kind][Manner]int
    for p in places { count[p.kind][p.manner]+=1; testing.expect(t,abs(linalg.length(p.ahead)-1)<0.01) }
    for of,kind in count do testing.expectf(t,of=={.Stops=9,.Bends=8,.Walks=8},"%v: %v",kind,of)
}

@(test)
bends_in_quarter_circles :: proc(t:^testing.T) {
    points:=points_of({kind=.Meadow,manner=.Bends,from={5,7},ahead={1,0},left=true})
    // 6 m on, then to the left, 10 m on and 10 m aside, looking up; then to the right.
    testing.expect(t,points[0]=={5,7} && linalg.length(points[24]-{11,7})<1e-9)
    testing.expectf(t,linalg.length(points[24+63]-{21,17})<0.3,"%v",points[24+63])
    testing.expectf(t,linalg.length(points[24+126]-{31,27})<0.6,"%v",points[24+126])
    for i in 1..<len(points) do testing.expect(t,abs(linalg.length(points[i]-points[i-1])-SPACING)<1e-9)
}

@(test)
edge_or_slope :: proc(t:^testing.T) {
    s:=math.sqrt(f64(0.5))
    testing.expect(t,edge_between({1,{0,0,1}},{1.1,{0,0,1}},0.25)>0.09)
    testing.expect(t,edge_between({1,{0,0,1}},{0.9,{0,0,1}},0.25)< -0.09)
    testing.expect(t,edge_between({1,{s,0,s}},{1.2,{s,0,s}},0.25)==0)
}
