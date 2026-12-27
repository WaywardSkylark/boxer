# Source navigation

Keep the upstream checkout unchanged. Do not index generated binaries,
runtime state or game data. Keep game files outside the repository.

Use Graphify for the local implementation. When `graphify-out/graph.json`
exists, start a code question with `graphify query "symbol or question"`.
Use `graphify path "A" "B"` for relationships and check the relevant source
before changing it. Do not run `graphify update .`, it cannot read Odin.
The generated graph stays local.

Read `docs/layers.md` before adding a part: it says what is library, engine or game. Say which one it is in your report.
