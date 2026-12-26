// SPDX-License-Identifier: GPL-2.0-or-later
package server

import "core:crypto"
import "core:fmt"
import "core:strings"
import net "../net"
import "../core"
import c "../console"
import p "../protocol"

pair :: proc(text: string) -> (key,val,rest: string) {
    s := text
    if len(s)>0 && s[0]=='\\' do s = s[1:]
    n := strings.index_byte(s,'\\')
    if n <= 0 do return "","",""
    key = s[:n]
    s = s[n+1:]
    end := strings.index_byte(s,'\\')
    if end < 0 do return key,s,""
    return key,s[:end],s[end:]
}

field :: proc(info,key: string) -> string {
    rest := info
    for rest != "" {
        k,v,tail := pair(rest)
        if c.same(k,key) do return v
        rest = tail
    }
    return ""
}

userinfo :: proc(s:^Server,cl: ^Client, info: string, remote := true) -> bool {
    if len(info)>=1024 do return false
    buf: [1024]byte
    addr: [80]byte
    n := 0
    if remote do net.set_key(buf[:],&n,"ip",net.format(cl.address,addr[:]))
    rest := info
    for rest != "" {
        k,v,tail := pair(rest)
        if k == "" || !net.safe(k) || !net.safe(v) do return false
        if !remote || !c.same(k,"ip") {
            if n+len(k)+len(v)+2 >= len(buf) do return false
            buf[n] = '\\'
            n += 1+copy(buf[n+1:],k)
            buf[n] = '\\'
            n += 1+copy(buf[n+1:],v)
        }
        rest = tail
    }
    c.replace(&cl.userinfo,string(buf[:n]))
    name := field(cl.userinfo,"name")
    cl.name = name[:min(len(name),35)]
    cl.rate = clamp(int(c.integer(field(info,"rate"))),1000,90000)
    if field(info,"rate") == "" do cl.rate = 3000
    snaps := int(c.integer(field(info,"snaps")))
    fps:=clamp(number(s,"sv_fps"),1,1000)
    interval:=field(info,"snaps")=="" ? 50 : 1000/clamp(snaps,1,fps)
    cl.voice.supported=c.same(field(cl.userinfo,"cl_voipProtocol"),"opus")
    if cl.interval!=interval do cl.next_snapshot=0
    cl.interval=interval
    return true
}

issue :: proc(s: ^Server, from: net.Address) -> i32 {
    oldest := &s.challenges[0]
    for &ch in s.challenges {
        if ch.token == 0 || (!ch.connected && ch.address == from) { oldest = &ch; break }
        if ch.issued < oldest.issued do oldest = &ch
    }
    token: i32
    for token == 0 do crypto.rand_bytes((cast(^[4]byte)&token)[:])
    oldest^ = Challenge{address=from,issued=s.now,token=token}
    return token
}

notice :: proc(s: ^Server,to: net.Address,text: string) {
    buf: [1100]byte
    send(s,to,net.print_reply(buf[:],text))
}

connect :: proc(s: ^Server,from: net.Address,info: string) -> core.Kind {
    if banned(s,from) {
        notice(s,from,"You are banned from this server.\n")
        return .None
    }
    ver := c.integer(field(info,"protocol"))
    token := c.integer(field(info,"challenge"))
    qport := u16(c.integer(field(info,"qport")))
    buf: [1024]byte
    legacy:=ver==68 && (number(s,"com_legacyprotocol")==68 || number(s,"com_protocol")==68)
    if !legacy && (ver!=71 || number(s,"com_protocol")==68) {
        notice(s,from,fmt.bprintf(buf[:],"Server uses protocol version %d (yours is %d).\n",number(s,"com_protocol"),ver))
        return .None
    }
    slot := -1
    for &cl,i in s.clients {
        if !cl.bot && cl.state != .Free && cl.address.address == from.address &&
           (cl.channel.qport == qport || cl.address.port == from.port) {
            if s.now-cl.connected < 1000*number(s,"sv_reconnectlimit") do return .None
            // A pending client may have missed our first reply. Resend it
            // without reopening the slot or invoking the game a second time.
            if cl.state==.Connected && cl.channel.incoming==0 && from.address!=nil &&
               cl.address==from && cl.channel.qport==qport && cl.channel.challenge==token && cl.channel.legacy==legacy {
                cl.connected=s.now
                send(s,from,net.connect_reply(buf[:],token))
                return .None
            }
            slot = i
            break
        }
    }
    match: ^Challenge
    if from.address != nil {
        for &ch in s.challenges {
            if token != 0 && !ch.connected && ch.address == from && token == ch.token {
                match = &ch
                break
            }
        }
        if match == nil { notice(s,from,"No or bad challenge for your address.\n"); return .None }
    }
    if match!=nil && !net.local_address(from) {
        ping := s.now-match.issued
        if ping < number(s,"sv_minPing") || (number(s,"sv_maxPing")>0 && ping > number(s,"sv_maxPing")) {
            notice(s,from,"Server ping limit.\n")
            return .None
        }
    }
    if slot < 0 {
        start := field(info,"password") == value(s,"sv_privatePassword") ? 0 : max(0,number(s,"sv_privateClients"))
        for &cl,i in s.clients {
            if i >= start && cl.state == .Free { slot = i; break }
        }
        // A startup script can fill every slot before the host joins.
        if slot<0 && from.address==nil && start<len(s.clients) {
            slot=len(s.clients)-1
            for &other in s.clients[start:] {
                if !other.bot || other.state<.Connected { slot= -1; break }
            }
        }
    }
    if slot < 0 { notice(s,from,"Server is full\n"); return .None }
    cl := &s.clients[slot]
    candidate := Client{address=from,number=slot,connected=s.now,last_packet=s.now,gamestate= -1,delta= -1}
    if !userinfo(s,&candidate,info) { notice(s,from,"Invalid userinfo.\n"); return .None }
    if cl.bot {
        if kind:=drop(s,cl,"only bots on server"); kind!=.None { delete(candidate.userinfo); return kind }
    } else if cl.state >= .Connected {
        _,kind := invoke(s,.Disconnect,slot)
        if kind != .None { delete(candidate.userinfo); return kind }
    }
    release_client(cl)
    cl^ = candidate
    cl.channel = p.Channel{legacy=legacy,challenge=token,qport=qport,outgoing=1,storage=cl.assembly[:]}
    s.rejection = {}
    denied,err := invoke(s,.Connect,slot)
    if err != .None { release_client(cl); return err }
    if denied != 0 {
        notice(s,from,c.c_text(string(s.rejection[:])))
        release_client(cl)
        return .None
    }
    if match != nil do match.connected = true
    cl.history = make([]Snapshot,32)
    cl.state = .Connected
    population_changed(s,true)
    send(s,from,net.connect_reply(buf[:],token))
    return .None
}

query :: proc(s: ^Server, from: net.Address, data: []byte) -> core.Kind {
    password := value(s,"rconPassword")
    r := net.parse_query(&s.limits,&s.scratch,from,s.now,data,password)
    if r.kind == .Invalid do return .None
    if r.kind == .Status || r.kind == .Info || r.kind == .Challenge {
        if number(s,"g_gametype")==2 || number(s,"ui_singlePlayerActive")!=0 do return .None
    }
    out: [p.MAX_MESSAGE]byte
    game := value(s,"com_gamename")
    #partial switch r.kind {
    case .Challenge:
        if r.extra != game && !(r.extra=="" && number(s,"com_legacyprotocol")==68) {
            reason: [1024]byte
            notice(s,from,fmt.bprintf(reason[:],"Game mismatch: This is a %s server\n",game))
        } else {
            send(s,from,net.challenge_reply(out[:],issue(s,from),c.integer(r.value),number(s,"com_protocol")))
        }
    case .Connect: return connect(s,from,r.value)
    case .Info, .Status:
        players: [64]net.Player
        n,public,humans := 0,0,0
        private := clamp(number(s,"sv_privateClients"),0,len(s.clients))
        for &cl,i in s.clients {
            if cl.state < .Connected do continue
            score:=live_score(s,i)
            players[n] = {score,cl.ping,cl.name}
            n += 1
            if i >= private {
                public+=1
                if !cl.bot do humans+=1
            }
        }
        if r.kind == .Status {
            info := c.info(&s.console,c.SERVERINFO)
            defer delete(info)
            send(s,from,net.status_reply(out[:],info,r.value,players[:n]))
        } else {
            info := net.Info{legacy=number(s,"com_protocol")==68,game=game,hostname=value(s,"sv_hostname"),map_name=value(s,"mapname"),
                clients=public,humans=humans,capacity=len(s.clients)-private,mod=value(s,"fs_game"),
                gametype=number(s,"g_gametype"),pure=number(s,"sv_pure"),needpass=number(s,"g_needpass"),
                min_ping=number(s,"sv_minPing"),max_ping=number(s,"sv_maxPing"),voip=value(s,"sv_voipProtocol")}
            send(s,from,net.info_reply(out[:],info,r.value))
        }
    case .Rcon:
        if password == "" { notice(s,from,"No rconpassword set on the server.\n") }
        else if !r.authorized { notice(s,from,"Bad rconpassword.\n") }
        else {
            s.redirecting,s.redirect_n,s.redirect_peer = true,0,from
            defer s.redirecting = false
            // The player at a listen server keeps their protected settings.
            untrusted := s.console.untrusted
            defer s.console.untrusted = untrusted
            s.console.untrusted |= number(s,"dedicated") == 0
            c.execute_line(&s.console,r.extra) or_return
            notice(s,from,string(s.redirect[:s.redirect_n]))
        }
    }
    return .None
}
