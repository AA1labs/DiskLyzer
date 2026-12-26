/// Compiled when the app first needs it, so that building the app needs no Metal compiler.
enum FinShader {
    static let source = """
    #include <metal_stdlib>
    using namespace metal;

    struct Uniforms {
        float4x4 camera;
        float4 sun, ink, faint;
        // Blades in a ring, the inner radius, the step between rings and a blade's length.
        float4 ring;
    };

    struct Corner {
        float4 position [[position]];
        float3 color;
    };

    vertex Corner finVertex(uint vertexID [[vertex_id]], uint blade [[instance_id]],
                            constant Uniforms &u [[buffer(0)]], constant float2 *rise [[buffer(1)]]) {
        // A box from six faces of two triangles, standing on the ground.
        const float2 quad[6] = {float2(0, 0), float2(1, 0), float2(1, 1), float2(0, 0), float2(1, 1), float2(0, 1)};
        uint face = vertexID / 6, axis = face / 2;
        float side = face % 2 == 1 ? 1.0 : -1.0;
        float2 c = quad[vertexID % 6] - 0.5;
        float3 local = float3(0), normal = float3(0);
        normal[axis] = side;
        local[axis] = side * 0.5;
        local[(axis + 1) % 3] = c.x;
        local[(axis + 2) % 3] = c.y;
        local.y += 0.5;

        uint count = uint(u.ring.x);
        float q = float(blade / count);
        float a = float(blade % count) / u.ring.x * 2.0 * M_PI_F + 1e-4;
        float2 now = rise[blade];
        float3 p = local * float3(u.ring.w, max(0.02, now.x), 0.016 + 0.0045 * q);
        p.x += u.ring.y + q * u.ring.z;
        float co = cos(a), si = sin(a);
        float3 world = float3(co * p.x - si * p.z, p.y, si * p.x + co * p.z);
        float3 n = float3(co * normal.x - si * normal.z, normal.y, si * normal.x + co * normal.z);

        float shade = n.y > 0.5 ? 1.0 : (n.z - n.x * 0.5 > 0.0 ? 0.72 : 0.5);
        float3 base = mix(u.faint.rgb, u.ink.rgb, clamp(now.x * 0.95, 0.0, 0.85));
        base = mix(base * 0.8, base, local.y);
        Corner out;
        out.color = mix(base, u.sun.rgb, clamp(now.y, 0.0, 1.0) * mix(0.55, 1.0, local.y)) * shade;
        out.position = u.camera * float4(world, 1);
        return out;
    }

    // Colours are mixed as light and stored as sRGB.
    fragment float4 finFragment(Corner in [[stage_in]]) {
        float3 c = in.color;
        float3 encoded = select(1.055 * pow(c, float3(1.0 / 2.4)) - 0.055, c * 12.92, c <= 0.0031308);
        return float4(encoded, 1);
    }
    """
}
