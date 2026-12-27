// SPDX-License-Identifier: GPL-2.0-or-later
package own

import "core:fmt"
import "core:testing"
import "core:strings"
import sh "../shell"
import "../render/api"
import w "../walker"
import c "../console"
import "../core"
import "../lib/physics"

@(test)
gauge_profile :: proc(t:^testing.T) {
    e:core.Errors
    con:=new(c.Console)
    defer free(con)
    c.init(con,&e)
    defer c.destroy(con)
    testing.expect(t,gauge_settings(con)==.None && gauge_mode(con)==.Simple)
    for mode,i in ([3]Gauge_Mode{.Off,.Simple,.Full}) {
        testing.expect(t,c.set_number(con,"cg_gauges",f32(i))==.None && gauge_mode(con)==mode)
    }
    saved:=c.archive(con)
    defer delete(saved)
    testing.expect(t,saved=="seta cg_gauges \"2\"\n")
    c.reset(con,"cg_gauges")
    testing.expect(t,gauge_mode(con)==.Simple)
    c.add(con,saved)
    testing.expect(t,c.execute(con)==.None && gauge_mode(con)==.Full)
    c.set_number(con,"cg_gauges",-1)
    testing.expect(t,gauge_mode(con)==.Off)
    c.set_number(con,"cg_gauges",8)
    testing.expect(t,gauge_mode(con)==.Full)
}

// The pace only warns until the player chooses, and its lamp stays on long enough to be seen.
@(test)
pace_warns :: proc(t:^testing.T) {
    e:core.Errors
    con:=new(c.Console)
    defer free(con)
    c.init(con,&e)
    defer c.destroy(con)
    testing.expect(t,ride_settings(con)==.None && pace_help(con)==.Warn)
    for help,i in ([3]w.Help{.Off,.Warn,.On}) {
        testing.expect(t,c.set_number(con,"cg_ridePace",f32(i))==.None && pace_help(con)==help)
    }
    s:Gauge_State
    r:=w.Report{step=5}
    gauge_update(&s,.Simple,&r)
    testing.expect(t,s.fast==0)
    r.step,r.too_fast=6,true
    gauge_update(&s,.Simple,&r)
    r.step,r.too_fast=10,false
    gauge_update(&s,.Simple,&r)
    testing.expect(t,s.fast==6)
    r.step=100
    gauge_update(&s,.Simple,&r)
    testing.expect(t,s.fast==0)
}

@(test)
gauge_readings :: proc(t:^testing.T) {
    r:=w.Report{step=10,tank=0.7,battery=0.8,pressure=1.08e6,from_battery=6000,motors=3000,compressor=2000}
    r.feet[0]={on=1,load=4000}
    r.feet[1]={aims=true,aim={10,2,0}}
    r.legs[0].joints[.Slide].stopped=true
    s:Gauge_State
    gauge_update(&s,.Simple,&r)
    testing.expect(t,s.current==s.smoothed && s.current.load[0]==4000 && s.current.pressure==1.08e6)
    testing.expect(t,s.feet[1].aims && s.feet[1].aim==r.feet[1].aim && s.feet[0].stops[.Slide])
    slow:=s
    r.feet[0].load=1000
    r.feet[1].aims=false
    r.legs[0].joints[.Slide].stopped=false
    r.from_battery,r.motors,r.compressor= -1000,-3000,0
    for _ in 0..<6 {
        r.step+=1
        gauge_update(&s,.Simple,&r)
    }
    gauge_update(&slow,.Full,&r)
    testing.expect(t,s.current==slow.current && s.current.from_battery== -1000 && s.current.motors== -3000)
    testing.expect(t,slow.smoothed.load[0]==2500 && abs(s.smoothed.load[0]-2500)<1e-6)
    testing.expect(t,abs(s.smoothed.from_battery-2500)<1e-6 && abs(s.smoothed.compressor-1000)<1e-6)
    testing.expect(t,!s.feet[1].aims && s.feet[1].aim==[3]f64{} && !s.feet[0].stops[.Slide])
    before:=s
    gauge_update(&s,.Full,&r)
    testing.expect(t,s.mode==.Full && s.smoothed==before.smoothed)
    r.step+=1
    r.feet[0]={}
    gauge_update(&s,.Full,&r)
    testing.expect(t,s.smoothed.load[0]==0)
    gauge_update(&s,.Off,&r)
    testing.expect(t,s==Gauge_State{})
    gauge_update(&s,.Simple,&r)
    testing.expect(t,s.smoothed==s.current)
    r.step=1
    r.tank=0.1
    gauge_update(&s,.Simple,&r)
    testing.expect(t,s.smoothed.tank==0.1)
}

@(test)
gauge_slip_timing :: proc(t:^testing.T) {
    s:Gauge_State
    foot:=w.Foot_Report{on=1,load=4300,grip=0.97,slip=0.31}
    r:=w.Report{}
    r.feet[1]=foot
    for f in ([4]w.Foot_Report{
        {on=1,load=4000,grip=1,slip=1.8,landed=true},
        {on=1,load=150,grip=1,slip=1.8},
        {on=1,load=4000,grip=0.7,slip=0.5},
        {on=1,load=4000,grip=1,slip=0.05},
    }) {
        r.feet[1]=f
        for _ in 0..<4 {
            r.step+=1
            gauge_update(&s,.Full,&r)
            testing.expect(t,s.feet[1].warning==.Clear)
        }
    }
    r.feet[1]=foot
    r.step+=1
    for _ in 0..<5 do gauge_update(&s,.Full,&r)
    testing.expect(t,s.feet[1].warning==.Clear)
    r.step+=2
    gauge_update(&s,.Full,&r)
    testing.expect(t,s.feet[0].warning==.Clear && s.feet[1].warning==.Slipping)
    r.feet[1]={}
    r.step+=17
    gauge_update(&s,.Full,&r)
    testing.expect(t,s.feet[1].warning==.Recent && s.current.slip[1]==0 && s.smoothed.slip[1]==0)
    r.step+=1
    gauge_update(&s,.Full,&r)
    testing.expect(t,s.feet[1].warning==.Clear)
}

@(test)
gauge_aim :: proc(t:^testing.T) {
    for width in ([2]i32{1600,1920}) {
        d:=canvas(nil,nil,width,width*9/16)
        v:=api.Refdef{width=width,height=width*9/16,fov_x=90,fov_y=60,
            view_origin={32,0,0},view_axis={{1,0,0},{0,1,0},{0,0,1}}}
        x,y,ok:=gauge_project(d,&v,{3,1,0})
        testing.expect(t,ok && abs(x-320)<0.01 && y==360)
        _,_,behind:=gauge_project(d,&v,{0,0,0})
        _,_,outside:=gauge_project(d,&v,{3,-4,0})
        testing.expect(t,!behind && !outside)
    }
}

@(test)
gauge_layout :: proc(t:^testing.T) {
    Capture :: struct { width,height:f32, glyphs:[512]u8, tint:api.Color, alert:[512]bool, count:int, outside:bool }
    cap:Capture
    r:=api.Calls{
        data=&cap,
        set_color=proc(data:rawptr,color:^api.Color)->core.Kind {
            out:=cast(^Capture)data
            out.tint=color^
            return .None
        },
        draw_stretch_pic=proc(data:rawptr,x,y,width,height,u,v,u1,v1:f32,id:api.Handle)->core.Kind {
            out:=cast(^Capture)data
            if x<0 || y<0 || x+width>out.width || y+height>out.height do out.outside=true
            if id==1 {
                out.alert[out.count]=out.tint==GAUGE_ALERT
                out.glyphs[out.count]=u8(16*v)*16+u8(16*u)
                out.count+=1
            }
            return .None
        },
    }
    h:=new(sh.Shell)
    defer free(h)
    e:core.Errors
    c.init(&h.console,&e)
    defer c.destroy(&h.console)
    testing.expect(t,gauge_settings(&h.console)==.None)
    session:=Session{font=1,white=2}
    report:=w.Report{tank=0.72,battery=0.84,from_battery= -2400,step=1}
    report.feet[0]={on=1,load=1700}
    report.feet[1]={on=1,load=4200,grip=1,slip=0.42}
    report.legs[0].joints[.Slide].stopped=true
    for width in ([2]i32{1600,1920}) {
        d:=canvas(&r,&session,width,width*9/16)
        state:Gauge_State
        for i in 0..<3 {
            cap={width=f32(width),height=f32(width*9/16)}
            c.set_number(&h.console,"cg_gauges",f32(i))
            report.step+=2
            testing.expect(t,draw_gauges(d,h,&report,&state)==.None && !cap.outside)
            letters:=string(cap.glyphs[:cap.count])
            if i==0 {
                testing.expect(t,cap.count==0)
                continue
            }
            testing.expect(t,strings.contains(letters,"AIR72%BATTERY84%LEFT1.7kN"))
            testing.expect(t,strings.contains(letters,"RIGHT4.2kN"))
            testing.expect(t,strings.contains(letters,"SLIP")== (i==2))
            testing.expect(t,strings.contains(letters,"Battery-2.40kW")== (i==2))
            testing.expect(t,strings.contains(letters,"LimitsSlide")== (i==2))
        }
        for i in 0..<3 {
            cap={width=f32(width),height=f32(width*9/16)}
            c.set_number(&h.console,"cg_gauges",f32(i))
            reading:=w.Flow_Reading{pressure=21e6,used=0.00032,asked=0.00108,granted=0.00048,
                limited=true,mass=200,height=0.36,stroke=0.36,reserve=0.25,energy=0.90}
            testing.expect(t,draw_flow(d,h,reading)==.None && !cap.outside)
            letters:=string(cap.glyphs[:cap.count])
            testing.expect(t,(cap.count==0)==(i==0))
            testing.expect(t,strings.contains(letters,"OILFLOW0.32L/sLOAD200kgLIFT36cm")== (i!=0))
            testing.expect(t,strings.contains(letters,"NOTENOUGHOILFLOW")== (i!=0))
            testing.expect(t,strings.contains(letters,"Flowneeded1.08L/sFlowsupplied0.48L/s")== (i==2))
            cap.count=0
            testing.expect(t,draw_flow(d,h,{})==.None && !cap.outside)
            letters=string(cap.glyphs[:cap.count])
            testing.expect(t,strings.contains(letters,"EMPTYLIFTPARKED")== (i!=0))
            testing.expect(t,!strings.contains(letters,"NOTENOUGH"))
        }
        cap={width=f32(width),height=f32(width*9/16)}
        c.set_number(&h.console,"cg_gauges",2)
        state={}
        report.speed={3,4,0}
        testing.expect(t,draw_gauges(d,h,&report,&state,true)==.None && !cap.outside)
        electric:=string(cap.glyphs[:cap.count])
        testing.expect(t,strings.contains(electric,"SPEED5.0m/sBATTERY84%"))
        testing.expect(t,!strings.contains(electric,"FUEL") && !strings.contains(electric,"GEAR") && !strings.contains(electric,"RPM"))
        testing.expect(t,!strings.contains(electric,"Compressor") && !strings.contains(electric,"Tank"))
        for expected,i in ([4]string{"","1st","-","2nd"}) {
            cap.count=0
            c.set_number(&h.console,"cg_gauges",f32(min(i,2)))
            levels:=[4]int{100,11,10,0}
            shaft:=w.Shaft{fuel=f64(levels[i])*1000,speed=314.2,gear=1 if i>=2 else 0,shifts=0.1 if i==2 else 0.0}
            testing.expect(t,draw_gauges(d,h,&report,&state,true,&shaft,100000)==.None && !cap.outside)
            letters:=string(cap.glyphs[:cap.count])
            if i==0 {
                testing.expect(t,cap.count==0)
                continue
            }
            fuel:=fmt.tprintf("FUEL%d%%",levels[i])
            testing.expect(t,strings.has_prefix(letters,fuel))
            for alert in cap.alert[:len(fuel)] do testing.expect(t,alert==(levels[i]<=10))
            testing.expect(t,strings.contains(letters,fmt.tprintf("GEAR%sENGINERPM3000",expected)))
            testing.expect(t,strings.contains(letters,"SPEED5.0m/sBATTERY84%"))
        }
    }
}

@(test)
reports_without_air :: proc(t: ^testing.T) {
	for electric in 0..<2 {
		world: physics.World
		testing.expect_value(t, physics.init(&world,{metre=METRE}),physics.Error.None)
		defer physics.destroy(&world)
		h: w.Hydraulic
		d := w.loader(true)
		m := &h.body
		if electric == 0 {
			testing.expect_value(t,w.build_loader(&h,&world,&d,1,physics.HERE,METRE),physics.Error.None)
		} else {
			d.frame = w.FINCH
			testing.expect_value(t,w.build(m,&world,&d.frame,1,physics.HERE,METRE,d.frame.stands-d.frame.ankle),physics.Error.None)
			m.coils[0].wound, m.coils[0].held = 0.5, true
		}
		r: w.Report
		w.look(&r,m,&world,&d.frame,proc(_:rawptr,_:u64)->f64 {return 0},nil,1.0/60,METRE)
		testing.expect(t,r.battery == f64(electric) && r.tank == 0 && r.pressure == 0 && r.compressor == 0)
		for leg in r.legs {
			testing.expect(t,leg.pressure == 0 && leg.flow == 0)
			for j in leg.joints do testing.expect(t,j.effort == 0)
		}
		testing.expect(t,(r.legs[0].pressed > 0) == (electric == 1))
		testing.expect(t,r.legs[0].locked == (electric == 1))
	}
}

@(test)
compound_machine_parts :: proc(t:^testing.T) {
    trial,h:=ride_begin(t)
    defer ride_end(trial,h)
    s:=&trial.s
    o:=s.space.things
    old:=o.ride
    m:=new(Ride)
    defer free(m)
    o.ride=m
    defer o.ride=old
    s.valley.look.machine_part=1
    m.here=true
    for &p in m.now do p.turn=1
    m.was=m.now
    seen:[48]api.Vec
    Log :: struct { hits:[]api.Vec, n:int }
    log:=Log{hits=seen[:]}
    calls:=api.Calls{data=&log,add_entity=proc(data:rawptr,e:^api.Entity)->core.Kind {
        out:=cast(^Log)data
        out.hits[out.n]=e.origin
        out.n+=1
        return .None
    }}
    m.kind=.Loader
    m.hydraulics=w.loader(true)
    m.design=m.hydraulics.frame
    m.oil.body.has=m.design.has
    m.oil.lift=100
    m.now[w.BODIES].at.z=10
    o.left=500
    a:=w.loader_blocks(&m.hydraulics)
    testing.expect_value(t,draw_ride(s,&calls,false),core.Kind.None)
    testing.expect(t,log.n==a.fixed+a.moving+w.joints(&m.oil.body))
    testing.expect(t,seen[a.fixed+a.moving-1].z==5)
    log.n=0
    testing.expect_value(t,draw_ride(s,&calls,true),core.Kind.None)
    testing.expect(t,log.n==a.fixed+a.moving+w.joints(&m.oil.body)-1)
    log.n=0
    m.kind=.Finch
    m.design=w.FINCH
    m.machine.has=m.design.has
    testing.expect_value(t,draw_ride(s,&calls,false),core.Kind.None)
    testing.expect(t,log.n==2+w.joints(&m.machine)+2*(2*len(m.design.toes)-1))
}
