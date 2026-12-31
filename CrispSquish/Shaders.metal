#include <metal_stdlib>
using namespace metal;


struct Vertex {
    float4 place;
    float4 data;
};

struct Uniforms {
    float4 screen;
    float4 body;
    float4 motion;
    float4 dent0, dent1, dent2, dent3;
    float4 tint;
    float4 second;
    float4 look;
    float4 extra;
};

struct Piece {
    float4x4 turn;
    float4 shift;
    float4 pivot;
    float4 loose;
};

struct Varying {
    float4 position [[position]];
    float2 uv;
    float3 normal;
    float3 world;
    float wall;
    float depth;
};

constant float3 keyLight = float3(-0.52, 0.62, 0.59);

static float3 blend(float3 a, float3 b, float t) { return mix(a, b, float3(t)); }

static float2 warpAt(constant float2 *warp, float2 uv) {
    float2 f = clamp(uv * 14.0, float2(0.0), float2(13.999));
    int2 c = int2(f);
    float2 t = f - float2(c);
    int k = c.y * 15 + c.x;
    float2 top = mix(warp[k], warp[k + 1], float2(t.x)), low = mix(warp[k + 15], warp[k + 16], float2(t.x));
    return mix(top, low, float2(t.y));
}

static void press(float4 dent, float2 uv, thread float &height, thread float2 &slope) {
    float r2 = max(dent.z * dent.z, 1e-5);
    float2 from = uv - dent.xy;
    float push = dent.w * exp(-dot(from, from) / r2);
    height -= push;
    slope += push * 2.0 * from / r2;
}

vertex Varying squishVertex(uint index [[vertex_id]],
                            const device Vertex *vertices [[buffer(0)]],
                            constant Uniforms &u [[buffer(1)]],
                            constant float2 *warp [[buffer(2)]],
                            constant Piece &piece [[buffer(3)]]) {
    Vertex v = vertices[index];
    float2 uv = v.place.xy;
    float2 at = uv;
    float height = v.place.z;
    float2 slope = v.data.xy;
    bool loose = piece.loose.x > 0.5;
    if (!loose) {
        height += piece.loose.z;
        at += warpAt(warp, uv);
        press(u.dent0, uv, height, slope);
        press(u.dent1, uv, height, slope);
        press(u.dent2, uv, height, slope);
        press(u.dent3, uv, height, slope);
    }
    bool side = v.data.w > 0.5;
    float3 n = side ? v.data.xyz : normalize(float3(-slope.x, slope.y, 1.0));
    float3 p = float3(at.x - 0.5, 0.5 - at.y, height * (loose ? 1.0 : 1.0 + u.motion.w) + v.place.w);
    if (loose) {
        p = (piece.turn * float4(p - piece.pivot.xyz, 0.0)).xyz * piece.loose.y + piece.pivot.xyz + piece.shift.xyz;
        n = (piece.turn * float4(n, 0.0)).xyz;
    } else {
        if (u.extra.z < 0.5) {
            const float sit = 0.022;
            float above = max(p.y - u.body.w, -sit);
            if (above < 2.0 * sit) p.y = u.body.w + sit + above * above / (4.0 * sit);
            float low = saturate(1.0 - above / (3.0 * sit));
            p.x *= 1.0 + 0.035 * low * low;
        }
        p.x *= u.motion.x;
        p.y = u.body.w + (p.y - u.body.w) * u.motion.y + u.motion.z;
    }
    float k = (u.body.y - u.body.z) / max(u.body.y - p.z, 0.3);
    float2 screen = u.screen.zw + float2(p.x, -p.y) * u.body.x * k;
    Varying out;
    out.position = float4(screen.x / u.screen.x * 2.0 - 1.0, 1.0 - screen.y / u.screen.y * 2.0,
                          clamp(0.5 - p.z * 0.6, 0.001, 0.999), 1.0);
    out.uv = uv;
    out.normal = n;
    out.world = p;
    out.wall = side ? 1.0 : 0.0;
    out.depth = v.place.w;
    return out;
}

static float softBox(float3 r, float3 centre, float2 halfSize, float blur) {
    float3 c = normalize(centre);
    float3 a = normalize(cross(float3(0.0, 1.0, 0.0), c));
    float3 b = cross(c, a);
    float2 q = float2(dot(r, a), dot(r, b));
    float2 d = abs(q) - halfSize;
    float outside = length(max(d, float2(0.0))) + min(max(d.x, d.y), 0.0);
    return (1.0 - smoothstep(-blur, blur, outside)) * step(0.0, dot(r, c));
}

static float cell(float2 p) {
    uint2 q = uint2(p);
    uint h = q.x * 374761393u + q.y * 668265263u;
    h = (h ^ (h >> 13)) * 1274126177u;
    return float((h ^ (h >> 16)) & 0xFFFFu) / 65535.0;
}

static float grain(float2 p) {
    float2 i = floor(p), f = p - i, s = f * f * (3.0 - 2.0 * f);
    return mix(mix(cell(i), cell(i + float2(1, 0)), s.x), mix(cell(i + float2(0, 1)), cell(i + float2(1, 1)), s.x), s.y);
}

static float3 dipped(float2 at, constant Uniforms &u, thread float &spark) {
    float3 tint = u.tint.rgb, other = u.second.rgb;
    int style = int(u.second.w + 0.5);
    spark = 0.0;
    float2 q = at + 17.0;
    if (style == 1) return blend(tint, other, smoothstep(0.28, 0.78, at.y + (grain(q * 5.0) - 0.5) * 0.16));
    if (style == 2) {
        float stir = grain(q * 3.3) + grain(q * 7.1 + 3.0) * 0.5 + grain(q * 15.0 + 9.0) * 0.22;
        float flow = (at.x * 0.9 + at.y * 1.5) * 10.0 + stir * 10.0;
        return blend(tint, other, smoothstep(-0.55, 0.55, sin(flow) + sin(flow * 2.3 + 1.7) * 0.4));
    }
    if (style == 3) {
        float fine = cell(floor(q * 230.0)), coarse = cell(floor(q * 95.0) + 31.0);
        spark = smoothstep(0.955, 1.0, fine) + smoothstep(0.975, 1.0, coarse) * 0.8;
        return blend(tint, other, smoothstep(0.25, 0.75, grain(q * 4.0)));
    }
    if (style == 4) {
        float2 g = q * 17.0, home = floor(g);
        float3 hit = tint;
        for (int j = -1; j <= 1; j++) {
            for (int i = -1; i <= 1; i++) {
                float2 c = home + float2(i, j);
                if (cell(c + 7.0) < 0.28) continue;
                float turn = cell(c + 29.0) * 6.2831;
                float2 axis = float2(cos(turn), sin(turn)) * 0.30, rel = g - (c + float2(cell(c), cell(c + 13.0)));
                float along = clamp(dot(rel, axis) / dot(axis, axis), -1.0, 1.0);
                if (length(rel - axis * along) < 0.11) {
                    int k = int(cell(c + 51.0) * 4.999);
                    hit = k == 0 ? float3(0.99, 0.82, 0.22) : k == 1 ? float3(0.36, 0.74, 0.96) : k == 2 ? float3(0.98, 0.42, 0.56)
                        : k == 3 ? float3(0.52, 0.84, 0.46) : float3(1.0, 0.99, 0.97);
                }
            }
        }
        return hit;
    }
    return tint;
}

static float2 pits(float2 p) {
    const float e = 0.35;
    p += 17.0;
    return float2(grain(p + float2(e, 0)) - grain(p - float2(e, 0)), grain(p + float2(0, e)) - grain(p - float2(0, e))) / (2.0 * e);
}

static float3 inclusionTint(int kind, float variant) {
    if (kind == 0) return variant < 0.55 ? float3(1.0, 0.86, 0.30) : float3(0.98, 0.68, 0.71);
    if (kind == 1) return variant < 0.62 ? float3(1.0, 0.93, 0.72) : float3(0.30, 0.51, 0.23);
    if (kind == 2) return float3(0.73, 0.94, 1.0);
    if (kind == 3) return variant < 0.52 ? float3(0.27, 0.13, 0.09) : float3(0.96, 0.73, 0.43);
    if (kind == 4) return variant < 0.72 ? float3(0.88, 0.72, 0.96) : float3(0.12, 0.09, 0.13);
    if (kind == 5) {
        float lane = fract(variant * 5.37);
        return lane < 0.20 ? float3(0.98, 0.34, 0.48) : lane < 0.40 ? float3(0.30, 0.68, 0.98)
             : lane < 0.60 ? float3(0.40, 0.78, 0.39) : lane < 0.80 ? float3(1.0, 0.72, 0.18) : float3(0.70, 0.48, 0.88);
    }
    if (kind == 6) return variant < 0.78 ? float3(0.25, 0.13, 0.09) : float3(0.96, 0.73, 0.25);
    if (kind == 7) return variant < 0.56 ? float3(1.0, 0.72, 0.53) : float3(0.75, 0.49, 0.82);
    if (kind == 8) return variant < 0.72 ? float3(1.0, 0.99, 0.92) : float3(0.69, 0.88, 1.0);
    if (kind == 9) {
        float lane = fract(variant * 4.91);
        return lane < 0.25 ? float3(1.0, 0.88, 0.31) : lane < 0.50 ? float3(0.45, 0.92, 1.0)
             : lane < 0.75 ? float3(1.0, 0.55, 0.86) : float3(0.94, 0.96, 1.0);
    }
    if (kind == 10) return variant < 0.78 ? float3(1.0, 0.76, 0.20) : float3(1.0, 0.96, 0.70);
    return variant < 0.70 ? float3(1.0, 0.97, 0.94) : float3(0.98, 0.82, 0.36);
}

static float3 pieceShape(int kind, float variant) {
    if (kind == 0) return float3(0.17, 0.25, 0.70);
    if (kind == 1) return float3(0.38, 0.16, 0.66);
    if (kind == 2) return float3(float2(0.14 + 0.22 * variant), 0.62);
    if (kind == 3) return float3(0.31, 0.26, 0.66);
    if (kind == 4) return variant < 0.68 ? float3(0.25, 0.25, 0.66) : float3(0.11, 0.18, 0.66);
    if (kind == 5) return float3(0.27, 0.27, 0.66);
    if (kind == 6) return float3(0.29, 0.24, 0.64);
    if (kind == 7) return variant < 0.5 ? float3(0.24, 0.24, 0.64) : float3(0.26, 0.36, 0.64);
    if (kind == 8) return float3(0.34, 0.26, 0.62);
    if (kind == 9) return float3(0.46, 0.46, 0.58);
    if (kind == 10) return float3(0.31, 0.31, 0.66);
    return float3(0.22, 0.22, 0.52);
}

static float pieceRim(int kind, float2 r, float variant) {
    float2 a = abs(r) + 0.0001;
    if (kind == 0) return length(float2(r.x / max(0.35, 1.0 + 0.45 * r.y), r.y));
    if (kind == 1 || kind == 8) return pow(pow(a.x, 4.0) + pow(a.y, 4.0), 0.25);
    if (kind == 4 && variant < 0.68) return pow(pow(a.x, 6.0) + pow(a.y, 6.0), 1.0 / 6.0);
    if (kind == 7) return variant < 0.5 ? pow(pow(a.x, 5.0) + pow(a.y, 5.0), 0.2)
                                        : length(float2(r.x / max(0.35, 1.0 - 0.5 * r.y), r.y));
    if (kind == 3 || kind == 6 || kind == 10) return max(max(a.x * 0.96 + a.y * 0.30, a.y * 0.98), (a.x + a.y) * 0.74 + r.x * 0.10);
    if (kind == 9) return pow(pow(a.x, 0.62) + pow(a.y, 0.62), 1.0 / 0.62);
    return length(r);
}

struct Topping {
    float cover;
    float shade;
    float3 colour;
    float3 normal;
};

static Topping topping(float2 uv, int kind) {
    Topping top;
    top.cover = 0.0;
    top.shade = 0.0;
    top.colour = float3(0.0);
    top.normal = float3(0.0, 0.0, 1.0);
    float grid = kind == 0 ? 15.0 : kind == 8 || kind == 9 ? 11.0 : kind == 1 || kind == 4 || kind == 10 ? 13.0 : 12.0;
    float2 p = uv * grid + 40.0;
    float2 home = floor(p);
    for (int j = -1; j <= 1; j++) {
        for (int i = -1; i <= 1; i++) {
            float2 c = home + float2(i, j);
            float2 key = c + float2(float(kind) * 101.0, float(kind) * 57.0);
            float variant = cell(key + 7.0);
            float3 shape = pieceShape(kind, variant);
            if (cell(key + 13.0) > shape.z) continue;
            float2 centre = c + 0.18 + 0.64 * float2(cell(key + 19.0), cell(key + 29.0));
            float turn = cell(key + 37.0) * 6.2831;
            float2 axis = float2(cos(turn), sin(turn)), across = float2(-axis.y, axis.x);
            float2 size = shape.xy * (0.8 + 0.4 * cell(key + 43.0));
            float2 from = p - centre;
            float2 r = float2(dot(from, axis), dot(from, across)) / size;
            float2 back = from - float2(0.09, 0.12);
            float behind = pieceRim(kind, float2(dot(back, axis), dot(back, across)) / size, variant);
            top.shade = max(top.shade, 1.0 - smoothstep(0.7, 1.35, behind));
            float m = pieceRim(kind, r, variant);
            float cover = 1.0 - smoothstep(0.84, 1.06, m);
            if (kind == 2) cover = max(1.0 - smoothstep(0.08, 0.24, abs(m - 0.84)), (1.0 - smoothstep(0.7, 1.0, m)) * 0.22);
            if (cover <= 0.0) continue;
            float2 dome = (axis * r.x + across * r.y) * 0.72;
            float3 normal = normalize(float3(dome.x, -dome.y, sqrt(max(1.0 - dot(dome, dome), 0.12))));
            float total = cover + top.cover * (1.0 - cover);
            float over = cover / total;
            top.colour = blend(top.colour, inclusionTint(kind, cell(key + 53.0)), over);
            top.normal = normalize(blend(top.normal, normal, over));
            top.cover = total;
        }
    }
    if (kind == 2) top.shade *= 0.35;
    return top;
}

static float petalRim(float2 r) {
    float m = length(float2(r.x / max(0.45, 1.0 - 0.5 * r.y), r.y));
    return m + 1.6 * max(0.0, 0.28 - abs(r.x)) * smoothstep(0.45, 1.0, -r.y);
}

static float3 jelly(float3 col, float2 uv, float3 N, float3 V, float detail, constant Uniforms &u) {
    float amount = u.look.z;
    if (amount <= 0.0) return col;
    int kind = int(u.look.y + 0.5);
    float3 L = normalize(keyLight);
    float3 gel = blend(float3(1.0, 0.66, 0.74), u.tint.rgb, 0.65);
    float thick = pow(1.0 - saturate(dot(N, V)), 1.3);
    col = blend(col, col * blend(float3(1.0), gel, 0.7) + gel * 0.08, (0.20 + 0.6 * thick) * amount);
    float keep = amount * (1.0 - 0.9 * detail);
    float open = mix(0.15, 1.0, smoothstep(0.10, 0.22, length(uv - float2(0.5, 0.55))));
    const float2 down = float2(0.010, 0.014);

    float2 p = uv * 15.0 + 40.0;
    float2 home = floor(p);
    float shade = 0.0, cover = 0.0;
    float3 colour = float3(0.0);
    for (int j = -1; j <= 1; j++) {
        for (int i = -1; i <= 1; i++) {
            float2 c = home + float2(i, j);
            if (cell(c + 401.0) > 0.24) continue;
            float2 from = p - (c + 0.25 + 0.5 * float2(cell(c + 407.0), cell(c + 411.0)));
            float size = 0.15 + 0.15 * cell(c + 419.0);
            shade = max(shade, 1.0 - smoothstep(0.6, 1.6, length(from - down * 15.0) / size));
            float angle = atan2(from.y, from.x), seed = cell(c + 421.0) * 6.2831;
            float m = length(from) / size * (1.0 + 0.36 * sin(angle * 3.0 + seed) + 0.22 * sin(angle * 5.0 - seed * 1.7));
            float flake = 1.0 - smoothstep(0.75, 1.05, m);
            if (flake <= 0.0) continue;
            float tone = saturate(cell(c + 431.0) - 0.3 * (from.x + from.y) / size);
            colour = blend(float3(0.80, 0.53, 0.08), float3(1.0, 0.90, 0.45), tone);
            colour = blend(colour, float3(1.0, 0.99, 0.90), smoothstep(0.82, 1.0, tone));
            cover = flake;
        }
    }
    col *= 1.0 - 0.18 * shade * (1.0 - cover) * keep;
    col = blend(col, colour, cover * 0.95 * keep);

    p = uv * 6.0 + 40.0;
    home = floor(p);
    shade = 0.0;
    cover = 0.0;
    for (int j = -1; j <= 1; j++) {
        for (int i = -1; i <= 1; i++) {
            float2 c = home + float2(i, j);
            if (cell(c + 301.0) > 0.40) continue;
            float2 from = p - (c + 0.25 + 0.5 * float2(cell(c + 307.0), cell(c + 311.0)));
            float turn = cell(c + 313.0) * 6.2831;
            float2 axis = float2(cos(turn), sin(turn)), across = float2(-axis.y, axis.x);
            float2 size = float2(0.17, 0.25) * (0.8 + 0.4 * cell(c + 317.0));
            float2 back = from - down * 6.0;
            shade = max(shade, 1.0 - smoothstep(0.55, 1.45, petalRim(float2(dot(back, axis), dot(back, across)) / size)));
            float2 r = float2(dot(from, axis), dot(from, across)) / size;
            float leaf = 1.0 - smoothstep(0.86, 1.04, petalRim(r));
            if (leaf <= 0.0) continue;
            float v = cell(c + 331.0);
            float3 pink = v < 0.55 ? float3(1.0, 0.50, 0.66) : v < 0.85 ? float3(1.0, 0.76, 0.84) : inclusionTint(kind, cell(c + 337.0));
            colour = blend(pink, float3(1.0, 0.96, 0.97), smoothstep(-0.2, 1.0, -r.y) * 0.65);
            colour *= 1.0 - 0.16 * (1.0 - smoothstep(0.03, 0.13, abs(r.x))) * smoothstep(-0.6, 0.4, r.y);
            colour += float3(0.10) * saturate(-r.x);
            cover = leaf;
        }
    }
    col *= 1.0 - 0.22 * shade * (1.0 - cover) * open * keep;
    col = blend(col, colour, cover * 0.86 * open * keep);

    p = uv * 8.0 + 40.0;
    home = floor(p);
    shade = 0.0;
    cover = 0.0;
    for (int j = -1; j <= 1; j++) {
        for (int i = -1; i <= 1; i++) {
            float2 c = home + float2(i, j);
            if (cell(c + 201.0) > 0.40) continue;
            float2 from = p - (c + 0.25 + 0.5 * float2(cell(c + 211.0), cell(c + 223.0)));
            float size = 0.23 * (0.75 + 0.5 * cell(c + 227.0));
            shade = max(shade, 1.0 - smoothstep(0.55, 1.5, length(from - down * 8.0) / size));
            float2 q = from / size;
            float d2 = dot(q, q);
            if (d2 >= 1.0) continue;
            float3 n = float3(q.x, -q.y, sqrt(1.0 - d2));
            float lit = saturate(dot(n, L) * 0.65 + 0.45);
            colour = blend(blend(float3(0.84, 0.78, 0.84), gel, 0.20), float3(1.0, 0.99, 0.97), lit);
            colour += gel * 0.22 * smoothstep(0.45, 0.95, d2) * saturate(q.y);
            colour = blend(colour, float3(1.0), 1.0 - smoothstep(0.10, 0.26, length(q - float2(-0.36, -0.40))));
            cover = 1.0 - smoothstep(0.80, 1.0, d2);
        }
    }
    col *= 1.0 - 0.24 * shade * (1.0 - cover) * open * keep;
    col = blend(col, colour, cover * 0.90 * open * keep);

    float3 R = reflect(-V, N);
    float sheen = softBox(R, float3(-0.55, 0.60, 0.58), float2(0.16, 0.09), 0.14) * 0.42
                + softBox(R, float3(0.70, 0.05, 0.71), float2(0.06, 0.22), 0.18) * 0.18;
    col = blend(col, float3(1.0), saturate(sheen) * amount);
    return col + float3(1.0, 0.92, 0.95) * pow(1.0 - saturate(dot(N, V)), 3.0) * 0.26 * amount;
}

fragment float4 toyFragment(Varying in [[stage_in]],
                            constant Uniforms &u [[buffer(1)]],
                            texture2d<float> photo [[texture(0)]],
                            texture2d<float> wax [[texture(1)]],
                            texture2d<float> holes [[texture(3)]]) {
    constexpr sampler linear2d(filter::linear, mip_filter::linear, address::clamp_to_edge);
    float4 t = photo.sample(linear2d, in.uv);
    if (t.a < 0.02) discard_fragment();
    float3 colour = t.rgb / t.a;
    float3 N = normalize(in.normal);
    float3 V = normalize(float3(0.0, 0.0, u.body.y) - in.world);
    float3 L = normalize(keyLight);
    float wrap = saturate((dot(N, L) + 0.55) / 1.55);
    float sky = 0.5 + 0.5 * N.y;
    bool glazed = u.extra.x > 0.5;
    float3 col = colour * (glazed ? 0.80 + 0.22 * wrap + 0.06 * sky : 0.50 + 0.52 * wrap + 0.08 * sky);
    col += float3(1.0, 0.97, 0.93) * pow(max(dot(N, normalize(L + V)), 0.0), 26.0) * 0.10;
    col += float3(1.0, 0.95, 0.9) * pow(1.0 - max(dot(N, V), 0.0), 3.0) * 0.16;
    float hole = holes.sample(linear2d, in.uv).r;
    if (u.look.w < 0.5 || wax.sample(linear2d, in.uv).r < 0.95) {
        float4 wide = photo.sample(linear2d, in.uv, level(4.5)), fine = photo.sample(linear2d, in.uv, level(1.5));
        float around = dot(wide.rgb / max(wide.a, 0.05), float3(0.299, 0.587, 0.114));
        float here = dot(fine.rgb / max(fine.a, 0.05), float3(0.299, 0.587, 0.114));
        float detail = saturate(max(smoothstep(0.07, 0.24, around - here), 1.0 - smoothstep(0.14, 0.34, here)));
        col = jelly(col, in.uv, N, V, detail, u);
        if (hole > 0.3) {
            float rim = 0.0;
            for (int i = 0; i < 6; i++) {
                float angle = float(i) * 1.0472;
                float2 at = in.uv + float2(cos(angle), sin(angle)) * 0.024;
                rim = max(rim, smoothstep(0.35, 0.65, wax.sample(linear2d, at).r) * (1.0 - smoothstep(0.1, 0.45, holes.sample(linear2d, at).r)));
            }
            float crumb = smoothstep(0.54, 0.70, grain(in.uv * 120.0 + 17.0));
            float3 foam = blend(float3(1.0, 0.96, 0.95), u.tint.rgb, 0.24) * (0.80 + 0.28 * grain(in.uv * 330.0 + 17.0));
            float keep = rim * smoothstep(0.3, 0.5, hole) * (1.0 - detail) * (0.5 + 0.5 * u.look.z);
            col = blend(col, foam, saturate(crumb * 0.95 + 0.20) * keep);
        }
    }
    float2 towards = in.uv + float2(-0.012, -0.016);
    float covered = wax.sample(linear2d, towards).r * (1.0 - saturate(holes.sample(linear2d, towards).r * 1.4));
    if (u.extra.y > 0.5) covered *= 0.25;
    col *= glazed ? 1.0 - covered * float3(0.12, 0.22, 0.19) : float3(1.0 - 0.36 * covered);
    return float4(saturate(col) * t.a, t.a);
}

fragment float4 shellFragment(Varying in [[stage_in]],
                              constant Uniforms &u [[buffer(1)]],
                              constant float2 *state [[buffer(2)]],
                              constant Piece &piece [[buffer(3)]],
                              texture2d<float> photo [[texture(0)]],
                              texture2d<float> wax [[texture(1)]],
                              texture2d<uint> ids [[texture(2)]],
                              texture2d<float> holes [[texture(3)]],
                              texture2d<float> above [[texture(4)]],
                              texture2d<float> skin [[texture(5)]]) {
    constexpr sampler linear2d(filter::linear, mip_filter::linear, address::clamp_to_edge);
    constexpr sampler nearest2d(filter::nearest, address::clamp_to_edge);
    float2 uv = in.uv;
    float a = wax.sample(linear2d, uv).r;
    float3 N = normalize(in.normal);
    float line = 0.0, lip = 0.0, alpha = 1.0;
    if (piece.loose.x < 0.5) {
        uint id = ids.sample(nearest2d, uv).r;
        if (a < 0.02 || state[id].x > 0.5) discard_fragment();
        alpha = smoothstep(0.3, 0.7, a);
        uint up = ids.sample(nearest2d, uv + float2(-0.0016, -0.0020)).r;
        uint down = ids.sample(nearest2d, uv - float2(-0.0016, -0.0020)).r;
        if (up != id && (state[id].y > 0.5 || state[up].y > 0.5)) line = 1.0;
        else if (down != id && (state[id].y > 0.5 || state[down].y > 0.5)) line = -1.0;
        float h = holes.sample(linear2d, uv).r;
        if (h > 0.02) {
            float2 slope = float2(holes.sample(linear2d, uv + float2(0.008, 0.0)).r - holes.sample(linear2d, uv - float2(0.008, 0.0)).r,
                                  holes.sample(linear2d, uv + float2(0.0, 0.008)).r - holes.sample(linear2d, uv - float2(0.0, 0.008)).r);
            lip = saturate(h * 2.4);
            float2 toward = normalize(slope + 1e-5);
            N = normalize(N + float3(toward.x, -toward.y, -0.1) * 1.1 * lip);
        }
    } else if (a < 0.5) {
        discard_fragment();
    }
    float3 V = normalize(float3(0.0, 0.0, u.body.y) - in.world);
    float3 L = normalize(keyLight);
    float wet = u.look.x;
    float3 smoothN = N;
    bool glazed = u.extra.x > 0.5;
    if (in.wall < 0.5 && !glazed) {
        float2 g = pits(uv * 24.0) * 0.040 + pits(uv * 70.0) * 0.022 + pits(uv * 190.0) * 0.009;
        N = normalize(N + float3(-g.x, g.y, 0.0));
    }
    float wrap = saturate((dot(N, L) + 0.6) / 1.6);
    float sky = 0.5 + 0.5 * N.y;
    float facing = max(dot(N, V), 0.0);
    float slant = saturate(1.0 - facing);

    float spark;
    float3 tint = dipped(uv, u, spark);
    Topping top = topping(uv, int(u.look.y + 0.5));
    float room = 1.0;
    float3 col;
    if (glazed) {
        float4 s = skin.sample(linear2d, uv);
        float3 shot = s.a > 0.05 ? s.rgb / s.a : float3(0.86);
        float shotLuma = dot(shot, float3(0.299, 0.587, 0.114));
        float high = max(shot.r, max(shot.g, shot.b)), low = min(shot.r, min(shot.g, shot.b));
        float sprinkle = saturate(((high - low) / max(high, 0.001) - 0.22) / 0.2);
        float3 paint = blend(tint * clamp(shotLuma / 0.86, 0.0, 1.08), float3(1.0), saturate((shotLuma - 0.88) / 0.1));
        col = blend(paint, shot, sprinkle) * (0.74 + 0.35 * wrap) * (1.0 - 0.28 * top.shade * (1.0 - top.cover));
    } else {
        float4 soft = photo.sample(linear2d, uv, level(1.8));
        float3 behind = soft.a > 0.05 ? soft.rgb / soft.a : float3(1.0);
        float grey = dot(behind, float3(0.299, 0.587, 0.114));
        float3 milk = blend(tint, float3(1.0), 0.30 - 0.24 * wet);
        float3 show = blend(tint * 0.66, blend(tint, float3(1.0), 0.76 - 0.30 * wet), smoothstep(0.08, 0.92, grey));
        float opacity = mix(u.tint.w, 0.98, pow(slant, 1.4)) + (grain(uv * 13.0 + 17.0) - 0.5) * 0.08;
        if (soft.a < 0.5) opacity = 0.98;
        float3 base = blend(show, milk, saturate(opacity));

        float4 wide = photo.sample(linear2d, uv, level(4.5)), fine = photo.sample(linear2d, uv, level(1.5));
        float around = dot(wide.rgb / max(wide.a, 0.05), float3(0.299, 0.587, 0.114));
        float here = dot(fine.rgb / max(fine.a, 0.05), float3(0.299, 0.587, 0.114));
        float inner = fine.a;
        for (int i = 0; i < 8; i++) {
            float angle = float(i) * 0.785398;
            inner = min(inner, photo.sample(linear2d, uv + float2(cos(angle), sin(angle)) * 0.03, level(1.0)).a);
        }
        float painted = max(smoothstep(0.09, 0.28, around - here), (1.0 - smoothstep(0.14, 0.34, here)) * 0.7);
        base = blend(base, tint * 0.42, painted * smoothstep(0.6, 0.95, inner) * 0.75);

        room = 1.0 - painted * smoothstep(0.6, 0.95, inner) * 0.7;
        base *= 1.0 - 0.28 * top.shade * (1.0 - top.cover) * room;

        col = base * (0.52 + 0.47 * wrap + 0.08 * sky);
        col *= blend(float3(1.0), blend(float3(1.0), tint, 0.45), pow(slant, 1.6));
        float luma = dot(col, float3(0.299, 0.587, 0.114));
        col = luma + (col - luma) * (1.0 + 0.28 * wet);
    }
    float3 dome = top.normal - float3(0.0, 0.0, 1.0);
    if (piece.loose.x > 0.5) dome = (piece.turn * float4(dome, 0.0)).xyz;
    float3 bumpy = normalize(N + dome);
    float lit = saturate(dot(bumpy, L) * 0.8 + 0.30);
    float3 solid = top.colour * (0.60 + 0.52 * lit) + float3(pow(saturate(dot(reflect(-V, bumpy), L)), 16.0) * 0.60);
    col = blend(col, solid, top.cover * room * 0.95);
    float3 R = reflect(-V, normalize(blend(N, smoothN, 0.7 * wet)));
    float gloss = softBox(R, float3(-0.55, 0.60, 0.58), float2(0.20, 0.11), 0.16) * 0.46
                + softBox(R, float3(-0.46, 0.52, 0.72), float2(0.035, 0.022), 0.035) * 0.60
                + softBox(R, float3(0.70, 0.04, 0.71), float2(0.09, 0.26), 0.20) * 0.10;
    gloss = gloss * (1.0 + 0.9 * wet) + wet * softBox(R, float3(-0.30, 0.78, 0.55), float2(0.34, 0.045), 0.03) * 0.55;
    if (glazed) gloss *= 0.3;
    float satin = glazed ? 0.0 : pow(max(dot(R, L), 0.0), 3.0) * 0.09;
    col = blend(col, float3(1.0), saturate(gloss)) + satin + wet * pow(slant, 3.0) * (glazed ? 0.08 : 0.20);
    col = blend(col, float3(1.0, 0.98, 0.93), saturate(spark * (0.35 + 0.65 * wrap)));

    if (u.extra.y > 0.5 && in.wall < 0.5) {
        float band = slant * 1.8 + uv.x * 0.9 + uv.y * 0.7 + dot(N.xy, float2(0.55, -0.35));
        float3 sheen = 0.5 + 0.5 * cos(6.28318 * (band + float3(0.0, 0.33, 0.67)));
        float solidPart = top.cover * room;
        col = blend(col, blend(col, float3(1.0), 0.40) * (0.72 + 0.55 * sheen), (0.30 + 0.40 * slant) * (1.0 - solidPart));
        col = blend(col, float3(1.0, 0.90, 0.68), smoothstep(0.62, 0.96, slant) * 0.55);
        col = blend(col, float3(1.0), saturate(gloss * 0.9));
        float thin = 0.62 + 0.38 * smoothstep(0.15, 0.75, slant);
        if (piece.loose.x < 0.5) alpha *= mix(thin, 1.0, saturate(solidPart + gloss + lip + abs(line)));
    }

    if (in.wall > 0.5) {
        float2 at = float2(in.uv.x + in.uv.y, in.depth * 4.0) * 240.0 + 100.0;
        float puff = smoothstep(0.50, 0.78, grain(at * 0.45));
        col = blend(tint, float3(1.0), 0.42 + 0.40 * puff) * (0.56 + 0.40 * wrap) * (0.84 + 0.30 * grain(at));
    }
    col = blend(col, glazed ? blend(tint, float3(1.0), 0.55) : float3(1.0, 0.96, 0.95), lip * 0.55);
    col = blend(col, glazed ? blend(tint, float3(1.0), 0.78) : float3(1.0, 0.98, 0.97),
                lip * smoothstep(0.52, 0.74, grain(uv * 140.0 + 17.0)) * (glazed ? 0.55 : 0.75));
    col = line > 0.0 ? blend(col, float3(1.0), 0.62 * line) : col * (1.0 + 0.20 * line);
    if (piece.loose.z < 0.0) col *= 0.72 + 0.28 * saturate(above.sample(linear2d, uv + float2(-0.012, -0.016)).r * 1.4);
    return float4(saturate(col) * alpha, alpha);
}

struct Ball {
    float4 place;
    float4 colour;
};

struct BallVarying {
    float4 position [[position]];
    float2 corner;
    float3 colour;
    float resting;
};

vertex BallVarying beadVertex(uint index [[vertex_id]],
                              uint which [[instance_id]],
                              const device Ball *balls [[buffer(0)]],
                              constant Uniforms &u [[buffer(1)]]) {
    Ball b = balls[which];
    float2 corner = float2(float(index & 1u), float(index >> 1)) * 3.0 - 1.5;
    float k = (u.body.y - u.body.z) / max(u.body.y - b.place.z, 0.3);
    float2 screen = u.screen.zw + float2(b.place.x, -b.place.y) * u.body.x * k + corner * b.place.w * u.body.x * k;
    BallVarying out;
    out.position = float4(screen.x / u.screen.x * 2.0 - 1.0, 1.0 - screen.y / u.screen.y * 2.0,
                          clamp(0.5 - (b.place.z + b.place.w) * 0.6, 0.001, 0.999), 1.0);
    out.corner = corner;
    out.colour = b.colour.xyz;
    out.resting = b.colour.w;
    return out;
}

fragment float4 beadFragment(BallVarying in [[stage_in]]) {
    float d = length(in.corner);
    if (d >= 1.0) {
        float2 under = float2(in.corner.x, (in.corner.y - 0.9) * 2.6);
        float shade = (1.0 - smoothstep(0.4, 1.15, length(under))) * 0.26 * in.resting;
        if (shade < 0.01) discard_fragment();
        return float4(0.0, 0.0, 0.0, shade);
    }
    float3 n = float3(in.corner.x, -in.corner.y, sqrt(max(1.0 - d * d, 0.0)));
    float light = saturate((dot(n, keyLight) + 0.5) / 1.5);
    float3 col = in.colour * (0.55 + 0.55 * light);
    float3 R = reflect(float3(0.0, 0.0, -1.0), n);
    float gloss = pow(max(dot(R, keyLight), 0.0), 24.0) * 0.9 + pow(1.0 - n.z, 3.0) * 0.3;
    col = blend(col, float3(1.0), saturate(gloss));
    float alpha = 1.0 - smoothstep(0.86, 1.0, d);
    return float4(saturate(col) * alpha, alpha);
}

struct StandVarying {
    float4 position [[position]];
    float2 uv;
};

vertex StandVarying standVertex(uint index [[vertex_id]],
                                constant float4 &frame [[buffer(0)]],
                                constant Uniforms &u [[buffer(1)]]) {
    float2 corner = float2((index & 1) ? 1.0 : 0.0, (index & 2) ? 1.0 : 0.0);
    float2 screen = frame.xy + corner * frame.zw;
    StandVarying out;
    out.position = float4(screen.x / u.screen.x * 2.0 - 1.0, 1.0 - screen.y / u.screen.y * 2.0, 0.999, 1.0);
    out.uv = corner;
    return out;
}

fragment float4 standFragment(StandVarying in [[stage_in]], texture2d<float> picture [[texture(0)]]) {
    constexpr sampler soft(filter::linear, mip_filter::linear, address::clamp_to_edge);
    return picture.sample(soft, in.uv);
}

struct ShadowVarying {
    float4 position [[position]];
    float2 at;
};

vertex ShadowVarying shadowVertex(uint index [[vertex_id]],
                                  constant float4 &frame [[buffer(0)]],
                                  constant Uniforms &u [[buffer(1)]]) {
    float2 corner = float2((index & 1) ? 1.0 : -1.0, (index & 2) ? 1.0 : -1.0) * 2.4;
    float2 screen = frame.xy + corner * frame.zw;
    ShadowVarying out;
    out.position = float4(screen.x / u.screen.x * 2.0 - 1.0, 1.0 - screen.y / u.screen.y * 2.0, 0.999, 1.0);
    out.at = corner;
    return out;
}

fragment float4 shadowFragment(ShadowVarying in [[stage_in]], constant float &strength [[buffer(0)]]) {
    float alpha = strength >= 0.0 ? strength * exp(-dot(in.at, in.at) * 1.6)
                                  : -strength * (1.0 - smoothstep(0.55, 1.4, length(in.at)));
    return float4(float3(0.28, 0.14, 0.07) * alpha, alpha);
}
