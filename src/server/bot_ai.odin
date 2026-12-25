// SPDX-License-Identifier: GPL-2.0-or-later
package server

import b "../bots"
import "../core"
import "../vm"

Bot_Goal :: struct {
    origin: Vec, area: i32, mins,maxs: Vec,
    entity,number,flags,item: i32,
}
pack_goal :: proc(g: b.Goal) -> Bot_Goal {
    return {g.origin,i32(g.area),g.mins,g.maxs,i32(g.entity),i32(g.number),i32(g.flags),i32(g.item)}
}
read_goal :: proc(m: ^vm.Module,addr: i32) -> (goal: b.Goal,err: core.Kind) {
    g := pointer(m,addr,Bot_Goal) or_return
    return {g.origin,int(g.area),g.mins,g.maxs,int(g.entity),int(g.number),int(g.flags),int(g.item)},.None
}

goal_service :: proc(s: ^Server,m: ^vm.Module,a: [16]i32,lib: ^b.Library) -> (result: i32,err: core.Kind) {
    op,x,y,z := a[0],a[1],a[2],a[3]
    pool := &lib.ai.goals
    gs := b.lookup(pool,int(x))
    switch op {
    case 546:
        id := b.allocate(pool)
        if id!=0 do pool[id].client = int(x)
        return i32(id),.None
    case 547: b.release(pool,int(x))
    case 532: return 0,put_text(m,y,z,b.goal_name(lib,int(x)))
    case 537:
        p := pointer(m,x,Vec) or_return
        g := read_goal(m,y) or_return
        return i32(b.touching(p^,g)),.None
    case 538:
        eye := pointer(m,y,Vec) or_return
        g := read_goal(m,a[4]) or_return
        return i32(b.missing_item(lib,int(x),eye^,g)),.None
    case 539:
        name := guest_string(m,y) or_return
        out := pointer(m,z,Bot_Goal) or_return
        g,ok := b.level_goal(lib,int(x),name)
        if !ok do return -1,.None
        out^ = pack_goal(g)
        return i32(g.number),.None
    case 541: b.init_items(lib,number(s,"g_gametype"))
    case 542: b.update_items(lib)
    case 567,568:
        dst := pointer(m,y,Bot_Goal) or_return
        name := ""
        if op==568 do name = guest_string(m,x) or_return
        camp := op==567 ? max(int(x),0) : -1
        g,ok := b.location_goal(&lib.nav,name,camp)
        if ok {
            dst^ = pack_goal(g)
            return op==567 ? i32(camp+1) : 1,.None
        }
    case:
        if gs==nil do return 0,.None
        switch op {
        case 525: b.reset_goals(gs)
        case 526: gs.avoid = {}
        case 527:
            g := read_goal(m,y) or_return
            b.push_goal(gs,g)
        case 528: b.pop_goal(gs)
        case 529: gs.top = 0
        case 530,531,545: // Developer diagnostics and optional training file output.
        case 533,534:
            out := pointer(m,y,Bot_Goal) or_return
            g,ok := b.get_goal(gs,int(op-533))
            if ok do out^ = pack_goal(g)
            return i32(ok),.None
        case 535,536:
            p := pointer(m,y,Vec) or_return
            inv := pointer(m,z,b.Inventory) or_return
            g: b.Goal
            ltg: ^b.Goal
            limit := f32(-1)
            if op==536 {
                limit = transmute(f32)a[6]
                if a[5]!=0 {
                    g = read_goal(m,a[5]) or_return
                    ltg = &g
                }
            }
            return i32(b.choose_goal(lib,gs,p^,inv,int(a[4]),ltg,limit)),.None
        case 540: return transmute(i32)b.avoid_time(lib,gs,int(y)),.None
        case 543:
            path := guest_string(m,y) or_return
            return i32(!b.load_weights(lib,&gs.weights,path)),.None
        case 544: b.free_weights(&gs.weights)
        case 565:
            other,child := b.lookup(pool,int(y)),b.lookup(pool,int(z))
            if other!=nil && child!=nil do b.interbreed(&gs.weights,&other.weights,&child.weights)
        case 566: b.mutate(lib,&gs.weights)
        case 571: b.remove_avoid(gs,int(y))
        case 573: b.avoid_goal(lib,gs,int(y),transmute(f32)z)
        }
    }
    return 0,.None
}

Bot_Move_Init :: struct {
    origin,velocity,offset: Vec, entity,client: i32, think: f32, presence: i32, view: Vec, flags: i32,
}
#assert(size_of(Bot_Goal)==56 && size_of(Bot_Move_Init)==68 && size_of(b.Move_Result)==52 && size_of(b.Input)==40)

steering_service :: proc(s: ^Server,m: ^vm.Module,a: [16]i32,lib: ^b.Library) -> (result: i32,err: core.Kind) {
    op,x,y,z := a[0],a[1],a[2],a[3]
    moves,fights := &lib.ai.moves,&lib.ai.fights
    id := int(x)
    ms := b.lookup(moves,id)
    switch op {
    case 548: if ms!=nil do ms^ = {}
    case 549:
        dst := pointer(m,x,b.Move_Result) or_return
        ms = b.lookup(moves,int(y))
        if ms==nil || z==0 do dst^ = {failure=1}
        else {
            g := read_goal(m,z) or_return
            dst^ = b.move_goal(lib,ms,g,int(a[4]),dst)
        }
    case 550:
        dir := pointer(m,y,Vec) or_return
        return i32(ms!=nil && b.move_direction(lib,ms,dir^,transmute(f32)z,int(a[4]))),.None
    case 551,552: if ms!=nil do b.reset_avoid(ms,op==552)
    case 553:
        p := pointer(m,x,Vec) or_return
        return i32(b.reach_area(lib,p^,int(y))),.None
    case 554,572:
        out := pointer(m,a[5],Vec) or_return
        target: Vec
        ok := false
        if op==572 {
            p := pointer(m,x,Vec) or_return
            g := read_goal(m,z) or_return
            target,ok = b.visible_position(lib,p^,int(y),g,int(a[4]))
        } else if ms!=nil && y!=0 {
            g := read_goal(m,y) or_return
            target,ok = b.view_target(&lib.nav,ms,g,int(z),transmute(f32)a[4])
        }
        if ok do out^ = target
        return i32(ok),.None
    case 555: return i32(b.allocate(moves)),.None
    case 556: b.release(moves,id)
    case 557:
        v := pointer(m,y,Bot_Move_Init) or_return
        if ms!=nil do b.init_move(ms,{v.origin,v.velocity,v.offset,int(v.entity),int(v.client),v.think,v.presence,v.view,int(v.flags)})
    case 558:
        inv := pointer(m,y,b.Inventory) or_return
        if w:=b.lookup(fights,id); w!=nil do return i32(b.choose_weapon(lib,w,inv)),.None
    case 559:
        out := pointer(m,z,b.Weapon) or_return
        if y>=0 && y<len(lib.ai.weapons) do out^ = lib.ai.weapons[y]
    case 560:
        path := guest_string(m,y) or_return
        w := b.lookup(fights,id)
        return i32(w==nil || !b.load_weights(lib,w,path)),.None
    case 561: return i32(b.allocate(fights)),.None
    case 562: b.release(fights,id)
    case 563: // No transient weapon state.
    case 564:
        if id<3 || id>256 do return 0,.None
        ranks := bot_array(m,y,x,f32) or_return
        first := pointer(m,z,i32) or_return
        second := pointer(m,a[4],i32) or_return
        child := pointer(m,a[5],i32) or_return
        i,j,k,ok := b.genetic_selection(lib,ranks)
        first^,second^,child^ = i32(i),i32(j),i32(k)
        return i32(ok),.None
    case 574:
        if ms!=nil {
            spot := b.Spot{kind=int(a[4]),radius=transmute(f32)z}
            if spot.kind!=0 {
                p := pointer(m,y,Vec) or_return
                spot.origin = p^
            }
            b.avoid_spot(ms,spot)
        }
    }
    return 0,.None
}

action_service :: proc(s: ^Server,m: ^vm.Module,a: [16]i32,lib: ^b.Library) -> (result: i32,err: core.Kind) {
    op,x,y,z := a[0],a[1],a[2],a[3]
    id := int(x)
    bi := b.input(lib,id)
    if bi==nil do return 0,.None
    switch op {
    case 400..=402:
        text := guest_string(m,y) or_return
        if op==402 do b.command(lib,id,text)
        else do b.say(lib,id,text,op==401)
    case 403: b.action(bi,y)
    case 404..=415:
        flags := [?]i32{b.GESTURE,b.TALK,b.ATTACK,b.USE,b.RESPAWN,b.CROUCH_ACTION,b.MOVE_UP,b.MOVE_DOWN,b.FORWARD,b.BACK,b.LEFT,b.RIGHT}
        b.action(bi,flags[op-404])
    case 416: bi.weapon = y
    case 417: b.action(bi,b.JUMP)
    case 418: b.action(bi,b.DELAYED_JUMP)
    case 419,420:
        v := pointer(m,y,Vec) or_return
        if op==419 do b.move_input(bi,v^,transmute(f32)z)
        else do bi.view = v^
    case 422:
        out := pointer(m,z,b.Input) or_return
        bi.think = transmute(f32)y
        out^ = bi^
    case 423: b.reset_input(bi)
    }
    return 0,.None
}
