# World reference

From this directory, set `REF` to the absolute path of the unmodified
ioquake3 checkout pinned in ../../docs/reference.md. Set `Q3_ROOT` to
the installed directory containing baseq3. Requires a Linux C compiler,
make, zlib development headers and Bash for the check.

```sh
export REF Q3_ROOT
make check
bin=build/reference-world
"$bin" files "$Q3_ROOT" 12345 maps/q3dm1.bsp vm/cgame.qvm vm/ui.qvm
"$bin" collision "$Q3_ROOT" maps/q3dm1.bsp 12345 100000
```

The two commands share a single-process host. Each invocation adds just
the installed baseq3 directory through FS_AddGameDirectory. This isolates
the search from user directories, mods and server restrictions. The host
supplies zeroed allocations and default collision cvars. It exits on an
engine error. Use trusted installed maps only. The map hunk lives until
process exit.

Standard output contains three tab-separated fields per line. Values
are space-separated. Floats are eight lowercase hex digits giving the
IEEE binary32 bits. Use `cmp` for equality and `diff -u` to inspect changes.

* **files ROOT FEED NAME...** takes a decimal uint32 checksum feed and
  virtual paths. Search records give rank from zero, then pak path,
  entry count, engine checksum and pure checksum, or a directory marker.
  File records give the requested name, then winning pak basename (or
  loose), byte length and hexadecimal Com_BlockChecksum of the file data.
  Missing files have just the missing marker. The loaded and referenced
  pure lists preserve engine formatting, including trailing spaces.
  Opening order matters for the referenced list.
* **collision ROOT MAP SEED COUNT** takes a virtual BSP path and decimal
  uint32 seed and count. The map record gives checksum, seed, count and
  patch count. Trace records cycle through point, box and capsule with
  zero-based case numbers. Values are point contents at start, start XYZ,
  end XYZ, allsolid, startsolid, fraction, endpos XYZ, plane normal XYZ,
  plane distance, type, signbits, surfaceFlags, contents and entityNum.
  Replay the printed endpoints against model zero, solid and playerclip,
  with bounds (-15,-15,-24) to (15,15,32) for both volumes. Point traces
  use null bounds. Odd cases target patch bounds when available. The last
  record counts targeted traces whose fraction or solid flags changed
  when repeated with curves off. Only the normal result is printed.

The check runs each command twice and checks equality, file resolution,
shape counts and curve coverage. The last expected difference from
`cmp` is a deliberate single-field change to a temporary copy.

## Files comparison

Use the same environment and checkout as above. The comparison reads the
installation in place and stores only names, sizes, checksums and list
records under the ignored build directory.

```sh
make
bash inventory.sh
bash compare.sh
```

The C `names ROOT FEED` command enumerates central-directory names in
engine case. The inventory combines these with every loose file under
baseq3, including the archives themselves, and sorts and deduplicates
the requests. It asks for each parent directory, the root and selected
extension, trailing slash and directory-only cases. The `batch ROOT FEED
[SUM...]` command reads one request per line. Use `F name` for a file or
`D path` with an optional tab and extension for a list. File bytes never
go into the results. Large loose files are mapped for Com_BlockChecksum.
Only use this C reference with trusted, unchanged local files.

The second pass restricts the search to two stock checksums in reversed
priority and an absent checksum. It exercises VM references, an excluded
archive, config reads and lists. The Odin program reads the same requests.
Both comparisons use cmp. To inspect a mismatch, use diff -u on the
corresponding c and odin files under build/inventory.

Run package tests with `odin test src/files` from the project root. The
fixtures contain only synthetic data. They need no installation.

### Files package contract

* Initialize one System with the engine's error latch, an existing trusted
  home directory and a checksum feed. Set dedicated for the server
  configuration filename. Add game directories from lowest
  priority to highest. For each game, add install roots before home roots.
  Add baseq3 first and the active mod last. Then call set_pure with signed
  loaded checksums in server order. An empty slice restores normal order.
  Use restart to change the feed and reset references, and destroy/init
  to rebuild the directory index when installed files change.
* Missing files are ordinary negative lookups. Close successful opens.
  A read returns an owned dynamic array. Delete it with the same allocator.
  Whole-file read_file borrows use the same engine as the error latch,
  zone storage before startup and temporary hunk storage afterwards.
  Pair each successful borrow with free_file before frame recovery or
  teardown. Do not copy handles. Lists use free_list and pak_list strings
  use delete. The command layer parses the pure-client fields before
  check_client. A stale report leaves the client's status unchanged.
* The ZIP reader handles classic single-volume, stored and raw DEFLATE
  members. Odin's core:compress/deflate provides bounded inflation.
  Search uses an in-memory central directory and reads payloads by offset.
  Pure checksums use the nonempty members' CRCs in directory order.
  Legacy block checksums are for engine compatibility only.

### Deliberate restrictions

The Odin loader rejects unsupported ZIP features, inconsistent or
out-of-range metadata, encrypted entries, names outside 1–255 bytes,
central directories over 32 MiB and individual compressed or expanded
members over 256 MiB. Invalid archives are skipped when mounting.
Inflate, length or CRC errors on a selected member drop the frame.
Whole-buffer loose reads use the same 256 MiB limit. Loose checksums
stream larger files. The implementation targets 64-bit Linux and Windows.

A game folder and its PK3 files can be symlinks. Loose lookups refuse
symlink components beneath a mount and
non-regular files. Use slash-separated relative paths for write_home. There is no root
argument from a VM or network peer. Absolute, drive, UNC, backslash,
empty, dot, traversal, control, alternate stream, reserved device and
trailing dot or space components are rejected across platforms. The
writer also rejects library, executable, QVM and PK3 targets. It creates
missing directories inside home and replaces through an exclusive sibling
file. A .writing file left by an interrupted write is replaced. It never truncates existing
hard links. Linux resolves parents with directory-relative no-follow opens.
Windows holds directory handles without delete sharing and rejects reparse
points. The home root and its ancestors are trusted configuration.
Refused writes return a latched Drop. Archive installation and network
downloads are outside this writer.
