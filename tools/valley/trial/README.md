# Hare trials

Generate the yard once. No display, game installation or packages are required.
From the repository root, with a build directory and empty arena/maps and
arena/scripts directories under it, run

```sh
odin build tools/valley -out:build/valley
build/valley yard build/arena
odin test tools/valley/trial
odin build tools/valley/trial -o:speed -out:build/trial
build/trial build/arena/maps/yard build/short.csv
build/trial build/arena/maps/yard build/full.csv full > build/full.txt
```

The short set tries the first setting of each obstacle on hard ground,
including the first terrace and the turn, and all nine braking cases.
Full includes every yard lane and ground.
Full goes up by 2 degrees, 5 cm, 25 cm for drops, or 50 N s until the first
setting with any miss. Safety ceilings are 60 degrees, 1 m for steps, 2 m for
gaps, 5 m for drops and 2000 N s. A pass at the ceiling is a lower bound.
Use identical builds and yard revisions for comparisons. The CSV has no
timestamps. A failed ride is data. A nonzero process exit means a tool error.

Each row combines three starts (centre and ±10 cm with ±2° yaw), on hard,
gravel or wet earth (friction 0.8, 0.25 and 0.17). The machine gets only
stick input at 60 Hz. It walks east at full stick, correcting heading and
side error. The turn follows the yard's centre line at 75% stick. Terraces
and turn use the actual two yard cell meshes with the selected friction.
The turn finishes 5 m after the bend. The terraces must clear the last
stair by 2 m. Each ramp or step starts after 6 m on level ground and ends
the test at 12 m. Across starts upright just above a continuous side slope.
Gaps are walked without a jump. Side impulses hit the chassis centre to the
left at 2 s standing or at 6 m walking. Walking continues to 14 m.

A fall means over 45° lean or dropping through a gap. Leaving the centre
line by more than 2 m also fails. Walking has 16 s (50 s for terraces,
60 s for the turn). A drop or standing push needs less than 5° lean and
0.1 m/s speed at 6 s. All three starts must pass.

The table reports mean horizontal path speed, maximum lean, mean slip per
metre, mean battery power and mean pneumatic energy lost through the valve
and exhaust. Slip integrates horizontal speed at the foot contacts, weighted
by normal load within each foot carrying at least 300 N. Standing and drop
rows have no per-metre ratio. The CSV includes total slip in mm for each run.

First is the first warning sustained for three ticks, starting 1 m before
the obstacle, at the push, or immediately for the other trials. Reach means
a rod within 1 mm of full extension on an unloaded foot. Force means at
least 95% rated lift force on a loaded foot. Grip means at least 90% of
available friction and over 0.15 m/s contact speed under load. Balance
means over 15° lean. These are observations, not proof of cause. None means
no threshold crossed. The table uses the first fall, otherwise first miss,
otherwise centre start for the outcome and warning. The CSV keeps all starts.

For the last three series the rider lets go of both sticks after 10 m
on the level. The compressor is off. Full starts at tank capacity, Empty
at atmospheric pressure and Preload at atmospheric pressure with both
springs compressed 5 cm (150 J total). The battery and leg motors are
available in all three. Only the starting stores differ. The final columns
give mean horizontal speed at release and mean maximum displacement from
release until a full second of standing below 0.1 m/s and 5° lean, or the
end of the run if it fails (22 s total limit). They appear only if all
three reached release. The CSV gives the individual measurements and
initial and final usable tank energy. A release step is the number of ticks
completed before zero input. Slip, speed and power still cover the whole run.
