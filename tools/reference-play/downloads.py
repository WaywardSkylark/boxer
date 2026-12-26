# SPDX-License-Identifier: GPL-2.0-or-later
"""Exercise the download screen and a generated package on loopback."""
import os, sys, tempfile, time, socket, subprocess, threading, zipfile
from pathlib import Path
from http.server import HTTPServer, SimpleHTTPRequestHandler

game, server, client, mode = sys.argv[1:]
with tempfile.TemporaryDirectory() as tmp:
    root = Path(tmp)
    home = root / "home"
    home.mkdir()
    source = root / "fixture" / "sample.pk3"
    source.parent.mkdir()
    with zipfile.ZipFile(source, "w") as z:
        z.writestr("sample.txt", bytes(range(256))*4096)
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
        sock.bind(("127.0.0.1", 0))
        port = str(sock.getsockname()[1])
    address = "127.0.0.1:" + port
    env = dict(os.environ, HOME=tmp, SDL_AUDIO_DRIVER="dummy", SDL_AUDIODRIVER="dummy",
               XDG_DATA_HOME=tmp, XDG_CONFIG_HOME=tmp, SDL_VIDEODRIVER="offscreen",
               LIBGL_ALWAYS_SOFTWARE="1", LP_NUM_THREADS="1")
    cmd = [server, "+set","dedicated","1","+set","fs_basepath",game,"+set","fs_homepath",tmp,
           "+set","fs_game","fixture","+set","net_ip","127.0.0.1","+set","net_port",port,
           "+set","com_standalone","0","+set","net_enabled","1","+set","sv_pure","1",
           "+set","sv_allowDownload","1","+set","sv_reconnectlimit","0","+set","bot_enable","0"]
    if mode == "http":
        class Handler(SimpleHTTPRequestHandler):
            def __init__(self,*args,**kw):
                super().__init__(*args,directory=tmp,**kw)
            def do_GET(self):
                if self.path.startswith('/redirect/'):
                    self.send_response(302)
                    self.send_header("Location",self.path[len('/redirect'):])
                    self.end_headers()
                else:
                    super().do_GET()
        http = HTTPServer(("127.0.0.1",0), Handler)
        threading.Thread(target=http.serve_forever,daemon=True).start()
        cmd += ["+set","sv_dlURL",f"http://127.0.0.1:{http.server_port}/redirect"]
    target = home / "fixture" / source.name
    if mode in ("https","invalid"):
        cmd += ["+set","sv_dlURL","https://127.0.0.1/" if mode=="https" else "invalid"]
    if mode == "version":
        target.parent.mkdir()
        with zipfile.ZipFile(target,"w") as z:
            z.writestr("sample.txt",b"previous")
        old = target.read_bytes()
    with open(root/"server.log","w") as log, subprocess.Popen(cmd+["+map","q3dm1"],env=env,
            stdin=subprocess.DEVNULL,stdout=log,stderr=subprocess.STDOUT) as srv:
        try:
            time.sleep(2)
            assert srv.poll() is None, "dedicated startup failed"
            if mode == "reference":
                args = [client,"+set","fs_basepath",game,"+set","fs_homepath",str(home),
                        "+set","cl_allowDownload","1","+set","com_standalone","0",
                        "+set","cl_renderer","opengl1","+set","net_ip","127.0.0.1",
                        "+set","net_enabled","1","+set","net_port","0","+set","r_mode","3",
                        "+set","r_fullscreen","0","+set","s_initsound","0","+set","com_introplayed","1",
                        "+set","cl_motd","0","+set","com_maxfps","30","+connect",address]
                with open(root/"client.log","w") as out, subprocess.Popen(args,env=env,
                        stdin=subprocess.DEVNULL,stdout=out,stderr=subprocess.STDOUT) as proc:
                    try:
                        for _ in range(300):
                            if proc.poll() is not None or target.exists(): break
                            time.sleep(.1)
                        if not target.exists():
                            lines=(root/"client.log").read_text(errors="replace").splitlines()
                            print([x for x in lines if "ERROR" in x or "download" in x.lower()][-6:])
                            raise RuntimeError("reference client did not install package")
                    finally:
                        proc.terminate()
                        proc.wait(10)
            else:
                subprocess.run([client,game,str(home),str(root/"trace"),"download",address,mode],
                               env=env,check=True,timeout=48)
            if mode == "cancel":
                assert not target.exists()
            elif mode == "version":
                assert target.read_bytes()==old
                saved, = target.parent.glob("sample.????????.pk3")
                assert saved.read_bytes()==source.read_bytes()
            else:
                assert target.read_bytes()==source.read_bytes()
            assert not list(home.rglob("*.writing"))
            print(mode,"passed")
        finally:
            srv.terminate()
            srv.wait(10)
