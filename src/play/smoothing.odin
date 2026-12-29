// SPDX-License-Identifier: GPL-2.0-or-later
package play

import "core:fmt"
import "core:slice"
import sdl "vendor:sdl3"
import "../core"
import c "../console"
import "../render"

// Smooth edges for a machine that has shown it has room for them. r_ext_multisample -1, the own game's default, leaves
// it to this; any other number is the player's. What counts is whether pictures come late on the screen: when all is in
// time without smoothing, the next arena tries 2 samples, and when that is in time and the card has room, the one after
// it 4. When pictures come late it goes back a step for good. What was found is kept in r_smoothing.
//
// The card's own time only says whether 4 is worth a try. Without a clock it stays with 2.

// Measured 28 December 2026 at 1600 x 900, the 99th percentile against the same arena without:
//                                  one view        two views
//   2 samples   Radeon R6          1.46, 1.51      1.75, 1.74     two arenas
//               Radeon Vega 10     1.64            1.80           one arena
//   4 samples   Radeon R6          1.79            2.19           one arena
//               Radeon Vega 10     1.97            2.04           one arena
// So 4 samples take at most 1.25 times what 2 do. This adds a tenth and a bit, as other arenas may pay more.
// shortcut: two cards of one maker that share the processor's memory, measure others before making it less careful
ROOM_FOR_4 :: 1.4 // times the slowest pictures with 2 samples has to fit between two pictures of the screen

SETTLE,WATCH :: 3000,20000 // milliseconds of a round: left out, as the card's clock needs a second to be known, then timed

Smoothing :: struct {
    watch:bool,
    last:bool, // it went back a step: never up again
    samples,views,hz:int,
    size:[2]int,
    then,seen:int, // wall clock, and milliseconds of a round so far
    pictures,late:int,
    n:int,
    times:[4096]f32, // of the card
}

// How many samples from now on, and whether that is the last word. Slow is the card's time for the slowest hundredth of
// the pictures, 0 if it has no clock.
decide :: proc(samples:int,last:bool,pictures,late:int,slow,budget:f32)->(int,bool) {
    if late*100>pictures do return samples/2&~1,true
    if last do return samples,true
    switch samples {
    case 0: return 2,false
    case 2: if slow>0 && slow*ROOM_FOR_4<=budget do return 4,false
    }
    return samples,false
}

// "2 1600x900@60 2 last": two samples, shown at that size and rate, in two views, and no try with more. One view needs
// no more than two, and what is too much for one is too much for two.
proven :: proc(text:string,size:[2]int,hz,views:int)->(samples:int,last,ok:bool) {
    for n in ([?]int{0,2,4}) do for v in (n==0 ? 1 : views)..=2 do for l in ([?]bool{false,true}) {
        if text==proof(n,l,size,hz,v) do return n,l,true
    }
    return
}
proof :: proc(samples:int,last:bool,size:[2]int,hz,views:int)->string {
    return fmt.tprintf("%d %dx%d@%d %d%s",samples,size.x,size.y,hz,views," last" if last else "")
}

// For the level that is about to load.
smoothing_samples :: proc(p:^Program)->int {
    s,d:=&p.own.smoothing,p.display
    s^={}
    asked:=number(p,"r_ext_multisample")
    if asked>=0 do return asked
    if !p.own.menu || d.window==nil do return 0
    s.views=p.game.views(p) if p.game.views!=nil else 1
    s.hz=int(d.scene.config.display_frequency)
    if s.hz<=0 {
        if mode:=sdl.GetCurrentDisplayMode(sdl.GetDisplayForWindow(d.window)); mode!=nil do s.hz=int(mode.refresh_rate+0.5)
    }
    if s.hz<=0 do s.hz=60
    if most:=number(p,"com_maxfps"); most>0 do s.hz=min(s.hz,most)
    s.size={int(d.scene.config.width),int(d.scene.config.height)}
    known:bool
    s.samples,s.last,known=proven(get(p,"r_smoothing"),s.size,s.hz,s.views)
    s.watch=!known || s.samples>0
    return s.samples
}

// After each picture on the screen.
watch_smoothing :: proc(p:^Program)->core.Kind {
    s,d:=&p.own.smoothing,p.display
    if !s.watch do return .None
    if p.game.live==nil || !p.game.live(p) || p.own.session.page!=.Walk || p.shell.catcher!=0 {
        s.then=0
        return .None
    }
    clock:=render.time_shown(&d.gpu) or_return
    if size:=([2]int{int(d.scene.config.width),int(d.scene.config.height)}); size!=s.size {
        // What was seen belongs to the old size. With smoothing on, the next arena starts afresh.
        s.size,s.seen,s.pictures,s.late,s.n=size,0,0,0,0
        if s.samples>0 do s.watch=false
    }
    gap:=p.wall-s.then if s.then!=0 else 0
    s.then=p.wall
    s.seen+=min(gap,100)
    ms,ok:=render.shown_ms(&d.gpu)
    if gap==0 || s.seen<SETTLE do return .None
    budget:=1000/f32(s.hz)
    s.pictures+=1
    s.late+=int(f32(gap)>1.5*budget)
    if ok && s.n<len(s.times) {
        s.times[s.n]=f32(ms)
        s.n+=1
    }
    if s.seen<SETTLE+WATCH do return .None

    s.watch=false
    slow:f32
    if s.n>0 {
        slice.sort(s.times[:s.n])
        slow=s.times[(s.n*99+99)/100-1]
    }
    next,last:=decide(s.samples,s.last,s.pictures,s.late,slow,budget)
    con:=&p.shell.console
    c.set(con,"r_smoothing",proof(next,last,s.size,s.hz,s.views),.Engine) or_return
    if next==s.samples && next>0 do return .None
    what:=fmt.tprintf("%d samples a dot from the next arena on",next) if next>0 else "off"
    card:=fmt.tprintf(" The graphics card took up to %.1f ms, the screen shows one every %.1f.",slow,budget) if clock && slow>0 else ""
    c.say(con,"Smooth edges: %s. %d of %d pictures came late.%s To choose yourself: r_ext_multisample 0, 2 or 4, then vid_restart. -1 leaves it to this.\n",what,s.late,s.pictures,card)
    return .None
}
