// SPDX-License-Identifier: GPL-2.0-or-later
package main

import "core:fmt"
import "core:os"
import "core:strconv"
import "core:strings"
import "../../src/bodies"
import "../../src/lib/physics"
import "../../src/memory"

// A body, a slippery stretch and a memory, together. Nobody tells the body the stretch is slippery: it walks as on dry ground. What
// its feet asked of the ground and did not get is its slip. After the stretch that is one event for its memory; at the next approach
// the memory is asked, and when it warns the body takes the stretch slower. A body with no memory of the place does not.

SLIPPED :: 0.05 // seconds of its own weight in ten metres that the ground did not hold: more is a slip

Crossing :: struct {
    using tried:Tried,
    skid:f64, // seconds of its weight for every ten metres of the stretch
    slipped:bool,
}

// One approach and the stretch. Warned, it takes the stretch no faster than `slow` (0: as asked) and with its careful habits.
cross :: proc(file:string,target,dt:f64,start:int,grip:f64,warned:bool,slow:f64,careful:Maybe(bodies.Habits),text:[]byte=nil)->(c:Crossing) {
    w:physics.World
    check(physics.init(&w,{gravity={0,0,-9.8*M},metre=M,sub_steps=4})==.None,"world")
    defer physics.destroy(&w)
    line,from,to:=lay(&w,.Wet,target,start)
    k:=new(Plan_Ride)
    defer { bodies.destroy(&k.b); free(k) }
    k.text=text
    body:=ready_plan(k,&w,file,.Wet,from,to,target,start,dt)
    k.slippery,k.believes=grip,DRY
    k.warned,k.slow,k.careful=warned,slow,careful
    k.early=target*target/(2*0.45*bodies.GRAVITY)+2 // in time
    c.tried=judge(&body,&w,.Wet,line,from,to,1,dt)
    c.skid=k.skid/(k.m.mass*bodies.GRAVITY)*10/max(c.metres,1)
    c.slipped=c.skid>SLIPPED || c.end!=.Through
    return
}

REMEMBER_USAGE :: "usage: track remember FILE.json5 [careful=FILE.json5] [target=1.4] [grip=0.05] [slow=1] [hz=240] [times=4]"

run_remember :: proc(args:[]string) {
    check(len(args)>0 && strings.has_suffix(args[0],".json5"),REMEMBER_USAGE)
    target,hz,grip,slow:=1.4,240.0,0.05,1.0
    careful:Maybe(bodies.Habits)
    times:=4
    for s in args[1:] {
        key,_,value:=strings.partition(s,"=")
        n,ok:=strconv.parse_f64(value)
        switch key {
        case "target": check(ok && n>0 && n<=80,REMEMBER_USAGE); target=n
        case "hz": check(ok && n>=20 && n<=960,REMEMBER_USAGE); hz=n
        case "grip": check(ok && n>0 && n<=2,REMEMBER_USAGE); grip=n
        case "slow": check(ok && n>0 && n<=1,REMEMBER_USAGE); slow=n
        case "careful":
            // The habits of a body practised on such ground: the careful walk.
            b:bodies.Body
            text,err:=os.read_entire_file(value,context.temp_allocator)
            check(err==nil,"can't read",value)
            problem:=bodies.read(&b,text)
            check(problem.text=="",value,problem.text)
            careful=b.plan.habits
            bodies.destroy(&b)
        case "times": check(ok && n>=1 && n<=32,REMEMBER_USAGE); times=int(n)
        case: check(false,REMEMBER_USAGE)
        }
    }
    LOSS,OTHER :: 10,5 // a fall against some seconds lost
    HERE :: memory.Key{1,1,0,0,0,0} // this body, this stretch
    mind:=new(memory.Mind)
    defer free(mind)
    buffer:[512]u8
    say :: proc(c:Crossing)->string {
        how:="got through"
        #partial switch c.end {
        case .Fell: how=fmt.tprintf("fell after %.0f m",c.at)
        case .Wide: how=fmt.tprintf("left the way after %.0f m",c.at)
        case .Stuck: how="got stuck"
        case .Before: how="fell before it"
        }
        return fmt.tprintf("%s, %.2f m/s, in ten metres the ground did not hold %.2f s of its weight: %s",how,c.metres/max(c.seconds,1e-9),c.skid,"a slip" if c.slipped else "clean")
    }
    fmt.printf("%s, asked for %.2f m/s, over a slippery stretch (grip %.2f) that nobody told it about\n",args[0],target,grip)
    for n in 1..=times {
        b:=memory.believe(mind,HERE,u64(n))
        warned:=memory.weigh(b,LOSS,OTHER)==.Warn
        fmt.printf("\napproach %d. %s\n",n,memory.explain(buffer[:],b,"the stretch",LOSS,OTHER))
        c:=cross(args[0],target,1/hz,n-1,grip,warned,slow*target if slow<1 else 0,careful)
        fmt.printf("  the one that remembers, %s: %s\n","careful" if warned else "as always",say(c))
        memory.learn(mind,HERE,u64(n),u64(n),c.slipped)
        fresh:=cross(args[0],target,1/hz,n-1,grip,false,0,nil)
        fmt.printf("  a fresh one, as always: %s\n",say(fresh))
        free_all(context.temp_allocator)
    }
}
