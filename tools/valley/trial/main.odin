// SPDX-License-Identifier: GPL-2.0-or-later
package main

import "core:fmt"
import "core:os"
import "core:strings"
import "../../../src/lib/physics"

Ground :: enum { Hard, Gravel, Wet }
GRIP :: [Ground]f32{.Hard=0.8,.Gravel=0.25,.Wet=0.17}

trial :: proc(out:^strings.Builder,g:physics.Ground,c:Course,n:int,ground:Ground)->bool {
    series:=SERIES
    grip:=GRIP
    unit:=series[c].unit
    passed:=0
    worst:Result
    speed,watts,air,slip,lean,stop,approach:f64
    stops:=0
    for start in ([3]int{0,-1,1}) {
        r:=run(g,c,n,grip[ground],start)
        if r.outcome==.Pass do passed+=1
        if start==0 || worst.outcome==.Pass && r.outcome!=.Pass || r.outcome==.Fell && worst.outcome!=.Fell do worst=r
        v:=r.way*HZ/f64(r.steps)
        ratio:=1000*r.slip/max(0.001,r.way)
        still:=c==.Standing || c==.Drop
        fmt.sbprintf(out,"%v,%v,%d,%s,%d,%d,%v,%d,%.4f,%.4f,%.3f,%.3f,",ground,c,n,unit,start*10,start*2,r.outcome,r.steps,r.way,v,r.lean,r.slip*1000)
        if !still do fmt.sbprintf(out,"%.3f",ratio)
        fmt.sbprintf(out,",%.2f,%.2f,%v,%d,%.2f,%.2f,%.2f,",r.watts,r.air,r.first,r.tick,r.tank_start,r.tank_end,r.spring_start)
        if r.release!=0 {
            fmt.sbprintf(out,"%d,%.4f,%.4f",r.release,r.approach,r.stop)
            approach+=r.approach
            stop+=r.stop
            stops+=1
        } else {
            fmt.sbprint(out,",,")
        }
        fmt.sbprint(out,"\n")
        speed+=v/3
        watts+=r.watts/3
        air+=r.air/3
        slip+=ratio/3
        lean=max(lean,r.lean)
    }
    fmt.printf("%-7v %-9v %4d%-3s %d/3 %-8v %5.2f %5.1f ",ground,c,n,unit,passed,worst.outcome,speed,lean)
    if c==.Standing || c==.Drop { fmt.print("     -") } else { fmt.printf("%6.1f",slip) }
    fmt.printf(" %6.2f %7.1f %-7v",watts/1000,air,worst.first)
    if stops==3 do fmt.printf(" %5.2f %6.3f",approach/3,stop/3)
    fmt.println()
    return passed==3
}

main :: proc() {
    check(len(os.args)==3 || len(os.args)==4 && os.args[3]=="full","usage: trial path/to/maps/yard output.csv [full]")
    full:=len(os.args)==4
    out:strings.Builder
    defer strings.builder_destroy(&out)
    fmt.sbprint(&out,"ground,course,value,unit,offset_cm,yaw_deg,outcome,steps,distance_m,speed_m_s,lean_deg,slip_mm,slip_mm_m,power_W,air_J,first,first_step,tank_start_J,tank_end_J,spring_start_J,release_step,release_m_s,stop_m\n")
    fmt.println("Ground  Course     Setting Pass Outcome    m/s   deg   mm/m     kW   air J First    m/s stop_m")
    series:=SERIES
    for c in Course {
        s:=series[c]
        for ground in Ground {
            if !full && c!=.Full && c!=.Empty && c!=.Preload && ground!=.Hard do continue
            for n:=s.first;n<=s.last; {
                g:physics.Ground
                defer free_all(context.temp_allocator)
                switch c {
                case .Terrace: g=yard(fmt.tprintf("%s/0_1.bsp",os.args[1]))
                case .Turn: g=yard(fmt.tprintf("%s/1_1.bsp",os.args[1]))
                case .Up,.Down,.Across,.StepUp,.StepDown,.Gap,.Standing,.Walking,.Drop,.Full,.Empty,.Preload: g=track(c,n)
                }
                defer check(physics.delete_ground(g)==.None,"free ground")
                pass:=trial(&out,g,c,n,ground)
                if full && c==.Terrace {
                    n=n==2 ? 4 : n==4 ? 7 : 8
                } else if !full || !pass {
                    break
                } else {
                    n+=s.increment
                }
            }
        }
    }
    check(os.write_entire_file(os.args[2],transmute([]byte)strings.to_string(out))==nil,os.args[2])
}
