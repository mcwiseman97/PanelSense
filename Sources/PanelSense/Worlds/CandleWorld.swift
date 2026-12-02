import AppKit
import Metal
import simd
import QuartzCore

private let candleSrc = MetalCore.common + GlowShaders.source + """
struct CandleU {
    float4 view;        // w, h, time, flicker
    float4 candle;      // cx, baseY, bw, bh
    float4 style;       // votive, room, holder (0 dish, 1 taper sleeve), puddle
    float4 tone;        // flame tone
    float4 nodes[14];   // flame chain: x, y, radius, t
    float4 wax;         // wax colour
    float4 lit;         // lit, flare, ember, wick lean
    float4 drips[8];    // x, length, width, alpha
    float4 match;       // head x, head y, angle, flame
    float4 box;         // matchbox x, y, angle, 0
    float4 light2;      // match light x, y, intensity
};

float flameField(float2 p, constant CandleU& U, thread float& tOut, thread float& rOut) {
    float best = 1e9; tOut = 0; rOut = 1;
    for (int i = 0; i < 13; i++) {
        float2 a = U.nodes[i].xy, b = U.nodes[i + 1].xy;
        float ra = U.nodes[i].z, rb = U.nodes[i + 1].z;
        float2 pa = p - a, ba = b - a;
        float h = clamp(dot(pa, ba) / max(dot(ba, ba), 1e-4), 0.0, 1.0);
        float r = mix(ra, rb, h);
        float d = length(pa - ba * h) - r;
        if (d < best) { best = d; tOut = (float(i) + h) / 13.0; rOut = max(r, 1.0); }
    }
    return best;
}

float sdOBox(float2 p, float2 c, float ang, float2 hs) {
    float2 q = p - c; float ca = cos(ang), sa = sin(ang);
    q = float2(ca * q.x + sa * q.y, -sa * q.x + ca * q.y);
    float2 d = abs(q) - hs; return length(max(d, 0.0)) + min(max(d.x, d.y), 0.0);
}

// the light at a point: the candle flame and the match flame, with a physical-ish falloff
float lightAt(float2 p, constant CandleU& U, float flick) {
    float2 fc = U.nodes[5].xy;
    float d = distance(p, fc);
    float a = flick * U.lit.x * (.95 / (1.0 + d * d / 4900.0) + .22 / (1.0 + d * d / 90000.0));
    a += U.lit.y * exp(-d / 260.0) * .9;
    float d2 = distance(p, U.light2.xy);
    a += U.light2.z * (.7 / (1.0 + d2 * d2 / 2500.0) + .12 / (1.0 + d2 * d2 / 40000.0));
    return a;
}

float3 backdrop(float2 p, constant CandleU& U, float flick, float lightA) {
    float2 size = U.view.xy; float t = U.view.z;
    int room = int(U.style.y + .5);
    float3 warm = U.tone.rgb;
    float v = p.y / size.y;
    // a dim plaster wall, cool by default, warmed by the flame
    float3 wall = mix(float3(.040, .045, .060), float3(.012, .012, .018), smoothstep(.0, .75, v));
    wall *= .85 + .3 * fbm(p * .006 + 3.0) + .08 * (vnoise(p * .8) - .5);
    float3 col = wall + warm * float3(1.0, .72, .45) * lightAt(p, U, flick) * .10 * (.75 + .5 * fbm(p * .02));
    if (room == 0) {
        // blue-hour window high on the left, completely out of focus
        float2 q = (p - float2(size.x * .12, size.y * .20)) / float2(size.x * .62, size.y * .20);
        float win = smoothstep(1.0, .55, max(abs(q.x), abs(q.y)));
        float2 pane = fract(q * float2(1.5, 1.8) + .5);
        float bars = smoothstep(.06, .0, abs(pane.x - .5) - .44) + smoothstep(.07, .0, abs(pane.y - .5) - .43);
        float3 sky = mix(float3(.10, .16, .34), float3(.26, .38, .64), smoothstep(-1.0, 1.0, -q.y));
        col += sky * win * (1.0 - bars * .75) * .75;
        col += float3(.10, .14, .26) * exp(-length(q) * .8) * .5;
    } else if (room == 1) {
        // distant warm lights and a couple of cool ones, as soft discs of different sizes
        for (int i = 0; i < 16; i++) {
            float fi = float(i);
            float2 c = float2(size.x * hash11(fi * 3.7), size.y * (.10 + .34 * hash11(fi * 9.1)));
            float r = 12.0 + 30.0 * hash11(fi * 5.3);
            float3 lc = hash11(fi * 1.9) > .8 ? float3(.5, .65, 1.0) : float3(1.0, .62, .26);
            col += lc * smoothstep(r, r * .5, distance(p, c)) * (.05 + .045 * hash11(fi * 2.2)) * (.85 + .15 * sin(t * .5 + fi));
        }
    }
    return col;
}

fragment float4 candleFrag(VOut in [[stage_in]], constant CandleU& U [[buffer(0)]]) {
    float2 size = U.view.xy; float t = U.view.z, flick = U.view.w;
    float2 p = in.uv * size;
    float cx = U.candle.x, baseY = U.candle.y, bw = U.candle.z, bh = U.candle.w;
    float topY = baseY - bh, hw = bw * .5;
    bool votive = U.style.x > .5;
    float lit = U.lit.x;
    float3 warm = U.tone.rgb;
    float2 fc = U.nodes[5].xy;
    float3 coolKey = float3(.52, .64, 1.0);               // the window / moonlight, from the left
    float unlit = 1.0 - clamp(lit + U.light2.z, 0.0, 1.0);

    // heat shimmer: the air above the flame bends whatever is behind it
    float2 pd = p;
    float above = smoothstep(U.nodes[0].y, U.nodes[13].y - 60.0, p.y) * smoothstep(U.nodes[13].y + 160.0, U.nodes[13].y, p.y);
    pd.x += sin(p.y * .22 - t * 9.0) * 2.2 * above * lit * exp(-pow((p.x - cx) / 38.0, 2.0));
    float tableY = baseY - 26.0;
    float3 col = backdrop(pd, U, flick, lightAt(pd, U, flick));

    // ---- the table: dark wood with visible grain, a window sheen, the flame's pool of light and mirrored candle ----
    if (p.y > tableY) {
        float depth = (p.y - tableY) / (size.y - tableY);
        float persp = 1.0 + depth * 2.2;
        float grain = fbm(float2(p.x * .014, (p.y - tableY) * .32 / persp)) * .55 + fbm(float2(p.x * .09, (p.y - tableY) * 1.7 / persp)) * .45;
        float3 wood = mix(float3(.055, .030, .018), float3(.24, .13, .068), grain) * (.8 + .4 * vnoise(float2(p.x * .01, (p.y - tableY) * 2.8)));
        float L = lightAt(p, U, flick);
        col = wood * (.32 + 2.6 * L) * (1.0 - .35 * depth);
        // sheen of the window on the polished top
        col += coolKey * .07 * exp(-pow((p.x - size.x * .22) / (size.x * .22), 2.0)) * (.4 + .6 * (1.0 - depth)) * (1.0 + 1.5 * unlit);
        // the flame and the candle mirrored in the wood
        float2 rp = float2(p.x, 2.0 * baseY - p.y + 4.0);
        col += warm * exp(-distance(rp, fc + float2(0, 10)) / 85.0) * .30 * flick * lit * (1.0 - depth * .5);
        float refl = smoothstep(hw + 5.0, hw - 3.0, abs(p.x - cx)) * smoothstep(bh * .8, 0.0, p.y - baseY);
        col += U.wax.rgb * (warm * lit * 1.1 + coolKey * .18 * unlit) * refl * (.12 + .5 * exp(-(p.y - baseY) / 70.0));
        // soft shadow of the candle falling away from the window (to the right), and a contact shadow underneath
        float sdir = (p.x - cx) / max(p.y - tableY, 1.0);
        float shadow = smoothstep(hw + 24.0, hw * .3, abs(p.x - cx - (p.y - baseY) * .9 - hw * .9)) * smoothstep(-6.0, 20.0, p.y - baseY) * smoothstep(bh * .5, 0.0, p.y - baseY) * (.2 + .5 * unlit);
        col *= 1.0 - .55 * clamp(shadow, 0.0, 1.0);
        col *= 1.0 - .75 * smoothstep(hw + 30.0, hw * .6, abs(p.x - cx)) * smoothstep(26.0, 0.0, abs(p.y - baseY - 4.0));
        // the matchbox on the table
        float2 bp = U.box.xy;
        float db = sdOBox(p, bp, U.box.z, float2(26.0, 14.0));
        if (db < 1.5) {
            float2 q = p - bp; float ca = cos(U.box.z), sa = sin(U.box.z);
            q = float2(ca * q.x + sa * q.y, -sa * q.x + ca * q.y);
            float3 card = mix(float3(.60, .13, .09), float3(.33, .06, .05), smoothstep(-14.0, 14.0, q.y));
            card *= .85 + .3 * vnoise(p * 1.3);
            float3 strip = float3(.12, .04, .03) * (.8 + .5 * vnoise(p * 2.5));
            float3 labelc = float3(.92, .82, .55);
            float3 bc = card;
            bc = mix(bc, strip, smoothstep(20.0, 17.0, abs(q.x)) * step(10.0, q.y));
            bc = mix(bc, labelc, smoothstep(10.0, 8.0, abs(q.x - 2.0)) * smoothstep(8.0, 5.0, abs(q.y + 2.0)) * .85);
            bc = mix(bc, float3(.5, .1, .06), smoothstep(5.0, 2.0, length(q - float2(2.0, -2.0))) * .8);
            float3 lc = warm * lightAt(p, U, flick) * .8 + coolKey * .35 * (.4 + .6 * unlit) + float3(.03);
            col = mix(col, bc * lc, smoothstep(1.5, 0.0, db));
        } else {
            col *= 1.0 - .35 * smoothstep(14.0, 0.0, db - 2.0) * step(0.0, p.y - bp.y);
        }
    }

    // ---- the holder: a brass dish (or a sleeve for the taper) ----
    {
        float dishW = hw + (votive ? 16.0 : 28.0);
        float2 dq = (p - float2(cx, baseY + 5.0)) / float2(dishW, 9.0);
        float dd = dot(dq, dq);
        if (dd < 1.0) {
            float rimr = smoothstep(.55, 1.0, sqrt(dd));
            float3 brass = mix(float3(.50, .32, .12), float3(.95, .70, .30), pow(max(1.0 - abs(dq.x + .35), 0.0), 3.0));
            float3 inner = mix(float3(.22, .14, .06), brass * .55, rimr);
            float Lh = lightAt(p, U, flick);
            float3 bc = mix(inner, brass, rimr) * (.20 + 1.9 * Lh) + coolKey * .10 * (.4 + unlit) * rimr * pow(max(1.0 - abs(dq.x + .5), 0.0), 2.0);
            bc += float3(1.0, .93, .78) * pow(rimr, 3.0) * smoothstep(.0, -1.0, dq.y) * .20 * (Lh + .4 * unlit);
            // wax that has pooled in the dish
            float puddle = smoothstep(.62 + U.style.w * .18, .5 + U.style.w * .18, sqrt(dd));
            bc = mix(bc, U.wax.rgb * (.15 + 1.2 * Lh) + coolKey * .05 * unlit, puddle * U.style.w);
            col = mix(col, bc, smoothstep(1.0, .94, sqrt(dd)));
        }
        if (U.style.z > .5 && p.y > baseY - 26.0 && p.y < baseY + 4.0 && abs(p.x - cx) < hw + 3.0) {      // the taper's brass cup
            float nx = (p.x - cx) / (hw + 3.0);
            float3 br = mix(float3(.40, .26, .10), float3(1.0, .76, .36), pow(max(1.0 - abs(nx + .35), 0.0), 3.0)) * (.25 + 1.8 * lightAt(p, U, flick) + .25 * unlit);
            col = br;
        }
    }

    // ---- the candle body ----
    float bodyMask = smoothstep(hw + 1.0, hw - 1.0, abs(p.x - cx)) * step(topY, p.y) * step(p.y, baseY + 2.0);
    if (votive) bodyMask *= smoothstep(hw + 6.0, hw + 3.0, abs(p.x - cx)) / max(smoothstep(hw + 1.0, hw - 1.0, abs(p.x - cx)), 1e-3) * 0.0 + smoothstep(hw + 1.0, hw - 1.0, abs(p.x - cx));
    if (bodyMask > 0.0) {
        float nx = clamp((p.x - cx) / hw, -1.0, 1.0);
        float nz = sqrt(max(1.0 - nx * nx, 0.0));
        float3 n = float3(nx, 0.0, nz);
        float h01 = clamp((p.y - topY) / bh, 0.0, 1.0);
        float3 wax = votive ? float3(.92, .55, .22) : U.wax.rgb;
        // key light from the window on the left, and the flame as a point light just above the candle
        float3 Lk = normalize(float3(-.85, -.18, .50));
        float key = max(dot(n, Lk), 0.0);
        float3 toF = float3(fc.x - p.x, fc.y - p.y, 34.0);
        float dF = length(toF);
        float flameDiff = max(dot(n, toF / dF), 0.0) * lit * flick * (2.2 / (1.0 + dF * dF / 5200.0));
        float amb = .035 + .02 * (1.0 - h01);
        float3 bounce = float3(.55, .34, .18) * smoothstep(.0, .9, nx) * (.12 + .10 * unlit);
        float3 diffuse = wax * (coolKey * pow(key, 1.4) * .85 * (.30 + .70 * unlit) + warm * flameDiff * .95 + amb * float3(.7, .8, 1.0) + bounce);
        // subsurface: the wax is translucent, so light lives under the skin: warm and deep near the flame, cool at the thin edges
        float thick = nz;
        float sss = exp(-(p.y - topY) / (votive ? 34.0 : 54.0)) * lit * (.65 + .35 * flick);
        float3 inner = warm * float3(1.0, .72, .45) * wax * (sss * (.9 + 1.2 * thick) + .07 * lit * exp(-(p.y - topY) / 130.0) * thick);
        float edgeT = pow(1.0 - nz, 2.2);
        float3 cool = float3(.22, .34, .62) * wax * edgeT * (.18 * unlit + .05);
        // a slightly glossy surface: a soft vertical streak from the window and a warm one near the flame
        float3 H1 = normalize(Lk + float3(0, 0, 1));
        float spec1 = pow(max(dot(n, H1), 0.0), 28.0) * (.30 * (.4 + unlit)) ;
        float spec2 = pow(max(dot(n, normalize(toF / dF + float3(0, 0, 1))), 0.0), 18.0) * lit * .5 * exp(-(p.y - topY) / 120.0);
        float3 c = diffuse + inner + cool + float3(.85, .90, 1.0) * spec1 + warm * spec2;
        // a rim of cool light along the left edge, a warm one on the right when lit
        c += coolKey * pow(1.0 - nz, 3.0) * smoothstep(.0, -.8, nx) * .35 * (.5 + unlit);
        c += warm * pow(1.0 - nz, 3.0) * smoothstep(.0, .8, nx) * .30 * lit;
        // the body of the wax: hand-poured streaks, slight waviness, a contact darkening at the base
        c *= 1.0 + .07 * (vnoise(float2(p.x * 1.2, p.y * .05 + 2.0)) - .5) + .05 * (fbm(p * .3) - .5);
        c *= .75 + .25 * smoothstep(1.0, .6, h01 * 1.0);
        c *= 1.0 - .22 * smoothstep(.9, 1.0, h01);
        if (votive) {
            float edge = smoothstep(.80, 1.0, abs(nx));
            c += float3(.9, .8, .6) * edge * .22 * (.4 + lit);
            c += float3(1) * (smoothstep(.06, .0, abs(nx + .62)) + .5 * smoothstep(.05, .0, abs(nx - .7))) * (.10 + .06 * unlit);
        }
        // ---- drips: tapered rivulets that end in beads, lit and shadowed like little wax cylinders ----
        for (int di = 0; di < 8; di++) {
            float4 dr = U.drips[di];
            if (dr.w < .01) continue;
            float xx = (nx - dr.x) * hw;
            float y0 = p.y - topY;
            float tn = clamp(y0 / max(dr.y, 1.0), 0.0, 1.0);
            float widthAt = mix(dr.z * 1.6, dr.z * .8, tn) * (1.0 + .18 * sin(y0 * .16 + dr.x * 9.0));
            float inR = step(0.0, y0) * step(y0, dr.y);
            float core = smoothstep(widthAt, widthAt * .55, abs(xx)) * inR;
            float beadR = dr.z * 1.55;
            float bulb = smoothstep(beadR, beadR * .78, length(float2(xx, y0 - dr.y)));
            float m = max(core, bulb) * dr.w;
            // cylinder shading across the rivulet, a highlight, and a shadow just underneath and to the right
            float wr = max(widthAt, beadR * step(.5, bulb));
            float sn = clamp(xx / max(wr, .5), -1.0, 1.0);
            float3 nn = normalize(float3(sn * .9 + nx * .5, 0.0, sqrt(max(1.0 - sn * sn, 0.0))));
            float3 dc = wax * (coolKey * max(dot(nn, Lk), 0.0) * .5 * (.4 + unlit) + warm * max(dot(nn, normalize(toF / dF)), 0.0) * lit * flick * (1.6 / (1.0 + dF * dF / 5200.0)) + .05);
            dc += warm * wax * sss * 1.1 + float3(1, .97, .9) * pow(max(dot(nn, H1), 0.0), 20.0) * .35;
            float shade = smoothstep(widthAt * 1.9, widthAt * .6, abs(xx - widthAt * .55)) * inR;
            c *= 1.0 - .22 * shade * (1.0 - m) * dr.w;
            c = mix(c, dc, m * .92);
        }
        col = mix(col, c, bodyMask);
    }

    // ---- the melted cup at the top: a raised rim and a pool of liquid wax ----
    {
        float2 pq = (p - float2(cx, topY)) / float2(hw * (votive ? 1.0 : .97), (votive ? hw * .24 : hw * .26));
        float r = length(pq);
        if (r < 1.0 && (votive || true)) {
            float3 wax = votive ? float3(.92, .55, .22) : U.wax.rgb;
            float rimBand = smoothstep(.70, .86, r);
            // the rim is solid wax, brighter on the far side, with a soft inner shadow
            float far = smoothstep(.8, -.8, pq.y);
            float3 rim = wax * (.16 + .55 * far * (coolKey.x + .25) * (.4 + unlit) + warm.x * lit * (.9 + .5 * far)) + warm * lit * wax * .5 + coolKey * .06 * unlit;
            // the pool: dark and glassy when cold, glowing and bright when the wax is liquid
            float3 poolCold = wax * .42 + coolKey * .10 * smoothstep(.2, -.6, pq.y);
            float3 poolHot = mix(wax * warm * float3(1.4, 1.1, .7), warm * float3(1.6, 1.2, .7), .55) * (1.0 + .3 * flick);
            float3 pool = mix(poolCold, poolHot, lit);
            float refl = pow(max(1.0 - length((pq - float2(-.1, -.1)) * float2(1.2, 2.3)), 0.0), 2.2);
            pool += mix(float3(.7, .8, 1.0) * .22, warm * 1.2 * flick, lit) * refl;
            float3 c = mix(pool, rim, rimBand);
            c *= 1.0 - .18 * smoothstep(.62, .78, r) * (1.0 - rimBand);
            col = mix(col, c, smoothstep(1.0, .92, r));
        }
    }

    // ---- the wick: a charred filament that curls over, with a glowing tip when lit or just snuffed ----
    {
        float lean = U.lit.w;
        float2 a = float2(cx, topY), b = U.nodes[0].xy + float2(0, 3.0);
        float2 mid = (a + b) * .5 + float2(lean * 3.0, 0);
        float tt0 = clamp(dot(p - a, b - a) / max(dot(b - a, b - a), 1e-4), 0.0, 1.0);
        float2 q = (1.0 - tt0) * (1.0 - tt0) * a + 2.0 * (1.0 - tt0) * tt0 * mid + tt0 * tt0 * b;
        float dw = length(p - q);
        float wickW = mix(2.1, 1.3, tt0);
        col = mix(col, float3(.025, .018, .016) * (.5 + 1.5 * lightAt(p, U, flick)), smoothstep(wickW, wickW * .4, dw));
        col += float3(1.0, .35, .08) * smoothstep(2.6, .0, distance(p, b)) * (1.6 * lit + 3.2 * U.lit.z);
        col += float3(1.0, .30, .06) * exp(-distance(p, b) / 8.0) * .5 * U.lit.z;
    }

    // ---- the flame: a blue base, a bright yellow core and an amber envelope ----
    float tt, rr;
    float sd = flameField(p, U, tt, rr);
    float u = clamp(-sd / rr, 0.0, 1.0);
    float env = (1.0 - smoothstep(-1.4, 2.2, sd)) * step(.002, lit);
    float stream = .88 + .24 * vnoise(float2(p.x * .55, p.y * .07 - t * 9.0));
    float3 outerC = warm * float3(1.0, .42, .09), midC = warm * float3(1.2, .86, .30), coreC = float3(1.55, 1.30, .85);
    float3 fcol = mix(outerC * 1.25, midC * 2.0, smoothstep(.10, .45, u));
    fcol = mix(fcol, coreC * 3.0, smoothstep(.55, .95, u));
    float blue = smoothstep(.30, .0, tt) * (1.0 - smoothstep(.0, .62, u));
    fcol = mix(fcol, float3(.22, .42, 1.0) * 1.8, blue * .85);
    float hollow = smoothstep(.20, .0, tt) * smoothstep(.55, .0, abs(p.x - U.nodes[0].x) / max(rr, 1.0));
    fcol *= 1.0 - .55 * hollow;
    fcol *= stream * (.9 + .25 * flick) * mix(1.0, .55, smoothstep(.72, 1.0, tt)) * (1.0 + 2.2 * U.lit.y);
    col = col * (1.0 - env * .86) + fcol * env;
    float halo = exp(-max(sd, 0.0) / 24.0) * .36 + exp(-max(sd, 0.0) / 95.0) * .14;
    col += warm * halo * flick * lit * (1.0 - env) + warm * U.lit.y * exp(-max(sd, 0.0) / 120.0) * 1.2;

    // ---- the match: a thin stick with a red head, lit or unlit ----
    {
        float2 head = U.match.xy; float ang = U.match.z;
        float2 dir = float2(cos(ang), sin(ang));
        float2 tail = head + dir * 46.0;
        float2 pa = p - head, ba = tail - head;
        float hh = clamp(dot(pa, ba) / dot(ba, ba), 0.0, 1.0);
        float dstick = length(pa - ba * hh);
        float3 wood = float3(.72, .54, .30) * (.55 + .8 * (1.0 - hh * .0) + .2 * vnoise(float2(hh * 40.0, p.y * .5))) ;
        float l2 = lightAt(p, U, flick);
        col = mix(col, wood * (.25 + 1.4 * l2 + .25 * unlit) , smoothstep(1.7, .6, dstick) * U.match.w * 0.0 + smoothstep(1.7, .6, dstick) * step(.5, U.match.x));
        float dhead = distance(p, head);
        float3 headc = mix(float3(.45, .08, .05), float3(.12, .03, .02), U.match.w);
        col = mix(col, headc * (.3 + 1.2 * l2 + .3 * unlit), smoothstep(3.6, 2.2, dhead) * step(.5, U.match.x));
        col += float3(1.0, .5, .15) * exp(-dhead / 7.0) * U.match.w * .6;
    }
    // vignette and a touch of film grain
    col *= .62 + .38 * smoothstep(1.2, .3, length((in.uv - float2(.5, .46)) * float2(1.3, 1.0)));
    col += (hash21(in.pos.xy + t) - .5) / 280.0;
    return float4(col, 1.0);
}
"""

@MainActor
final class CandleView: MetalSurfaceView, WorldView {
    private let core = MetalCore.shared
    private let lib: MTLLibrary
    private let pso: MTLRenderPipelineState
    private let bloom = BloomChain()
    private let options: WorldSettings
    private var batch: GlowBatch!

    private static let K = 14
    private var dx = [Float](repeating: 0, count: 14)
    private var vx = [Float](repeating: 0, count: 14)
    private var time: Float = 0
    private var size = CGSize.zero

    // pointer
    private var px: Float = 0, py: Float = 0, pvx: Float = 0, pvy: Float = 0
    private var inside = false, down = false
    private var lastEvent: TimeInterval = 0
    private var puff: Float = 0
    private var agitation: Float = 0
    private var crackleAccum: Float = 0

    // flame state
    private var lit: Float = 1, litTarget: Float = 1, flare: Float = 0, ember: Float = 0
    private var gutter: Float = 0
    // wax
    private struct Drip { var x: Float, len: Float, maxLen: Float, speed: Float, w: Float, alpha: Float, age: Float }
    private var drips: [Drip] = []
    private var dripTimer: Float = 2.5
    private var puddle: Float = 0.12
    // smoke and sparks
    private struct Smoke { var x: Float, y: Float, vx: Float, vy: Float, age: Float, life: Float, size: Float }
    private var smoke: [Smoke] = []
    private var smokeEmit: Float = 0
    private struct Spark { var x: Float, y: Float, vx: Float, vy: Float, age: Float, life: Float }
    private var sparks: [Spark] = []
    // match
    private enum MatchMode { case rest, held }
    private var matchMode: MatchMode = .rest
    private var matchHead = SIMD2<Float>(0, 0)
    private var matchAngle: Float = 0.5
    private var matchFlame: Float = 0       // 0 unlit ... 1 burning
    private var matchBurn: Float = 0
    private var restHead = SIMD2<Float>(0, 0)
    private var strikeCool: Float = 0
    private var gotLit = false

    // options
    private var candle = "pillar", flameTone = "amber", room = "window", draft = "gentle", waxTone = "ivory", dripsOn = true
    private var volume: Float = 1

    required init(settings: WorldSettings) {
        options = settings
        lib = core.library("candle2", source: candleSrc)
        pso = core.pipeline(lib, vertex: "fsVertex", fragment: "candleFrag", format: .rgba16Float)
        super.init(frame: .zero)
        batch = GlowBatch(capacity: 700, library: lib)
        reloadOptions()
    }
    required init?(coder: NSCoder) { fatalError() }

    @discardableResult
    func reloadOptions() -> Bool {
        let o = options
        candle = o.string("candle", "pillar"); flameTone = o.string("flame", "amber")
        room = o.string("room", "window"); draft = o.string("draft", "gentle")
        waxTone = o.string("wax", "ivory"); dripsOn = o.string("drips", "on") == "on"
        volume = Float(o.double("volume", 1))
        Synth.shared.worldGain = volume
        return false
    }
    override func sizeChanged(_ s: CGSize) {
        size = s
        bloom.resize(pixelWidth: Int(s.width * pixelScale), height: Int(s.height * pixelScale))
        matchHead = matchRest
    }
    func appear() { reloadOptions(); startRendering() }
    func disappear() { stopRendering(); Synth.shared.silenceBeds(); inside = false; down = false; matchMode = .rest }

    private var geometry: (cx: Float, baseY: Float, bw: Float, bh: Float, flameH: Float, rMax: Float, votive: Bool, holder: Float) {
        let cx = Float(size.width) / 2, H = Float(size.height)
        switch candle {
        case "taper": return (cx, H * 0.80, 34, H * 0.34, 112, 17, false, 1)
        case "votive": return (cx, H * 0.80, 124, 100, 104, 22, true, 0)
        default: return (cx, H * 0.80, 86, H * 0.25, 116, 20, false, 0)
        }
    }
    private var wickTip: SIMD2<Float> { let g = geometry; return SIMD2(g.cx, g.baseY - g.bh - 6) }
    private var matchRest: SIMD2<Float> { let g = geometry; return SIMD2(g.cx - 96, g.baseY + 70) }
    private var boxPos: SIMD2<Float> { let g = geometry; return SIMD2(g.cx + 100, g.baseY + 66) }

    // MARK: Pointer

    func pointer(_ e: PointerEvent) {
        let p = SIMD2<Float>(Float(e.location.x), Float(e.location.y))
        lastEvent = e.timestamp
        switch e.phase {
        case .exited: inside = false; down = false; pvx = 0; pvy = 0
            if matchMode == .held { dropMatch() }
        case .down:
            inside = true; down = true; px = p.x; py = p.y
            // pick up the match
            if distanceToMatch(p) < 22 && matchMode == .rest || (matchMode == .rest && simd_length(p - matchHead) < 30) { matchMode = .held; return }
            // touch the wick or the flame: relight or snuff
            let wt = wickTip
            if lit < 0.5 && litTarget < 0.5 && simd_length(p - wt) < 46 { light() }
            else if litTarget > 0.5 && simd_length(p - SIMD2(wt.x, wt.y - 30)) < 56 { snuff() }
            else { puff = 0.6 }
        case .up:
            down = false
            if matchMode == .held { dropMatch() }
        default:
            inside = true; px = p.x; py = p.y
            pvx = Float(e.velocity.dx); pvy = Float(e.velocity.dy)
            // a fast swipe through the flame blows it out
            if litTarget > 0.5, matchMode != .held, hypotf(pvx, pvy) > 1700, simd_length(p - SIMD2(wickTip.x, wickTip.y - 40)) < 70 { snuff() }
        }
    }

    private func distanceToMatch(_ p: SIMD2<Float>) -> Float {
        let h = matchHead, d = SIMD2<Float>(cosf(matchAngle), sinf(matchAngle)), t = h + d * 46
        let pa = p - h, ba = t - h
        let k = max(0, min(1, simd_dot(pa, ba) / simd_dot(ba, ba)))
        return simd_length(pa - ba * k)
    }

    private func dropMatch() {
        matchMode = .rest
        if matchFlame > 0.05 { matchBurn = min(matchBurn, 2.2) }
    }

    private func light() {
        guard litTarget < 0.5 else { return }
        litTarget = 1; flare = 1; ember = 0; gotLit = true
        let s = Synth.shared
        for k in 0..<6 { let d = Double(k) * 0.03; DispatchQueue.main.asyncAfter(deadline: .now() + d) { s.grain(freq: 1500 + Float(k) * 700, q: 2.0, gain: 0.035, dur: 0.07, send: 0.2, pan: 0, click: 0.4) } }
        s.grain(freq: 650, q: 0.5, gain: 0.09, dur: 0.45, send: 0.5, pan: 0, click: 0)
        Haptics.shared.play(.levelChange)
    }

    private func snuff() {
        guard litTarget > 0.5 else { return }
        litTarget = 0; ember = 1; puff = 1; smokeEmit = 5.0
        let s = Synth.shared
        s.grain(freq: 1700, q: 0.6, gain: 0.07, dur: 0.45, send: 0.5, pan: 0, click: 0)
        s.grain(freq: 380, q: 0.5, gain: 0.05, dur: 0.4, send: 0.4, pan: 0, click: 0)
        for k in 0..<10 { let d = 0.12 + Double(k) * 0.09; DispatchQueue.main.asyncAfter(deadline: .now() + d) { s.grain(freq: Float.random(in: 2500...6500), q: 1.8, gain: 0.02, dur: 0.01, send: 0.2, pan: 0, click: 1.0) } }   // a wick sizzle
        Haptics.shared.play(.levelChange)
    }

    func demo() {
        let w = bounds.width, h = bounds.height
        runGesture(duration: 1.1, down: false, path: { t in CGPoint(x: w * (0.1 + 0.8 * t), y: h * (0.50 + 0.03 * sin(t * 8))) }, handler: { [weak self] e in self?.pointer(e) })
    }

    private func tone() -> SIMD3<Float> {
        switch flameTone { case "gold": return SIMD3(1.0, 0.78, 0.30); case "rose": return SIMD3(1.0, 0.55, 0.50); default: return SIMD3(1.0, 0.62, 0.24) }
    }
    private func waxColour() -> SIMD3<Float> {
        func lin(_ r: Float, _ g: Float, _ b: Float) -> SIMD3<Float> { SIMD3(powf(r, 2.2), powf(g, 2.2), powf(b, 2.2)) }
        switch waxTone { case "honey": return lin(0.96, 0.72, 0.36); case "rose": return lin(0.95, 0.62, 0.64); case "black": return lin(0.20, 0.17, 0.19); default: return lin(0.98, 0.93, 0.80) }
    }

    // MARK: Frame

    override func render(dt: Double, drawable: CAMetalDrawable) {
        guard bloom.scene != nil, size.width > 10, let cb = core.queue.makeCommandBuffer() else { return }
        let fdt = min(Float(dt), 0.033)
        time += fdt
        if inside, CACurrentMediaTime() - lastEvent > 0.05 { let k = expf(-fdt * 14); pvx *= k; pvy *= k }
        let g = geometry
        let topY = g.baseY - g.bh
        let base = SIMD2<Float>(g.cx, topY - 6)
        let amb: Float = ["still": 0.15, "gentle": 0.55, "drafty": 1.25][draft] ?? 0.55
        let calm: Float = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0.4 : 1
        puff = max(0, puff - fdt * 3)
        let s = Synth.shared

        // ---- the match ----
        if matchMode == .rest {
            matchHead += (matchRest - matchHead) * min(1, fdt * 6)
            matchAngle += (0.5 - matchAngle) * min(1, fdt * 6)
        } else {
            let target = SIMD2<Float>(px, py)
            matchHead += (target - matchHead) * min(1, fdt * 22)
            let sp = hypotf(pvx, pvy)
            if sp > 40 { let want = atan2f(-pvy, -pvx); var d = want - matchAngle; while d > .pi { d -= 2 * .pi }; while d < -.pi { d += 2 * .pi }; matchAngle += d * min(1, fdt * 7) }
            // dragging the head across the striker strip lights the match
            strikeCool -= fdt
            let bx = boxPos
            let local = matchHead - bx
            if matchFlame < 0.05, strikeCool <= 0, sp > 320, abs(local.x) < 24, local.y > 2, local.y < 14 {
                matchFlame = 1; matchBurn = 9; strikeCool = 1
                for _ in 0..<26 { let a = Float.random(in: -0.9 ... 0.9) - 0.5; sparks.append(Spark(x: matchHead.x, y: matchHead.y, vx: cosf(a) * Float.random(in: 60...260) * (pvx < 0 ? -1 : 1), vy: sinf(a) * Float.random(in: 60...220) - 40, age: 0, life: Float.random(in: 0.35...0.8))) }
                s.grain(freq: 3600, q: 0.8, gain: 0.07, dur: 0.18, send: 0.2, pan: 0.3, click: 0.6)
                s.grain(freq: 6500, q: 1.2, gain: 0.04, dur: 0.12, send: 0.2, pan: 0.3, click: 1.0)
                s.grain(freq: 520, q: 0.5, gain: 0.08, dur: 0.35, send: 0.4, pan: 0, click: 0)
                Haptics.shared.play(.levelChange)
            }
            // a burning match brought to the wick lights the candle
            if matchFlame > 0.5, litTarget < 0.5, simd_length(matchHead - wickTip) < 34 { light() }
        }
        if matchFlame > 0 { matchBurn -= fdt; if matchBurn <= 0 { matchFlame = max(0, matchFlame - fdt * 2.5) } }
        // a burning match lights the table around it; a snuffed one gives a thread of smoke
        let mlight: Float = matchFlame * (0.75 + 0.25 * sinf(time * 17))

        // ---- flame chain: damped springs pushed by flicker and by the cursor's air ----
        var wind: Float = 0
        for i in 1..<Self.K {
            let t = Float(i) / Float(Self.K - 1)
            let stiff = 110 * powf(1 - t, 1.5) + 7
            let damp = 2 * sqrtf(stiff) * 0.55
            var f = amb * calm * (sinf(time * (6.5 + 8 * t) + Float(i) * 1.7) * 0.5 + (SandField.vnoise(time * 3.0, Float(i) * 0.7) - 0.5) * 1.6) * 90 * powf(t, 1.1)
            let ny = base.y - t * g.flameH
            let ddx = g.cx + dx[i] - px, ddy = ny - py
            let infl = inside && matchMode != .held ? expf(-(ddx * ddx + ddy * ddy) / (2 * 75 * 75)) : 0
            let sp = hypotf(pvx, pvy)
            f += (pvx * 0.9 + (ddx / (abs(ddx) + 20)) * sp * 0.4) * infl * (0.5 + t) * 3.2
            if puff > 0, inside { f += (ddx / (abs(ddx) + 12)) * puff * 900 * infl }
            wind += abs(pvx) * infl
            let coupling = 34 * (dx[i - 1] - dx[i]) + (i < Self.K - 1 ? 34 * (dx[i + 1] - dx[i]) : 0)
            let a = -stiff * dx[i] - damp * vx[i] + f + coupling
            vx[i] += a * fdt; dx[i] = max(-70, min(70, dx[i] + vx[i] * fdt))
        }
        dx[0] = 0
        agitation += (min(1, wind / 1500) - agitation) * min(1, fdt * 6)
        // strong air makes the flame gutter: it shrinks and recovers
        gutter += (min(1, wind / 1100) - gutter) * min(1, fdt * (wind / 1100 > gutter ? 10 : 2.2))
        let flick = (0.88 + 0.12 * sinf(time * 11 + SandField.vnoise(time * 4, 3) * 6) + (SandField.vnoise(time * 7, 11) - 0.5) * 0.12 * amb) * (1 - 0.35 * gutter)

        // ---- lit state, flare, ember, wax and smoke ----
        lit += (litTarget - lit) * min(1, fdt * (litTarget > lit ? 3.5 : 14))
        if litTarget > 0.5 && lit > 0.99 { lit = 1 }
        flare = max(0, flare - fdt * 1.9)
        ember = litTarget < 0.5 ? max(0, ember - fdt * 0.35) : 0
        let wickLean = 1 + 2 * (1 - lit)
        dripTimer -= fdt * (draft == "drafty" ? 2 : 1) * (lit > 0.5 ? 1 : 0)
        if dripsOn, dripTimer <= 0, lit > 0.5 {
            dripTimer = Float.random(in: 5...11)
            if drips.count >= 8 { drips.removeFirst() }
            drips.append(Drip(x: Float.random(in: -0.8...0.8), len: 3, maxLen: g.bh * Float.random(in: 0.18...0.62), speed: Float.random(in: 9...18), w: Float.random(in: 1.6...3.6), alpha: 0, age: 0))
        }
        for i in drips.indices {
            drips[i].age += fdt
            drips[i].alpha = min(1, drips[i].alpha + fdt * 1.5)
            if drips[i].len < drips[i].maxLen { drips[i].len += drips[i].speed * fdt; drips[i].speed *= expf(-fdt * 0.1); if drips[i].len >= drips[i].maxLen - 0.2 { puddle = min(1, puddle + 0.05) } }
        }
        if !dripsOn { drips.removeAll() }
        // snuffed: a long ribbon of smoke that curls, lights from the side and gets pushed by the cursor's air
        if smokeEmit > 0 {
            smokeEmit -= fdt
            if Float.random(in: 0...1) < fdt * 34 { smoke.append(Smoke(x: base.x + Float.random(in: -1.2...1.2), y: base.y + 1, vx: Float.random(in: -3...3), vy: -Float.random(in: 24...40), age: 0, life: Float.random(in: 6...9), size: Float.random(in: 2.2...3.6))) }
        }
        if matchFlame < 0.05 && matchBurn > -3 && matchBurn < 0 && Float.random(in: 0...1) < fdt * 8 && matchFlame == 0 { smoke.append(Smoke(x: matchHead.x, y: matchHead.y - 4, vx: 0, vy: -26, age: 0, life: 3.5, size: 1.6)) }
        for i in smoke.indices.reversed() {
            smoke[i].age += fdt
            if smoke[i].age > smoke[i].life { smoke.remove(at: i); continue }
            let n = SandField.vnoise(smoke[i].y * 0.016 + time * 0.25, smoke[i].x * 0.02 + 4) - 0.5
            let n2 = SandField.vnoise(smoke[i].y * 0.05 - time * 0.5, smoke[i].x * 0.04) - 0.5
            let grow = min(1, smoke[i].age / 2.5)
            var ax = (n * 170 + n2 * 90) * grow - smoke[i].vx * 0.9
            if inside, matchMode != .held {
                let ddx = smoke[i].x - px, ddy = smoke[i].y - py
                let inf = expf(-(ddx * ddx + ddy * ddy) / (2 * 80 * 80))
                ax += pvx * 3.5 * inf
                smoke[i].vy += pvy * 0.04 * inf
            }
            smoke[i].vx += ax * fdt
            smoke[i].x += smoke[i].vx * fdt; smoke[i].y += smoke[i].vy * fdt
            smoke[i].vy += (-22 - smoke[i].vy) * min(1, fdt * 0.35)
        }
        for i in sparks.indices.reversed() {
            sparks[i].age += fdt
            if sparks[i].age > sparks[i].life { sparks.remove(at: i); continue }
            sparks[i].vy += 360 * fdt; sparks[i].x += sparks[i].vx * fdt; sparks[i].y += sparks[i].vy * fdt
            sparks[i].vx *= expf(-fdt * 1.6)
        }

        // ---- sound: a gentle flame hiss when lit, a quiet room otherwise ----
        s.bed(0, gain: (0.010 + 0.028 * agitation + 0.004 * flick) * lit, cutoff: 1500 + 1400 * agitation, q: 0.4, type: 0, send: 0.14)
        s.bed(1, gain: (0.018 + 0.014 * agitation) * lit + 0.004 * (1 - lit), cutoff: 190 + 60 * sinf(time * 1.7), q: 0.5, type: 1, send: 0.1)
        crackleAccum += fdt * (0.4 + 4 * agitation + 0.4 * amb) * (lit > 0.5 ? 1 : 0)
        if crackleAccum > 1 {
            crackleAccum = 0
            s.grain(freq: Float.random(in: 1800...6500), q: Float.random(in: 0.8...2.5), gain: Float.random(in: 0.02...0.06) * (0.6 + agitation), dur: Float.random(in: 0.004...0.02), send: 0.2, pan: Float.random(in: -0.3...0.3), click: 1.0)
            if agitation > 0.45 { Haptics.shared.play(.generic) }
        }
        if agitation > 0.55 && Float.random(in: 0...1) < fdt * 2 && lit > 0.5 { s.grain(freq: 380, q: 0.5, gain: 0.04, dur: 0.25, send: 0.3, pan: 0, click: 0) }

        // ---- nodes for the shader ----
        var nodes = [SIMD4<Float>](repeating: .zero, count: 14)
        let hs = (1 - min(0.3, wind * 0.00015)) * (1 - 0.25 * gutter)
        for i in 0..<Self.K {
            let t = Float(i) / Float(Self.K - 1)
            let prof = powf(max(t, 0.0001), 0.4) * powf(1 - t, 0.85) * 2.18
            let fl = 1 + 0.10 * sinf(time * 9 + Float(i) * 0.9) * amb * calm + 0.06 * (flick - 1) * 8
            nodes[i] = SIMD4(g.cx + dx[i], base.y - t * g.flameH * hs, max(0.4, g.rMax * prof * fl * (1 + 0.15 * puff) * max(lit, 0.001) * (1 + 0.5 * flare) * (1 - 0.3 * gutter)), t)
        }
        var u = [SIMD4<Float>](repeating: .zero, count: 4 + 14 + 3 + 8 + 3)
        u[0] = SIMD4(Float(size.width), Float(size.height), time, flick)
        u[1] = SIMD4(g.cx, g.baseY, g.bw, g.bh)
        u[2] = SIMD4(g.votive ? 1 : 0, ["window": 0, "bokeh": 1, "dark": 2][room] ?? 0, g.holder, puddle)
        u[3] = SIMD4(tone(), 1)
        for i in 0..<14 { u[4 + i] = nodes[i] }
        u[18] = SIMD4(waxColour(), 1)
        u[19] = SIMD4(lit, flare, ember, wickLean)
        for (i, d) in drips.prefix(8).enumerated() { u[20 + i] = SIMD4(d.x, d.len, d.w, d.alpha) }
        let bp = boxPos
        u[28] = SIMD4(matchHead.x, matchHead.y, matchAngle, matchFlame)
        u[29] = SIMD4(bp.x, bp.y, -0.12, 0)
        u[30] = SIMD4(matchHead.x, matchHead.y - 6, mlight * 0.9, 0)

        // glow instances: smoke ribbon, sparks, match flame, flare
        batch.reset()
        for sp in smoke {
            let a = sp.age / sp.life
            let side = max(0, min(1, (sp.x - (g.cx - 120)) / 240))     // catches the window light a little on one side
            batch.add(GlowInst(pos: SIMD2(sp.x, sp.y), radius: sp.size + sp.age * 4.2, intensity: 0.055 * powf(max(0, 1 - a), 1.3) * min(1, sp.age * 3), color: SIMD4(0.55 + 0.1 * side, 0.60, 0.74 - 0.1 * side, 1), param: SIMD4(0, 1.4, 0, 0)))
        }
        for sp in sparks {
            let a = sp.age / sp.life
            batch.add(GlowInst(pos: SIMD2(sp.x, sp.y), radius: 3.5, intensity: 2.4 * (1 - a), color: SIMD4(1.0, 0.75, 0.35, 1), param: SIMD4(1, 0.4, 0, 0)))
        }
        if matchFlame > 0.02 {
            let tipPos = matchHead + SIMD2(0, -7 * matchFlame)
            batch.add(GlowInst(pos: tipPos, radius: 22, intensity: 0.8 * mlight, color: SIMD4(1.0, 0.65, 0.25, 1), param: SIMD4(0, 2.0, 0, 0)))
            batch.add(GlowInst(pos: tipPos + SIMD2(0, -4), radius: 5.2, intensity: 3.0 * mlight, color: SIMD4(1.0, 0.85, 0.5, 1), param: SIMD4(1, 0.5, 0, 0)))
            batch.add(GlowInst(pos: tipPos + SIMD2(0, -10), radius: 3.4, intensity: 2.0 * mlight, color: SIMD4(1.0, 0.65, 0.25, 1), param: SIMD4(1, 0.5, 0, 0)))
        }
        if flare > 0.02 {
            batch.add(GlowInst(pos: SIMD2(base.x, base.y - 18), radius: 60 + 70 * (1 - flare), intensity: flare * 1.6, color: SIMD4(1.0, 0.75, 0.4, 1), param: SIMD4(0, 2.0, 0, 0)))
        }
        let enc = cb.makeRenderCommandEncoder(descriptor: bloom.scenePass())!
        enc.setRenderPipelineState(pso)
        enc.setFragmentBytes(&u, length: MemoryLayout<SIMD4<Float>>.stride * u.count, index: 0)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        batch.encode(enc, view: SIMD2(Float(size.width), Float(size.height)))
        enc.endEncoding()
        bloom.strength = SIMD4(0.26, 0.5, 0.95, 0.5)
        bloom.composite(cb, to: drawable, time: time)
        finish(cb, drawable)
    }
}
