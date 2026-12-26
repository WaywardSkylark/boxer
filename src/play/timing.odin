// SPDX-License-Identifier: GPL-2.0-or-later
package play

import "core:fmt"
import "core:slice"
import "core:time"
import "core:strings"
import sh "../shell"
import sv "../server"
import c "../console"

// Diagnostic builds only. Keep console output and sorting out of the sample.
FRAME_RECORD :: #config(FRAME_RECORD, 0)
BENCH :: FRAME_RECORD>0 && #config(BENCH,false)
when FRAME_RECORD > 0 {
    Stage :: enum {Interval, Events, Server, Cgame, Draw, Wait, Other, Submit}
    Sample :: [Stage]time.Duration
    // Six extra seconds at 10 ms per frame complete the traffic sample.
    CAPACITY :: FRAME_RECORD+600 when BENCH else FRAME_RECORD
    frame_record: struct {
        start,mark:time.Tick,
        current:Sample,
        samples:[CAPACITY]Sample,
        warmup,count:int,
        launch:time.Tick,
        step,bytes:int,
        load:time.Duration,
        checksum:u64,
        traffic:[CAPACITY]int,
        active:[CAPACITY]int,
        elapsed:[CAPACITY]int,
        last:int,
    }

    mix :: proc(sum:^u64,x:u64) { sum^=(sum^~x)*1099511628211 }

    mark :: proc(stage:Stage) {
        frame_record.current[stage]+=time.tick_lap_time(&frame_record.mark)
    }

    finish_sample :: proc(p:^Program) {
        r:=&frame_record
        mark(.Other)
        r.current[.Interval]=time.tick_diff(r.start,r.mark)
        r.start=r.mark
        defer r.current={}
        when BENCH {
            r.traffic[r.count]=r.bytes
            r.bytes=0
            r.elapsed[r.count]=int(p.real)-r.last
            r.last=int(p.real)
            if p.client.state==.Active && r.load==0 do r.load=time.tick_since(r.launch)
        }
        if p.client.state!=.Active {
            r.warmup=0
            return
        }
        if r.warmup<120 {
            r.warmup+=1
            return
        }
        when BENCH {
            r.current[.Draw]+=sh.picture_time
            scene:=&p.display.scene.scene
            mix(&r.checksum,u64(len(scene.batches)))
            mix(&r.checksum,u64(len(scene.indices)))
            for &cl,i in p.server.clients {
                if cl.state!=.Active do continue
                if cl.bot do r.active[r.count]+=1
                ps:=sv.player(p.server.program,i)
                for v in ps.origin do mix(&r.checksum,u64(transmute(u32)v))
                mix(&r.checksum,u64(u32(ps.persistant[0])))
            }
        }
        r.samples[r.count]=r.current
        r.count+=1
        if r.count<FRAME_RECORD || (BENCH && r.step>0 && r.count<CAPACITY) do return
        when BENCH {
            props:=&p.display.gpu.properties
            cfg:=&p.display.scene.config
            fmt.printf("BENCH GPU %d %s\n",props.driverVersion,strings.truncate_to_byte(string(props.deviceName[:]),0))
            fmt.printf("BENCH META %d %d %d %d %d %d\n",cfg.width,cfg.height,p.server.program.seed,r.step,i64(r.load),r.checksum)
            for row,i in r.samples[:r.count] {
                fmt.printf("BENCH FRAME %d %d %d %d %d %d %d %d %d %d %d\n",
                    i64(row[.Interval]),i64(row[.Events]),i64(row[.Server]),i64(row[.Cgame]),
                    i64(row[.Draw]),i64(row[.Submit]),i64(row[.Wait]),i64(row[.Other]),
                    r.traffic[i],r.elapsed[i],r.active[i])
            }
            _=c.execute_line(&p.server.console,"status")
            p.quit=true
            return
        }
        fmt.println("FRAME us interval events server cgame draw wait other")
        for row in r.samples {
            fmt.print("FRAME")
            for value,stage in row { if stage!=.Submit do fmt.printf(" %d",i64(value/time.Microsecond)) }
            fmt.println()
        }
        fmt.println("STATS us median p95 p99 worst over_1.5x_median")
        values:=make([]time.Duration,r.count)
        defer delete(values)
        for stage in Stage {
            if stage==.Submit do continue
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
        p.quit=true
    }
}
