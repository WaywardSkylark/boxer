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
