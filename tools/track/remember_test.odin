// SPDX-License-Identifier: GPL-2.0-or-later
package main

import "core:testing"
import "../../src/bodies"
import "../../src/memory"

// What practice on slippery ground found for the human (track practice ground=7 grip=0.05 aim=grip, 30 rounds).
@(private="file")
CAREFUL :: bodies.Habits{stays={1.629,0.7},swings={1.3125,0.8925},keeps=0.525,gathers=0.3675,rolls=0.8,straight=0.985,rises=0.55,clears=0.06}

@(test)
a_slip_is_remembered_and_met_with_care :: proc(t:^testing.T) {
    HUMAN :: #load("../../assets/bodies/human.json5")
    HERE :: memory.Key{1,1,0,0,0,0}
    dt:=1.0/240
    mind:=new(memory.Mind)
    defer free(mind)
    // On dry ground there is nothing to remember.
    dry:=cross("human",1.4,dt,0,DRY,false,0,nil,HUMAN)
    testing.expectf(t,dry.end==.Through && !dry.slipped,"dry: %v, %.3f",dry.end,dry.skid)
    // Nobody told it the stretch is slippery: it slips, and that is one event.
    testing.expect_value(t,memory.weigh(memory.believe(mind,HERE,1),10,5),memory.Verdict.No_Evidence)
    first:=cross("human",1.4,dt,0,0.05,false,0,nil,HUMAN)
    testing.expectf(t,first.slipped && first.skid>5*dry.skid,"slippery: %.3f, dry %.3f",first.skid,dry.skid)
    memory.learn(mind,HERE,1,1,first.slipped)
    // Next time it is warned and steps with care; a fresh one walks as always and slips as before.
    testing.expect_value(t,memory.weigh(memory.believe(mind,HERE,2),10,5),memory.Verdict.Warn)
    careful,fresh:=cross("human",1.4,dt,1,0.05,true,0,CAREFUL,HUMAN),cross("human",1.4,dt,1,0.05,false,0,nil,HUMAN)
    testing.expectf(t,careful.end==.Through && careful.skid<0.7*fresh.skid,"careful %.3f, fresh %.3f",careful.skid,fresh.skid)
    testing.expectf(t,careful.metres/careful.seconds>0.9*fresh.metres/fresh.seconds,"careful is much slower")
    other:=new(memory.Mind)
    defer free(other)
    testing.expect_value(t,memory.weigh(memory.believe(other,HERE,2),10,5),memory.Verdict.No_Evidence)
}
