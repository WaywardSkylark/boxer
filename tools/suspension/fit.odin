// SPDX-License-Identifier: GPL-2.0-or-later
package main

import "core:math"

// Fit vertical foot load = preload + k*heave (down) + c*downward velocity.
// Centre all columns to remove the constant preload. A fit can be poor
// even after a clean impact, e.g. if the driver folds the supporting knee.
Sample :: struct { x,v,load:f64 }

fit :: proc(samples:[]Sample,mass:f64)->(hz,z,r2:f64,ok:bool) {
    if len(samples)<6 || mass<=0 do return
    mean:[3]f64
    for p in samples do mean+=[3]f64{p.x,p.v,p.load}
    mean/=f64(len(samples))
    xx,xv,vv,xy,vy,yy:f64
    for p in samples {
        x,v,y:=p.x-mean[0],p.v-mean[1],p.load-mean[2]
        xx+=x*x
        xv+=x*v
        vv+=v*v
        xy+=x*y
        vy+=v*y
        yy+=y*y
    }
    det:=xx*vv-xv*xv
    if det<=1e-6*xx*vv || yy<1 do return
    k:=(xy*vv-vy*xv)/det
    c:=(vy*xx-xy*xv)/det
    r2=(k*xy+c*vy)/yy
    if k<=0 || c<0 || r2<0.8 do return
    return math.sqrt(k/mass)/math.TAU,c/(2*math.sqrt(k*mass)),r2,true
}
