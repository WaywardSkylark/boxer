#version 450
layout(push_constant) uniform Camera { mat4 mvp; } camera;
layout(location=0) in vec3 position;
layout(location=1) in vec2 texture_uv;
layout(location=2) in vec2 light_uv;
layout(location=3) in vec4 vertex_color;
layout(location=0) out vec2 uv;
layout(location=1) out vec2 lm;
layout(location=2) out vec3 color;
void main() {
    gl_Position = camera.mvp * vec4(position,1);
    if (light_uv.x < -1.5) gl_Position.z = gl_Position.w;
    uv = texture_uv;
    lm = light_uv;
    color = vertex_color.rgb;
}
