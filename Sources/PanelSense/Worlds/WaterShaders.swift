enum WaterShaders {
    static let source = MetalCore.common + """

    struct BedU { float4 a; };   // xy = size in points, z = bed type, w = seed

    // ---------- bed generation (rendered once, baked lighting from the top-left) ----------
    constant float3 LGT = float3(-0.46, -0.56, 0.69);

    struct PebbleHit { float h; float3 col; float3 n; float ao; bool hit; };

    PebbleHit pebbles(float2 p, float cs, float rMin, float rVar, float seed, float density) {
        PebbleHit best; best.h = 0; best.col = float3(0); best.n = float3(0,0,1); best.ao = 1; best.hit = false;
        float2 cell = floor(p / cs);
        const float3 pal[7] = {
            float3(.52,.50,.46), float3(.40,.40,.42), float3(.63,.55,.44), float3(.47,.38,.31),
            float3(.33,.36,.38), float3(.71,.67,.58), float3(.55,.47,.40) };
        for (int j = -1; j <= 1; j++) for (int i = -1; i <= 1; i++) {
            float2 id = cell + float2(i, j) + seed;
            if (hash21(id + 91.7) > density) continue;
            float2 c = (cell + float2(i, j) + .12 + .76 * hash22(id)) * cs;
            float r0 = cs * (rMin + rVar * hash21(id + 7.1));
            float asp = .66 + .55 * hash21(id + 3.3);
            float ang = 6.2831 * hash21(id + 5.5);
            float ca = cos(ang), sa = sin(ang);
            float2 d = p - c;
            float2 q = float2(ca * d.x + sa * d.y, -sa * d.x + ca * d.y);
            float2 e = float2(q.x / (r0 * asp), q.y / (r0 / asp));
            float wob = 1.0 + .16 * (vnoise(p * .13 + id * 3.1) - .5) + .05 * sin(atan2(e.y, e.x) * 3 + id.x);
            float dd = length(e) * wob;
            if (dd >= 1.0) continue;
            float z = sqrt(1.0 - dd * dd);
            float hh = z * (.45 + .55 * hash21(id + 1.9)) + hash21(id) * .15;
            if (hh <= best.h) continue;
            best.h = hh; best.hit = true;
            float2 ge = e / (z + .22);
            float2 gw = float2(ca * ge.x - sa * ge.y, sa * ge.x + ca * ge.y) * .8;
            best.n = normalize(float3(gw.x * .9, gw.y * .9, 1.0));
            best.ao = smoothstep(0.0, .42, 1.0 - dd);
            float pick = hash21(id + 13.7) * 7.0;
            float3 base = pal[int(pick) % 7];
            base *= .78 + .44 * fbm(p * .22 + id * 5.0);
            // speckle + occasional quartz vein
            float sp = hash21(floor(p * 3.2) + id);
            base *= 1.0 - .22 * step(.93, sp) + .10 * step(sp, .05);
            if (hash21(id + 21.0) > .72) {
                float vein = smoothstep(.07, .0, abs(sin(dot(q, float2(.3, .17)) * .35 + fbm(p * .07) * 4.0)));
                base = mix(base, float3(.86, .84, .78), vein * .55);
            }
            best.col = base;
        }
        return best;
    }

    float4 bedPebbles(float2 p) {
        float3 gravel = float3(.17, .15, .13) * (.6 + .8 * fbm(p * .9)) * (.7 + .5 * hash21(floor(p * 2.5)));
        gravel += float3(.12, .1, .08) * step(.965, hash21(floor(p * 2.5) + 3.0));
        PebbleHit a = pebbles(p, 34.0, .40, .22, 0.0, .86);
        PebbleHit b = pebbles(p + 17.0, 22.0, .22, .18, 40.0, .55);   // smaller stones in the gaps
        float3 col = gravel * .55;
        float shadowA = 0;
        if (b.hit && !a.hit) {
            float l = clamp(dot(b.n, LGT), 0.0, 1.0);
            col = srgb2lin(b.col) * (.25 + .95 * l) * (.55 + .45 * b.ao);
        }
        if (a.hit) {
            float l = clamp(dot(a.n, LGT), 0.0, 1.0);
            float spec = pow(clamp(dot(reflect(-LGT, a.n), float3(0, 0, 1)), 0.0, 1.0), 40.0) * .10;
            col = srgb2lin(a.col) * (.20 + 1.0 * l) * (.50 + .5 * a.ao) + spec;
        } else {
            // cast shadow of neighbours falling away from the light
            PebbleHit s = pebbles(p - float2(5.0, 6.0), 34.0, .40, .22, 0.0, .86);
            shadowA = s.hit ? .5 : 0.0;
            col *= 1.0 - shadowA;
        }
        return float4(col, 1);
    }

    float4 bedSand(float2 p) {
        float3 base = srgb2lin(float3(.86, .79, .64));
        float warp = fbm(p * .035) * 7.0;
        float r = sin(dot(p, normalize(float2(.28, .96))) * .36 + warp);
        float dr = cos(dot(p, normalize(float2(.28, .96))) * .36 + warp);
        float shade = .86 + .14 * (dr * -.55 + r * .3);
        float grain = hash21(floor(p * 3.0));
        float3 col = base * shade * (.9 + .16 * grain) * (.92 + .16 * fbm(p * .08));
        // a few small stones and shell-like flecks
        PebbleHit a = pebbles(p, 90.0, .06, .07, 77.0, .35);
        if (a.hit) {
            float l = clamp(dot(a.n, LGT), 0.0, 1.0);
            col = mix(col, srgb2lin(a.col) * (.25 + 1.0 * l), smoothstep(0.0, .15, a.ao));
        } else {
            PebbleHit s = pebbles(p - float2(2.5, 3.0), 90.0, .06, .07, 77.0, .35);
            if (s.hit) col *= .72;
        }
        col *= 1.0 + .5 * step(.995, hash21(floor(p * 3.0) + 9.0)) ;
        return float4(col, 1);
    }

    float4 bedSlate(float2 p) {
        float cs = 64.0;
        float2 n = floor(p / cs), f = fract(p / cs);
        float2 mg, mr; float md = 8.0;
        for (int j = -1; j <= 1; j++) for (int i = -1; i <= 1; i++) {
            float2 g = float2(i, j), o = hash22(n + g + 31.0), r = g + o - f;
            float d = dot(r, r);
            if (d < md) { md = d; mr = r; mg = g; }
        }
        md = 8.0;
        for (int j = -2; j <= 2; j++) for (int i = -2; i <= 2; i++) {
            float2 g = mg + float2(i, j), o = hash22(n + g + 31.0), r = g + o - f;
            if (dot(mr - r, mr - r) > .00001) md = min(md, dot(.5 * (mr + r), normalize(r - mr)));
        }
        float id = hash21(n + mg + 31.0);
        float edge = md * cs;                           // distance to plate edge in points
        float height = smoothstep(0.0, 4.5, edge);
        float2 gradDir = normalize(-mr + 1e-4);          // roughly away from the plate centre
        float3 nrm = normalize(float3(gradDir * (1.0 - height) * .9, 1.0));
        float l = clamp(dot(nrm, LGT), 0.0, 1.0);
        float strata = sin(dot(p, float2(cos(id * 6.28), sin(id * 6.28))) * (.55 + id * .5) + fbm(p * .05) * 5.0);
        float3 base = mix(float3(.16, .18, .21), float3(.34, .37, .41), id) * (.85 + .15 * strata);
        base *= .8 + .4 * fbm(p * .35 + id * 9.0);
        float fleck = step(.985, hash21(floor(p * 2.2) + id * 11.0));
        float3 col = srgb2lin(base) * (.35 + .95 * l) + fleck * float3(.22, .24, .27) * l;
        col *= mix(.15, 1.0, smoothstep(0.0, 2.0, edge));   // dark seams
        return float4(col, 1);
    }

    float4 bedRockPool(float2 p) {
        // warm, colourful rock: rust and slate with pink coralline crust, green algae, golden sand, barnacles and mussels
        float h = fbm(p * .07) + .5 * fbm(p * .3);
        float3 rock = mix(float3(.10, .055, .045), float3(.42, .24, .17), pow(fbm(p * .08 + 3.0), 1.3)) * (.65 + .8 * fbm(p * .5));
        rock = mix(rock, float3(.10, .12, .15) * (.7 + fbm(p * .6)), smoothstep(.55, .75, fbm(p * .035 + 11.0)));      // slate bands
        rock *= 1.0 - .65 * smoothstep(.035, .0, abs(fbm(p * .028 + 7.0) - .5));
        float coral = smoothstep(.60, .72, fbm(p * .05 + 21.0));
        rock = mix(rock, float3(.78, .34, .52) * (.7 + .5 * fbm(p * 1.4)), coral * .8);                                  // pink coralline algae
        float algae = smoothstep(.58, .70, fbm(p * .04 + 33.0)) * (1.0 - coral);
        rock = mix(rock, float3(.14, .46, .12) * (.6 + .7 * fbm(p * .9)), algae * .85);                                   // green algae
        float sandMask = smoothstep(.70, .76, fbm(p * .009 + 2.0));
        float3 sand = srgb2lin(float3(.86, .74, .50)) * (.78 + .5 * fbm(p * 2.2)) * (.92 + .1 * sin(dot(p, float2(.2, .98)) * .5 + fbm(p * .04) * 6.0));
        float3 col = mix(rock, sand, sandMask);
        float2 c1 = floor(p / 11.0); float2 f1 = fract(p / 11.0) - .5 + (hash22(c1) - .5) * .3;
        float on1 = step(.78, hash21(c1 + 3.0)) * (1.0 - sandMask) * smoothstep(.65, .45, fbm(p * .025 + 5.0));
        float d1 = length(f1);
        float3 barn = float3(.80, .76, .70) * (.7 + .5 * hash21(c1 + 9.0)) * (.55 + .6 * smoothstep(.34, -.1, -(f1.x + f1.y)));
        col = mix(col, barn, smoothstep(.36, .30, d1) * on1);
        col = mix(col, float3(.05, .04, .03), smoothstep(.13, .09, d1) * on1);
        float2 c2 = floor(p / 30.0); float2 f2 = (fract(p / 30.0) - .5 + (hash22(c2 + 5.0) - .5) * .25);
        float a2 = 6.2831 * hash21(c2 + 1.0); float2 q2 = float2(cos(a2) * f2.x + sin(a2) * f2.y, -sin(a2) * f2.x + cos(a2) * f2.y);
        float on2 = step(.76, hash21(c2 + 13.0)) * (1.0 - sandMask);
        float mus = smoothstep(1.0, .8, length(q2 / float2(.34, .17)));
        col = mix(col, float3(.04, .05, .12) * (.7 + .8 * smoothstep(.2, -.2, q2.y)), mus * on2);
        PebbleHit pb = pebbles(p, 52.0, .08, .08, 21.0, .5);
        if (pb.hit) col = mix(col, srgb2lin(pb.col) * (.25 + 1.0 * clamp(dot(pb.n, LGT), 0.0, 1.0)), sandMask * smoothstep(0.0, .2, pb.ao));
        float shade = .82 + (dfdx(h) * LGT.x + dfdy(h) * LGT.y) * 30.0;
        return float4(col * clamp(shade, .55, 1.35), 1);
    }

    fragment float4 bedFrag(VOut in [[stage_in]], constant BedU& U [[buffer(0)]]) {
        float2 p = in.uv * U.a.xy + U.a.w * 13.0;
        int t = int(U.a.z + .5);
        float4 c = t == 0 ? bedPebbles(p) : (t == 1 ? bedSand(p) : (t == 2 ? bedSlate(p) : bedRockPool(p)));
        return c;
    }

    // ---------- the water ----------
    struct WaterU {
        float4 a;        // x: width pt, y: height pt, z: time, w: clarity 0...1
        float4 light;    // xyz light dir, w sun intensity
        float4 sunCol;   // rgb, a caustic strength
        float4 skyTop;
        float4 skyHor;
        float4 tint;     // rgb deep tint, a bed brightness
        float4 grid;     // gridW, gridH, aspect, ambient
    };

    float bc(texture2d<float> t, sampler s, float2 uv, float2 sz) {
        float2 x = uv * sz - 0.5; float2 f = fract(x); float2 i = floor(x);
        float2 f2 = f * f, f3 = f2 * f;
        float2 w0 = (1. - f) * (1. - f) * (1. - f) / 6.;
        float2 w1 = (3. * f3 - 6. * f2 + 4.) / 6.;
        float2 w2 = (-3. * f3 + 3. * f2 + 3. * f + 1.) / 6.;
        float2 w3 = f3 / 6.;
        float2 g0 = w0 + w1, g1 = w2 + w3;
        float2 h0 = (i - 1. + w1 / g0 + 0.5) / sz;
        float2 h1 = (i + 1. + w3 / g1 + 0.5) / sz;
        return g0.y * (g0.x * t.sample(s, float2(h0.x, h0.y)).r + g1.x * t.sample(s, float2(h1.x, h0.y)).r)
             + g1.y * (g0.x * t.sample(s, float2(h0.x, h1.y)).r + g1.x * t.sample(s, float2(h1.x, h1.y)).r);
    }

    float caustic(float2 p, float t) {
        float2 i = p; float c = 1.0; const float inten = .006;
        for (int n = 0; n < 4; n++) {
            float tt = t * (1.0 - (3.5 / float(n + 1)));
            i = p + float2(cos(tt - i.x) + sin(tt + i.y), sin(tt - i.y) + cos(tt + i.x));
            c += 1.0 / length(float2(p.x / (sin(i.x + tt) / inten), p.y / (cos(i.y + tt) / inten)));
        }
        c /= 4.0; c = 1.17 - pow(c, 1.4);
        return clamp(pow(abs(c), 8.0), 0.0, 1.5);
    }

    fragment float4 waterFrag(VOut in [[stage_in]], constant WaterU& U [[buffer(0)]],
                              texture2d<float> hTex [[texture(0)]], texture2d<float> bed [[texture(1)]], texture2d<float> livingTex [[texture(2)]]) {
        constexpr sampler lin(address::clamp_to_edge, filter::linear);
        float2 uv = in.uv, asp = float2(U.grid.z, 1.0), sz = U.grid.xy, e = 1.0 / sz;
        float t = U.a.z, clarity = U.a.w;

        float hC = bc(hTex, lin, uv, sz);
        float hx1 = bc(hTex, lin, uv + float2(e.x, 0), sz), hx0 = bc(hTex, lin, uv - float2(e.x, 0), sz);
        float hy1 = bc(hTex, lin, uv + float2(0, e.y), sz), hy0 = bc(hTex, lin, uv - float2(0, e.y), sz);
        float2 g = clamp(float2(hx1 - hx0, hy1 - hy0) * .5, -1.2, 1.2);
        float lap = hx1 + hx0 + hy1 + hy0 - 4.0 * hC;

        // idle life: a very faint moving swell so the surface never looks frozen
        float2 amb = float2(fbm(uv * asp * 7.0 + float2(t * .045, 0.0)) - .5, fbm(uv * asp * 7.0 + float2(0.0, t * .038) + 5.0) - .5) * .11 * U.grid.w;
        g += amb;

        // refraction with a little chromatic dispersion at strong crests
        float depthScale = mix(.034, .068, clarity);
        float disp = .012 + .11 * smoothstep(.35, 1.1, length(g));
        float2 uvG = uv + g * depthScale;
        float2 uvR = uv + g * depthScale * (1.0 - disp * 3.0);
        float2 uvB = uv + g * depthScale * (1.0 + disp * 3.0);
        float3 bedC = float3(bed.sample(lin, uvR).r, bed.sample(lin, uvG).g, bed.sample(lin, uvB).b);
        float4 dd = livingTex.sample(lin, uvG);                 // living things on the bed (premultiplied)
        bedC = bedC * (1.0 - dd.a) + dd.rgb;

        // caustics: an ambient network plus focusing under crests (from the surface curvature)
        float2 cp = (uvG * asp) * 7.0;
        float caus = caustic(cp + g * 1.4, t * .32);
        float dyn = clamp(-lap * .9, 0.0, 2.0);
        float causTotal = (caus * .6 + dyn * .75) * U.sunCol.a;

        // water body: Beer-Lambert absorption + deep scattering
        float3 absorb = float3(.95, .30, .46) * mix(.10, 1.35, clarity);
        float3 trans = exp(-absorb);
        float3 deep = U.tint.rgb;
        float vdepth = smoothstep(0.0, 1.0, uv.y * .5 + .3);
        bool pool = U.skyTop.a > 5.0;      // rock pool: caustics light the rock (multiplicative) instead of veiling it
        float3 col = bedC * trans * U.tint.a * (pool ? (.60 + .50 * clamp(causTotal, 0.0, 1.5) * float3(1.0, .97, .88)) : float3(1.0)) + deep * (1.0 - trans) * (.42 + .30 * vdepth);
        col += causTotal * U.sunCol.rgb * trans * (pool ? .05 : .20);

        // surface: Fresnel sky reflection and a crisp sun glint
        float3 N = normalize(float3(-g * 1.9, 1.0));
        float3 V = float3(0, 0, 1);
        float3 R = reflect(-V, N);
        float3 L = normalize(U.light.xyz);
        float s = clamp((1.0 - R.z) * 11.0, 0.0, 1.0);
        float3 sky = mix(U.skyTop.rgb, U.skyHor.rgb, s);
        sky += U.sunCol.rgb * .18 * pow(max(dot(normalize(R), L), 0.0), 5.0);
        sky *= .86 + .28 * fbm(R.xy * 4.5 + 2.0);
        float tilt = 1.0 - N.z;
        float F = clamp(.018 + pow(tilt, 1.45) * 1.5 + .02 * smoothstep(.7, .0, uv.y), 0.0, .30);
        col = mix(col, sky, F);
        float3 H = normalize(L + V);
        float nh = max(dot(N, H), 0.0);
        float spec = pow(nh, 420.0) * 4.0 + pow(nh, 60.0) * .05;
        col += spec * U.sunCol.rgb * U.light.w;

        // finishing: exposure, tone map, vignette, dither
        col = aces(col * 0.98);
        float lum = dot(col, float3(.299, .587, .114));
        col = mix(float3(lum), col, 1.3);
        col = pow(col, float3(1.06));
        float2 vc = uv - .5;
        float vg = smoothstep(1.15, .25, length(vc * float2(1.55, 1.0)));
        col *= .52 + .48 * vg;
        col += (hash21(in.pos.xy + t) - .5) / 255.0;
        return float4(col, 1.0);
    }
    """
}
