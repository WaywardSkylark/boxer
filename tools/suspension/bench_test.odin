// SPDX-License-Identifier: GPL-2.0-or-later
package main

import "core:math"
import "core:testing"
import "../../src/lib/physics"

@(test)
decay :: proc(t:^testing.T) {
    // Two Hz with a known exponential envelope and an offset.
    y:[90]f64
    for &v,i in y {
        time:=f64(i)/HZ
        _,c:=math.sincos(4*math.PI*time)
        v=1.5+0.1*c*math.exp(-time)
    }
    hz,z,ok:=bounce(y[:])
    testing.expect(t,ok && abs(hz-2)<0.01 && abs(z-0.07933)<0.001)
    _,_,short:=bounce(y[:25])
    testing.expect(t,!short)
    for &v,i in y do v=1.0/(1+f64(i))
    _,_,flat:=bounce(y[:])
    testing.expect(t,!flat)
}

@(test)
drop :: proc(t:^testing.T) {
    for kind in Kind {
        a:=new(Rig)
        defer free(a)
        start(a,kind)
        defer physics.destroy(&a.world)
        mass,mgh,_:=weight(a)
        testing.expect(t,mass>0 && mgh>0 && !a.report.fallen)
        if kind==.Loader do testing.expect(t,abs(mass-a.feel.mass-200)<0.1)
        lower(a,true)
        for h,i in a.floor {
            p,_:=physics.place_of(&a.world,h)
            expected:=0.1 if i==0 else 0.4
            testing.expect(t,abs(f64(p.at.z)/M+1+expected)<0.00001)
        }
        first:=-1
        for _ in 0..<HZ {
            tick(a,{})
            for foot,i in a.report.feet do if foot.load>0 && first<0 do first=i
        }
        testing.expect(t,first==0)
    }
}

@(test)
load_fit :: proc(t:^testing.T) {
    samples:[20]Sample
    for &p,i in samples {
        p.x=f64(i)/100
        p.v=1-p.x*p.x*50
        p.load=370+60000*p.x+1200*p.v
    }
    hz,z,r2,ok:=fit(samples[:],600)
    testing.expect(t,ok && abs(hz-10/math.TAU)<1e-6 && abs(z-0.1)<1e-6 && r2>0.999)
    for &p in samples do p.v=p.x
    _,_,_,singular:=fit(samples[:],600)
    testing.expect(t,!singular)
}
