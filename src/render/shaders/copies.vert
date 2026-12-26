#version 450
layout(push_constant) uniform Camera { mat4 mvp; uint options; } camera;
layout(location=0) in vec3 position;
layout(location=1) in vec2 texture_uv;
layout(location=2) in vec4 vertex_color;
layout(location=3) in vec4 normal_lit;
layout(location=4) in vec3 origin;
layout(location=5) in vec3 axis_x;
layout(location=6) in vec3 axis_y;
layout(location=7) in vec3 axis_z;
layout(location=8) in vec3 ambient;
layout(location=9) in vec3 directed;
layout(location=10) in vec3 direction;

layout(location=0) out vec2 uv;
layout(location=1) out vec4 color;
layout(location=2) flat out uint test;
void main() {
    precise vec3 world = origin + axis_x * position.x + axis_y * position.y + axis_z * position.z;
    gl_Position = camera.mvp * vec4(world,1);
    uv = texture_uv;
    color = vertex_color;
    if (normal_lit.w > 0) {
        precise float k = max(0.0, dot(normal_lit.xyz,direction));
        precise vec3 light = ambient + k * directed;
        color.rgb = floor(clamp(light,0.0,255.0)) / 255.0;
    }
    test = camera.options & 7u;
}
