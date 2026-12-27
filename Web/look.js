// What Monsters looks like: its own Metal shaders (Shaders.swift), translated. BBCGameKit/Web/page/render.js has the rest.
export const bloom = { threshold: 1.20, knee: 0.35, gain: 0.68 };

export const backdrop = `void main() {
  vec2 w = vec2(cam.x + (uv.x - 0.5) * cam.z, cam.y + (0.5 - uv.y) * cam.w), arena = level.xy;
  float t = params.x;
  colour = vec4(0.0, 0.0, 0.0, 1.0);
  if (max(max(-w.x, w.x - arena.x), max(-w.y, w.y - arena.y)) > 0.0) return;      // black outside the field
  vec3 col = vec3(0.0);                                                           // and behind the BBC Micro picture

  if (params.y <= 0.5) {
    // Deep space, with a nebula.
    col = mix(skyBottom.rgb, skyTop.rgb, pow(clamp(w.y / arena.y, 0.0, 1.0), 0.78));
    col += planet.rgb * pow(fbm(w * 0.0045 + vec2(t * 0.01, -t * 0.005) + params.w), 1.6) * 0.24;

    // Stars.
    vec2 cell = floor(w / 17.0);
    float h = hash21(cell + 13.7);
    if (h < 0.024) {
      vec2 at = vec2(hash21(cell + 2.1), hash21(cell + 6.9)) * 0.7 + 0.15;
      float tw = 0.55 + 0.45 * sin(t * (2.2 + h * 22.0) + h * 35.0);
      col += vec3(0.85, 0.94, 1.0) * mstep(0.11, 0.0, length(fract(w / 17.0) - at)) * tw * 0.85;
    }

    // The ringed planet.
    vec2 dp = w - vec2(arena.x * 0.73, 560.0);
    float pr = 116.0, pd = length(dp), ca = cos(-0.34), sa = sin(-0.34);
    vec2 rp = vec2(dp.x * ca - dp.y * sa, dp.x * sa + dp.y * ca);
    float ring = length(vec2(rp.x, rp.y * 3.4));
    if (ring > pr * 1.24 && ring < pr * 2.18 && (rp.y < 0.0 || pd > pr)) {
      float band = sin((ring - pr * 1.24) * 0.25) * 0.5 + 0.5;
      float mask = smoothstep(pr * 1.24, pr * 1.32, ring) * mstep(pr * 2.18, pr * 2.02, ring);
      float shadow = smoothstep(-0.2, 0.5, dot(normalize(dp), vec2(-0.6, 0.7)));
      col = mix(col, planet.rgb * (0.35 + 0.45 * band) * (0.35 + 0.65 * shadow), mask * 0.52);
    }
    if (pd < pr) {
      vec3 n = vec3(dp / pr, sqrt(max(0.0, 1.0 - dot(dp / pr, dp / pr))));
      float sun = clamp(dot(n, normalize(vec3(-0.65, 0.55, 0.52))), 0.0, 1.0);
      vec3 globe = planet.rgb * (0.45 + 0.55 * fbm(vec2(rp.y * 0.045, rp.x * 0.008))) * (0.08 + 0.92 * pow(sun, 0.75));
      globe += edge.rgb * pow(max(0.0, 1.0 - n.z), 2.2) * sun * 0.45;
      col = mix(col, globe, mstep(pr, pr - 2.0, pd));
    }

    // The station's uprights.
    float sx = abs(fract(w.x / 144.0 + 0.5) - 0.5) * 144.0;
    if (sx < 11.0) {
      col = mix(col, rockA.rgb * 0.7, mstep(11.0, 7.0, sx) * 0.58);
      col += rockB.rgb * (mstep(11.0, 8.5, sx) - mstep(7.5, 5.5, sx)) * 0.16;
    }

    // Light from overhead.
    for (int b = 0; b < 2; b++) {
      float down = 768.0 - w.y, across = w.x - arena.x * (b == 0 ? 0.26 : 0.71) + down * 0.18;
      col += edge.rgb * mstep(55.0 + down * 0.08, 0.0, abs(across)) * mstep(700.0, 60.0, down) * 0.10;
    }

    // The reactor's glow, below the bottom floor.
    col += rockC.rgb * exp(-max(0.0, w.y) / 115.0) * (0.85 + 0.15 * sin(t * 4.5 + w.x * 0.03)) * 0.34;

    // Drifting sparks.
    vec2 sp = vec2(w.x + sin(t * 0.6 + w.y * 0.02) * 12.0, w.y - t * 14.0) / 28.0;
    cell = floor(sp);
    h = hash21(cell + 29.3);
    if (h < 0.015) {
      vec2 at = vec2(hash21(cell + 3.0), hash21(cell + 8.0)) * 0.8 + 0.1;
      float tw = 0.4 + 0.6 * sin(t * (2.5 + h * 12.0) + h * 20.0);
      col += rockC.rgb * mstep(0.10, 0.0, length(fract(sp) - at)) * tw * 1.25;
    }

    // Light from the miner's lamp, holes, trapped monsters and explosions.
    vec3 lit = vec3(0.0);
    for (int i = 0; i < 6; i++) {
      vec4 lp = lightPos(i);
      if (lp.w <= 0.0) continue;
      float dist = length(lp.xy - w);
      if (dist > lp.z) continue;
      float att = 1.0 - dist / lp.z;
      lit += lightCol(i).rgb * lp.w * att * att;
    }
    col += col * lit * 2.0 + lit * 0.05;
  }

  // In both pictures, a red pulse at the sides when the oxygen is low.
  colour.rgb = col + vec3(0.85, 0.06, 0.08) * mstep(180.0, 0.0, min(w.x, arena.x - w.x)) * level.w * (0.5 + 0.5 * sin(t * 10.0)) * 0.22;
}`;

export const composite = `void main() {
  if (int(a.x + 0.5) == 2) {          // BBC Micro: tone mapping, and nothing else
    colour = vec4(aces((drawn(scene, uv).rgb + flash.rgb) * 1.05) * a.w, 1.0);
    return;
  }
  vec2 dir = uv - 0.5;
  float ca = 0.0005 * dot(dir, dir) * 4.0;
  vec3 col = vec3(drawn(scene, uv - dir * ca).r, drawn(scene, uv).g, drawn(scene, uv + dir * ca).b);
  col += drawn(bloom, uv).rgb * a.y + flash.rgb;
  col = aces(col * 1.05);
  col *= 1.0 - dot(dir, dir) * 0.55;
  col += (hash21(gl_FragCoord.xy + fract(a.z) * 91.0) - 0.5) * 0.016;
  colour = vec4(col * a.w, 1.0);
}`;
