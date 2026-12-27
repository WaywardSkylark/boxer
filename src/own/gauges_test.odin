// SPDX-License-Identifier: GPL-2.0-or-later
package own

import "core:testing"
import "core:strings"
import sh "../shell"
import "../render/api"
import w "../walker"
import c "../console"
import "../core"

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
    Capture :: struct { width,height:f32, glyphs:[512]u8, count:int, outside:bool }
    cap:Capture
    r:=api.Calls{
        data=&cap,
        set_color=proc(_:rawptr,_:^api.Color)->core.Kind {return .None},
        draw_stretch_pic=proc(data:rawptr,x,y,width,height,u,v,u1,v1:f32,id:api.Handle)->core.Kind {
            out:=cast(^Capture)data
            if x<0 || y<0 || x+width>out.width || y+height>out.height do out.outside=true
            if id==1 {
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
    }
}
