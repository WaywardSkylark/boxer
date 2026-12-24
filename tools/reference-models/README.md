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
