// SPDX-License-Identifier: GPL-2.0-or-later
// Portions adapted from Quake III Arena. Copyright (C) 1999-2005 Id Software, Inc.
package protocol

@(private)
word :: proc(base: rawptr, f: Field) -> ^i32 {
    return cast(^i32)(uintptr(base) + f.offset)
}

@(private)
write_fields :: proc(m: ^Message, a, b: rawptr, fields: []Field, entity: bool, force := true) {
    count := 0
    for f, i in fields {
        if word(a,f)^ != word(b,f)^ { count = i+1 }
    }
    if entity {
        if count == 0 && !force { return }
        write_bits(m, (cast(^Entity)b).number, 10)
        write_bits(m, 0, 1)
        write_bits(m, i32(count != 0), 1)
        if count == 0 { return }
    }
    write_bits(m, i32(count), 8)
    for f in fields[:count] {
        v := word(b,f)^
        changed := v != word(a,f)^
        write_bits(m, i32(changed), 1)
        if !changed { continue }
        x := transmute(f32)v
        if entity {
            zero := v == 0 || (f.width == 0 && x == 0)
            write_bits(m, i32(!zero), 1)
            if zero { continue }
        }
        if f.width != 0 {
            write_bits(m, v, f.width)
        } else if x >= -4096 && x < 4096 && f32(i32(x)) == x {
            write_bits(m, 0, 1)
            write_bits(m, i32(x)+4096, 13)
        } else {
            write_bits(m, 1, 1)
            write_bits(m, v, 32)
        }
    }
}

@(private)
read_fields :: proc(m: ^Message, dst: rawptr, fields: []Field, entity: bool) {
    count := int(get(m, 8))
    if count > len(fields) { m.failed = true; return }
    for f in fields[:count] {
        if get(m, 1) == 0 { continue }
        v := word(dst,f)
        if entity && get(m, 1) == 0 {
            v^ = 0
        } else if f.width != 0 {
            v^ = get(m, f.width)
        } else if get(m, 1) == 0 {
            v^ = transmute(i32)f32(get(m, 13)-4096)
        } else {
            v^ = get(m, 32)
        }
    }
}

// A nil target removes the old entity. Unchanged entities may be omitted.
write_entity :: proc(m: ^Message, old, target: ^Entity, force := false) -> bool {
    if target == nil && old == nil { return !m.failed }
    state := target != nil ? target : old
    if state.number < 0 || state.number >= 1024 { m.failed = true; return false }
    if target == nil {
        write_bits(m, old.number, 10)
        write_bits(m, 1, 1)
    } else {
        baseline: Entity
        write_fields(m, old != nil ? old : &baseline, target, ENTITY_FIELDS[:], true, force)
    }
    return !m.failed
}

// Read the ten-bit number first to select the baseline.
read_entity :: proc(m: ^Message, old: ^Entity, number: i32) -> (Entity, bool) {
    if number < 0 || number >= 1024 { m.failed = true; return {}, false }
    if get(m, 1) != 0 { return Entity{number=1023}, !m.failed }
    e: Entity
    if old != nil { e = old^ }
    e.number = number
    if get(m, 1) != 0 { read_fields(m, &e, ENTITY_FIELDS[:], true) }
    return e, !m.failed
}

@(private)
groups :: proc(p: ^Player) -> [4]^[16]i32 {
    return {&p.stats, &p.persistant, &p.ammo, &p.powerups}
}

write_player :: proc(m: ^Message, old, target: ^Player) -> bool {
    if target == nil { m.failed = true; return false }
    baseline: Player
    a := old != nil ? old : &baseline
    write_fields(m, a, target, PLAYER_FIELDS[:], false)
    before, after := groups(a), groups(target)
    masks: [4]i32
    for group, i in after {
        for v, j in group^ {
            if v != before[i][j] { masks[i] |= 1 << uint(j) }
        }
    }
    if masks == {} { return write_bits(m, 0, 1) }
    write_bits(m, 1, 1)
    for mask, i in masks {
        write_bits(m, i32(mask != 0), 1)
        if mask != 0 {
            write_bits(m, mask, 16)
            for v, j in after[i]^ {
                if mask & (1 << uint(j)) != 0 { write_bits(m, v, i == 3 ? 32 : 16) }
            }
        }
    }
    return !m.failed
}

read_player :: proc(m: ^Message, old: ^Player) -> (Player, bool) {
    p: Player
    if old != nil { p = old^ }
    read_fields(m, &p, PLAYER_FIELDS[:], false)
    if get(m, 1) != 0 {
        for group, i in groups(&p) {
            if get(m, 1) == 0 { continue }
            mask := get(m, 16)
            for &v, j in group^ {
                if mask & (1 << uint(j)) != 0 { v = get(m, i == 3 ? 32 : -16) }
            }
        }
    }
    return p, !m.failed
}

@(private)
command_values :: proc(c: Command) -> [8]i32 {
    return {c.angles[0], c.angles[1], c.angles[2], i32(c.forwardmove),
            i32(c.rightmove), i32(c.upmove), c.buttons, i32(c.weapon)}
}

@(private)
@(rodata)
WIDTHS := [8]int{16,16,16,8,8,8,16,8}

write_command :: proc(m: ^Message, key: i32, old, target: Command) -> bool {
    dt := target.serverTime - old.serverTime
    write_bits(m, i32(dt < 256), 1)
    if dt < 256 { write_bits(m, dt, 8) }
    else { write_bits(m, target.serverTime, 32) }
    a, b := command_values(old), command_values(target)
    if a == b { return write_bits(m, 0, 1) }
    write_bits(m, 1, 1)
    for v, i in b {
        write_bits(m, i32(v != a[i]), 1)
        if v != a[i] { write_bits(m, v ~ key ~ target.serverTime, WIDTHS[i]) }
    }
    return !m.failed
}

read_command :: proc(m: ^Message, key: i32, old: Command) -> (Command, bool) {
    c := old
    if get(m, 1) != 0 { c.serverTime += get(m, 8) }
    else { c.serverTime = get(m, 32) }
    if get(m, 1) != 0 {
        values := command_values(old)
        for &v, i in values {
            if get(m, 1) != 0 {
                v = get(m, WIDTHS[i]) ~ ((key ~ c.serverTime) & ((1 << uint(WIDTHS[i]))-1))
            }
        }
        c.angles = {values[0], values[1], values[2]}
        c.forwardmove = max(i8(values[3]), -127)
        c.rightmove = max(i8(values[4]), -127)
        c.upmove = max(i8(values[5]), -127)
        c.buttons, c.weapon = values[6], u8(values[7])
    }
    return c, !m.failed
}

// Compare retained snapshots on demand without instrumentation in the encoder.
count_changes :: proc(a,b:^Entity,counts:^[256]int) {
    for f,i in ENTITY_FIELDS {
        if word(a,f)^!=word(b,f)^ do counts[i]+=1
    }
}
