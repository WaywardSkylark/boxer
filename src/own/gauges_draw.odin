// SPDX-License-Identifier: GPL-2.0-or-later
package own

import "core:fmt"
import "core:math"
import "move"
import "../core"
import "../render/api"
import sh "../shell"
import w "../walker"

GAUGE_INK :: api.Color{0.055,0.086,0.184,0.96}
GAUGE_LIGHT :: api.Color{0.58,0.91,0.74,1}
GAUGE_ALERT :: api.Color{1,0.64,0.25,1}
GAUGE_TRACK :: api.Color{0.19,0.39,0.39,1}

// Only the bars lag behind the report. Numbers, targets and stops are live.
draw_gauges :: proc(d:Canvas,h:^sh.Shell,now:^w.Report,state:^Gauge_State,electric:=false,shaft:^w.Shaft=nil,fuel_capacity:f64=0)->core.Kind {
    gauge_update(state,gauge_mode(&h.console),now)
    if state.step==0 || d.r==nil || d.r.draw_stretch_pic==nil || d.scale<=0 do return .None
    n,avg:=&state.current,&state.smoothed
    if state.mode==.Full {
        for foot in state.feet {
            if !foot.aims do continue
            if x,y,ok:=gauge_project(d,&state.view,foot.aim); ok {
                picture(d,d.s.white,x-15,y-4,30,8,GAUGE_INK) or_return
                picture(d,d.s.white,x-4,y-15,8,30,GAUGE_INK) or_return
                picture(d,d.s.white,x-13,y-2,26,4,GAUGE_LIGHT) or_return
                picture(d,d.s.white,x-2,y-13,4,26,GAUGE_LIGHT) or_return
            }
        }
    }
    // Make room for three columns between the battery and the feet.
    extra:=f32(264) if shaft!=nil else f32(0)
    picture(d,d.s.white,288-extra,588,704+2*extra,108,GAUGE_INK) or_return
    if shaft!=nil {
        fuel:=clamp(shaft.fuel/fuel_capacity,0,1) if fuel_capacity>0 else 0.0
        low:=fuel<=0.10
        tint:=GAUGE_ALERT if low else GAUGE_LIGHT
        text(d,396,598,23,"FUEL",tint) or_return
        text(d,396,627,34,fmt.tprintf("%.0f%%",100*fuel),GAUGE_ALERT if low else api.Color{1,1,1,1}) or_return
        picture(d,d.s.white,396,672,136,9,GAUGE_TRACK) or_return
        if fuel>0 do picture(d,d.s.white,396,672,136*f32(fuel),9,tint) or_return
        gears:=[w.GEARS]string{"1st","2nd","3rd"}
        gear:="-" if shaft.shifts>0 else gears[shaft.gear]
        text(d,572,598,23,"GEAR",GAUGE_LIGHT) or_return
        text(d,572,627,34,gear) or_return
        text(d,748,598,23,"ENGINE RPM",GAUGE_LIGHT) or_return
        text(d,748,627,34,fmt.tprintf("%.0f",shaft.speed*60/(2*math.PI))) or_return
    }
    names:=[4]string{"AIR","BATTERY","LEFT","RIGHT"}
    if electric do names[0]="SPEED"
    for label,i in names {
        x:=308+176*f32(i)+(-extra if i<2 else extra)
        ratio:f64
        reading:string
        if i==0 && electric {
            speed:=math.sqrt(now.speed.x*now.speed.x+now.speed.y*now.speed.y)
            ratio=speed/4
            reading=fmt.tprintf("%.1f m/s",speed)
        } else if i<2 {
            ratio=avg.tank if i==0 else avg.battery
            value:=n.tank if i==0 else n.battery
            reading=fmt.tprintf("%.0f%%",100*value)
        } else {
            side:=i-2
            ratio=avg.load[side]/10000 // 10 kN scale, numbers still show a higher load
            reading=fmt.tprintf("%.1f kN",n.load[side]/1000)
            signal:=state.feet[side].warning
            if signal!=.Clear {
                active:=signal==.Slipping
                picture(d,d.s.white,x-6,552,148,36,GAUGE_ALERT if active else GAUGE_INK) or_return
                text(d,x+5,558,23,"<< SLIP >>" if active else "SLIPPED",
                     GAUGE_INK if active else GAUGE_ALERT) or_return
            }
        }
        if i==0 && state.fast!=0 && state.step-state.fast<GAUGE_HOLD {
            picture(d,d.s.white,x-6,552,148,36,GAUGE_ALERT) or_return
            text(d,x+5,558,23,"SLOWER",GAUGE_INK) or_return
        }
        text(d,x,598,23,label,GAUGE_LIGHT) or_return
        text(d,x,627,min(34,272/f32(len(reading))),reading) or_return
        picture(d,d.s.white,x,672,136,9,GAUGE_TRACK) or_return
        if ratio>0 do picture(d,d.s.white,x,672,136*f32(min(ratio,1)),9,GAUGE_LIGHT) or_return
    }
    if state.mode==.Full do gauge_details(d,state,electric) or_return
    return .None
}

gauge_details :: proc(d:Canvas,state:^Gauge_State,electric:bool)->core.Kind {
    n:=&state.current
    picture(d,d.s.white,800,24,456,396,GAUGE_INK) or_return
    text(d,818,38,23,"POWER    + draw / - return",GAUGE_LIGHT) or_return
    names:=[4]string{"Battery","Motors","Compressor","Tank abs."}
    values:=[4]f64{n.from_battery/1000,n.motors/1000,n.compressor/1000,n.pressure/1e5}
    for label,i in names {
        if electric && i>=2 do break
        y:=71+27*f32(i)
        value:=fmt.tprintf("%.2f %s",values[i],"bar" if i==3 else "kW")
        text(d,818,y,22,label) or_return
        text(d,1238-11*f32(len(value)),y,22,value) or_return
    }
    for foot,i in state.feet {
        y:=189+111*f32(i)
        text(d,818,y,22,"LEFT" if i==0 else "RIGHT",GAUGE_LIGHT) or_return
        text(d,986,y,22,fmt.tprintf("Slip %.2f m/s",n.slip[i])) or_return
        target:="Target   -"
        if foot.aims {
            p:=foot.aim
            target=fmt.tprintf("Target %.2f %.2f %.2f m",p.x,p.y,p.z)
        }
        text(d,818,y+31,min(21,840/f32(len(target))),target) or_return
        text(d,818,y+61,20,"Limits") or_return
        joints:=[w.Joint]string{.Sideways="Side",.Turn="Turn",.Forward="Fwd",.Slide="Slide",.Knee="Knee",.Hock="Hock",.Tip="Tip",.Ankle="Ankle"}
        x:f32=900
        for name,j in joints {
            if foot.stops[j] {
                text(d,x,y+61,20,name,GAUGE_ALERT) or_return
                x+=10*f32(len(name)+1)
            }
        }
        if x==900 do text(d,x,y+61,20,"-") or_return
    }
    return .None
}

// Camera axes are forward, left and up. The solver works in metres.
gauge_project :: proc(d:Canvas,v:^api.Refdef,aim:[3]f64)->(x,y:f32,visible:bool) {
    if v.width<=0 || v.height<=0 || v.fov_x<=0 || v.fov_y<=0 || d.scale<=0 do return
    delta:=api.Vec{f32(aim.x),f32(aim.y),f32(aim.z)}*32-v.view_origin
    z:=move.dot(delta,v.view_axis[0])
    if z<=0 do return
    side:=move.dot(delta,v.view_axis[1])/(z*math.tan(v.fov_x*(math.PI/360)))
    up:=move.dot(delta,v.view_axis[2])/(z*math.tan(v.fov_y*(math.PI/360)))
    x=(f32(v.x)+0.5*f32(v.width)*(1-side)-d.left)/d.scale
    y=(f32(v.y)+0.5*f32(v.height)*(1-up)-d.top)/d.scale
    visible=x>=16 && x<=1264 && y>=16 && y<=704
    return
}

// Keep the requested rate, the share assigned and the metered rate distinct.
draw_flow :: proc(d: Canvas, h: ^sh.Shell, r: w.Flow_Reading) -> core.Kind {
	mode := gauge_mode(&h.console)
	if mode == .Off || d.r == nil || d.r.draw_stretch_pic == nil || d.scale <= 0 do return .None
	picture(d, d.s.white, 248, 588, 784, 108, GAUGE_INK) or_return
	labels := [?]string{"PRESSURE", "OIL FLOW", "LOAD", "LIFT"}
	values := [?]string{
		fmt.tprintf("%.1f MPa", r.pressure/1e6),
		fmt.tprintf("%.2f L/s", r.used*1000),
		fmt.tprintf("%.0f kg", r.mass) if r.mass > 0 else "EMPTY",
		fmt.tprintf("%.0f cm", 100*r.height) if r.stroke > 0 else "PARKED",
	}
	for label,i in labels {
		x := 268+192*f32(i)
		text(d, x, 601, 24, label, GAUGE_LIGHT) or_return
		text(d, x, 638, min(34, 320/f32(len(values[i]))), values[i]) or_return
	}
	if r.limited {
		picture(d, d.s.white, 446, 546, 388, 40, GAUGE_ALERT) or_return
		text(d, 460, 553, 26, "NOT ENOUGH OIL FLOW", GAUGE_INK) or_return
	}
	if mode == .Full {
		picture(d, d.s.white, 802, 24, 454, 170, GAUGE_INK) or_return
		names := [?]string{"Flow needed", "Flow supplied", "Oil reserve", "Energy left"}
		numbers := [?]f64{r.asked*1000, r.granted*1000, r.reserve*100, r.energy*100}
		for name,i in names {
			y := 39+38*f32(i)
			text(d, 820, y, 24, name, GAUGE_LIGHT) or_return
			value := fmt.tprintf("%.2f L/s" if i < 2 else "%.0f%%", numbers[i])
			text(d, 1082, y, 24, value) or_return
		}
	}
	return .None
}
