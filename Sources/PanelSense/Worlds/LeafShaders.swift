enum LeafShaders {
    static let source = MetalCore.common + """

    constant float3 LIGHT = float3(-0.46, -0.56, 0.69);

    // ---------------- forest floor (rendered once into a texture) ----------------
    struct FloorU { float4 a; };   // xy size pt, z ground type, w seed

    float segDist(float2 p, float2 a, float2 b) {
        float2 pa = p - a, ba = b - a;
        float h = clamp(dot(pa, ba) / max(dot(ba, ba), 1e-4), 0.0, 1.0);
        return length(pa - ba * h);
    }

    // pine needles: returns (mask, lighting, tone)
    float3 needles(float2 p, float cell, float len, float w, float dens, float seed) {
        float2 c0 = floor(p / cell);
        float best = 0, shade = 0, tone = 0;
        for (int j = -1; j <= 1; j++) for (int i = -1; i <= 1; i++) {
            float2 id = c0 + float2(i, j) + seed;
            if (hash21(id + 4.1) > dens) continue;
            float2 c = (c0 + float2(i, j) + hash22(id)) * cell;
            float ang = 6.2831 * hash21(id + 9.3);
            float2 dir = float2(cos(ang), sin(ang));
            float l = len * (.6 + .6 * hash21(id + 2.2));
            for (int k = 0; k < 2; k++) {            // needles come in pairs
                float2 off = float2(-dir.y, dir.x) * (float(k) * 1.3 - .65);
                float2 a = c + off - dir * l * .5, b = c + off + dir * l * .5;
                float d = segDist(p, a, b);
                float m = 1.0 - smoothstep(w * .35, w, d);
                if (m > best) {
                    best = m;
                    float2 nrm = float2(-dir.y, dir.x);
                    float side = clamp(dot(p - (a + b) * .5, nrm) / w, -1.0, 1.0);
                    shade = .55 + .45 * dot(float2(-.5, -.6), nrm) * side * -1.0 + .15 * (1.0 - abs(side));
                    tone = hash21(id + 7.7);
                }
            }
        }
        return float3(best, shade, tone);
    }

    float4 floorForest(float2 p, float seed) {
        float edgeFade = 1.0;
        float m = fbm(p * .035 + seed);
        float3 col = mix(float3(.040, .026, .016), float3(.150, .092, .052), m);
        col *= .55 + .95 * fbm(p * .42 + seed * 3.0);
        col *= .7 + .6 * fbm(p * 1.7);
        // dark, damp hollows
        col *= .62 + .55 * smoothstep(.25, .6, fbm(p * .018 + 7.0));
        // fine grit
        float g1 = hash21(floor(p * 2.0));
        col += float3(.18, .13, .08) * step(.965, g1) * .5;
        col *= 1.0 - .5 * step(g1, .04);
        // rotted leaf litter
        float2 cl = floor(p / 46.0);
        for (int j = -1; j <= 1; j++) for (int i = -1; i <= 1; i++) {
            float2 id = cl + float2(i, j) + seed;
            if (hash21(id + 3.0) > .55) continue;
            float2 c = (cl + float2(i, j) + hash22(id)) * 46.0;
            float ang = 6.2831 * hash21(id + 1.1);
            float2 d = p - c; float ca = cos(ang), sa = sin(ang);
            float2 q = float2(ca * d.x + sa * d.y, -sa * d.x + ca * d.y);
            float2 e = q / float2(10.0 + 12.0 * hash21(id + 5.0), 5.0 + 5.0 * hash21(id + 6.0));
            float dd = length(e) * (1.0 + .25 * (fbm(p * .3) - .5));
            if (dd < 1.0) {
                float t = hash21(id + 8.0);
                float3 lc = mix(float3(.10, .075, .035), float3(.17, .10, .04), t) * (.6 + .8 * fbm(p * .5));
                lc = mix(lc, float3(.05, .07, .03), step(.8, t));
                float vein = smoothstep(.12, .0, abs(e.y)) * .5;
                col = mix(col, lc * (1.0 + vein), (1.0 - smoothstep(.75, 1.0, dd)) * .85);
            }
        }
        // pine needles with soft drop shadow
        float3 sh = needles(p - float2(1.2, 1.5), 15.0, 13.0, .62, .42, seed);
        col *= 1.0 - .45 * sh.x;
        float3 nd = needles(p, 15.0, 13.0, .62, .42, seed);
        float3 nc = mix(float3(.17, .105, .045), float3(.30, .20, .09), nd.z) * (.55 + .7 * nd.y);
        col = mix(col, nc, nd.x * .9);
        float3 nd2 = needles(p + 40.0, 31.0, 17.0, .75, .30, seed + 5.0);
        col = mix(col, mix(float3(.14, .10, .045), float3(.26, .19, .08), nd2.z) * (.55 + .7 * nd2.y), nd2.x * .85);
        // twigs
        float2 ct = floor(p / 150.0);
        for (int j = -1; j <= 1; j++) for (int i = -1; i <= 1; i++) {
            float2 id = ct + float2(i, j) + seed * 2.0;
            if (hash21(id + 1.7) > .42) continue;
            float2 c = (ct + float2(i, j) + hash22(id)) * 150.0;
            float ang = 6.2831 * hash21(id + 2.9);
            float2 dir = float2(cos(ang), sin(ang)), nrm = float2(-dir.y, dir.x);
            float l = 38.0 + 36.0 * hash21(id + 3.3);
            float2 pp = p - c;
            float t = clamp(dot(pp, dir) / l, -.5, .5);
            float bend = sin(t * 3.2 + id.x) * 3.5;
            float d = abs(dot(pp, nrm) - bend) - 0.0;
            float along = abs(dot(pp, dir)) / l;
            float wTw = 2.1 * (1.0 - .45 * (t + .5));
            float msk = (1.0 - smoothstep(wTw * .6, wTw, d)) * step(along, .5);
            float side = clamp((dot(pp, nrm) - bend) / wTw, -1.0, 1.0);
            float lit = .45 + .55 * dot(nrm * side, float2(-.5, -.6)) * -1.0 + .25;
            float shd = (1.0 - smoothstep(wTw * .7, wTw * 2.2, length(float2(abs(dot(pp - float2(2.5, 3.0), nrm) - bend), 0.0)))) * step(abs(dot(pp - float2(2.5, 3.0), dir)) / l, .5);
            col *= 1.0 - .4 * shd * (1.0 - msk);
            float3 tc = mix(float3(.14, .105, .075), float3(.26, .21, .16), hash21(id + 5.5)) * (.5 + 1.0 * lit) * (.8 + .4 * vnoise(p * 1.4));
            col = mix(col, tc, msk);
        }
        return float4(col, 1.0);
    }

    float4 floorStone(float2 p, float seed) {
        float cs = 72.0;
        float2 n = floor(p / cs), f = fract(p / cs);
        float2 mg, mr; float md = 8.0;
        for (int j = -1; j <= 1; j++) for (int i = -1; i <= 1; i++) {
            float2 g = float2(i, j), o = hash22(n + g + 11.0 + seed), r = g + o - f;
            float d = dot(r, r);
            if (d < md) { md = d; mr = r; mg = g; }
        }
        md = 8.0;
        for (int j = -2; j <= 2; j++) for (int i = -2; i <= 2; i++) {
            float2 g = mg + float2(i, j), o = hash22(n + g + 11.0 + seed), r = g + o - f;
            if (dot(mr - r, mr - r) > .00001) md = min(md, dot(.5 * (mr + r), normalize(r - mr)));
        }
        float id = hash21(n + mg + 11.0 + seed);
        float edge = md * cs;
        float hgt = smoothstep(0.0, 5.0, edge);
        float3 base = mix(float3(.028, .032, .040), float3(.075, .08, .09), id);
        base *= .7 + .6 * fbm(p * .22 + id * 8.0);
        base *= .8 + .4 * fbm(p * 1.3);
        // wet sheen: broad soft highlights where the stone is domed, towards the light
        float2 gdir = normalize(-mr + 1e-4);
        float3 N = normalize(float3(gdir * (1.0 - hgt) * .9, 1.0));
        float spec = pow(max(dot(N, normalize(LIGHT + float3(0, 0, 1))), 0.0), 22.0) * .22 * hgt;
        float3 col = base * (.35 + .9 * max(dot(N, LIGHT), 0.0)) + spec * float3(.7, .75, .8);
        col *= mix(.10, 1.0, smoothstep(0.0, 2.2, edge));       // dark seams
        // water films in the seams
        col += float3(.02, .03, .035) * (1.0 - smoothstep(0.0, 7.0, edge)) * fbm(p * .5);
        float3 nd = needles(p, 24.0, 12.0, 1.1, .25, seed);
        col = mix(col, mix(float3(.30, .21, .10), float3(.46, .33, .16), nd.z) * (.55 + .8 * nd.y), nd.x * .9);
        return float4(col, 1.0);
    }

    float4 floorMoss(float2 p, float seed) {
        float m = fbm(p * .028 + seed);
        float clump = smoothstep(.30, .62, fbm(p * .075 + 3.0));
        float3 soil = float3(.05, .035, .022) * (.6 + .8 * fbm(p * .5));
        float fiber = fbm(float2(p.x * 1.3 + fbm(p * .35) * 6.0, p.y * 1.3));
        float cell = hash21(floor(p * 1.6));
        float3 deep = float3(.03, .075, .018), mid = float3(.11, .20, .04), tip = float3(.30, .42, .10);
        float lightFrac = clamp(.35 + .9 * (fbm(p * .6 + 1.3) - .35) + (cell - .5) * .5 + (fiber - .5) * .5, 0.0, 1.0);
        float3 moss = mix(deep, mix(mid, tip, smoothstep(.5, 1.0, lightFrac)), smoothstep(.1, .85, lightFrac));
        moss *= .75 + .5 * fbm(p * 2.4);
        float3 col = mix(soil, moss, clamp(clump * 1.3 + m * .35, 0.0, 1.0));
        float spark = step(.992, hash21(floor(p * 2.2) + 5.0)) * smoothstep(.5, .8, clump);
        col += spark * float3(.22, .3, .1) * .5;
        float3 nd = needles(p, 26.0, 13.0, 1.1, .35, seed);
        col = mix(col, mix(float3(.30, .21, .10), float3(.46, .33, .16), nd.z) * (.55 + .8 * nd.y), nd.x * .9);
        return float4(col, 1.0);
    }

    fragment float4 floorFrag(VOut in [[stage_in]], constant FloorU& U [[buffer(0)]]) {
        float2 p = in.uv * U.a.xy;
        int t = int(U.a.z + .5);
        float4 c = t == 0 ? floorForest(p, U.a.w) : (t == 1 ? floorStone(p, U.a.w) : floorMoss(p, U.a.w));
        float3 col = c.rgb;
        // depth of field + vignette: detail and light fall away at the edges
        float2 vc = in.uv - .5;
        float e = smoothstep(.28, .78, length(vc * float2(1.6, 1.0)));
        float3 blur = float3(dot(col, float3(.33)));
        col = mix(col, mix(col, blur * float3(1.0, .92, .8), .55), e * .7);
        col *= 1.0 - e * .55;
        return float4(col, 1.0);
    }

    // ---------------- leaves ----------------
    struct LeafInst {
        float2 pos; float rot; float size;
        float2 tilt; float lift; float sprite;
        float4 base;   // rgb, browning
        float4 tip;    // rgb, curl
        float4 misc;   // seed, opacity, spots, underside
    };
    struct LeafU { float4 view; float4 extra; };   // view: w, h, time, 0

    struct LV {
        float4 pos [[position]];
        float2 uv;
        float3 ex, ey, ez;
        float lift;
        float sprite;
        float4 base, tip, misc;
    };

    float3 rotXYZ(float3 v, float rx, float ry, float rz) {
        float cx = cos(rx), sx = sin(rx), cy = cos(ry), sy = sin(ry), cz = cos(rz), sz = sin(rz);
        v = float3(v.x, cx * v.y - sx * v.z, sx * v.y + cx * v.z);
        v = float3(cy * v.x + sy * v.z, v.y, -sy * v.x + cy * v.z);
        v = float3(cz * v.x - sz * v.y, sz * v.x + cz * v.y, v.z);
        return v;
    }

    constant float2 CORNERS[6] = { float2(-1,-1), float2(1,-1), float2(-1,1), float2(1,-1), float2(1,1), float2(-1,1) };

    vertex LV leafVert(uint vid [[vertex_id]], constant LeafInst* inst [[buffer(0)]], constant LeafU& U [[buffer(1)]]) {
        LeafInst L = inst[0];
        float2 c = CORNERS[vid];
        float half_ = L.size * .5 * (1.0 + L.lift * .18);
        float3 v = rotXYZ(float3(c, 0.0), L.tilt.x, L.tilt.y, L.rot);
        float persp = 1.0 + v.z * .18 * L.lift;
        float2 p = L.pos + v.xy * half_ * persp;
        LV o;
        o.pos = float4(p.x / U.view.x * 2.0 - 1.0, 1.0 - p.y / U.view.y * 2.0, 0, 1);
        o.uv = c * .5 + .5;
        o.ex = rotXYZ(float3(1, 0, 0), L.tilt.x, L.tilt.y, L.rot);
        o.ey = rotXYZ(float3(0, 1, 0), L.tilt.x, L.tilt.y, L.rot);
        o.ez = rotXYZ(float3(0, 0, 1), L.tilt.x, L.tilt.y, L.rot);
        o.lift = L.lift; o.sprite = L.sprite; o.base = L.base; o.tip = L.tip; o.misc = L.misc;
        return o;
    }

    fragment float4 leafFrag(LV in [[stage_in]], texture2d_array<float> atlas [[texture(0)]]) {
        constexpr sampler smp(address::clamp_to_edge, filter::linear, mip_filter::linear);
        uint slice = uint(in.sprite + .5);
        float2 uv = in.uv;
        float4 s = atlas.sample(smp, uv, slice);
        if (s.r < .006) discard_fragment();
        float seed = in.misc.x;

        // normal from the height channel, then cupped and rotated into the leaf's orientation
        float e = 1.5 / 256.0;
        float hx = atlas.sample(smp, uv + float2(e, 0), slice).a - atlas.sample(smp, uv - float2(e, 0), slice).a;
        float hy = atlas.sample(smp, uv + float2(0, e), slice).a - atlas.sample(smp, uv - float2(0, e), slice).a;
        float curl = in.tip.a;
        float3 nt = normalize(float3(-hx * 9.5 - (uv.x - .5) * curl * .9, -hy * 9.5 - (uv.y - .5) * curl * .5, 1.0));
        float3 N = normalize(nt.x * in.ex + nt.y * in.ey + nt.z * in.ez);
        bool under = in.ez.z < 0.0;
        if (under) N = -N;

        // colour: petiole to tip gradient, mottling, veins, browned edges, spots
        float t = smoothstep(.92, .08, uv.y);
        float3 col = mix(in.base.rgb, in.tip.rgb, pow(t, 1.15));
        float mott = s.b;
        col *= .68 + .66 * mott;
        float blotch = fbm(uv * 4.0 + seed * 1.7);
        col *= .78 + .5 * blotch;
        col = mix(col, col * float3(1.18, .92, .7), smoothstep(.55, .8, fbm(uv * 6.0 + seed * 3.3)) * .6);
        float vein = s.g;
        float3 veinCol = col * 1.22 + float3(.06, .05, .0);
        col = mix(col, veinCol, vein * .85);
        col *= 1.0 - .22 * smoothstep(.0, .25, vein) * (1.0 - smoothstep(.25, .6, vein));
        col *= 1.0 - .10 * smoothstep(.1, .5, vein) * 0.0;
        float ab = atlas.sample(smp, uv, slice, level(3.0)).r;
        float edgeT = 1.0 - smoothstep(.22, .80, ab);
        float brown = in.base.a * (.35 + 1.1 * fbm(uv * 13.0 + seed * 2.0));
        col = mix(col, float3(.20, .10, .035) * (.6 + .9 * mott), clamp(edgeT * brown * 2.6, 0.0, 1.0));
        float spotN = vnoise(uv * 20.0 + seed * 5.0);
        float spots = smoothstep(.76, .86, spotN) * in.misc.z;
        col = mix(col, float3(.22, .10, .04) * (.7 + .6 * mott), spots * .55);
        float yel = smoothstep(.74, .80, vnoise(uv * 8.0 + seed * 9.0)) * in.misc.z * .6;
        col = mix(col, col * float3(1.25, 1.2, .55), yel);
        float stem = smoothstep(.855, .87, uv.y);
        col = mix(col, float3(.24, .15, .07) * (.7 + .6 * mott), stem);

        // lighting from the top-left, with a little translucency on lifted leaves
        float3 L = normalize(LIGHT);
        float ndl = dot(N, L);
        float wrap = ndl * .5 + .5;
        float lit = .30 + .78 * pow(wrap, 1.25);
        float3 H = normalize(L + float3(0, 0, 1));
        float spec = pow(max(dot(N, H), 0.0), 26.0) * .10 * (1.0 - stem);
        float back = pow(max(dot(-N, L), 0.0), 1.4) * (.20 + in.lift * .95);
        float3 trans = col * float3(1.35, 1.10, .45) * back * 1.15;
        if (under) { col = mix(col, col * .55 + float3(.10, .09, .05), .65); }
        float3 outc = col * lit + trans + spec;
        float a = s.r * in.misc.y;
        return float4(outc * a, a);
    }

    // soft shadows: same quad, bigger and offset by lift
    struct SV { float4 pos [[position]]; float2 uv; float sprite; float lift; float a; };
    vertex SV shadowVert(uint vid [[vertex_id]], constant LeafInst* inst [[buffer(0)]], constant LeafU& U [[buffer(1)]]) {
        LeafInst L = inst[0];
        float2 c = CORNERS[vid];
        float half_ = L.size * .5 * (1.0 + L.lift * .18) * 1.06;
        float3 v = rotXYZ(float3(c, 0.0), L.tilt.x * .6, L.tilt.y * .6, L.rot);
        float off = 2.2 + L.lift * 11.0;
        float2 p = L.pos + v.xy * half_ + float2(off * .8, off * 1.0);
        SV o;
        o.pos = float4(p.x / U.view.x * 2.0 - 1.0, 1.0 - p.y / U.view.y * 2.0, 0, 1);
        o.uv = c * .5 + .5; o.sprite = L.sprite; o.lift = L.lift;
        o.a = L.misc.y * (.50 - L.lift * .20);
        return o;
    }
    fragment float4 shadowFrag(SV in [[stage_in]], texture2d_array<float> atlas [[texture(0)]]) {
        constexpr sampler smp(address::clamp_to_edge, filter::linear, mip_filter::linear);
        float a = atlas.sample(smp, in.uv, uint(in.sprite + .5), level(1.2 + in.lift * 2.6)).r;
        a *= in.a;
        return float4(float3(.012, .008, .004) * a, a);
    }

    // background floor blit
    fragment float4 blitFrag(VOut in [[stage_in]], texture2d<float> tex [[texture(0)]]) {
        constexpr sampler s(address::clamp_to_edge, filter::linear);
        float3 c = tex.sample(s, in.uv).rgb;
        c += (hash21(in.pos.xy) - .5) / 255.0;
        return float4(c, 1.0);
    }
    """
}
