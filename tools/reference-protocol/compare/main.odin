// SPDX-License-Identifier: GPL-2.0-or-later
package main

import "core:fmt"
import p "../../../src/protocol"

bytes_of :: proc(v: ^$T) -> []u8 {
    return (cast(^[size_of(T)]u8)v)[:]
}

next :: proc(seed: ^u32) -> u32 {
    seed^ = seed^*1664525 + 1013904223
    return seed^
}

states :: proc(seed: ^u32, old, target: ^$T, k: int) {
    a, b := cast(^[size_of(T)/4]u32)old, cast(^[size_of(T)/4]u32)target
    for &v, i in a^ {
        v = next(seed)
        x := next(seed)
        b[i] = k%11 == 0 || int(x>>29) < k%8 ? v : (x>>28) == 15 ? 0 : x
    }
}

hex :: proc(data: []u8) {
    digits := "0123456789abcdef"
    buf: [32768]u8 = ---
    for b, i in data {
        buf[2*i] = digits[b>>4]
        buf[2*i+1] = digits[b&15]
    }
    fmt.print(string(buf[:len(data)*2]))
}

wire :: proc(m: ^p.Message) {
    assert(!m.failed)
    m.data = m.data[:p.size(m)]
    hex(m.data)
    fmt.print(" ")
    m.bit = 0
}

main :: proc() {
    seed := u32(0x23109)
    times := [?]i32{0,1,255,256,-1,900}
    edges := [?]f32{0,-0.0,-4096,4095,4096,-4097,0.5}
    for k in 0..<100000 {
        buffer: [2048]u8
        m := p.Message{data=buffer[:]}
        if k < 40000 {
            fmt.printf("bits\t%d\t",k)
            w := k%63-31
            if w == 0 { w = 32 }
            p.write_bits(&m,i32(next(&seed)),w)
            p.write_bits(&m,i32(next(&seed)),32)
            wire(&m)
            values: [2]i32
            values[0], _ = p.read_bits(&m,w)
            values[1], _ = p.read_bits(&m,32)
            hex(bytes_of(&values))
        } else if k < 60000 {
            fmt.printf("command\t%d\t",k)
            a,b: p.Command
            states(&seed,&a,&b,k)
            key := i32(next(&seed))
            b.serverTime = a.serverTime + times[k%6]
            if k%7 == 1 { b.forwardmove = -128 }
            p.write_command(&m,key,a,b)
            wire(&m)
            c,_ := p.read_command(&m,key,a)
            hex(bytes_of(&c))
        } else if k < 80000 {
            fmt.printf("entity\t%d\t",k)
            a,b: p.Entity
            states(&seed,&a,&b,k)
            a.number, b.number = i32(k%1024), i32(k%1024)
            if k%11 != 0 { b.origin[0] = edges[k%7] }
            p.write_entity(&m,&a,k%13 != 0 ? &b : nil,true)
            wire(&m)
            number,_ := p.read_bits(&m,10)
            c,_ := p.read_entity(&m,&a,number)
            hex(bytes_of(&c))
        } else {
            fmt.printf("player\t%d\t",k)
            a,b: p.Player
            states(&seed,&a,&b,k)
            if k%11 != 0 { b.origin[0] = edges[k%7] }
            p.write_player(&m,&a,&b)
            wire(&m)
            c,_ := p.read_player(&m,&a)
            hex(bytes_of(&c))
        }
        assert(!m.failed)
        fmt.println()
    }

    data, storage: [p.MAX_MESSAGE]u8
    packet: [p.MAX_PACKET]u8
    lengths := [?]int{0,1,1299,1300,1301,2600,16384,3900}
    for k in 0..<64 {
        n := lengths[(k/2)%8]
        for &b in data[:n] { b = u8(next(&seed)>>24) }
        for legacy in ([2]bool{false,true}) {
            if legacy && n>=32 {
                m:=p.Message{data=data[:]}
                if k%2==1 {
                    p.write_bits(&m,1234,32)
                    p.write_bits(&m,789,32)
                }
                p.write_bits(&m,3,32)
                seed_byte:=k%2==1 ? 34567~1234~789 : 34567~(k+1)
                p.legacy_message(data[:n],k%2==1 ? 12 : 4,i32(seed_byte),"print 50% done")
            }
            sender := p.Channel{legacy=legacy,client=k%2==1,qport=54321,challenge=34567,outgoing=i32(k+1)}
            receiver := p.Channel{legacy=legacy,client=!sender.client,challenge=34567,storage=storage[:]}
            fmt.printf("%s\t%d\t",legacy ? "legacy" : "packet",k)
            for {
                d,status := p.transmit(&sender,data[:n],packet[:])
                assert(status != .Rejected)
                hex(d)
                fmt.print(" ")
                result,r := p.receive(&receiver,d)
                assert(r == status)
                if r == .Complete { hex(result); break }
            }
            fmt.println()
        }
    }
    tree: p.Adaptive
    for k in 0..<256 {
        input := data[:1536+k]
        for &b,i in input {
            b = i < 256 ? u8(i) : u8(next(&seed)>>24)%u8(1+k%24)
        }
        fmt.printf("adaptive\t%d\t",k)
        encoded,ok := p.compress(&tree,input,storage[:])
        assert(ok)
        hex(encoded)
        fmt.print(" ")
        output,valid := p.decompress(&tree,encoded,data[:])
        assert(valid)
        hex(output)
        fmt.println()
    }
}
