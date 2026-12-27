# Hydraulic stand

Run `odin run tools/loader` for four ten-second trials on level ground.
No game files or display are needed. The soles and chassis move freely.
The load is a separate body on a vertical slider.

Each trial starts with the machine standing, an empty accumulator and
10.8 MJ at the shaft. The pump charges the accumulator to 21 MPa.
At two seconds the knees bend, shortening each leg from 1.08 to 0.72 m.
At five seconds the machine rises again.

1. The first run weighs 600 kg.
2. A 200 kg pallet stays in its low position.
3. The same pallet rises 0.36 m at seven seconds, after the legs have extended.
4. The lift and legs start together at five seconds.

Compare the second and fourth rise times. Rise ends when the hips
come within 20 mm of standing height. The third run isolates the lift
work. Raising the pallet alone against gravity takes about 706 J.

The trace samples at quarter-second intervals. The controller runs at
60 Hz. The four flow columns give the cylinders' request, the available
share, the metered use and the pump delivery in litres per second.
Stored oil can briefly supply more than the pump delivers.
`FLOW LIMITED` means the cylinders asked for more than they were granted
that tick. The summary counts those ticks from the start of the rise.

The shaft reading is cumulative energy spent. Motor work is signed
and includes the lift. The solver difference reports positive work
above what the metered stroke can supply, including drift at shut valves.
