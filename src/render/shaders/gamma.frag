#version 450
layout(set=0,binding=0) uniform sampler2D frame;
layout(push_constant) uniform Brightness { layout(offset=68) float exponent; };
layout(location=0) out vec4 out_color;
void main() {
    vec3 rgb = texelFetch(frame, ivec2(gl_FragCoord.xy), 0).rgb;
    out_color = vec4(pow(rgb, vec3(exponent)), 1.0);
}
