# Running a game

## Launch options

Start the program without arguments to open the menu, or add any of these
to the command.

| Action | Arguments |
| --- | --- |
| Open Team Arena | `+set fs_game missionpack` |
| Start a single-player arena | `+spmap q3dm1` |
| Host a local match with a bot | `+map q3dm1 +addbot sarge 4` |
| Join a protocol 68 or 71 server | `+connect 127.0.0.1:27960` |
| Start a dedicated server | `+set dedicated 1 +set net_port 27960 +map q3dm1` |
| Play a recorded demo | `+demo walk` |

A game you host from the menu or with `+map` accepts players from your
network on UDP port 27960. They join with `+connect` and your address. Your
firewall must allow it.

While hosting, type `timelimit 7` in the console to set a seven-minute
match, or `timelimit` to see the current value. The same works for
`fraglimit`, `capturelimit` and `g_gravity`. The game saves the three
limits in `q3config.cfg`. Use `seta g_gravity 700` to save gravity too.

A dedicated server listens on loopback (127.0.0.1) by default, so only the
same machine can connect. Add `+set net_ip 0.0.0.0` to accept other
players. Mode 1 keeps the server unlisted. Dedicated startup reads
`default.cfg`, `q3config.cfg` and `autoexec.cfg` in order, then reapplies
command-line settings. `+safe` or `+cvar_restart` skips `q3config.cfg`.
Set `+set fs_homepath` to a writable profile directory to load its configs
and allow home writes such as `baseq3/games.log`. Without it, the server
reads the installation and disables home writes.

## Blast Hall

Choose **Maps → Blast Hall** in Boxer, or run `boxer +map blast_hall`
with the base and test map packages. Press **F5** before firing. **F9**
restores the saved positions, clears shots and releases anything held.
D-pad left and right save and restore too.

| On foot | Keyboard and mouse | Gamepad |
|---|---|---|
| Select rocket launcher or grab tool | 1 or 2 | Right shoulder cycles |
| Fire or throw | Left click | Right trigger |
| Grab or release gently | Middle click | Left trigger |
| Pull closer or move farther while using grab | Wheel up or down | D-pad up or down |

Aim down, jump and fire together to reach the ledges. Carry speed into
the jump to cross the gap between the two platforms. Rockets repeat every
0.8 seconds while held. They push without doing damage. The three crate
types weigh 18, 40 and 160 kg. Try the shelf, drums and moving lift too.

With an empty grab tool, fire to push at the crosshair (`cg_grabPush`, 800 N·s up close, fading to zero at 20 m). Expect recoil in the air.
The grab tool reaches 20 m. A wall can break the hold. The console settings
`cg_grabMass` (300 kg), `cg_grabForce` (12000 N), `cg_grabSpeed` (10 m/s)
and `cg_grabThrow` (800 N·s) tune the pull and throw. Heavier objects drag.
Use **R** or **Y** to call a machine. Try `cg_grabMass 1000` to right a
fallen machine. Once mounted, the triggers control the machine again.

### Walking a body from a plan

In Blast Hall, press **T** or **D-pad up** to cycle past the four machines
to the dog, human and spider. With the grab tool selected on foot, D-pad
up still adjusts reach. Switch to the launcher first. The console commands
`callride human`, `callride spider` and `callride dog` select a body directly.

The camera follows the body while the player stays on foot. Use **W/S** or
the left stick to walk ahead or back. Turn with **A/D**, the stick or the
mouse. Press **E** or **X** to return to the player and use the tools.
Aim at the trunk to grab or shove it. The legs find footholds but have no
separate collision shapes. Press **E** or **X** again to follow, or **R**
or **Y** to call a fresh upright body in front of the player.

### Package downloads

Downloads start disabled. Set `cl_allowDownload 1` before connecting to a
server you trust. The connection screen shows the package, size and
transfer progress. Press Escape to cancel. Set `cl_allowDownload 0` to
turn downloads off again.
The Automatic Downloading option in the stock menus sets it too. A game
module cannot change it any other way.

To serve the packages your map or mod uses, set `sv_allowDownload 1`
before loading the map. Set `sv_dlURL` to an HTTP base URL for a mirror.
For example, a mirror at `http://example.org/q3` should serve
`http://example.org/q3/baseq3/example.pk3`. Without a mirror the server
uses UDP. On either side, use 3 for UDP only or 5 for HTTP only.

Only packages on the server's reference list can be requested. Install the
original game and expansion packages yourself. Each new archive must fit
within 512 MiB. It is written to a temporary file in the game’s home
directory, checked against the server’s package checksum and installed
without overwriting an existing file. If another version is installed, the
new file gets a checksum suffix such as `map.1234abcd.pk3`. The checksum
checks compatibility.
It cannot establish that a server or the content it offers is trustworthy.

HTTP requires a content length. If a mirror is unavailable or requires HTTPS,
the client tries UDP when both sides allow it and no package bytes have
arrived. Up to three redirects
are allowed. Public servers cannot direct downloads to LAN addresses.
A transfer with no progress for 30 seconds stops and removes the partial file.

### Public listing and bans

Use `+set dedicated 2 +set net_ip 0.0.0.0 +map q3dm1` for public listing.
Make sure the UDP port is reachable. A loopback bind disables listing.
The server announces itself on map load, every five minutes, on the first
join, when full or empty, and twice on shutdown. Use `heartbeat` to request
an immediate update. Set `sv_master1` through `sv_master5` to IPv4 addresses
or hostnames, optionally followed by a port (default 27950). The first two
default to `master.quake3arena.com` and `directory.ioquake3.org`. Set unused
entries to `""` when using a private master.

Use `banaddr 192.0.2.0/24` to block a range and `exceptaddr 192.0.2.5`
to let one address through. Both commands also accept a player slot and
an optional prefix length. Bans apply at connection time. Use `clientkick`
to remove a connected player. `listbans` numbers bans and exceptions
separately. `bandel` and `exceptdel` take a list number, IPv4 address or
range. `flushbans` clears both lists.

Changes are saved in `sv_banFile` (default `serverbans.dat`) under the
current game's home folder. Use `rehashbans` after editing the file.
Each line holds 0 for a ban or 1 for an exception, the IPv4 address and
the prefix length, separated by spaces. An empty filename disables saving.

The Boxer client stores settings in `~/.local/share/boxer` on Linux and
`%APPDATA%\boxer` on Windows. It starts with a fresh profile and does
not import settings from iOdinquake3. Use `+set fs_homepath` with a separate
writable directory to isolate a profile or give a dedicated server a home.
Connections negotiate protocol 71 or the original 1.32 protocol 68.
Use `+set com_legacyprotocol 0` to disable fallback or `+set com_protocol 68`
to use only protocol 68.

In the console, `record walk` and `stoprecord` create `walk.dm_68` or
`walk.dm_71` according to the session. To play an older demo, enter its full name,
for example `demo walk.dm_67` or `demo walk.dm_66`. With a bare name,
`demo walk` tries the configured legacy and current protocols first,
then 67 and 66. The default order is 68, 71, 67, 66.
Use `status` and `kick allbots` on the server.

Enter `padsetup` in the game console to enable a controller and analog sticks.
It fills only empty pad bindings. The left stick moves and the right stick
looks. RT fires, LT zooms, A jumps, B crouches, X uses an item, and the
shoulders cycle weapons. Back shows scores and Start toggles the menu.
It adjusts default forward and side sensitivity for full stick travel,
keeps custom values and saves the setup in your profile.

## Voice chat

Bind a key to talk, for example `bind v +voiprecord`, and hold it down. The
microphone is open only while you hold the key, and nothing is recorded to
disk, except that a demo you record has your voice in it. A meter at the
top of the screen shows the level. It works with ioquake3 players on servers
of both engines, and needs a `rate` of 25000 or more. The program loads the
Opus library when it starts: `opus.dll` beside the program on Windows, the
system's `libopus.so.0` on Linux. Without it the game says once that voice
chat is off.

| Setting | Meaning |
| --- | --- |
| `cl_voip` | 0 turns voice chat off, both ways |
| `cl_voipSendTarget` | Who hears you: `all`, `none`, `attacker`, `crosshair`, `spatial` (everybody, from where you stand) or client numbers such as `0,3`. It starts as `spatial` for every server |
| `cl_voipUseVAD` | 1 opens the microphone for as long as you play and sends when you speak. Off unless you set it |
| `cl_voipVADThreshold` | How loud speech must be for that, 0.25 at first |
| `cl_voipCaptureMult` | Makes your voice louder, 2 at first |
| `cl_voipGainDuringCapture` | The volume of the game while you talk, 0.2 at first |
| `cl_voipShowMeter` | 0 hides the meter |
| `sv_voip` | On a server, 0 stops relaying voice from the next map on |

`voip ignore 3` and `voip unignore 3` silence one player, `voip gain 3 0.5`
sets how loud that player is, and `voip muteall` and `voip unmuteall` are for
everybody. `status` on the server lists the numbers.

A mod or a server cannot open the microphone. Console text, key bindings and
settings that come from a game module run without access to protected
settings and the voice commands. So do scripts inside a package and `.cfg`
files that a module wrote, which start with `// written by a game module`.
Keep your own voice key in `q3config.cfg` or `autoexec.cfg`, or type it in
the console. In a saved profile, `untrusted` before a line means that a
module chose it. Delete that word to make the line yours.

## Graphics controls

For a brighter map, try `r_mapOverBrightBits 3` and `vid_restart`. The
default is 2. These controls also take effect on `vid_restart`.

| Setting | Default | Effect |
| --- | --- | --- |
| `r_fullbright` | 0 | 1 replaces map lightmaps with white. Scripted effects still apply. |
| `r_intensity` | 1 | Multiplies RGB in mipmapped textures before generating mip levels. |
| `r_greyscale` | 0 | Fades the entire frame to grey at 1. |
| `r_mapGreyScale` | 0 | 1 desaturates map images, fog and baked light. Negative values affect baked light alone. |
| `r_picmip` | 1, Boxer's own game 0 | How often pictures are halved before they are drawn. 0 draws them in full size. |
| `r_ext_texture_filter_anisotropic` | 0, Boxer's own game 1 | 1 keeps floors and walls sharp at a flat angle, as far as `r_ext_max_anisotropy` (2, own game 8) allows. |
| `r_ext_multisample` | 0, Boxer's own game -1 | Smooth edges: 2 or 4 samples for each dot, 0 for none. The renderer chooses a supported count. Higher counts use more graphics memory. |

A profile written before Boxer's own game had its own values gets them once, where it still holds the old ones. What you
set afterwards stays.

With `r_ext_multisample -1` the machine has to show that it has room. 20 seconds of the first match of two are watched. If its
pictures come in time, the next arena tries 2 samples. If that is in time too and the graphics card has room, the one after it tries 4.
When pictures come late it goes back a step and tries no more. The console says what was decided. It is found out again for a larger or smaller picture, another rate of the screen, or two views after one.
`r_smoothing` keeps the result. Empty it to measure once more.

`r_lightmap 1` shows the lighting pass immediately. `r_dlightBacks 0`
excludes triangles facing away from a projected light. `r_railWidth` (16),
`r_railCoreWidth` (6) and `r_railSegmentLength` (32) change the width and
spacing of rail effects. `r_drawSun 1` draws the sun shader in sky views.
`r_lodCurveError` (250) controls how many subdivisions survive at a
distance. It requires cheats.

### Inspecting a map

Use `devmap q3dm1` for a local game with cheats. Set a switch to 1 to
enable it and 0 to turn it off unless noted below.

- `r_showtris` outlines triangles and `r_shownormals` draws vertex normals.
  `r_debugSurface 1` outlines the last collision patch hit. Set
  `r_debugSurfaceUpdate 0` to freeze it. The overlay stops at 131072 lines
  or the space left in the frame buffers.
- `r_nocurves`, `r_noportals`, `r_drawentities 0` and `r_drawworld 0`
  isolate scene elements. `r_novis` bypasses visibility and door masks.
  `r_lockpvs` freezes the current visibility set while the camera moves.
  `r_nocull 1` also draws what lies outside the view; the picture must stay the same.
- `r_singleShader 1` followed by `vid_restart` uses the default material
  on non-sky map surfaces. `r_nobind` replaces texture bindings with
  the light texture. `r_clear` clears the background pink.
  `r_debugSort` limits draws to a positive shader sort key or lower.
- `r_showImages` shows the first 300 level image slots. Mode 2 scales the
  tiles by image size. `r_printShaders` prints explicit shader names on
  load. `r_debugLight` prints first-person ambient and directed lighting.
- `r_showcluster` prints cluster and area changes. `r_speeds` shows draw
  counts (1), patches and models (2), cluster (3), dynamic lights (4),
  far plane (5), flares (6) or what was left out (7: tested/drawn/left out for
  groups, cells, things and the sun's casters). With `r_speeds 1`, `r_measureOverdraw 1`
  counts fragments per pixel using stencil readback. This slows rendering,
  requires stencil and cannot run with multisampling or `cg_shadows 2`.
- `r_ambientScale` (0.6) and `r_directedScale` (1) scale grid lighting.
  `r_znear` (4) moves the near clipping plane. `r_offsetFactor` (-1) and
  `r_offsetUnits` (-2) control depth bias for decals. `r_flareSize` (40)
  and `r_flareFade` (7) tune surface flares with `r_flares 2`.

## Sunlight

In the yard and streamed valley, `r_sun 2` (default) lights the machines
and props and draws a moving shadow across a 20 m patch around the machine.
Use `r_sun 1` to keep the lighting and soft foot shadows alone, or
`r_sun 0` for the original picture. The setting takes effect immediately.
Cards without a sampleable depth format use level 1 in place of level 2.
Quake III maps keep their original lighting at every setting.

## Frame pacing

A fresh profile defaults to `r_swapInterval 0` (vsync off). A saved value
overrides the default. In the game console, enter `r_swapInterval 1` to
enable vsync or `r_swapInterval 0` to disable it. The change takes effect
without a restart. `com_maxfps` limits the frame rate separately. With
vsync on, a higher cap can still leave presentation limited by the display
refresh rate. See [recording frame times](../tools/render-check/README.md#recording-client-frame-times).

## Team Arena

Install the expansion's `missionpack` folder alongside `baseq3`. Use the
original data and the 1.32 updates (`missionpack/pak0.pk3` through
`pak3.pk3`). Choose Team Arena on the Quake III main menu or start with
`+set fs_game missionpack`. Use the expansion’s Quake3 button to return.
Each game saves its own `q3config.cfg` under its folder in the profile.

Choose Skirmish to play against bots. To start a local One Flag CTF match
directly, use `+set fs_game missionpack +set g_gametype 5 +map mpteam1`.
Overload uses 6 and Harvester uses 7. Add a teammate with `addbot sarge 3 red`
and an opponent with `addbot major 3 blue` in the console.

During team play, press Esc and choose Orders. These use recorded voice
lines and text from the game files. The HUD choices in Options are Normal
(`ui/hud.txt`) and Small (`ui/hud2.txt`).

### Distance mist

An outdoor map can add three numbers in worldspawn. For example,
`"boxerMist" "3200 19200 3200"` keeps the first 3,200 map units clear,
hides the distant edge at 19,200 units and halves the low air density
for a ray whose midpoint is 3,200 units above zero. Set the second
number inside the guaranteed reach of the terrain. Use a nonnegative
first distance, a larger second distance and a height of at least one.
Omitting the key leaves existing lighting and sky behaviour in place.

The sky box and distant scenery share the horizon colour. On a map
with a painted dome instead, identify its single opaque texture with
`"boxerDome" "textures/example/sky.tga"`. Keep the file extension as
written in the material. The dome keeps its clouds above the horizon.
The direction in `_sun` warms the air on the sunlit side.

For each camera, keep a separate `mapscene.Mist_Fade`. Before submitting
the view, call `mapscene.set_mist(scene, &fade, strength, seconds)` with
elapsed seconds. Use 1 for full strength, 0.35 for a lighter view and
0 to disable the distance fade. Changes ease over a third of a second.
The sky stays fixed during a change. A positive strength still hides
the edge at the same distance.
