// SPDX-License-Identifier: GPL-2.0-or-later
// Derived from be_ai_weight.c and be_ai_weap.c.
// Copyright (C) 1999-2005 Id Software, Inc.
package bots

import "core:strings"

Inventory :: [256]i32
Rule :: struct {
    index, threshold, child, sibling: int,
    balance: bool,
    value, low, high: f32,
}
Weights :: struct {
    order: [dynamic]string,
    indices: [dynamic]int,
    roots: map[string]int,
    rules: [dynamic]Rule,
}

free_weights :: proc(w: ^Weights) {
    for k in w.order do delete(k)
    delete(w.indices)
    delete(w.roots)
    delete(w.order)
    delete(w.rules)
    w^ = {}
}

parse_weight :: proc(s: ^Source,w: ^Weights,depth: int) -> int {
    if depth>=32 do return 0
    braces := check(s,"{")
    id := len(w.rules)
    if check(s,"return") {
        node := Rule{threshold=999999,balance=check(s,"balance")}
        if node.balance && !expect(s,"(") do return 0
        value,ok := float_token(s)
        if !ok do return 0
        node.low,node.high,node.value = abs(value),abs(value),abs(value)
        if node.balance {
            if !expect(s,",") do return 0
            a,first := float_token(s)
            if !first || !expect(s,",") do return 0
            b,second := float_token(s)
            if !second || !expect(s,")") do return 0
            node.low,node.high = abs(a),abs(b)
        }
        if !expect(s,";") do return 0
        append(&w.rules,node)
    } else {
        if !expect(s,"switch") || !expect(s,"(") do return 0
        index,ok := integer_token(s)
        if !ok || index>=256 || !expect(s,")") || !expect(s,"{") do return 0
        last := 0
        fallback := false
        for !check(s,"}") {
            threshold := 999999
            if check(s,"default") {
                if fallback do return 0
                fallback = true
            } else {
                if !expect(s,"case") do return 0
                threshold,ok = integer_token(s)
                if !ok do return 0
            }
            if !expect(s,":") do return 0
            branch := len(w.rules)
            if last!=0 do w.rules[last].sibling = branch
            last = branch
            append(&w.rules,Rule{index=index,threshold=threshold})
            child := parse_weight(s,w,depth+1)
            if child==0 do return 0
            if w.rules[child].child==0 && w.rules[child].sibling==0 {
                leaf := pop(&w.rules)
                leaf.index,leaf.threshold = index,threshold
                w.rules[branch] = leaf
            } else do w.rules[branch].child = child
        }
        if !fallback {
            if last!=0 do w.rules[last].sibling = len(w.rules)
            append(&w.rules,Rule{index=index,threshold=999999})
        }
    }
    if braces && !expect(s,"}") do return 0
    return id
}

load_weights :: proc(lib: ^Library,dst: ^Weights,path: string) -> bool {
    s: Source
    defer destroy(&s)
    if !load(&s,lib,path) do return false
    w: Weights
    defer free_weights(&w)
    append(&w.rules,Rule{})
    for s.cursor<len(s.tokens) && len(w.order)<128 {
        if !expect(&s,"weight") do return false
        name,ok := string_token(&s)
        if !ok do return false
        root := parse_weight(&s,&w,0)
        if root==0 do return false
        // Duplicate names still consume draws when iterating the program.
        key := strings.clone(name)
        if name not_in w.roots do w.roots[key] = root
        append(&w.order,key)
        append(&w.indices,root)
    }
    free_weights(dst)
    dst^,w = w,{}
    return true
}

weight :: proc(lib: ^Library,w: ^Weights,inventory: ^Inventory,id: int,undecided := false) -> f32 {
    if id<=0 || id>=len(w.rules) do return 0
    current := id
    for {
        r := w.rules[current]
        x := int(inventory[r.index])
        if x<r.threshold {
            if r.child!=0 do return weight(lib,w,inventory,r.child,undecided)
            if undecided do return r.low+random(lib)*(r.high-r.low)
            return r.value
        }
        if r.sibling==0 do return r.value
        n := w.rules[r.sibling]
        if x<n.threshold {
            a,b := r.value,n.value
            if r.child!=0 do a = weight(lib,w,inventory,r.child,undecided)
            else if undecided do a = r.low+random(lib)*(r.high-r.low)
            // Only the first subtree uses randomized recursion in C.
            if n.child!=0 do b = weight(lib,w,inventory,n.child,false)
            else if undecided do b = n.low+random(lib)*(n.high-n.low)
            if n.threshold==999999 do return b
            scale := f32(x-r.threshold)/f32(n.threshold-r.threshold)
            return (1-scale)*a+scale*b
        }
        current = r.sibling
    }
}

mutate :: proc(lib: ^Library,w: ^Weights) {
    for &r in w.rules {
        if !r.balance do continue
        scale := random(lib)<0.01 ? f32(1) : f32(0.5)
        r.value = f32(f64(r.value)+crandom(lib)*f64(r.high-r.low)*f64(scale))
        r.low,r.high = min(r.low,r.value),max(r.high,r.value)
    }
}

interbreed :: proc(a,b,dst: ^Weights) -> bool {
    if len(a.rules)!=len(b.rules) || len(a.rules)!=len(dst.rules) do return false
    for r,i in dst.rules {
        if a.rules[i].balance!=r.balance || b.rules[i].balance!=r.balance do return false
    }
    nested := make([]bool,len(dst.rules))
    defer delete(nested)
    for r,i in dst.rules {
        if r.child!=0 do nested[r.child] = true
        if r.sibling!=0 do nested[r.sibling] = nested[i]
    }
    for &r,i in dst.rules {
        if !r.balance do continue
        r.value = (a.rules[i].value+b.rules[i].value)*0.5
        // C passes the second parent twice in the recursive child call.
        if nested[i] do r.value = b.rules[i].value
        r.high = max(r.high,r.value)
        r.low = max(r.low,r.value)
    }
    return true
}

Text80 :: [80]byte

Projectile :: struct {
    name,model: Text80,
    flags: i32,
    gravity: f32,
    damage: i32,
    radius: f32,
    visdamage,damagetype,healthinc: i32,
    push,detonation,bounce,bouncefric,bouncestop: f32,
}
Weapon :: struct {
    valid,number: i32,
    name,model: Text80,
    level,weaponindex,flags: i32,
    projectile: Text80,
    numprojectiles: i32,
    hspread,vspread,speed,acceleration: f32,
    recoil,offset,angleoffset: Vec,
    extrazvelocity: f32,
    ammoamount,ammoindex: i32,
    activate,reload,spinup,spindown: f32,
    proj: Projectile,
}

text80 :: proc(raw: ^Text80) -> string {
    for x,i in raw^ {
        if x==0 do return string(raw[:i])
    }
    return string(raw[:])
}

record_bytes :: proc(v: ^$T) -> []byte { return (cast([^]byte)v)[:size_of(T)] }

load_weapons :: proc(lib: ^Library,path := "weapons.c") -> bool {
    s: Source
    defer destroy(&s)
    if !load(&s,lib,path) do return false
    weapons: [32]Weapon
    projectiles: [dynamic]Projectile
    defer delete(projectiles)
    weapon_fields := []Field{
        {name="number",kind=.Int,offset=int(offset_of(Weapon,number))},
        {name="name",kind=.String,offset=int(offset_of(Weapon,name))},
        {name="level",kind=.Int,offset=int(offset_of(Weapon,level))},
        {name="model",kind=.String,offset=int(offset_of(Weapon,model))},
        {name="weaponindex",kind=.Int,offset=int(offset_of(Weapon,weaponindex))},
        {name="flags",kind=.Int,offset=int(offset_of(Weapon,flags))},
        {name="projectile",kind=.String,offset=int(offset_of(Weapon,projectile))},
        {name="numprojectiles",kind=.Int,offset=int(offset_of(Weapon,numprojectiles))},
        {name="hspread",kind=.Float,offset=int(offset_of(Weapon,hspread))},
        {name="vspread",kind=.Float,offset=int(offset_of(Weapon,vspread))},
        {name="speed",kind=.Float,offset=int(offset_of(Weapon,speed))},
        {name="acceleration",kind=.Float,offset=int(offset_of(Weapon,acceleration))},
        {name="recoil",kind=.Float,offset=int(offset_of(Weapon,recoil)),count=3},
        {name="offset",kind=.Float,offset=int(offset_of(Weapon,offset)),count=3},
        {name="angleoffset",kind=.Float,offset=int(offset_of(Weapon,angleoffset)),count=3},
        {name="extrazvelocity",kind=.Float,offset=int(offset_of(Weapon,extrazvelocity))},
        {name="ammoamount",kind=.Int,offset=int(offset_of(Weapon,ammoamount))},
        {name="ammoindex",kind=.Int,offset=int(offset_of(Weapon,ammoindex))},
        {name="activate",kind=.Float,offset=int(offset_of(Weapon,activate))},
        {name="reload",kind=.Float,offset=int(offset_of(Weapon,reload))},
        {name="spinup",kind=.Float,offset=int(offset_of(Weapon,spinup))},
        {name="spindown",kind=.Float,offset=int(offset_of(Weapon,spindown))},
    }
    projectile_fields := []Field{
        {name="name",kind=.String,offset=int(offset_of(Projectile,name))},
        {name="model",kind=.String,offset=int(offset_of(Projectile,model))},
        {name="flags",kind=.Int,offset=int(offset_of(Projectile,flags))},
        {name="gravity",kind=.Float,offset=int(offset_of(Projectile,gravity))},
        {name="damage",kind=.Int,offset=int(offset_of(Projectile,damage))},
        {name="radius",kind=.Float,offset=int(offset_of(Projectile,radius))},
        {name="visdamage",kind=.Int,offset=int(offset_of(Projectile,visdamage))},
        {name="damagetype",kind=.Int,offset=int(offset_of(Projectile,damagetype))},
        {name="healthinc",kind=.Int,offset=int(offset_of(Projectile,healthinc))},
        {name="push",kind=.Float,offset=int(offset_of(Projectile,push))},
        {name="detonation",kind=.Float,offset=int(offset_of(Projectile,detonation))},
        {name="bounce",kind=.Float,offset=int(offset_of(Projectile,bounce))},
        {name="bouncefric",kind=.Float,offset=int(offset_of(Projectile,bouncefric))},
        {name="bouncestop",kind=.Float,offset=int(offset_of(Projectile,bouncestop))},
    }
    for s.cursor<len(s.tokens) {
        if check(&s,"weaponinfo") {
            weapon: Weapon
            if !read_structure(&s,weapon_fields,record_bytes(&weapon)) || !valid(weapon.number,len(weapons)) do return false
            weapon.valid = 1
            weapons[weapon.number] = weapon
        } else if check(&s,"projectileinfo") {
            p: Projectile
            if len(projectiles)>=128 || !read_structure(&s,projectile_fields,record_bytes(&p)) do return false
            append(&projectiles,p)
        } else do return false
    }
    for &weapon in weapons {
        if weapon.valid==0 do continue
        for &p in projectiles {
            if text80(&p.name)==text80(&weapon.projectile) {
                weapon.proj = p
                break
            }
        }
        if weapon.proj.name[0]==0 do return false
    }
    lib.ai.weapons = weapons
    return true
}

choose_weapon :: proc(lib: ^Library,w: ^Weights,inventory: ^Inventory) -> int {
    best,score := 0,f32(0)
    for &weapon,i in lib.ai.weapons {
        if weapon.valid==0 do continue
        id := w.roots[text80(&weapon.name)]
        value := weight(lib,w,inventory,id)
        if value>score do best,score = i,value
    }
    return best
}
