# MD3 reference check

From this directory, set REF to the unmodified ioquake3 tree and Q3_ROOT
to the directory containing baseq3. Run the following on little-endian x64.

```
sh build.sh
odin build compare -thread-count:2 -out:build/compare
sh compare.sh
```

Use trusted local archives only. The Odin driver walks the mounted pak index
once per unique name, reads through normal search precedence and validates
each model before handing its bytes to the C harness. The harness invokes
the original scalar vertex interpolator, tag lookup and projected-radius LOD
selector. Each surface contributes up to five vertices at three backlerps.
Tags interpolate from the first frame to an intentionally out-of-range end
frame. Six distances exercise three logical levels with positive and negative
bias. Floating point fields contain the exact bits. The comparison uses
`cmp` with a short `diff` on failure.

The runtime reader rejects overlapping or misaligned nonempty lumps,
unterminated names, nonfinite or extreme geometry, invalid triangle indices
and files larger than 64 MiB before exposing any surface. A failed replacement
keeps the existing model intact. Missing intermediate detail levels are
skipped so all selected slots contain a model. Missing tags return the
identity orientation. Registration owns the decoded bytes and skin strings.

The installed baseq3 search path yielded 418 MD3 files and no MDR or IQM
files. The two streams matched byte for byte across 18,282 position/normal
samples, 515 tag records, 2,502 LOD choices and one oversized model.
Four files use 135 to 143 surfaces. The loader allows up to 1,024 with
separate lump checks, since the C renderer accepts more than the nominal 32.
The oversized file has 1,217 vertices on one surface. The GL1 path rejects
surfaces at 1,000 vertices or 6,000 indices before interpolation. Both
drivers emit a single oversize record in that case.

The same comparison includes 48 calls to R_MarkFragments on a synthetic
two-triangle wall. Both programs project the same square across its boundary
at different angles and report fragment ranges and every clipped point.
A duplicate leaf reference, back-facing projection, no-marks flag and
limited point and fragment capacities exercise the rejection paths.
