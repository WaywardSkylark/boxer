// SPDX-License-Identifier: GPL-2.0-or-later
#+build linux
package damage

// Feeds damaged copies of real files and messages to the engine's readers.
// damage KIND COUNT SEED FILE...   "engine" takes the game folder. Cases run in child processes, so a crash
// or a hang is reported with its case number and the run continues.
// Rejecting the data is the expected result. No game data is stored here.
import "base:runtime"
import "core:fmt"
import "core:math/rand"
import "core:os"
import "core:slice"
import "core:strings"
import "core:sys/posix"
import "../../src/bots"
import "../../src/client"
import c "../../src/console"
import "../../src/core"
import "../../src/files"
import net "../../src/net"
import p "../../src/protocol"
import "../../src/render"
import ms "../../src/render/mapscene"
import md3 "../../src/render/md3"
import sh "../../src/render/script"
import "../../src/server"
import "../../src/sound"
import "../../src/video"
import "../../src/vm"
import "../../src/world"

EDGE := [?]u32{0,1,0xffffffff,0x7fffffff,0x80000000,0x7ffffffe,0xffff,0x8000,0x10000,0xfffffff0,0x40000000,64,1024}

// One to eight edits: bit flips, limit values in aligned words (weighted to
// the header, where counts and offsets live), swapped blocks and cuts.
mutate :: proc(src:[]byte)->[]byte {
    b:=make([]byte,len(src))
    copy(b,src)
    for _ in 0..<1+rand.int_max(8) {
        if len(b)<8 do break
        near:=rand.int_max(2)==0 ? min(len(b),512) : len(b)
        at:=rand.int_max(near)
        switch rand.int_max(8) {
        case 0,1: b[at]~=byte(1<<uint(rand.int_max(8)))
        case 2: b[at]=byte(rand.uint32())
        case 3,4,5:
            at=min(at&~3,(len(b)-4)&~3)
            v:=(cast(^u32le)&b[at])
            e:=rand.choice(EDGE[:])
            switch rand.int_max(3) {
            case 0: v^=u32le(e)
            case 1: v^+=u32le(rand.int_max(9)-4)
            case 2: v^=u32le(rand.uint32()%u32(len(b)*2))
            }
        case 6:
            n:=min(1+rand.int_max(64),len(b)-at)
            from:=rand.int_max(len(b)-n+1)
            copy(b[at:at+n],b[from:from+n])
        case 7: if rand.int_max(3)==0 do b=b[:rand.int_max(len(b)+1)]
        }
    }
    return b
}

number :: proc()->i32 {
    if rand.int_max(3)==0 do return i32(rand.choice(EDGE[:]))
    return rand.int_max(2)==0 ? i32(rand.int_max(2048)) : i32(rand.uint32())
}

runs:runtime.Default_Random_State

// Cases that got past the reader. A run that accepts nothing tests little.
passed:^int

host :: proc(m:^vm.Module,a:[16]i32)->i32 { return a[1] }

vec :: proc()->[3]f32 { return {rand.float32_range(-3000,3000),rand.float32_range(-3000,3000),rand.float32_range(-1000,1000)} }

map_file :: proc(b:[]byte) {
    e:core.Engine
    w:world.World
    if world.load(&w,b,&e.errors)!=.None do return
    passed^+=1
    size:=world.Bounds{{-15,-15,-24},{15,15,32}}
    for _ in 0..<200 {
        world.trace(&w,vec(),vec(),size,0,-1,rand.int_max(2)==0)
        world.point_contents(&w,vec())
    }
    fs:files.System
    files.init(&fs,&e.errors,"")
    s:=new(ms.Scene)
    if ms.build(s,&w,&fs)!=.None do return
    for _ in 0..<8 {
        cam:=ms.camera({vec(),rand.float32_range(-90,90),rand.float32_range(0,360)},1.7)
        ms.collect(s,&cam)
    }
}

message :: proc(b:[]byte) {
    cl:=new(client.Client)
    client.play(cl)
    rest:=b
    for client.read_demo(cl,&rest)==.Message do passed^+=1
}

// Length-framed recording: damage only message bodies, so parsing gets past the frame.
bodies :: proc(src:[]byte)->[]byte {
    b:=make([]byte,len(src))
    copy(b,src)
    at,left:=0,1+rand.int_max(3)
    for at+8<=len(b) && left>0 {
        n:=int((cast(^i32le)&b[at+4])^)
        if n<=0 || at+8+n>len(b) do break
        if rand.int_max(at==0 ? 3 : 25)==0 {
            left-=1
            for _ in 0..<1+rand.int_max(4) do b[at+8+rand.int_max(n)]~=byte(1<<uint(rand.int_max(8)))
        }
        at+=8+n
    }
    return b
}

LINES := [?]string{"userinfo \"\\name\\%s\\rate\\%d\"","userinfo \"\\%s","cp 1 2 3 @ %d %d %d %d","cp %d %d %d @","say %s","team %d",
    "score","donedl","vdr","disconnect","tell %d %s","vote %d","callvote map %s","\"%s","//%s","%s;%s","download %s","nextdl %d"}

line :: proc()->string { return say(LINES[:]) }

say :: proc(from:[]string)->string {
    junk:=make([]byte,rand.int_max(8)==0 ? 1000 : 1+rand.int_max(40))
    for &x in junk do x=rand.int_max(4)==0 ? rand.choice([]byte{'\\','"',';','%','^',10,127,255,'/','.',' '}) : byte(33+rand.int_max(90))
    f:=rand.choice(from)
    args:[8]any
    n:=0
    for i in 0..<len(f)-1 {
        if f[i]!='%' do continue
        if f[i+1]=='s' { x:=new(string); x^=string(junk); args[n]=x^ }
        else { x:=new(i32); x^=number(); args[n]=x^ }
        n+=1
    }
    return fmt.aprintf(f,..args[:n])
}

discard :: proc(host:rawptr,to:net.Address,data:[]byte) {}

peer :: proc() {
    e:=new(core.Engine)
    s:=new(server.Server)
    if server.init(s,e,nil,4)!=.None do return
    s.send=discard
    c.set(&s.console,"sv_pure","0",.Engine)
    if server.begin_level(s,"arena",123,25)!=.None do return
    s.level.loading=false
    from,_:=net.parse("127.0.0.1:29000")
    buf:[p.MAX_MESSAGE]byte
    // Discovery and connection packets from strangers.
    for _ in 0..<20 {
        words:=[?]string{"getinfo ","getstatus ","getchallenge ","connect ","rcon ","ipAuthorize ","getchallenge","disconnect","rcon"}
        text:=strings.concatenate({rand.choice(words[:]),line()})
        if server.packet(s,from,net.packet(buf[:],text[:min(len(text),1200)]))!=.None do return
    }
    token:=server.issue(s,from)
    info:=fmt.aprintf("\\protocol\\71\\challenge\\%d\\qport\\7\\name\\unit",token)
    if server.connect(s,from,info)!=.None do return
    cl:=&s.clients[0]
    if cl.state==.Free || server.prime(s,cl)!=.None do return
    remote:=p.Channel{client=true,outgoing=1,challenge=token,qport=7}
    seq:i32=1
    for _ in 0..<30 {
        data:[p.MAX_MESSAGE]byte
        m:=p.Message{data=data[:8000]}
        p.write_bits(&m,rand.int_max(9)==0 ? number() : 123,32)
        p.write_bits(&m,rand.int_max(9)==0 ? number() : cl.channel.outgoing-1,32)
        p.write_bits(&m,rand.int_max(9)==0 ? number() : cl.ack,32)
        for _ in 0..<rand.int_max(4) {
            p.write_bits(&m,4,8)
            p.write_bits(&m,rand.int_max(9)==0 ? number() : seq,32)
            seq+=1
            text:=line()
            p.write_string(&m,text[:min(len(text),1000)])
        }
        if rand.int_max(2)==0 {
            p.write_bits(&m,2+i32(rand.int_max(2)),8)
            p.write_bits(&m,rand.int_max(4)==0 ? number() : 1,8)
            cmd:p.Command
            for &x in (transmute([^]byte)&cmd)[:size_of(cmd)] do x=byte(rand.uint32())
            if rand.int_max(2)==0 do cmd.serverTime=i32(s.now)
            p.write_command(&m,25~1,{},cmd)
        }
        p.write_bits(&m,rand.int_max(6)==0 ? number() : 5,8)
        body:=data[:p.size(&m)]
        if rand.int_max(4)==0 && len(body)>0 do body[rand.int_max(len(body))]~=byte(rand.uint32())
        for {
            pkt:[1500]byte
            d,status:=p.transmit(&remote,body,pkt[:])
            if rand.int_max(12)==0 do d=mutate(d)
            if server.packet(s,from,d)!=.None do return
            if cl.message==cl.channel.outgoing-1 || cl.received>0 do passed^+=1
            if status!=.More do break
        }
        if server.frame(s,rand.int_max(120))!=.None do return
    }
}

run :: proc(kind:string,src:[]byte) {
    e:core.Engine
    switch kind {
    case "map": map_file(mutate(src))
    case "demo": message(rand.int_max(4)==0 ? mutate(src) : bodies(src))
    case "server": peer()
    case "tga","jpg","png":
        pic,ok:=render.decode(mutate(src),kind)
        if ok { assert(len(pic.rgba)==pic.width*pic.height*4); passed^+=1 }
    case "wav": if _,ok:=sound.load(mutate(src),22050);ok do passed^+=1
    case "roq":
        d:=new(video.Decoder)
        if !video.open(d,mutate(src)) do return
        for _ in 0..<60 { x:=video.next(d); if x!=.Frame && x!=.Samples do break; passed^+=1 }
    case "md3":
        m:md3.Model
        if md3.load(&m,mutate(src),&e.errors)==.None { md3.drawable(&m); passed^+=1 }
    case "aas":
        lib:bots.Library
        b:=mutate(src)
        if len(b)<12 do return
        // The header words after the version are scrambled in version 5.
        if bots.load_aas(&lib,b,checksum(b))!="" do return
        passed^+=1
        for _ in 0..<40 {
            a,z:=vec(),vec()
            bots.route(&lib.nav,bots.point_area(&lib.nav,a),&a,bots.point_area(&lib.nav,z))
        }
    case "qvm":
        if core.start(&e,64<<20)!=.None do return
        rt:=vm.Runtime{engine=&e}
        // The same damaged module runs translated and interpreted. Every
        // answer, error and byte of its memory must agree.
        plain,native:vm.Module
        file:=mutate(src)
        if vm.load(&rt,&plain,file,host)!=.None do return
        if vm.load(&rt,&native,file,host)!=.None || !vm.compile(&native) do return
        defer vm.release(&native)
        passed^+=1
        for i in 0..<12 {
            args:=[13]i32{0=i32(i),1=number(),2=number()}
            e.errors={}
            x,xe:=vm.call(&plain,args,300_000)
            e.errors={}
            y,ye:=vm.call(&native,args,300_000)
            assert(x==y && xe==ye && plain.breaks==native.breaks && slice.equal(plain.memory,native.memory),"modes differ")
        }
    case "shader":
        lib:sh.Library
        data:[dynamic]byte
        append(&data,..mutate(src))
        append(&lib.files,data)
        sh.index_files(&lib)
        for d in lib.definitions {
            s:sh.Shader
            if sh.parse(d.body,&s) { sh.finish(&s); passed^+=1 }
        }
    case "pk3":
        // Unique per child, and unlinked at once after opening.
        name:=fmt.aprintf("/tmp/damage-%d.pk3",posix.getpid())
        b:=mutate(src)
        // Half the time aim at the directory, which sits at the end.
        if rand.int_max(2)==0 && len(b)>4096 { t:=mutate(b[len(b)-4096:]); copy(b[len(b)-len(t):],t) }
        if os.write_entire_file(name,b)!=nil do return
        pak:files.Pak
        ok:=files.open_pak(&pak,name,1)
        os.remove(name)
        if !ok do return
        for x in pak.entries[:min(len(pak.entries),64)] do if _,good:=files.extract(&pak,x);good do passed^+=1
    case "control": // Proves that a fault is caught: a bad index.
        if j:=rand.int_max(100);j<2 { fmt.eprintln(src[len(src)+j]) }
    case: fmt.eprintln("unknown kind",kind); os.exit(2)
    }
}

checksum :: proc(b:[]byte)->i32 {
    raw:[4]byte
    copy(raw[:],b[8:12])
    if b[4]==5 do for &x,i in raw do x~=byte(i*119)
    return i32(transmute(i32le)raw)
}

main :: proc() {
    if len(os.args)<4 { fmt.eprintln("damage KIND COUNT SEED FILE..."); os.exit(2) }
    kind:=os.args[1]
    count,seed:=int(c.integer(os.args[2])),u64(c.integer(os.args[3]))
    seeds:[dynamic][]byte
    if kind!="engine" do for f in os.args[4:] { b,err:=os.read_entire_file(f,context.allocator); if err!=nil { fmt.eprintln("cannot read",f); os.exit(2) }; append(&seeds,b) }
    if kind=="server" || kind=="control" || kind=="engine" do append(&seeds,[]byte{})
    // The child notes its case here, so the parent knows where it stopped.
    at:=cast(^int)posix.mmap(nil,4096,{.READ,.WRITE},{.SHARED,.ANONYMOUS},-1,0)
    passed=cast(^int)(uintptr(at)+8)
    bad,i:=0,0
    // FROM repeats one batch without a child process, for a debugger.
    from:=os.get_env("FROM",context.allocator)
    if from!="" do i=int(c.integer(from))
    for i<count {
        at^=i
        pid:=from!="" ? 0 : posix.fork()
        if pid==0 {
            arena:runtime.Arena
            context.allocator=runtime.arena_allocator(&arena)
            limit:=posix.rlimit{6<<30,6<<30}
            when !(.Address in ODIN_SANITIZER_FLAGS) do posix.setrlimit(.AS,&limit)
            if kind=="engine" {
                context.allocator=runtime.heap_allocator()
                for j in i..<min(i+500,count) {
                    at^=j
                    posix.alarm(game==nil ? 60 : 12)
                    // The match depends on the cases before it, so seed once per child.
                    state:=rand.create(seed*1_000_003+u64(i))
                    if j==i { runs=state }
                    context.random_generator=runtime.default_random_generator(&runs)
                    if !engine() do break
                }
                posix._exit(0)
            }
            for j in i..<min(i+500,count) {
                at^=j
                posix.alarm(10)
                state:=rand.create(seed*1_000_003+u64(j))
                context.random_generator=runtime.default_random_generator(&state)
                run(kind,seeds[j%len(seeds)])
                free_all(context.allocator)
                free_all(context.temp_allocator)
            }
            posix._exit(0)
        }
        status:i32
        posix.waitpid(pid,&status,{})
        if status!=0 {
            fmt.eprintfln("CASE %s %d from %d seed %d: signal %d exit %d",kind,at^,i,seed,status&127,status>>8)
            bad+=1
            i=at^+1
            if bad>=200 do break
        } else { i=at^+1 }
        if kind=="engine" && i%200<8 do fmt.eprintfln("%d messages, %d accepted",i,passed^)
    }
    fmt.printfln("%s: %d cases, %d stopped, %d accepted",kind,i,bad,passed^)
    if bad>0 do os.exit(1)
}
