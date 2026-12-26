# Running a game

Start the program without arguments to open the menu, or add any of these
to the command.

| Action | Arguments |
| --- | --- |
| Start a single-player arena | `+spmap q3dm1` |
| Host a local match with a bot | `+map q3dm1 +addbot sarge 4` |
| Join a protocol 71 server | `+connect 127.0.0.1:27960` |
| Start a dedicated server | `+set dedicated 1 +set net_port 27960 +map q3dm1` |
| Play a recorded demo | `+demo walk` |

A game you host from the menu or with `+map` accepts players from your
network on UDP port 27960. They join with `+connect` and your address. Your
firewall must allow it.

A dedicated server listens on loopback (127.0.0.1) by default, so only the
same machine can connect. Add `+set net_ip 0.0.0.0` to accept other
players. It is not announced to the public server list. Dedicated startup reads
`default.cfg`, `q3config.cfg` and `autoexec.cfg` in order, then reapplies
command-line settings. `+safe` or `+cvar_restart` skips `q3config.cfg`.
Set `+set fs_homepath` to a writable profile directory to load its configs
and allow home writes such as `baseq3/games.log`. Without it, the server
reads the installation and disables home writes.

The client stores settings in `~/.local/share/iodinquake3` on Linux and
`%APPDATA%\iodinquake3` on Windows. Use `+set fs_homepath` with a separate
writable directory to isolate a profile or give a dedicated server a home.
In the console, `record walk` and `stoprecord` create a protocol 71 demo.
Use `status` and `kick allbots` on the server.

Enter `padsetup` in the game console to enable a controller and analog sticks.
It fills only empty pad bindings. The left stick moves and the right stick
looks. RT fires, LT zooms, A jumps, B crouches, X uses an item, and the
shoulders cycle weapons. Back shows scores and Start toggles the menu.
It adjusts default forward and side sensitivity for full stick travel,
keeps custom values and saves the setup in your profile.

## Frame pacing

A fresh profile defaults to `r_swapInterval 0` (vsync off). A saved value
overrides the default. In the game console, enter `r_swapInterval 1` to
enable vsync or `r_swapInterval 0` to disable it. The change takes effect
without a restart. `com_maxfps` limits the frame rate separately. With
vsync on, a higher cap can still leave presentation limited by the display
refresh rate. See [recording frame times](../tools/render-check/README.md#recording-client-frame-times).
