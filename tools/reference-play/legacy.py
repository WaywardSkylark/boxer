# SPDX-License-Identifier: GPL-2.0-or-later
"""Live protocol 68 joins and playback in isolated homes on loopback."""
import os, socket, subprocess, sys, tempfile, time
from pathlib import Path

game, dedicated, client, reference = sys.argv[1:]
env = dict(os.environ, SDL_AUDIODRIVER="dummy", SDL_AUDIO_DRIVER="dummy",
           SDL_VIDEODRIVER="offscreen", LIBGL_ALWAYS_SOFTWARE="1", LP_NUM_THREADS="1")
for incoming in (False,True):
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        home = root/"home"
        home.mkdir()
        env.update(HOME=tmp, XDG_DATA_HOME=tmp, XDG_CONFIG_HOME=tmp)
        with socket.socket(socket.AF_INET,socket.SOCK_DGRAM) as sock:
            sock.bind(("127.0.0.1",0))
            port = str(sock.getsockname()[1])
        peer = "127.0.0.1:"+port
        common = ["+set","com_standalone","0","+set","fs_basepath",game,
                  "+set","net_ip","127.0.0.1","+set","net_enabled","1"]
        server = dedicated if incoming else Path(reference)/"ioq3ded"
        args = [server,*common,"+set","fs_homepath",tmp,"+set","dedicated","1",
                "+set","net_port",port,"+set","com_protocol","68","+set","vm_game","1",
                "+set","bot_enable","0","+set","sv_pure","1","+map","q3dm1"]
        with open(root/"server.log","w") as log, subprocess.Popen(args,env=env,
                stdin=subprocess.DEVNULL,stdout=log,stderr=subprocess.STDOUT) as srv:
            try:
                time.sleep(2)
                assert srv.poll() is None, "server startup failed"
                if incoming:
                    args = [Path(reference)/"ioquake3",*common,"+set","fs_homepath",home,
                            "+set","net_port","0","+set","cl_renderer","opengl1",
                            "+set","r_mode","3","+set","r_fullscreen","0","+set","s_initsound","0",
                            "+set","com_introplayed","1","+set","cl_motd","0","+set","com_maxfps","30",
                            "+set","activeAction","record classic; wait 60; stoprecord; wait 2; quit",
                            "+connect",peer]
                    with open(root/"client.log","w") as out:
                        subprocess.run(args,env=env,stdout=out,stderr=subprocess.STDOUT,timeout=27,check=True)
                subprocess.run([client,game,home,root/"trace","legacy","replay" if incoming else peer],
                               env=env,check=True,timeout=32)
                assert (home/"baseq3/demos/classic.dm_68").stat().st_size>100
                print("ioquake3" if incoming else "Odin","client recorded a playable protocol 68 demo")
            finally:
                srv.terminate()
                srv.wait(10)
