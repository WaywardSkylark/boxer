// SPDX-License-Identifier: GPL-2.0-or-later
package main

import "core:fmt"
import "core:math"
import "core:os"
import "core:strconv"
import "core:strings"
import "core:sync"
import "core:thread"
import "../../src/bodies"
import "../../src/lib/physics"

// Practice: a body from a file changes one or two of its habits a little, walks the same grounds from the same starts with and
// without the change, and keeps what was better. Better is fewer falls, or more speed for each joule a metre, with no more falls on
// any ground and nothing gained that its drives did not give. It only learns to waste less: no habit makes a drive stronger.
// After Kohl and Stone 2004, who let a robot dog compare slightly changed walks on the floor; here one change at a time.

// What practice may change: the habits, and when asked the sizes of its balance too. Not `late`: that is how quick it is.
Ways :: struct { using habits:bodies.Habits, balance:bodies.Nature }
WAYS :: Ways{habits=bodies.HABITS,balance=bodies.NATURE}
HABIT_COUNT :: 10
WAY_COUNT :: 15
HABIT_NAMES :: [WAY_COUNT]string{"stays walking","stays running","swings walking","swings running","keeps","gathers","rolls","straight","rises","clears","minds","across","beside","before","quick"}
habit :: proc(h:^Ways,i:int)->^f64 {
    switch i {
    case 10: return &h.balance.minds
    case 11: return &h.balance.across
    case 12: return &h.balance.beside
    case 13: return &h.balance.before
    case 14: return &h.balance.quick
    case 0: return &h.stays[0]
    case 1: return &h.stays[1]
    case 2: return &h.swings[0]
    case 3: return &h.swings[1]
    case 4: return &h.keeps
    case 5: return &h.gathers
    case 6: return &h.rolls
    case 7: return &h.straight
    case 8: return &h.rises
    }
    return &h.clears
}
// A habit stays within 0.6 and 1.5 of what everybody starts with, and below what makes no sense: a leg more than straight, a spot
// off the sole, a foot that only comes down. A size of the balance stays within half and twice the usual.
within :: proc(i:int,v:f64)->f64 {
    usual:=WAYS
    if i>=HABIT_COUNT do return clamp(v,0.5*habit(&usual,i)^,2*habit(&usual,i)^)
    most:=[HABIT_COUNT]f64{6=1,7=0.998,8=0.85}
    high:=1.5*habit(&usual,i)^
    if most[i]>0 do high=min(high,most[i])
    return clamp(v,0.6*habit(&usual,i)^,high)
}

// Grounds it practises on. The others it meets only when it is judged, and there from starts it never practised.
PRACTISED :: bit_set[Section]{.Level,.Up,.Wet,.Shoves}
JUDGED_FROM :: 50 // the first start of the judging for the curve. Practice uses 0 to 39
FINAL_FROM :: 60 // and of the last word, `track judge`: looked at once before and once after

Outcome :: struct {
    using tried:Tried,
    work,extra:f64, // joules its drives gave, and what it gained beyond them: above 0 is energy from nowhere
    short:[bodies.TURNS]f64, // seconds each joint of a leg could not give what was asked
    skid:f64, // seconds of its weight that the wet part did not hold
    too_weak,too_slow:[bodies.TURNS]f64, // `short` apart by why, see Plan_Ride
    clock,missed,before:f64, // seconds it lived; the seconds of push the body missed in them; and in the second that ended a second before its end
}
// More speed for each joule a metre; less asked of slippery ground than it holds; or more starts through, and only then cheaper.
Aim :: enum { Worth, Grip, Through }
Batch :: struct { file:string, habits:Ways, kinds:[]Section, first,starts,sub:int, target,dt:f64, rides:[]Outcome, next:int, slippery:f64, aim:Aim }

// Speeds asked for at once, when there are several: every ground from every start at each. The rides then lie speed by speed.
speeds_now:[]f64
per_speed :: proc(b:^Batch)->int { return len(b.kinds)*b.starts }
speeds_in :: proc(b:^Batch)->int { return max(len(b.rides)/max(per_speed(b),1),1) }
asked_at :: proc(b:^Batch,n:int)->f64 { return speeds_now[n] if n<len(speeds_now) else b.target }

rate :: proc(b:^Batch,count:int) {
    b.next=0
    b.rides=make([]Outcome,max(len(speeds_now),1)*len(b.kinds)*b.starts)
    threads:=make([]^thread.Thread,count,context.temp_allocator)
    for &t in threads do t=thread.create_and_start_with_data(b,proc(data:rawptr) {
        b:=cast(^Batch)data
        has :: proc(k:^Plan_Ride,w:^physics.World)->f64 {
            s:=bodies.seen(&k.m,w,M)
            return k.m.mass*((s.speed.x*s.speed.x+s.speed.y*s.speed.y+s.speed.z*s.speed.z)/2+bodies.GRAVITY*s.at.z)
        }
        for {
            i:=sync.atomic_add(&b.next,1)
            if i>=len(b.rides) do return
            target:=asked_at(b,i/per_speed(b))
            kind,start:=b.kinds[(i/b.starts)%len(b.kinds)],b.first+i%b.starts
            w:physics.World
            check(physics.init(&w,{gravity={0,0,-9.8*M},metre=M,sub_steps=b.sub})==.None,"world")
            defer physics.destroy(&w)
            line,from,to:=lay(&w,kind,target,start)
            k:=new(Plan_Ride)
            defer { bodies.destroy(&k.b); free(k) }
            k.habits,k.balance=b.habits.habits,b.habits.balance
            k.slippery=b.slippery
            body:=ready_plan(k,&w,b.file,kind,from,to,target,start,b.dt)
            had,book:=has(k,&w),k.m.book
            r:=&b.rides[i]
            r.tried=judge(&body,&w,kind,line,from,to,1,b.dt)
            now:=k.m.book
            r.work=now.work-book.work
            r.extra=has(k,&w)-had-(r.work-(now.taken-book.taken)+(now.springs-book.springs))
            r.short=k.m.weakest
            r.too_weak,r.too_slow,r.clock,r.missed,r.before=k.too_weak,k.too_slow,k.clock,k.missed,missed_before(k,b.dt)
            r.skid=k.skid/(k.m.mass*bodies.GRAVITY)
            free_all(context.temp_allocator)
        }
    })
    for t in threads do thread.destroy(t)
}

Sum :: struct { runs,through:int, metres,seconds,joules,work,extra,skid:f64, short,too_weak,too_slow:[bodies.TURNS]f64, clock,missed,before:f64, fell:int }
sum_of :: proc(rides:[]Outcome)->(s:Sum) {
    for r in rides {
        s.runs+=1
        if r.end==.Through do s.through+=1
        s.metres,s.seconds,s.joules=s.metres+r.metres,s.seconds+r.seconds,s.joules+r.joules
        s.work,s.extra=s.work+r.work,s.extra+max(r.extra,0)
        s.skid+=r.skid
        s.short+=r.short
        s.too_weak+=r.too_weak
        s.too_slow+=r.too_slow
        s.clock,s.missed=s.clock+r.clock,s.missed+r.missed
        if r.end!=.Through do s.fell,s.before=s.fell+1,s.before+r.before
    }
    return
}
speed_of :: proc(s:Sum)->f64 { return s.metres/max(s.seconds,1e-9) }
cost_of :: proc(s:Sum)->f64 { return s.joules/max(s.metres,1e-9) } // joules a metre
// Metres a second for each joule a metre: one percent faster counts as one percent cheaper.
worth_of :: proc(s:Sum)->f64 { return speed_of(s)/max(cost_of(s),1e-9) }
// Seconds of its weight in ten metres that the ground did not hold.
slip_of :: proc(s:Sum)->f64 { return 10*s.skid/max(s.metres,1e-9) }

// Is the tried one better than the kept one, ridden from the same starts? Gives why not.
better :: proc(kept,tried:^Batch,margin:f64)->(yes:bool,why:string) {
    worth_a,worth_b:f64 // the mean over the speeds: no speed pays for another by being walked longer
    many:=speeds_in(kept)
    for n in 0..<many {
        for kind,i in kept.kinds {
            at:=n*per_speed(kept)+i*kept.starts
            a,b:=sum_of(kept.rides[at:][:kept.starts]),sum_of(tried.rides[at:][:kept.starts])
            names:=NAMES
            if b.through<a.through do return false,fmt.tprintf("falls more on %s",names[kind]) if many==1 else fmt.tprintf("falls more on %s at %.1f m/s",names[kind],asked_at(kept,n))
        }
        worth_a+=worth_of(sum_of(kept.rides[n*per_speed(kept):][:per_speed(kept)]))/f64(many)
        worth_b+=worth_of(sum_of(tried.rides[n*per_speed(kept):][:per_speed(kept)]))/f64(many)
    }
    a,b:=sum_of(kept.rides),sum_of(tried.rides)
    if b.extra>0.05*b.work do return false,fmt.tprintf("%.0f J from nowhere, of %.0f J worked",b.extra,b.work)
    if kept.aim==.Through {
        if b.through>a.through do return true,""
        if !(cost_of(b)<cost_of(a)*(1-margin)) do return false,"no more through and no cheaper"
        return true,""
    }
    if kept.aim==.Grip {
        // A careful walk: it asks less of the ground, and is not much slower for it.
        if speed_of(b)<0.9*speed_of(a) do return false,"too slow"
        if !(slip_of(b)<slip_of(a)*(1-margin)) do return false,fmt.tprintf("slips no less, %.3f after %.3f",slip_of(b),slip_of(a))
        return true,""
    }
    // More starts through, on no ground fewer, at no worse a price: that is better by itself.
    if b.through>a.through && worth_b>=worth_a*(1-margin) do return true,""
    if !(worth_b>worth_a*(1+margin)) do return false,"no better"
    return true,""
}

practised:=PRACTISED // the grounds of this run
table :: proc(title:string,b:^Batch) {
    names:=NAMES
    many:=speeds_in(b)
    for n in 0..<many {
    if many>1 do fmt.printf("%s, asked for %.1f m/s\n%-22s through | m/s   | J/m    | from nowhere\n",title,asked_at(b,n),"ground")
    else do fmt.printf("%s\n%-22s through | m/s   | J/m    | from nowhere\n",title,"ground")
    for kind,i in b.kinds {
        s:=sum_of(b.rides[n*per_speed(b)+i*b.starts:][:b.starts])
        fmt.printf("%-22s %3d / %d | %5.2f | %6.0f | %5.1f %% of the work%s\n",names[kind],s.through,s.runs,speed_of(s),cost_of(s),100*s.extra/max(s.work,1e-9),"" if kind in practised else "   (never practised)")
        // Seconds times the part missing, as a part of the time walked: a joint that gave half for a tenth of the time is short 5 %.
        for v,k in s.short do if v>0.005*s.clock do fmt.printf("    joint %d of a leg was short %.1f %% of the time: too slow %.1f s, too weak %.1f s, of %.0f s\n",k+1,100*v/s.clock,s.too_slow[k],s.too_weak[k],s.clock)
        fmt.printf("    the body missed %.1f %% of its push",100*s.missed/max(s.clock,1e-9))
        if s.fell>0 do fmt.printf("; in the second before the last of its %d falls, %.1f %%",s.fell,100*s.before/f64(s.fell))
        fmt.println()
    }
    s:=sum_of(b.rides[n*per_speed(b):][:per_speed(b)])
    fmt.printf("%-22s %3d / %d | %5.2f | %6.0f | %5.1f %%\n","all of it",s.through,s.runs,speed_of(s),cost_of(s),100*s.extra/max(s.work,1e-9))
    }
    if many>1 {
        s:=sum_of(b.rides)
        fmt.printf("%-22s %3d / %d |       | %6.0f | %5.1f %%\n","all speeds",s.through,s.runs,cost_of(s),100*s.extra/max(s.work,1e-9))
    }
}

habits_line :: proc(h:Ways)->string {
    return fmt.tprintf("habits: {{stays: [%.4f, %.4f], swings: [%.4f, %.4f], keeps: %.4f, gathers: %.4f, rolls: %.4f, straight: %.4f, rises: %.4f, clears: %.4f}},",
        h.stays[0],h.stays[1],h.swings[0],h.swings[1],h.keeps,h.gathers,h.rolls,h.straight,h.rises,h.clears)
}
balance_line :: proc(h:Ways)->string {
    n:=h.balance
    return fmt.tprintf("balance: {{late: %.4f, minds: %.4f, across: %.4f, beside: %.4f, before: %.4f, quick: %.4f}},",n.late,n.minds,n.across,n.beside,n.before,n.quick)
}
// The body's text again, with these habits in it: a body like any other for `track try` and `track course`.
with_habits :: proc(text:string,h:Ways)->(out:string,ok:bool) {
    b:=strings.builder_make(context.temp_allocator)
    lines:=strings.split_lines(strings.trim_right_space(text),context.temp_allocator)
    if strings.trim_space(lines[len(lines)-1])!="}" do return
    for line,i in lines {
        if strings.has_prefix(strings.trim_space(line),"habits:") do continue // the ones it came with
        if h.balance!=bodies.NATURE && strings.has_prefix(strings.trim_space(line),"balance:") do continue
        if i==len(lines)-1 {
            fmt.sbprintf(&b,"\t%s\n",habits_line(h))
            if h.balance!=bodies.NATURE do fmt.sbprintf(&b,"\t%s\n",balance_line(h)) // shortcut: a balance over several lines in the file is not replaced, write it on one line
        }
        fmt.sbprintf(&b,"%s\n",line)
    }
    return strings.to_string(b),true
}
write_body :: proc(from,to:string,h:Ways) {
    text,err:=os.read_entire_file(from,context.temp_allocator)
    check(err==nil,"can't read",from)
    out,ok:=with_habits(string(text),h)
    check(ok,"the file must end with a line that is only }")
    check(os.write_entire_file(to,transmute([]u8)out)==nil,"can't write",to)
}

PRACTICE_USAGE :: "usage: track practice|spread|judge FILE.json5 [target=1.4] [speeds=1.4,3,5] [rounds=30] [ground=N] [grounds=N,N] [balance=1] [from=60] [grip=0.17] [aim=worth|grip|through] [step=0.05] [margin=0.01] [starts=4] [judge=10] [seed=1] [hz=240] [sub=4] [threads=2] [out=FILE.json5] [log=FILE.csv]"

Practice_Mode :: enum { Practice, Spread, Judge }

run_practice :: proc(args:[]string,mode:Practice_Mode) {
    check(len(args)>0 && strings.has_suffix(args[0],".json5"),PRACTICE_USAGE)
    file:=args[0]
    target,step,margin,hz:=1.4,0.05,0.01,240.0
    rounds,starts,every,sub,count:=30,4,10,4,2
    seed:=u64(1)
    only,slippery,aim:=-1,0.0,Aim.Worth
    chosen:bit_set[Section]
    ways:=HABIT_COUNT
    final:=FINAL_FROM // starts looked at once are used up: the next last word takes others
    slash:=max(strings.last_index_byte(file,'/'),strings.last_index_byte(file,'\\'))
    name:=strings.trim_suffix(file[slash+1:],".json5")
    out,log:=fmt.aprintf("build/%s-practised.json5",name),fmt.aprintf("build/%s-practice.csv",name)
    for s in args[1:] {
        key,_,value:=strings.partition(s,"=")
        n,ok:=strconv.parse_f64(value)
        whole:=ok && n>=0 && n==math.floor(n)
        switch key {
        case "target": check(ok && n>0 && n<=80,"expected 0 < target <= 80 m/s"); target=n
        case "speeds":
            // Several at once, as 1.4,3,5: a change must hold at each.
            list:[dynamic]f64
            for part in strings.split(value,",",context.temp_allocator) {
                v,fine:=strconv.parse_f64(part)
                check(fine && v>0 && v<=80,"expected speeds=N,N,... each above 0 and at most 80 m/s")
                append(&list,v)
            }
            speeds_now=list[:]
            target=list[0]
        case "step": check(ok && n>0 && n<=0.3,"expected 0 < step <= 0.3, the part a habit is changed by"); step=n
        case "margin": check(ok && n>=0 && n<1,"expected 0 <= margin < 1"); margin=n
        case "hz": check(ok && n>=20 && n<=960,"expected 20 to 960 Hz"); hz=n
        case "rounds": check(whole && n<=100000,"expected rounds from 0 to 100000"); rounds=int(n)
        case "starts": check(whole && n>=1 && n<=10,"expected 1 to 10 starts"); starts=int(n)
        case "judge": check(whole && n>=1,"expected judge=N, every N rounds"); every=int(n)
        case "sub": check(whole && n>=1 && n<=64,"expected sub from 1 to 64"); sub=int(n)
        case "threads": check(whole && n>=1 && n<=64,"expected threads from 1 to 64"); count=int(n)
        case "seed": check(whole,"expected a whole seed"); seed=u64(n)
        case "out": check(strings.has_suffix(value,".json5"),"out= must end in .json5"); out=value
        case "log": log=value
        case "from": check(whole && n>=60 && n<=1000,"expected from=N, the first start of the last word, 60 or more"); final=int(n)
        case "ground": check(whole && n<len(Section),"expected ground=N, 0 to 9 as the course numbers them"); only=int(n)
        case "grounds":
            // Several, as 0,1,9: these and no others are practised.
            for part in strings.split(value,",",context.temp_allocator) {
                g,fine:=strconv.parse_int(part)
                check(fine && g>=0 && g<len(Section),"expected grounds=N,N,... each 0 to 9 as the course numbers them")
                chosen+={Section(g)}
            }
        case "balance": check(value=="0" || value=="1","expected balance=0 or 1"); ways=WAY_COUNT if value=="1" else HABIT_COUNT
        case "grip": check(ok && n>0 && n<=2,"expected 0 < grip <= 2, of the wet ground"); slippery=n
        case "aim": check(value=="worth" || value=="grip" || value=="through","expected aim=worth, grip or through"); aim=.Grip if value=="grip" else .Through if value=="through" else .Worth
        case: check(false,PRACTICE_USAGE)
        }
    }
    // What it comes with.
    kept:Ways
    {
        b:bodies.Body
        text,err:=os.read_entire_file(file,context.temp_allocator)
        check(err==nil,"can't read",file)
        problem:=bodies.read(&b,text)
        check(problem.text=="",file,problem.text)
        kept={habits=b.plan.habits,balance=b.plan.balance}
        bodies.destroy(&b)
    }
    all,some:[dynamic]Section
    for k in Section {
        append(&all,k)
        if (only<0 && chosen=={} && k in PRACTISED) || int(k)==only || k in chosen do append(&some,k)
    }
    practised={}
    for k in some do practised+={k}
    dt:=1/hz
    judged:=Batch{file=file,habits=kept,kinds=all[:],first=JUDGED_FROM,starts=starts,sub=sub,target=target,dt=dt}

    if mode==.Spread {
        // Today's walk from other starts each time: how much the numbers differ with nothing changed.
        fmt.printf("%s asked for %.2f m/s, %d starts a ground, %.0f Hz\nstarts    through | m/s    | J/m    | m/s for each J/m\n",file,target,starts,hz)
        sets:=max(rounds,2)
        worth,fast,cheap:=make([]f64,sets),make([]f64,sets),make([]f64,sets)
        for n in 0..<sets {
            b:=Batch{file=file,habits=kept,kinds=some[:],first=(n*starts)%40,starts=starts,sub=sub,target=target,dt=dt}
            rate(&b,count)
            s:=sum_of(b.rides)
            worth[n],fast[n],cheap[n]=worth_of(s),speed_of(s),cost_of(s)
            fmt.printf("%2d to %2d  %3d / %d | %6.3f | %6.1f | %.5f\n",b.first,b.first+starts-1,s.through,s.runs,fast[n],cheap[n],worth[n])
            delete(b.rides)
        }
        units:=[3]string{"m/s","J/m","m/s for each J/m"}
        for list,i in ([3][]f64{fast,cheap,worth}) {
            mean,sd,low,high:=0.0,0.0,list[0],list[0]
            for v in list do mean,low,high=mean+v/f64(sets),min(low,v),max(high,v)
            for v in list do sd+=(v-mean)*(v-mean)/f64(sets-1)
            fmt.printf("%-18s mean %.5g, from %.5g to %.5g, spread (standard deviation) %.2f %% of the mean\n",units[i],mean,low,high,100*math.sqrt(sd)/mean)
        }
        rate(&judged,count)
        table(fmt.tprintf("judging grounds, starts %d to %d",JUDGED_FROM,JUDGED_FROM+starts-1),&judged)
        return
    }

    if mode==.Judge {
        // The last word: from starts neither practice nor the curve has used. Once before and once after, not in between.
        judged.first=final
        rate(&judged,count)
        table(fmt.tprintf("%s asked for %.2f m/s, starts %d to %d",file,target,final,final+starts-1),&judged)
        fmt.println(habits_line(kept))
        if kept.balance!=bodies.NATURE do fmt.println(balance_line(kept))
        return
    }

    dice:=seed*7919+17
    roll :: proc(dice:^u64)->f64 {
        dice^=dice^*6364136223846793005+1442695040888963407
        return f64(u32((dice^~(dice^>>31))>>40))/(1<<24)
    }
    nowhere :: proc(s:Sum)->f64 { return 100*s.extra/max(s.work,1e-9) }
    fresh:=!os.exists(log)
    record,opened:=os.open(log,{.Write,.Create,.Append})
    check(opened==nil,"can't write",log)
    defer os.close(record)
    if fresh do fmt.fprintln(record,"round,changed,kept,speed,cost,worth,through,nowhere,judged_speed,judged_cost,judged_through,judged_nowhere")
    rate(&judged,count)
    table("before, for the curve",&judged)
    first:=sum_of(judged.rides)
    fmt.fprintf(record,"0,,,,,,,,%.4f,%.2f,%d,%.3f\n",speed_of(first),cost_of(first),first.through,nowhere(first))
    again,way:=-1,0.0 // what was kept last is tried once more, the same way
    names:=HABIT_NAMES
    // Starts come in sets of `starts`. A set stays until something is kept or six rounds brought nothing: so the kept walk is
    // walked once a set, not once a round.
    set,stale:=int(seed)%5,0
    a:Batch
    have:=false
    batch :: proc(file:string,h:Ways,kinds:[]Section,set,starts,sub:int,target,dt:f64)->Batch {
        return {file=file,habits=h,kinds=kinds,first=(set*starts)%40,starts=starts,sub=sub,target=target,dt=dt}
    }
    refused:[2*WAY_COUNT]bool // changes of one habit that this set of starts has turned down already
    for round in 1..=rounds {
        tried:=kept
        changed:=strings.builder_make(context.temp_allocator)
        single:=-1
        // The same single change from the same starts gives the same again: another is drawn, up to twenty times.
        for _ in 0..<20 {
            tried=kept
            strings.builder_reset(&changed)
            which,sign:=again,way
            many:=1 if again>=0 || roll(&dice)<0.5 else 2
            for n in 0..<many {
                if which<0 do which,sign=int(roll(&dice)*f64(ways))%ways,(1 if roll(&dice)<0.5 else -1)
                p:=habit(&tried,which)
                p^=within(which,p^*(1+sign*step))
                fmt.sbprintf(&changed,"%s%s %s",(" and " if n>0 else ""),names[which],("up" if sign>0 else "down"))
                again,way=which,sign
                which=-1
            }
            single=2*again+(1 if way>0 else 0) if many==1 else -1
            if single<0 || !refused[single] do break
            again=-1
        }
        if !have {
            a=batch(file,kept,some[:],set,starts,sub,target,dt)
            a.slippery,a.aim=slippery,aim
            refused={}
            rate(&a,count)
            have=true
        }
        b:=batch(file,tried,some[:],set,starts,sub,target,dt)
        b.slippery,b.aim=slippery,aim
        rate(&b,count)
        yes,why:=better(&a,&b,margin)
        if single>=0 && !yes do refused[single]=true
        sa,sb:=sum_of(a.rides),sum_of(b.rides)
        if yes {
            // Luck adds up: what passed walks once more from other starts, and is kept only if it is no worse there.
            a2,b2:=batch(file,kept,some[:],set+1,starts,sub,target,dt),batch(file,tried,some[:],set+1,starts,sub,target,dt)
            a2.slippery,a2.aim,b2.slippery,b2.aim=slippery,aim,slippery,aim
            rate(&a2,count)
            rate(&b2,count)
            yes,why=better(&a2,&b2,-1e-9)
            if !yes do why=fmt.tprintf("better, but from other starts: %s",why)
            delete(a2.rides)
            if yes {
                delete(a.rides)
                a,set,stale=b2,set+1,0
                refused={}
                kept=tried
            } else do delete(b2.rides)
        }
        if aim==.Grip do fmt.printf("%3d %-44s %5.2f m/s, slips %.3f, was %5.2f and %.3f: %s\n",round,strings.to_string(changed),speed_of(sb),slip_of(sb),speed_of(sa),slip_of(sa),("kept" if yes else why))
        else do fmt.printf("%3d %-44s %5.2f m/s %6.0f J/m, was %5.2f and %6.0f: %s\n",round,strings.to_string(changed),speed_of(sb),cost_of(sb),speed_of(sa),cost_of(sa),("kept" if yes else why))
        now:=sum_of(a.rides)
        fmt.fprintf(record,"%d,%s,%v,%.4f,%.2f,%.6f,%d,%.3f",round,strings.to_string(changed),yes,speed_of(now),cost_of(now),worth_of(now),now.through,nowhere(now))
        delete(b.rides)
        if !yes {
            again=-1
            stale+=1
            if stale>=6 {
                delete(a.rides)
                set,stale,have=set+1,0,false
            }
        }
        if round%every==0 || round==rounds {
            delete(judged.rides)
            judged.habits=kept
            rate(&judged,count)
            s:=sum_of(judged.rides)
            fmt.fprintf(record,",%.4f,%.2f,%d,%.3f",speed_of(s),cost_of(s),s.through,nowhere(s))
        }
        fmt.fprintln(record)
        write_body(file,out,kept) // each round: it may be stopped at any time, and goes on from this file
        free_all(context.temp_allocator)
    }
    table("after, for the curve",&judged)
    // What holds it back now: the joints that could not give what was asked, on the level.
    b:bodies.Body
    text,_:=os.read_entire_file(file,context.temp_allocator)
    bodies.read(&b,text)
    short:[bodies.TURNS]f64
    seconds:=0.0
    for r,i in judged.rides do if judged.kinds[(i/judged.starts)%len(judged.kinds)]==.Level {
        seconds+=r.seconds
        for v,k in r.short do short[k]+=v
    }
    fmt.printf("on the level, of %.0f s: ",seconds)
    any:=false
    for v,k in short do if v>0.02*seconds {
        fmt.printf("joint %d of a leg was short for %.1f s; ",k+1,v)
        any=true
    }
    fmt.println("" if any else "no joint was short for long: balance, grip or the habits' limits decide")
    for r,i in judged.rides do if r.end!=.Through {
        names:=NAMES
        fmt.printf("  %s, start %d: %v after %.0f m%s%s\n",names[judged.kinds[(i/judged.starts)%len(judged.kinds)]],JUDGED_FROM+i%judged.starts,r.end,r.at,(", " if r.why!="" else ""),r.why)
    }
    if kept.balance!=bodies.NATURE do fmt.println(balance_line(kept))
    fmt.printf("%s\nwritten to %s; `track try %s speed=%.1f` says which joint gives out first\n",habits_line(kept),out,out,target)
}
