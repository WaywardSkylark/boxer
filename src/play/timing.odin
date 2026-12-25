// SPDX-License-Identifier: GPL-2.0-or-later
package play

import "core:fmt"
import "core:slice"
import "core:time"
import "../core"
import "../vm"
import sh "../shell"

// Diagnostic builds only. Keep console output and sorting out of the sample.
FRAME_RECORD :: #config(FRAME_RECORD, 0)
when FRAME_RECORD > 0 {
    Stage :: enum {Interval, Events, Server, Cgame, Draw, Wait, Other}
    Sample :: [Stage]time.Duration
    frame_record: struct {
        start,mark:time.Tick,
        current:Sample,
        samples:[FRAME_RECORD]Sample,
        warmup,count:int,
    }

    mark :: proc(stage:Stage) {
        frame_record.current[stage]+=time.tick_lap_time(&frame_record.mark)
    }

    finish_sample :: proc(p:^Program) {
        r:=&frame_record
        mark(.Other)
        r.current[.Interval]=time.tick_diff(r.start,r.mark)
        r.start=r.mark
        defer r.current={}
        if p.client.state!=.Active {
            r.warmup=0
            return
        }
        if r.warmup<120 {
            r.warmup+=1
            return
        }
        when PROFILE_CGAME {
            profiles[r.count]=current_profile
            current_profile={}
        }
        r.samples[r.count]=r.current
        r.count+=1
        if r.count<len(r.samples) do return
        fmt.println("FRAME us interval events server cgame draw wait other")
        for row in r.samples {
            fmt.print("FRAME")
            for value in row do fmt.printf(" %d",i64(value/time.Microsecond))
            fmt.println()
        }
        fmt.println("STATS us median p95 p99 worst over_1.5x_median")
        values:=make([]time.Duration,r.count)
        defer delete(values)
        for stage in Stage {
            for row,i in r.samples do values[i]=row[stage]
            slice.sort(values)
            median:=(values[(r.count-1)/2]+values[r.count/2])/2
            spikes:=0
            for v in values {
                if v*2>median*3 do spikes+=1
            }
            fmt.printf("STATS %v %d %d %d %d %d\n",stage,i64(median/time.Microsecond),
                i64(values[(95*r.count-1)/100]/time.Microsecond),
                i64(values[(99*r.count-1)/100]/time.Microsecond),
                i64(values[r.count-1]/time.Microsecond),spikes)
        }
        when PROFILE_CGAME {
            fmt.println("CG frame instructions [trap calls ns longest_ns]...")
            for sample,i in profiles {
                fmt.printf("CG %d %d",i,sample.instructions)
                for op,j in sample.traps {
                    if op.calls>0 do fmt.printf(" %d %d %d %d",j,op.calls,i64(op.total),i64(op.longest))
                }
                fmt.println()
            }
        }
        p.quit=true
    }
}

PROFILE_CGAME :: FRAME_RECORD>0 && vm.PROFILE
when PROFILE_CGAME {
    Cgame_Profile :: struct {
        instructions:int,
        traps:[128]struct{calls:int,total,longest:time.Duration},
    }
    current_profile:Cgame_Profile
    profiles:[FRAME_RECORD]Cgame_Profile

    profile_trap :: proc(m:^vm.Module,args:[16]i32)->i32 {
        start:=time.tick_now()
        result:=sh.trap(m,args)
        elapsed:=time.tick_since(start)
        if u32(args[0])<len(current_profile.traps) {
            trap:=&current_profile.traps[args[0]]
            trap.calls+=1
            trap.total+=elapsed
            trap.longest=max(trap.longest,elapsed)
        }
        return result
    }

    profile_cgame :: proc(p:^Program)->core.Kind {
        m:=&p.modules.cg.image
        host:=m.host
        m.host=profile_trap
        defer m.host=host
        current_profile={}
        before:=vm.instructions
        sh.invoke(m,3,p.clock.time,0,i32(p.client.playback)) or_return
        current_profile.instructions=vm.instructions-before
        return .None
    }
}
