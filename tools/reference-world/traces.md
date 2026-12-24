# BSP and collision comparison

Set REF to the pinned engine source tree and Q3_ROOT to the installed game directory.
From this directory run these one at a time through the build queue.

```sh
sh traces.sh points 100000
sh traces.sh geometry 1
sh traces.sh handle 1
sh traces.sh suite 100000
```

Optional map paths after the count select a subset. The default uses all BSPs in the
installed baseq3 pak archives. C reads through the engine search path. Python feeds
the same lump file to Odin over stdin. Both stdout streams go directly to cmp.
No map, entity data or trace dumps are saved. CPU times cover each child process
including startup, loading and record formatting. They exclude cmp and the Python
input driver, which decompresses the Odin input.

* points compares checksums, model, cluster and area counts, entity text, leaf
  queries, truncated box leaf lists and brush contents. Alternate samples exercise inline models.
* geometry checks subdivision and bevel construction down to individual plane bits,
  facet borders and orientations. It also compares every PVS row and invalid row
  fallback. This pass uses the Odin tracking allocator to check each level teardown.
* suite uses seed 12345. Every step compares moving and stationary rays, boxes and
  capsules. Alternate samples target expanded patch bounds where available. It also
  queries inline and transformed models (world on maps without submodels), rotated
  point contents, portal counts and visibility, and all four combinations of box
  and capsule against temporary hulls both moving and stationary.
  The 15 hex words are allsolid, startsolid, fraction, end position, plane normal,
  distance, type, sign bits, surface flags, contents and entity number.

## Compatibility boundaries

The pinned CM_TempBoxModel returns 254 for capsules. CM_ClipHandleToModel only
recognizes 255 outside the map model table. The handle probe exercises that error.
For the separate capsule geometry test only, the C driver supplies model 254 with
the requested bounds in a temporary model table. This reaches the original
capsule routines without changing the reference. Odin supports that geometry
directly. Creating a temporary model replaces the previous one.

The loader accepts little-endian version 46. It owns the input copy and publishes
a replacement only after validation. Destroy the world when finished. Serialize
queries on each instance because hulls, visit stamps and intersection scratch are
shared. The loader refuses overlapping or misaligned lumps, invalid references,
non-finite or extreme coordinates, cyclic or disconnected trees, trees deeper
than 256 nodes, files above 128 MiB and generated patch data above 256 MiB.
Invalid portal changes leave the previous counts intact.

The raw bytes remain unchanged for checksums. A flare with a zero fog field and
no fog table is exposed as having no fog (-1). Texture coordinates are checked
for finiteness independently of the position limits.
