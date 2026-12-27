// SPDX-License-Identifier: GPL-2.0-or-later
package own

import "core:math/linalg"
import "../lib/physics"
import "../things"
import "move"

// What hits the player moves them. In the physics world they are a free body of their weight, set on the walk's path with the
// walk's speed before each step. What contacts have changed in that speed after it is the blow: the walk gets it, and the other
// side has got the same momentum. Only the turn a blow gives is lost, because the walk stays upright.
Struck :: struct {
    at:move.Vec, // how far along the walk's path the body is
    hit:bool, // in this picture: from then on the body goes on by itself until the walk follows
    shift:move.Vec, // how far from the walk's place that has brought it
    lately:move.Vec, // the same, dying away in a sixth of a second: being shoved costs the footing too
    blow:move.Vec, // the speed they gave, for whoever wants to show or hear it
    apart:bool, // they have just left something they were on, and aren't in the physics world until they are clear of it
}

PLAYER_MASS :: 75 // kg
PLAYER_HALF :: move.Vec{14,14,28} // a little slimmer than the player, and as high: touching is the walk's affair. What lies on their head presses this onto the ground
PLAYER_RAISED :: move.Vec{0,0,4} // its middle above the player's place
PLAYER_BOUNCE :: 0.2 // what hits them leaves them again, or a leg would shove them along
MOST_FROM_BLOWS :: 8*things.METRE // units a second: no blow makes the player faster than this
AT_REST :: 6 // units a second. What moves less than this gives no blow, or the player would tremble beside it
INSIDE :: 0.5 // units: deeper than resting things ever touch
LOOSE_FROM :: things.METRE // from a blow of this speed on they lose their footing
LOOSE_PER_SPEED :: 4 // milliseconds without footing for each unit a second
LOOSE_AT_MOST :: 600

// How long the player slides after a change of speed.
loose_for :: proc(speed:f32)->int { return speed<LOOSE_FROM ? 0 : int(min(speed*LOOSE_PER_SPEED,LOOSE_AT_MOST)) }

@(private)
make_player :: proc(o:^Things,s:^move.State)->things.Error {
    half:=PLAYER_HALF
    shapes:=[1]physics.Shape{{solid=physics.Box{half},place={at=PLAYER_RAISED,turn=1},density=PLAYER_MASS/(8*half.x*half.y*half.z),friction=0.2,bounce=PLAYER_BOUNCE}}
    oops:physics.Error
    o.player,oops=physics.create(&o.world.bodies,{number=PLAYER,kind=.Free,place={at=s.pos,turn=1},shapes=shapes[:]})
    o.struck.at,o.struck.hit,o.struck.shift=s.pos,false,{}
    return oops==.None ? .None : .Out_Of_Memory
}

// Before the walk: to where the blows have moved the body, as far as there is room.
@(private)
follow_blow :: proc(o:^Things,s:^move.State,space:move.Space) {
    way:=o.struck.shift
    o.struck.hit,o.struck.shift=false,{}
    if way=={} || o.player==0 do return
    t:=space.trace(space.data,s.pos,s.pos+way,{-15,-15,-24},{15,15,top(s)})
    if t.solid do return
    o.struck.at+=t.end-s.pos
    s.pos=t.end
}

// Before step i of so many. A gentle player gives no more momentum by walking than that, 0 is no limit.
@(private)
player_before :: proc(o:^Things,s:^move.State,i,steps:int,gentle:f32) {
    k:=&o.struck
    if o.player==0 || k.hit do return
    bodies:=&o.world.bodies
    way:=s.pos-k.at
    // Faster than 45 metres a second is no walk but a jump to another place, and must not sweep things along.
    if move.length(way)>0.75*things.METRE*f32(steps-i) do k.at,way=s.pos,0
    speed:=way/(f32(steps-i)*things.STEP)
    physics.set_place(bodies,o.player,{k.at,1})
    k.at+=speed*things.STEP
    if gentle>0 && s.grounded && s.knocked==0 do if fast:=move.length(speed);fast*PLAYER_MASS>gentle do speed*=gentle/(fast*PLAYER_MASS)
    physics.set_motion(bodies,o.player,speed,0)
}

// After the step: whether something that moves has changed the body's speed, and then the walk's.
@(private)
player_after :: proc(o:^Things,s:^move.State,before:move.Vec) {
    if o.player==0 do return
    bodies:=&o.world.bodies
    o.struck.lately*=0.9
    speed,_,_:=physics.motion_of(bodies,o.player)
    blow:=speed-before
    if move.length(blow)<0.5 do return
    found:[16]physics.Touching
    moving,inside:=false,false
    for c in found[:min(physics.touching(bodies,o.player,found[:]),len(found))] {
        if c.other==o.under || c.triangle>=0 do continue // that one carries them, and the ground is the walk's affair
        inside|=c.gap< -INSIDE
        fast,_:=physics.speed_at(bodies,c.other,c.at)
        if move.length(fast)>AT_REST { moving=true; break }
    }
    // Something at rest that they are in gives no speed, but they go where it presses them: out.
    if !moving { o.struck.hit|=inside; return }
    if s.grounded && blow.z<0 do blow.z=0 // the ground takes it
    was:=move.length(s.velocity)
    s.velocity+=blow
    if now,most:=move.length(s.velocity),max(was,MOST_FROM_BLOWS);now>most do s.velocity*=most/now
    o.struck.blow+=blow
    o.struck.lately+=blow
    s.knocked=max(s.knocked,loose_for(move.length(o.struck.lately)))
    place,_:=physics.place_of(bodies,o.player)
    o.struck.hit=true
    // Upright again.
    physics.set_place(bodies,o.player,{place.at,1})
    physics.set_motion(bodies,o.player,speed,0)
}

// After the last step of a picture.
@(private)
player_done :: proc(o:^Things,s:^move.State) {
    if !o.struck.hit || o.player==0 do return
    place,_:=physics.place_of(&o.world.bodies,o.player)
    o.struck.at,o.struck.shift=s.pos,place.at-s.pos
}

// The speed of a point that is so far from the middle of a body, in its own axes.
@(private)
speed_on :: proc(o:^Things,body:physics.Handle,at:move.Vec)->(point,speed:move.Vec) {
    place,_:=physics.place_of(&o.world.bodies,body)
    point=place.at+linalg.quaternion128_mul_vector3(place.turn,at)
    speed,_=physics.speed_at(&o.world.bodies,body,point)
    return
}
