// SPDX-License-Identifier: GPL-2.0-or-later
package own

import "core:testing"
import "../core"
import "../render/api"
import w "../world"
import "move"

@(test)
starts_by_name :: proc(t:^testing.T) {
    world:=w.World{entities=`{ "classname" "worldspawn" }
{ "classname" "info_player_start" "origin" "1 2 3" "angle" "10" }
{ "classname" "light" "targetname" "north" "origin" "9 9 9" }
{ "classname" "info_player_start" "targetname" "north" "origin" "4 5 6" "angle" "20" }
{ "classname" "info_player_start" "targetname" "south" "origin" "7 8 9" "angle" "30" }`}
    calls:api.Calls
    errors:=new(core.Errors,context.temp_allocator)
    for one in ([]struct { wanted:string, at:move.Vec, yaw:f32, missing:bool }{
        {"",{1,2,3},10,false},{"north",{4,5,6},20,false},{"South",{7,8,9},30,false},{"west",{1,2,3},10,true}}) {
        s:=new(Session,context.temp_allocator)
        testing.expect_value(t,start(s,&world,&calls,errors,one.wanted),core.Kind.None)
        testing.expectf(t,s.player.pos==one.at && s.yaw==one.yaw && s.no_such_start==one.missing,"%s: %v %v %v",one.wanted,s.player.pos,s.yaw,s.no_such_start)
    }
}
