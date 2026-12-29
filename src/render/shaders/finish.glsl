// SPDX-License-Identifier: GPL-2.0-or-later
// Inline these lighting terms at their original precision and evaluation order.
#define surface_roughness(g) clamp(g,.04,1.)
#define surface_rim(facing) pow(1.-facing,3.)
#define surface_glint(key,hot,gloss) (key*pow(hot,mix(12.,180.,gloss))*3.0)
#define surface_metal(pigment,spec,sunlit,glint) pigment*(spec*(.55+.60*sunlit)+glint+.08)
#define surface_occlusion(red) mix(.18,1.,red)
