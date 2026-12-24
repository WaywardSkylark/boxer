# SPDX-License-Identifier: GPL-2.0-or-later
"""Drive protocol 71 players against either dedicated executable on loopback."""
import argparse
import collections
import heapq
import random
import select
import os
from pathlib import Path
import queue
import socket
import subprocess
import tempfile
import threading
import time

Snapshot = collections.namedtuple("Snapshot", "index seq time id slot sent ack reliable pm health score hits team deaths ammo x y z warm red blue vote flag captures")
clock = time.monotonic


def require(condition, reason):
    if not condition:
        raise AssertionError(reason)


def reader(stream, lines):
    for line in stream:
        lines.put(line.strip())
    lines.put(None)


class Relay(threading.Thread):
    """A distinct upstream UDP socket preserves each player's NAT mapping."""
    def __init__(self, port):
        super().__init__(daemon=True)
        self.server = ("127.0.0.1",port)
        self.downstream = self.bind()
        self.peers = {}
        self.done = threading.Event()
        self.random = random.Random(7143)
        self.heap = []
        self.serial = 0
        self.counters = [collections.Counter(),collections.Counter()]
        self.last = {}

    @staticmethod
    def bind():
        sock = socket.socket(socket.AF_INET,socket.SOCK_DGRAM)
        sock.bind(("127.0.0.1",0))
        return sock

    def schedule(self, sock, dest, data, direction):
        stat = self.counters[direction]
        stat["input"] += 1
        # Keep setup traffic intact. Faults start on sequenced datagrams.
        fault = not data.startswith(b"\xff"*4)
        n = stat["input"]
        if fault and n%19==0:
            stat["drop"] += 1
            return
        delay = self.random.uniform(.012,.033)
        if fault and n%11==0:
            delay += .097
        dup = fault and n%13==0
        for j in range(1+int(dup)):
            self.serial += 1
            heapq.heappush(self.heap,(clock()+delay+.006*j,self.serial,sock,dest,data,direction,n,j))
        stat["dup"] += int(dup)

    def run(self):
        reverse = {}
        try:
            while not self.done.is_set():
                while self.heap and self.heap[0][0] <= clock():
                    _,_,sock,dest,data,d,n,j = heapq.heappop(self.heap)
                    key = (sock,dest)
                    if not j:
                        if n < self.last.get(key,0):
                            self.counters[d]["late"] += 1
                        self.last[key] = max(n,self.last.get(key,0))
                    sock.sendto(data,dest)
                for sock in select.select([self.downstream,*reverse],[],[],.004)[0]:
                    data,src = sock.recvfrom(65535)
                    if sock is self.downstream:
                        if src not in self.peers:
                            self.peers[src] = self.bind()
                            reverse[self.peers[src]] = src
                        self.schedule(self.peers[src],self.server,data,0)
                    elif src==self.server:
                        self.schedule(self.downstream,reverse[sock],data,1)
        finally:
            for sock in [self.downstream,*reverse]:
                sock.close()


class Match:
    def __init__(self, args, home):
        self.args, self.home = args, Path(home)
        self.players = self.server = None
        self.snap, self.events, self.maps, self.states = {}, [], [], {}
        self.lines = queue.Queue()
        self.limit = clock() + 62
        self.relay = None
        self.count = 8 if args.part=="bench" else 2
        self.mode = 0
        self.map = "q3dm1"
        self.settings = dict(fraglimit=2, timelimit=0, g_doWarmup=0, sv_floodProtect=0,
                             sv_reconnectlimit=0, sv_timeout=15, sv_zombietime=1)
        if args.part=="controls":
            self.settings.update(g_doWarmup=1,g_warmup=4,g_allowVote=1,sv_timeout=4)
        if args.part in ("tdm","ctf"):
            self.mode = 3 if args.part=="tdm" else 4
            self.map = "q3dm1" if self.mode==3 else "q3ctf1"
            self.settings.update(g_teamAutoJoin=1,g_teamForceBalance=1,capturelimit=4)
        if args.part=="bench":
            self.settings.update(fraglimit=0,sv_fps=20)
        self.logfile = self.home / "console.log"

    def start(self):
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
            sock.bind(("127.0.0.1", 0))
            port = sock.getsockname()[1]
        (self.home / "baseq3").mkdir()
        settings = dict(fs_basepath=self.args.root, fs_homepath=self.home, dedicated=1,
                        net_ip="127.0.0.1", net_port=port, net_enabled=1, ttycon=0,
                        bot_enable=0, sv_pure=1, sv_maxclients=self.count,
                        g_log="games.log", g_logsync=1, g_gametype=self.mode, **self.settings)
        cmd = [self.args.ref or "build/iodinquake3"]
        for key, val in settings.items():
            cmd.extend(["+set", key, str(val)])
        with self.logfile.open("w") as log:
            self.server = subprocess.Popen(cmd+["+devmap", self.map], stdin=subprocess.PIPE,
                stdout=log, stderr=subprocess.STDOUT, text=True, env=dict(os.environ, HOME=str(self.home)))
        if self.args.bad:
            self.relay = Relay(port)
            self.relay.start()
            port = self.relay.downstream.getsockname()[1]
        self.port=port
        self.players = subprocess.Popen(["build/players",self.args.root,str(port),str(self.count+1)],
            stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
        threading.Thread(target=reader,args=(self.players.stdout,self.lines),daemon=True).start()
        self.wait(lambda: self.ready(), "server startup", 12)

    def ready(self):
        text = self.logfile.read_text(errors="replace")
        return "Running map" in text or "Hunk_ClearToMark" in text or "Server Initialization Complete" in text or "items registered" in text

    def log(self):
        return (self.home/"baseq3"/"games.log").read_text(errors="replace")

    def stop(self):
        if self.players:
            try:
                self.players.stdin.close()
            except BrokenPipeError:
                pass
            try:
                self.players.wait(3)
            except subprocess.TimeoutExpired:
                self.players.kill()
                self.players.wait()
        if self.relay:
            self.relay.done.set()
            self.relay.join()
        if self.server and self.server.poll() is None:
            self.admin("quit")
            try:
                self.server.wait(4)
            except subprocess.TimeoutExpired:
                self.server.terminate()
                self.server.wait(5)

    def admin(self, text):
        print(text, file=self.server.stdin, flush=True)

    def send(self, i, action):
        print(i, action, file=self.players.stdin, flush=True)

    def pump(self, timeout):
        require(self.server.poll() is None, "server exited")
        try:
            line = self.lines.get(timeout=max(0, timeout))
        except queue.Empty:
            return
        require(line is not None, "players exited")
        a = line.split()
        if not a or a[0]=="ready":
            return
        if a[0] == "snap":
            snap = Snapshot(*map(int,a[1:]))
            old = self.snap.get(snap.index)
            if old is not None:
                require(snap.seq > old.seq and snap.time >= old.time, "snapshot regression")
                require(snap.slot == old.slot and snap.reliable >= old.reliable, "client state regression")
            self.snap[snap.index] = snap
        elif a[0] in ("event","reason","map","state"):
            i = int(a[1])
            if a[0]=="map":
                self.maps.append((i,a[2]))
                self.snap.pop(i,None)
            elif a[0]=="state":
                self.states[i]=a[2]
                if a[2]!="Active":
                    self.snap.pop(i,None)
            self.events.append(line)
            if self.args.verbose:
                print(line, flush=True)

    def wait(self, predicate, label, seconds=7):
        end = min(clock()+seconds,self.limit)
        while not predicate():
            require(clock()<end, label)
            self.pump(min(.04,end-clock()))

    def sleep(self, seconds):
        end = clock()+seconds
        self.wait(lambda: clock()>=end,"pause",seconds+1)

    def join(self, ids):
        for i in ids:
            self.snap.pop(i,None)
            self.send(i,"join")
        self.wait(lambda: all(i in self.snap and self.snap[i].ack>=1 for i in ids),"join",13)

        if self.args.bad and len(ids)==2:
            for a in ids:
                for n in range(3):
                    self.send(a,f"cmd say marker{a}{n}")
            for a in ids:
                for n in range(3):
                    self.notice(f"marker{a}{n}",ids)
            self.wait(lambda: all(self.snap[i].sent==self.snap[i].ack for i in ids),"chat ACK")

    def shoot(self, a,b):
        # A short setup teleport puts the shooter next to the target.
        # Aim is recomputed from snapshots. Damage comes from weapon commands.
        before = self.snap[a]
        for dx,dy,yaw in [(44,0,180),(-44,0,0),(0,44,270),(0,-44,90)]:
            victim = self.snap[b]
            self.send(a,f"cmd setviewpos {victim.x+dx} {victim.y+dy} {victim.z+1} {yaw}")
            self.sleep(.45)
            shooter = self.snap[a]
            self.send(a,f"fire {b}")
            self.sleep(.95)
            if self.snap[a].hits>shooter.hits or self.snap[a].score>before.score:
                break
            self.send(a,"fire -1")
        self.wait(lambda: self.snap[a].score>before.score,"weapon frag",6)
        self.send(a,"fire -1")
        self.wait(lambda: self.snap[b].health<=0,"death snapshot")
        require(self.snap[a].ammo<before.ammo and self.snap[a].hits>before.hits,"weapon damage")

    def duel(self):
        self.join(range(2))
        self.admin("set nextmap map q3dm17")
        old = self.snap.copy()
        for i in range(2):
            self.send(i,"move 60")
        self.sleep(.45)
        for i in range(2):
            self.send(i,"move 0")
            require(self.snap[i][15:18]!=old[i][15:18],"movement")
        self.sleep(.5)
        for round_no, a in enumerate((0,1,0)):
            self.shoot(a,1-a)
            if round_no<2:
                self.sleep(1.8)
                self.send(1-a,"fire -2")
                self.wait(lambda: self.snap[1-a].health>0,"respawn")
                self.send(1-a,"fire -1")
                self.sleep(.6)
        require([self.snap[i].score for i in range(2)]==[2,1],"scoreboard")
        self.wait(lambda: all(self.snap[i].pm==5 for i in range(2)),"intermission")
        for i in range(2):
            self.send(i,"fire -2")
        self.wait(lambda: all((i,"q3dm17") in self.maps and i in self.snap for i in range(2)),"next map",14)
        log=self.log()
        require(log.count("by MOD_MACHINEGUN")>=3 and "Exit: Fraglimit hit" in log and log.count("InitGame:")>=2,"game log")
        return "kills=3 score=2-1 intermission=1 carried=2"


    def notice(self, text, ids, start=0, seconds=7):
        self.wait(lambda: all(any(line.startswith(f"event {i} ") and text in line for line in self.events[start:])
                              for i in ids), text, seconds)

    def stock(self):
        self.join([0])
        home = self.home/"stock"
        home.mkdir()
        cmd = [self.args.client, "+set", "fs_basepath", self.args.root,
               "+set", "fs_homepath", str(home), "+set", "net_ip", "127.0.0.1",
               "+set", "net_enabled", "1", "+set", "net_port", "28992",
               "+set", "cl_renderer", "opengl1", "+set", "s_initsound", "0",
               "+set", "cl_motd", "0", "+set", "com_introplayed", "1",
               "+set", "r_fullscreen", "0", "+set", "r_mode", "-1",
               "+set", "r_customwidth", "320", "+set", "r_customheight", "240",
               "+set", "com_maxfps", "30", "+set", "bot_enable", "0",
               "+set", "r_picmip", "3", "+set", "r_vertexlight", "1",
               "+set", "name", "stock", "+connect", f"127.0.0.1:{self.port}",
               "+wait", "180", "+say", "stock-present", "+wait", "45",
               "+disconnect", "+wait", "10", "+quit"]
        env = dict(os.environ,HOME=str(home),SDL_VIDEODRIVER="offscreen",SDL_AUDIODRIVER="dummy",
                   LIBGL_ALWAYS_SOFTWARE="1",LP_NUM_THREADS="2")
        for var in ("DISPLAY","WAYLAND_DISPLAY"):
            env.pop(var,None)
        with (home/"client.log").open("w") as log:
            proc = subprocess.Popen(cmd,env=env,stdout=log,stderr=subprocess.STDOUT)
            try:
                self.wait(lambda: proc.poll() is not None,"stock client",50)
                require(proc.returncode==0,"stock client exit")
                self.notice("stock-present",[0],seconds=2)
                self.wait(lambda: "ClientDisconnect:" in self.log(),"stock disconnect")
            finally:
                if proc.poll() is None:
                    proc.kill()
                    proc.wait()
        return "stock=1 chat=1 leave=1"

    def bench(self):
        ids = range(8)
        self.join(ids)
        for i in ids:
            self.send(i,"move 64")
        self.sleep(2)
        def sample():
            # Server main-thread scheduled CPU, excluding sleep and client CPU.
            ns = int(Path(f"/proc/{self.server.pid}/schedstat").read_text().split()[0])
            return clock(),ns,self.snap[0].time,[self.snap[i].seq for i in ids]
        wall,cpu,sim,seq = sample()
        self.sleep(15)
        end,ns,stamp,last = sample()
        frames = (stamp-sim)//50
        require(frames>=250 and all(b-a>=200 for a,b in zip(seq,last)),"frame progress")
        require(all(self.snap[i].ack==self.snap[i].sent for i in ids),"unacked")
        return f"players=8 frames={frames} cpu_ms/frame={(ns-cpu)/frames/1e6:.4f} wall_ms/frame={1000*(end-wall)/frames:.3f}"

    def check(self):
        require(not any("Malformed" in line or "connection timed out" in line for line in self.events),"desync")
        if self.args.bad and self.args.part in ("duel","controls","ctf","tdm"):
            for writer in range(2):
                for n in range(3):
                    marker=f"marker{writer}{n}"
                    for recipient in range(2):
                        count=sum(x.startswith(f"event {recipient} chat ") and marker in x for x in self.events)
                        require(count==1,"missing or duplicate reliable chat")
        if self.args.part not in ("controls","stock"):
            expected = 2 if self.args.part=="duel" else 1
            for i in range(self.count):
                require(sum(e==f"state {i} Connected" for e in self.events)==1,"reconnect")
                require(sum(x==i for x,_ in self.maps)==expected,"gamestate count")
                require(self.states[i]=="Active","disconnected")
            self.wait(lambda: all(self.snap[i].ack==self.snap[i].sent for i in range(self.count)),"reliable ACK")
        if self.relay:
            for stats in self.relay.counters:
                require(all(stats[k] for k in ("drop","dup","late")),"relay coverage")
            print("relay",*[dict(x) for x in self.relay.counters],sep="\t",flush=True)

    def controls(self):
        both = range(2)
        self.join(both)
        self.wait(lambda: all(self.snap[i].warm>0 for i in both),"warmup")
        self.notice("map_restart",both)
        self.wait(lambda: all(self.snap[i].warm==0 for i in both),"warmup complete")
        self.admin("set g_doWarmup 0")
        old = self.snap[0].id
        start = len(self.events)
        self.admin("map_restart 0")
        self.notice("map_restart",both,start)
        self.wait(lambda: all(self.snap[i].id>old for i in both),"restart server ID")
        for answer, outcome in [("yes","passed"),("no","failed")]:
            start = len(self.events)
            self.send(0,"cmd callvote fraglimit 12")
            self.wait(lambda: all(self.snap[i].vote>0 for i in both),"vote opened")
            self.send(1,"cmd vote "+answer)
            self.notice("Vote "+outcome,both,start)
            self.wait(lambda: all(self.snap[i].vote==0 for i in both),"vote finished")
        self.send(2,"join")
        self.wait(lambda: "reason 2 Server is full" in self.events,"server full")
        self.send(2,"leave")
        self.send(0,"leave")
        self.wait(lambda: self.log().count("ClientDisconnect:")>=1,"voluntary departure")
        self.notice('print "unit0^7 disconnected',[1])
        self.sleep(1.3)
        self.join([0])
        self.send(1,"pause")
        self.wait(lambda: self.log().count("ClientDisconnect:")>=2,"timeout",9)
        self.notice('print "unit1^7 timed out',[0])
        self.join([2])
        self.admin("kick unit0")
        self.wait(lambda: self.log().count("ClientDisconnect:")>=3,"kick")
        self.notice('print "unit0^7 was kicked',[2])
        require(self.log().count("ClientBegin:")>=4,"rejoin log")
        for i,n in enumerate((2,1,1)):
            require(self.events.count(f"state {i} Connected")==n,"unexpected reconnect")
        return "warmup=1 restart=1 votes=pass,fail full=1 rejoin=1 timeout=1 kick=1"

    def teams(self):
        self.join(range(2))
        self.wait(lambda: {self.snap[i].team for i in range(2)}=={1,2},"team balance")
        self.sleep(.7)
        red = next(i for i in range(2) if self.snap[i].team==1)
        if self.mode==3:
            self.shoot(red,1-red)
            self.wait(lambda: all(self.snap[i].red==1 for i in range(2)),"team frag")
            require("Kill:" in self.log(),"team kill log")
            return "balanced=1 red=1 blue=0"
        for color in ("blue","red"):
            def touched():
                if color=="blue":
                    return all(self.snap[i].flag==1 for i in range(2))
                return self.snap[red].captures>=1 and all(self.snap[i].red==1 for i in range(2))
            # Setviewpos kicks the player forward. A long movement command
            # can cross the trigger between touches, so retry a missed run.
            for _ in range(5):
                self.send(red,"flag "+color)
                self.sleep(.8)
                if touched():
                    break
            require(touched(),color+" flag touch")
        self.notice("captured the BLUE flag",range(2))
        require(self.log().count("ClientBegin:")>=2,"CTF join log")
        return "balanced=1 taken=1 captures=1"


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("root")
    parser.add_argument("part",choices=["duel","controls","tdm","ctf","bench","stock"])
    parser.add_argument("--ref")
    parser.add_argument("--client",default="build/Release/ioquake3")
    parser.add_argument("--bad",action="store_true")
    parser.add_argument("-v","--verbose",action="store_true")
    args=parser.parse_args()
    with tempfile.TemporaryDirectory() as home:
        m=Match(args,home)
        try:
            m.start()
            result=m.teams() if m.mode else getattr(m,args.part)()
            m.check()
            print("play",args.part,result,sep="\t",flush=True)
        except Exception:
            print("states",m.states,"maps",m.maps,"last",m.events[-7:],flush=True)
            print(m.snap,flush=True)
            if args.verbose:
                print(m.logfile.read_text(errors="replace")[-700:])
            raise
        finally:
            m.stop()


if __name__=="__main__":
    main()
