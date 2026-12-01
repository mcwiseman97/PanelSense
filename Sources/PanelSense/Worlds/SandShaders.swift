enum SandShaders {
    static let source = MetalCore.common + """

    struct SandU {
        float4 a;          // width pt, height pt, texel scale, time
        float4 sandCol;    // linear rgb
        float4 light;      // xyz toward the light
        float4 head;       // x: tool tips visible, y: tip count, z: sweep y (pt, <0 none), w: tip radius (pt)
        float4 grain;      // x: grain cell (px), y: micro-relief amplitude, z: sparkle threshold, w: stone count
        float4 tool;       // x: 0 round tips, 1 flat bar
    };

    float stoneD(float2 p, float4 s, float4 sb) {
        float2 d = p - s.xy; float c = cos(sb.x), sn = sin(sb.x);
        float2 q = float2(c * d.x + sn * d.y, -sn * d.x + c * d.y);
        float2 e = q / s.zw;
        float th = atan2(e.y, e.x);
        float r = 1.0 + .05 * sin(3.0 * th + sb.y) + .03 * sin(5.0 * th + 2.0 * sb.y) + .02 * sin(7.0 * th + 3.0 * sb.y);
        return length(e) / r;
    }
    float stoneH(float2 p, float4 s, float4 sb) {
        float d = stoneD(p, s, sb);
        float dome = sqrt(max(1.0 - d * d, 0.0)) * min(s.z, s.w) * .62;
        return dome + (fbm(p * .38 + sb.y) - .5) * 1.4 * step(d, 1.0);
    }

    fragment float4 sandFrag(VOut in [[stage_in]], constant SandU& U [[buffer(0)]], constant float4* stones [[buffer(1)]],
                             constant float4* tips [[buffer(2)]], texture2d<float> hb [[texture(0)]]) {
        constexpr sampler sm(address::clamp_to_edge, filter::nearest);
        float2 size = U.a.xy; float s = U.a.z;
        float2 dims = float2(hb.get_width(), hb.get_height());
        float2 uv = in.uv, pt = uv * size;
        float2 px = floor(uv * dims);
        float2 e = 1.0 / dims;

        float2 c = hb.sample(sm, uv).rg;
        float H0 = c.x, B0 = c.y;
        float hxm = hb.sample(sm, uv - float2(e.x, 0)).r, hxp = hb.sample(sm, uv + float2(e.x, 0)).r;
        float hym = hb.sample(sm, uv - float2(0, e.y)).r, hyp = hb.sample(sm, uv + float2(0, e.y)).r;
        // grain: extra micro-relief whose cell size and strength the Grain option controls
        float2 gc = floor(px / U.grain.x);
        float gx = hash21(gc + float2(1, 0)) - hash21(gc - float2(1, 0)), gy = hash21(gc + float2(0, 1)) - hash21(gc - float2(0, 1));
        float k = s * .5 * 1.65;
        float3 N = normalize(float3(-(hxp - hxm) * k - gx * U.grain.y, -(hyp - hym) * k - gy * U.grain.y, 1.0));
        float3 L = normalize(U.light.xyz);
        float df = max(dot(N, L), 0.0);
        float shade = .40 + .82 * df;

        float cav = H0 - B0;
        shade *= 1.0 + clamp(cav * .17, -.42, .10);

        float2 L2 = normalize(L.xy + 1e-5);
        float sh = 0.0;
        const float dist[5] = {1.5, 3.0, 5.0, 8.0, 12.0};
        for (int i = 0; i < 5; i++) {
            float2 suv = uv + L2 * dist[i] / size;
            float hs = hb.sample(sm, suv).r;
            sh = max(sh, clamp(((hs - H0) * 1.5 - dist[i] * .55) * 1.4, 0.0, 1.0));
        }
        shade *= 1.0 - .34 * sh;

        float g = hash21(px / max(U.grain.x * .5, .5));
        float3 base = U.sandCol.rgb * (.93 + .14 * g) * (.95 + .10 * fbm(pt * .012));
        float spark = (hash21(px + 7.0) > U.grain.z && df > .30) ? .60 * df : 0.0;
        float3 col = base * shade + base * float3(.10, .04, .0) * (1.0 - df) * .35 + spark * float3(1.0, .96, .86);

        // stones: preset layout and any the user has placed
        int n = int(U.grain.w + .5);
        for (int i = 0; i < n; i++) {
            float4 st = stones[i], sb = stones[12 + i];
            float reach = max(st.z, st.w) * 2.4;
            if (distance(pt, st.xy) > reach) continue;
            float d = stoneD(pt, st, sb);
            float sd = stoneD(pt - float2(8.0, 10.0) * (min(st.z, st.w) / 30.0), st, sb);
            float cast = (1.0 - smoothstep(.80, 1.45, sd)) * .46;
            float ao = (1.0 - smoothstep(1.0, 1.20, d)) * .50;
            col *= 1.0 - max(cast, ao) * step(1.0, d + .0001);
            if (d < 1.03) {
                float h = stoneH(pt, st, sb);
                float hx = stoneH(pt + float2(1, 0), st, sb) - h, hy = stoneH(pt + float2(0, 1), st, sb) - h;
                float3 nn = normalize(float3(-hx * 1.5, -hy * 1.5, 1.0));
                float tone = sb.w;
                float3 gcol = mix(float3(.55, .56, .57), float3(.64, .56, .47), tone);
                gcol *= .75 + .5 * fbm(pt * .22 + sb.y * 3.0);
                float spk = hash21(floor(pt * 2.4) + sb.y);
                gcol *= 1.0 - .30 * step(.9, spk) + .35 * step(spk, .045);
                float vein = smoothstep(.06, .0, abs(sin(dot(pt, float2(.18, .09)) + fbm(pt * .06) * 5.0)));
                gcol = mix(gcol, float3(.78, .76, .72), vein * .5 * step(.5, hash11(sb.y * 3.7)));
                gcol = srgb2lin(gcol);
                float lamb = max(dot(nn, L), 0.0);
                float3 Hh = normalize(L + float3(0, 0, 1));
                float spec = pow(max(dot(nn, Hh), 0.0), 30.0) * .22;
                float rim = mix(.45, 1.0, 1.0 - pow(clamp(d, 0.0, 1.0), 4.0));
                float3 sc = gcol * (.16 + 1.05 * lamb) * rim + spec;
                col = mix(col, sc, 1.0 - smoothstep(.985, 1.03, d));
            }
        }

        // tool tips while the tool is down
        if (U.head.x > .5) {
            int tn = int(U.head.y + .5);
            float r = U.head.w;
            for (int t = 0; t < 16; t++) {
                if (t >= tn) break;
                float2 tp = tips[t].xy;
                float dd = length(pt - tp);
                col *= 1.0 - .26 * (1.0 - smoothstep(r * .4, r * 2.6 + 3.0, length(pt - tp - float2(3.0, 4.0))));
                float tip = 1.0 - smoothstep(r * .72, r, dd);
                float hl = 1.0 - smoothstep(0.0, r * .6, length(pt - tp + float2(.3 * r, .3 * r)));
                col = mix(col, float3(.045, .042, .040) + hl * float3(.28), tip * (U.tool.x > .5 ? .35 : 1.0));
            }
        }

        // smoothing sweep: a soft broom shadow with a crest
        if (U.head.z >= 0.0) {
            float dy = pt.y - U.head.z;
            col *= 1.0 - .20 * exp(-(dy * dy) / 120.0) + .05 * exp(-((dy + 16.0) * (dy + 16.0)) / 90.0);
        }

        float2 vc = uv - .5;
        col *= .66 + .34 * smoothstep(1.2, .3, length(vc * float2(1.55, 1.0)));
        col += (hash21(in.pos.xy + U.a.w) - .5) / 255.0;
        return float4(col / (1.0 + col * .10), 1.0);
    }
    """
}
