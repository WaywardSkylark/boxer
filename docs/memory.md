# Memory: what happened becomes a belief

`src/memory` is engine: any game on Boxer can use it as it is. It knows no machine, place or person, only numbers the caller
chooses. It never acts. It is told what came up and how it went, and says later how often it went that way, whether that
outweighs what is at stake, and which events it rests on.

```odin
m := memory.start()                                    // or start(fades = 3600 * 60): events older than that count no more
memory.learn(&m, key, id, tick, true)                  // under `key` it happened
b := memory.believe(&m, key, tick)
if memory.weigh(b, loss, other) == .Warn { ... }       // the caller decides what a warning is
line := memory.explain(buffer[:], b, "the wet bridge", loss, other)
```

- **Key**: six numbers of the caller's, such as who, where, which way, under what. Equal keys are the same circumstances. Any
  other key starts with nothing: no belief is carried from a wet bridge to a dry one.
- **Event**: a number of its own, rising; the tick; happened or not. The same event told twice counts once.
- **Estimate**: one more than it happened, of two more than it came up. Nothing seen is 1/2, one bad time 2/3, and each event
  moves it less than the one before. Whole numbers, so the same history gives the same answer on every machine.
- **Weighing**: warn when estimate x what could be lost is more than the sure cost of the other way. Costs are whole numbers up
  to 100 and belong to the caller: the same belief warns for a fragile load and stays quiet for a sturdy one. A tie is quiet.
  With nothing seen it never warns.
- **Limits**: 32 events a context (the oldest goes), 64 contexts a mind (the one not met for longest goes; of several, the
  smallest key). A mind is 50 KB of plain values: a copy is a save.
- **Bytes**: `save` and `load` with a version. A file cut short, of another version or not a memory leaves the mind as it was.

## Why it warns, and why it stays quiet

A crossing that can go wrong. What is carried could be lost: 10. The way round costs 5. The lines are what `explain` gives.

| What happened there | The line |
|---|---|
| Never been | `the wet bridge: never met. Quiet, no evidence.` |
| Slipped once | `the wet bridge: it happened 1 of 1 times (event 1). Estimate 2/3. 2 x 10 = 20 > 3 x 5 = 15: warn.` |
| Slipped, then crossed clean | `the wet bridge: it happened 1 of 2 times (events 1 2). Estimate 2/4. 2 x 10 = 20 = 4 x 5 = 20: quiet, a tie leaves it to whoever decides.` |
| Slipped, then clean twice | `the wet bridge: it happened 1 of 3 times (events 1 2 3). Estimate 2/5. 2 x 10 = 20 < 5 x 5 = 25: quiet.` |
| Slipped twice, clean once | Estimate 3/5. 3 x 10 = 30 > 5 x 5 = 25: warn. |
| Slipped once, long ago, with fading on | `here: met, but nothing that still counts. Quiet, no evidence.` |

After one slip, by what is at stake: lose 10 or 8, warn (20 or 16 against 15); lose 4, quiet (8 against 15). The estimate is 2/3
each time: what is carried changes the warning, never the belief.

**Whoever takes the warning never crosses again, so nothing corrects the belief.** Without fading one slip warns for ever. That
is left so on purpose for now; `fades` is the setting that ends it.

## Leanings side by side

The same package for something quite different: four leanings of one mind, each a key of its own, and acts that speak for one or
against it.

| Acts | Estimate | |
|---|---|---|
| Five for | 6/7 | tips when the stakes are a little above even (8 against 6), not at 7 against 6 |
| Three for, three against, in turn | 4/8 | one half, however much contradiction there is: it never tips at twice the stakes |
| Four against | 1/6 | quiet even at five to one |
| None | none | no evidence, whatever the stakes |

An act for one leaning never moves another.

## Not in it

Who may see what, when a hint may be shown, what the hint looks like, and where a mind is stored: the game's. Slip detection,
attempts and the rule "one crossing, one event" belong to whoever tells the memory. The estimate predicts that it happens again,
not what it costs.
