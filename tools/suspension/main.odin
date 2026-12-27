// SPDX-License-Identifier: GPL-2.0-or-later
package main

import "core:fmt"
import "core:math"
import "core:os"
import "../../src/lib/physics"
import "../../src/walker"

ensure :: proc(ok:bool,loc:=#caller_location) {
    if !ok { fmt.eprintln("Rig failed",loc); os.exit(1) }
}

Test :: enum { Both, One, Shove, Brake, Left, Right }
SECONDS :: 4
Series :: struct {
    samples:[HZ*SECONDS]Sample,
    mass:f64,
    height,roll:[HZ*SECONDS]f64,
    n,contact,other,hits:int,
    peak,roll_peak,pitch,dive,heat,approach:f64,
    load,squared:[2]f64,
    remaining,gravity_roll:f64,
    supported,fallen:bool,
}

// A trough, crest and next trough give a period and the ratio of two
// consecutive half swings, without guessing the final equilibrium.
bounce :: proc(y:[]f64)->(hz,z:f64,ok:bool) {
    at:[3]int
    n:=0
    for i:=1;i+1<len(y);i+=1 {
        if n%2==0 {
            if y[i]>=y[i-1] || y[i]>y[i+1] do continue
        } else if y[i]<=y[i-1] || y[i]<y[i+1] do continue
        if n>0 && abs(y[i]-y[at[n-1]])<0.0005 do continue
        at[n]=i
        n+=1
        if n==3 do break
    }
    if n<3 do return
    a,b,c:=at[0],at[1],at[2]
    if min(b-a,c-b)<2 || max(b-a,c-b)>2*min(b-a,c-b) do return
    ratio:=(y[b]-y[a])/(y[b]-y[c])
    if ratio<1 do return
    decay:=math.ln(ratio)
    z=decay/math.sqrt(math.PI*math.PI+decay*decay)
    hz=f64(HZ)/f64(c-a)
    return hz,z,true
}

run :: proc(kind:Kind,test:Test,trace:bool)->(s:Series,mgh:f64) {
    a:=new(Rig)
    defer free(a)
    start(a,kind)
    defer physics.destroy(&a.world)
    f,r:=&a.feel,&a.report
    mass,moment,_:=weight(a)
    mgh=moment
    s.mass=mass
    if test==.Both {
        fmt.printf("\n%v kg=%.1f mgh=%.1f Nm",kind,mass,mgh)
        for i in 0..<2 {
            sag,left:=stroke(a,i)
            fmt.printf("  leg%d sag=%.1f left=%.1f mm",i,1000*sag,1000*left)
        }
        fmt.println()
    }
    switch test {
    case .Both,.One: lower(a,test==.One)
    case .Shove: shove(a,0.2*mass)
    case .Brake:
        for i in 0..<6*HZ {
            tick(a,{move={1,0}})
            if r.fallen { s.fallen=true; return }
            if i>=5*HZ do s.approach+=f.speed.x/HZ
        }
    case .Left,.Right:
    }
    base,angle:=f.middle.z,f.pitch
    s.remaining=10
    s.supported=true
    stopped:[2][walker.Joint]bool
    for i in 0..<len(s.height) {
        if test==.Left || test==.Right {
            sign:=1.0 if test==.Left else -1.0
            couple(a,sign*mgh*0.025*min(1,f64(i+1)/HZ))
        }
        x:=-f.middle.z
        tick(a,{})
        next:=-f.middle.z
        s.samples[i]={(x+next)*0.5,(next-x)*HZ,r.feet[0].load+r.feet[1].load}
        if (test==.Left || test==.Right) && i>=len(s.height)-HZ {
            _,_,torque:=weight(a)
            s.gravity_roll+=torque/HZ
        }
        s.height[i],s.roll[i]=f.middle.z,math.atan2(f.axes[1].z,f.axes[2].z)
        s.n+=1
        s.heat+=r.lost[.Damping]*DT
        s.roll_peak=max(s.roll_peak,abs(s.roll[i]))
        s.pitch=max(s.pitch,f.pitch-angle)
        s.dive=max(s.dive,base-f.middle.z)
        if trace do fmt.printf("sample %v %v %d %.6f %.6f %.6f %.2f %.2f\n",kind,test,i+1,f.middle.z,f.roll,f.pitch,r.feet[0].load,r.feet[1].load)
        for foot,j in r.feet {
            if foot.load>0 {
                if s.contact==0 do s.contact=i+1
                if j==1 && s.other==0 do s.other=i+1
            } else do s.supported=false
            s.peak=max(s.peak,foot.load)
            s.load[j]+=foot.load
            s.squared[j]+=foot.load*foot.load
            _,left:=stroke(a,j)
            s.remaining=min(s.remaining,left)
            for k in a.m.has {
                hit:=r.legs[j].joints[k].stopped
                if hit && !stopped[j][k] do s.hits+=1
                stopped[j][k]=hit
            }
        }
        if r.fallen { s.fallen=true; break }
    }
    return
}

show :: proc(t:Test,s:^Series) {
    fmt.printf("  %v",t)
    if s.n==0 { fmt.println(" fell during approach"); return }
    if t==.Both || t==.One {
        end:=s.n
        if t==.One {
            if s.other>0 do end=s.other-1
            fmt.printf(" second-foot-tick=%d",s.other)
        }
        start:=min(end,max(0,s.contact-1))
        if s.contact==0 do start=end
        hz,z,ok:=bounce(s.height[start:end])
        if ok && s.contact>0 { fmt.printf(" Hz=%.2f z=%.3f",hz,z) }
        else do fmt.print(" Hz=-- z=--")
        // Exclude the impulse that brings the foot itself to rest.
        start=min(end,start+1)
        sample:=s.samples[start:min(end,start+HZ/3)]
        fh,fz,r2,valid:=fit(sample,s.mass)
        if valid { fmt.printf(" fit-Hz=%.2f fit-z=%.3f",fh,fz) }
        else do fmt.print(" fit-Hz=-- fit-z=--")
        fmt.printf(" R2=%.2f n=%d",r2,len(sample))
    }
    if t==.Brake do fmt.printf(" from=%.2f m/s pitch=%.2f deg dive=%.1f mm",s.approach,math.to_degrees(s.pitch),s.dive*1000)
    fmt.printf(" roll=%.2f deg min-left=%.1f mm stops=%d peak=%.0f N sd-L/R=",math.to_degrees(s.roll_peak),1000*s.remaining,s.hits,s.peak)
    for j in 0..<2 {
        n:=f64(s.n)
        mean:=s.load[j]/n
        fmt.printf("%.0f ",math.sqrt(max(0,s.squared[j]/n-mean*mean)))
    }
    fmt.printf("N damping=%.2f J fell=%v\n",s.heat,s.fallen)
}

main :: proc() {
    trace:=len(os.args)>1 && os.args[1]=="trace"
    for kind in Kind {
        for test in ([4]Test{.Both,.One,.Shove,.Brake}) {
            s,_:=run(kind,test,trace)
            show(test,&s)
        }
        a,mgh:=run(kind,.Left,trace)
        b,_:=run(kind,.Right,trace)
        diff:f64
        for i in SECONDS*HZ-HZ..<SECONDS*HZ do diff+=(a.roll[i]-b.roll[i])/HZ
        if a.supported && b.supported && !a.fallen && !b.fallen && abs(diff)>0.0001 {
            net:=0.05*mgh/diff
            stiffness:=net+(a.gravity_roll-b.gravity_roll)/diff
            fmt.printf("  roll K=%.1f Nm/rad K/mgh=%.3f net=%.1f Nm/rad delta=%.3f deg\n",stiffness,stiffness/mgh,net,math.to_degrees(diff))
        } else do fmt.printf("  roll unresolved (both feet held=%v delta=%.6f rad)\n",a.supported && b.supported,diff)
    }
}
