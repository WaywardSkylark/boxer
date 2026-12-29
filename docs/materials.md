# Surface materials

On a wall or an MD3 surface, put one line before the first stage in
the Quake III shader file. Choose `paint`, `metal`, `glass` or `glow`. The
number is roughness from 0 (polished) to 1 (matte). The last picture is
optional. Keep image names within 63 bytes including the extension.

```
models/example/enamel
{
    q3map_material paint 0.43 textures/example/mask.tga
    {
        map textures/example/colour.tga
        rgbGen lightingDiffuse
    }
}

models/example/window
{
    q3map_material glass 0.08
    {
        map textures/example/glass.tga
        rgbGen lightingDiffuse
        blendFunc blend
    }
}
```

Use the first example for an opaque colour stage. On baked walls keep
`rgbGen exactVertex` if the colours come from the map. Keep lightmap
multiplication in a later stage. Curves and meshes of the map shine by the
normals in the map file, except on movers and remapped shaders. On glass use straight alpha in the colour
picture. The renderer draws glass after opaque surfaces without writing
depth. Layered panes follow shader order, so intersecting sheets can look
wrong.

A mask shares the colour picture's UVs. Store the four channels as linear
values in an RGBA TGA or PNG.

| Channel | Meaning |
| --- | --- |
| R | Occlusion, 1 in the open |
| G | Absolute roughness, replacing the number on the line |
| B | Metal fraction, 0 for paint and 1 for metal |
| A | Emission, 0 for no emission and 1 for full glow |

For chipped enamel, paint brass colour under the chips and set blue to 1
there. In the absence of a mask only metal defaults to metallic and only
glow emits. Glass takes roughness from green when supplied and always uses
colour alpha for opacity. Glow brightens the surface, with a halo only
on maps that use bloom. It does not illuminate nearby objects.

The room uses the box and blurred cube selected by worldspawn `_shine`.
Without a valid cube the renderer supplies neutral sky, horizon and ground.
Moving objects do not appear in the reflection. Use either this directive
or `q3map_shine` on a surface. Leave both out for the original renderer.

For local model lighting use `rgbGen lightingDiffuse` inside the colour
stage. Animated models carry the average light hue per surface (four bits
per channel) and brightness at each vertex. Rigid instances compute all
three light channels at each vertex. A single surface lit from opposing
sides by different colours can therefore look more uniform when animated.

The local light also tints the room reflection on metal. Each channel
retains at least a third of the reflection in deep shade. Very polished
metal uses a minimum blur to soften steps in quantized mesh normals.

On marked meshes the renderer rebuilds smooth normals from face angles
per animation frame. At seams only points with matching position and
authored normal share a result. A correction over three degrees is
discarded. Animated draws use two 12-bit octahedral coordinates in the
existing vertex colour bytes. Static copies carry floating-point normals.

A rigid MD3 with opaque parts and single-stage alpha-blended panes can use
the copies API. Each detail level needs an opaque part. Opaque parts share
instance draws. Each visible copy sends its panes through the ordinary
transparent pass using the same light sample. Glass still sorts by shader
and submission order. Animated meshes, deforming surfaces and multipass
materials still require normal entity draws.
