// SPDX-License-Identifier: GPL-2.0-or-later
package own

import "core:math"
import "../render/api"
import w "../walker"
import c "../console"
import "../core"

Gauge_Mode :: enum i32 { Off, Simple, Full }

gauge_settings :: proc(con:^c.Console)->core.Kind {
    v:=c.get(con,"cg_gauges","1",c.ARCHIVE) or_return
    c.check_range(con,v,0,2,true)
    c.describe(v,"Riding gauges: 0 off, 1 simple, 2 full")
    return .None
}

gauge_mode :: proc(con:^c.Console)->Gauge_Mode {
    v:=c.find(con,"cg_gauges")
    if v==nil do return .Simple
    return Gauge_Mode(v.integer)
}

// All times are 60 Hz report steps. Rendering a step twice must not
// advance a warning or give the same sample extra weight.
Gauge_State :: struct {
    view: api.Refdef, // the riding camera for this picture
    mode: Gauge_Mode,
    step: u64,
    fast: u64, // the last step that was too fast for the pace, 0: none
    current, smoothed: Gauge_Numbers,
    feet: [w.LEGS]Gauge_Foot,
}

Gauge_Numbers :: struct {
    tank, battery, pressure: f64,
    from_battery, motors, compressor: f64, // signed watts, negative when returning energy
    load, slip: [w.LEGS]f64,
}

Gauge_Foot :: struct {
    aims: bool,
    aim: [3]f64,
    stops: [w.Joint]bool,
    warning: Gauge_Warning,
    since, last_slip: u64,
}

Gauge_Warning :: enum { Clear, Slipping, Recent }

gauge_sample :: proc(r:^w.Report)->Gauge_Numbers {
    n:=Gauge_Numbers{tank=r.tank,battery=r.battery,pressure=r.pressure,
                     from_battery=r.from_battery,motors=r.motors,compressor=r.compressor}
    for f,i in r.feet {
        n.load[i],n.slip[i]=f.load,f.slip
    }
    return n
}

// Keep the actual numbers for inspection. Follow them with a separate
// 100 ms half-life for fluctuating readings, independent of frame rate.
gauge_smooth :: proc(avg:^Gauge_Numbers,n:Gauge_Numbers,elapsed:u64) {
    gain:=1-math.pow(f64(0.5),f64(elapsed)/6)
    avg.tank+=(n.tank-avg.tank)*gain
    avg.battery+=(n.battery-avg.battery)*gain
    avg.pressure+=(n.pressure-avg.pressure)*gain
    avg.from_battery+=(n.from_battery-avg.from_battery)*gain
    avg.motors+=(n.motors-avg.motors)*gain
    avg.compressor+=(n.compressor-avg.compressor)*gain
    avg.load+=(n.load-avg.load)*gain
    avg.slip+=(n.slip-avg.slip)*gain
}

// Ignore touchdown and lightly skimming soles. Require a loaded foot
// near its friction limit for three 60 Hz steps. Pictures may skip up
// to four steps. Never infer continuous slip across a longer gap.
GAUGE_HOLD :: 18 // 300 ms after the last slip, shown as past tense
gauge_slip :: proc(info:^Gauge_Foot,foot:w.Foot_Report,step,previous:u64) {
    if step<=previous || step-previous>4 do info.since=0
    if foot.landed || foot.on==0 || foot.load<w.CARRIES || foot.grip<0.9 || foot.slip<0.15 {
        info.since=0
    } else {
        if info.since==0 do info.since=step
        if step-info.since>=2 do info.last_slip=step
    }
    info.warning=.Clear
    if info.last_slip==step {
        info.warning=.Slipping
    } else if info.last_slip!=0 && step-info.last_slip<GAUGE_HOLD {
        info.warning=.Recent
    }
}

gauge_update :: proc(s:^Gauge_State,mode:Gauge_Mode,r:^w.Report) {
    if mode==.Off || r==nil || r.step==0 {
        s^={}
        return
    }
    s.mode=mode
    if r.step==s.step do return
    s.current=gauge_sample(r)
    if s.step==0 || r.step<s.step || r.step-s.step>GAUGE_HOLD {
        s.smoothed=s.current
        s.feet={}
        s.fast=0
    } else {
        gauge_smooth(&s.smoothed,s.current,r.step-s.step)
    }
    for foot,i in r.feet {
        info:=&s.feet[i]
        if foot.on==0 {
            s.smoothed.load[i],s.smoothed.slip[i]=0,0
        }
        info.aims=foot.aims
        info.aim=foot.aims ? foot.aim : [3]f64{}
        for joint,j in r.legs[i].joints do info.stops[j]=joint.stopped
        gauge_slip(info,foot,r.step,s.step)
    }
    if r.too_fast do s.fast=r.step
    s.step=r.step
}
