#version 450
layout(set=0,binding=0) uniform sampler2D frame;
layout(push_constant) uniform Brightness { layout(offset=68) float exponent; float gain; };
layout(location=0) out vec4 out_color;
void main() {
    vec3 rgb = texelFetch(frame, ivec2(gl_FragCoord.xy), 0).rgb;
    // The display ramp rounds to a byte before shifting. At unit gamma
    // the input is already UNORM8, so only the multiply is needed.
    if (exponent != 1.0) {
        rgb = pow(rgb, vec3(exponent));
        if (gain > 1.0) rgb = floor(rgb * 255.0 + 0.5) / 255.0;
    }
    out_color = vec4(rgb * gain, 1.0);
}
