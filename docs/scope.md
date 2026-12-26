# What is supported

The supported games are Quake III Arena (`baseq3`) and Team Arena
(`missionpack`) with their original game modules. The client, dedicated server
and listen server share one executable. The following features are outside this target.

| Area | Available | Left out |
| --- | --- | --- |
| Systems | Linux x86-64 and Windows x64 | Other targets, including macOS, web browsers and 32-bit systems |
| Games | Quake III Arena and Team Arena data, QVM modules translated to x86-64 code or interpreted (`vm_game`, `vm_cgame`, `vm_ui`), prebuilt BSP and AAS maps | Third-party mods may run but are not covered. Native game libraries and map or navigation compilation are unsupported |
| Graphics | Vulkan 1.2, MD3 models and Quake III shader scripts | OpenGL, runtime renderer plug-ins, MDR and IQM models. Stencil shadows require a stencil attachment. |
| Sound | SDL3 output, PCM WAV and Ogg Vorbis music and effects, RoQ audio, Team Arena prerecorded voice orders, [voice chat](playing.md#voice-chat) with ioquake3 players. When a name has no extension, or its file is missing or damaged, a .wav is tried before an .ogg | OpenAL, positional sound through Mumble and Opus music files. Ogg files with more than one stream, or the old floor 0 format, do not play. An Ogg effect is limited to 16 million frames, over six minutes at 44 kHz |
| Video and demos | RoQ playback, manual recording of protocol 68 and 71 demos, playback of protocols 66, 67, 68 and 71, Tab completion for demo filenames | Protocol 48 demos, AVI or other video capture, automatic demo recording and timedemo log files. RoQ JPEG and hang chunks are skipped. |
| Multiplayer | Protocols 68 and 71, pure package checks, direct connections, IPv4 LAN and master-list queries, public dedicated server listing, IPv4 bans and exceptions, opt-in package transfers over UDP and HTTP | IPv6 browser lists and HTTPS transfers. Install original game archives locally. |
| Packages | Stored and Deflate ZIP members, loose files under game roots | ZIP64 and encrypted archives. See [file limits](../tools/reference-world/README.md#deliberate-restrictions) for sizes and path rules. |
| Bot tools | Runtime decisions, routing, movement and bot chat | Developer visualization, diagnostic dumps and training-file output |
| Engine utilities | Console and configuration files, server terminal input | Event journaling, PID-file crash recovery, the full reference logging and timing graphs, and command-pipe input |

## Differences when using existing configurations

- Use `banaddr` for IPv4 address and range bans. The old authorization
  service for `banUser` and `banClient` is offline.
- A dedicated server listens on loopback unless `net_ip` is set. A game
  hosted from the client listens on all addresses. Use `net_restart` after
  changing `net_ip` or `net_port`. SOCKS proxies and simulated packet
  delay and loss are unavailable.
- `kickall` leaves the host connected. `kickbots` removes only bots.
  `kicknum` and `clientkick` take a slot from `status`. On a dedicated
  server, `tell 2 hello` sends a private console message to slot 2.
- Use `fs_basepath` to point at the installation. Automatic store discovery
  and separate configuration, state and data roots are unavailable.
  Server operators should check the reported bind address, server name
  and limits instead of relying on imported defaults or archive flags.
  Some dedicated chat and single-player map command aliases are missing.
- The client omits the message of the day request, console scaling and
  offset controls, several mouse and keyboard debug switches and the
  developer `clientLevelShot` thumbnail workflow. Sound uses a fixed mixer
  policy without the original cache size, mix-ahead and test tone controls.
- Scripts that inspect file search paths, list renderer resources, profile
  VMs, tune memory arenas, override curve collision or trace input and
  packets cannot rely on the original developer commands. A setting saved
  by `seta` can exist even when the engine has no behavior for it.

### Network compatibility

A server can advertise protocol 68 to the browser and also accept a
protocol 71 connection. The browser label alone does not indicate support
for a legacy session. A demo records network messages for playback with
the corresponding game assets.

Voice chat uses ioquake3's Opus messages. Speex voice of old clients is
skipped. A server relays up to 1024 bytes and three frames in a packet, and
from one player about a quarter more than real time. It drops the rest.

### Graphics controls

The stock menus control display mode, fullscreen, brightness, texture
quality and filtering, geometry detail, vertex lighting, sky and dynamic
lights. Brightness affects the game window only. Anisotropic filtering
requires device support. The OpenGL extensions toggle and the texture,
colour, depth and stencil bit selectors cannot change Vulkan formats.
Textures use RGBA8. The window and depth/stencil formats depend on the
device. In fullscreen, set `r_displayRefresh` to a rate in Hz (1–200)
and run `vid_restart` to request the closest SDL mode at the selected
resolution. Zero leaves the rate to SDL.

Stereo, driver gamma and most GL1 debug
and tuning variables (including r_fullbright, r_lightmap and r_nocurves)
are outside the target.

The screenshot and screenshotJPEG commands save TGA and JPEG files under
the current game's screenshots directory. Capture requires a readable
RGBA8 or BGRA8 swapchain. The levelshot thumbnail command is omitted.
