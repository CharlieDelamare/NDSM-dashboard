// The music visualizer: a full-screen page for the projector (/visualizer.html).
//
// The sound comes from Music Assistant, which plays the music: through our server it sends the waveform of
// what's playing, each piece stamped with the moment it's heard, plus the beats it found in the song. So the
// picture follows the speakers, with no microphone. The colours come from the album art.
//
//   /visualizer.html?demo          a built-in tune instead (click for sound)
//   /visualizer.html?scene=halo    stay on one scene: silk, halo, drift or horizon
//   ?stats                         frame rate and sync details
(() => {
  const $ = (id) => document.getElementById(id);
  const q = new URLSearchParams(location.search);
  const DEMO = Boolean(window.VIZ_DEMO) || q.has('demo');
  const SCENES = ['silk', 'halo', 'drift', 'horizon'];
  const clamp = (v, a, b) => Math.min(b, Math.max(a, v));
  // The picture moves like water: every sound swells and settles instead of jumping. That smoothing takes a
  // moment, so we listen slightly ahead (the sound arrives early anyway) and the swell crests on the beat.
  const LEAD = 0.15; // seconds
  const nowUs = () => performance.now() * 1000;

  // ---------------------------------------------------------------- state from the server
  const live = { player: null, playing: DEMO, title: null, artist: '', art: null, scene: 'auto', delayMs: 0 };

  // ---------------------------------------------------------------- sound: Music Assistant's stream
  // Binary messages: type (1 byte), time it's heard in the server's clock (8 bytes, microseconds), data.
  // 22 = waveform (1024 samples, 128 is silence), 17 = beat (bit 0: first beat of the bar).
  class Relay {
    constructor() { this.frames = []; this.beats = []; this.clock = []; this.ws = null; this.lastFrameAt = 0; this.error = ''; }
    open(player) {
      this.close();
      this.player = player;
      const ws = this.ws = new WebSocket(`${location.protocol === 'https:' ? 'wss' : 'ws'}://${location.host}/api/visualizer/stream?player=${encodeURIComponent(player)}`);
      ws.binaryType = 'arraybuffer';
      ws.onmessage = (e) => { if (this.ws === ws) this.message(e.data); };
      ws.onclose = () => {
        if (this.ws !== ws) return;
        this.stopTimers(); this.frames = []; this.beats = []; this.clock = []; this.ws = null;
        this.retry = setTimeout(() => this.open(this.player), 3000);
      };
    }
    close() { clearTimeout(this.retry); this.stopTimers(); const ws = this.ws; this.ws = null; if (ws) ws.close(); this.frames = []; this.beats = []; this.clock = []; }
    stopTimers() { clearInterval(this.timer); }
    ask() { if (this.ws && this.ws.readyState === 1) this.ws.send(JSON.stringify({ type: 'client/time', payload: { client_transmitted: Math.round(nowUs()) } })); }
    // how far the server's clock is ahead of ours: the sample with the shortest round trip knows best
    get offset() { return this.clock.length ? this.clock.reduce((a, b) => (b.trip < a.trip ? b : a)).offset : null; }
    message(data) {
      if (typeof data === 'string') {
        let m; try { m = JSON.parse(data); } catch { return; }
        if (m.type === 'auth_ok') {
          this.error = '';
          let n = 0;
          const tick = () => { this.ask(); if (++n === 10) { clearInterval(this.timer); this.timer = setInterval(() => this.ask(), 5000); } };
          tick(); this.timer = setInterval(tick, 200);
        } else if (m.type === 'server/time' && m.payload) {
          const t4 = nowUs(), { client_transmitted: t1, server_received: t2, server_transmitted: t3 } = m.payload;
          if (![t1, t2, t3].every(Number.isFinite)) return;
          this.clock.push({ offset: (t2 - t1 + t3 - t4) / 2, trip: t4 - t1 - (t3 - t2) });
          if (this.clock.length > 40) this.clock.shift();
        } else if (m.type === 'stream/clear' || m.type === 'stream/end') { this.frames = []; this.beats = []; }
        else if (m.type === 'color' && m.payload) relayColours(m.payload);
        else if (m.type === 'error') this.error = String(m.message || 'error');
        return;
      }
      if (data.byteLength < 10) return;
      const v = new DataView(data), type = v.getUint8(0), t = Number(v.getBigInt64(1));
      if (type === 22) {
        const f = { t, wave: new Uint8Array(data, 9) }, list = this.frames;
        // nearly always in order; a seek can send older ones
        let i = list.length; while (i && list[i - 1].t > t) i--;
        list.splice(i, 0, f);
        if (list.length > 4096) list.shift();
        this.lastFrameAt = performance.now();
      } else if (type === 17) { this.beats.push({ t, down: Boolean(v.getUint8(9) & 1) }); if (this.beats.length > 2000) this.beats.shift(); }
    }
    // what's heard right now: { wave, beat, down }
    read() {
      if (this.offset === null) return null;
      const t = nowUs() + this.offset - live.delayMs * 1000 + LEAD * 1e6;
      let n = 0; while (n + 1 < this.frames.length && this.frames[n + 1].t <= t) n++;
      if (n) this.frames.splice(0, n);
      let beat = false, down = false;
      this.beats = this.beats.filter((b) => { if (b.t > t) return true; if (t - b.t < 200e3) { beat = true; down = down || b.down; } return false; });
      const f = this.frames[0];
      this.ahead = f && this.frames.length > 1 ? (this.frames[this.frames.length - 1].t - t) / 1e6 : 0;
      return { wave: f && f.t <= t && t - f.t < 400e3 ? f.wave : null, beat, down };
    }
  }

  // ---------------------------------------------------------------- sound: the built-in tune
  class Demo {
    constructor() {
      const sr = this.sr = 44100, bpm = 112, beat = 60 / bpm; this.beatLen = beat;
      const bars = 8, len = this.len = Math.round(bars * 4 * beat * sr), out = this.buf = new Float32Array(len);
      const hz = (n) => 440 * 2 ** ((n - 69) / 12);
      const chords = [[57, 60, 64, 67], [53, 57, 60, 64], [48, 55, 60, 64], [55, 59, 62, 66]]; // Am7 Fmaj7 C Gmaj7
      const add = (at, dur, fn) => { const s = Math.round(at * sr), n = Math.round(dur * sr); for (let i = 0; i < n; i++) out[(s + i) % len] += fn(i / sr); };
      let seed = 7; const rnd = () => ((seed = (seed * 16807) % 2147483647) / 2147483647) * 2 - 1;
      for (let b = 0; b < bars * 4; b++) {
        const at = b * beat, ch = chords[(b >> 2) % 4];
        add(at, 0.32, (t) => 0.55 * Math.sin(2 * Math.PI * (46 * t + 5.2 * (1 - Math.exp(-t * 26)))) * Math.exp(-t * 11));
        if (b % 2) add(at, 0.2, (t) => 0.16 * rnd() * Math.exp(-t * 24));
        add(at + beat / 2, 0.08, (t) => 0.09 * rnd() * Math.exp(-t * 60));
        for (const s of [0.5, 0.75]) add(at + beat * s, beat * 0.3, (t) => 0.2 * Math.sin(2 * Math.PI * hz(ch[0] - 24) * t) * Math.exp(-t * 7));
        for (let k = 0; k < 4; k++) { const n = ch[(k * 3 + b) % 4] + 12 + (k === 2 ? 12 : 0); add(at + (k * beat) / 4, 0.55, (t) => 0.06 * (Math.sin(2 * Math.PI * hz(n) * t) + 0.4 * Math.sin(4 * Math.PI * hz(n) * t)) * Math.exp(-t * 7)); }
      }
      for (let bar = 0; bar < bars; bar++) for (const n of chords[bar % 4]) add(bar * 4 * beat, 4 * beat, (t) => 0.035 * Math.sin(2 * Math.PI * hz(n) * t + 0.6 * Math.sin(t * 5)) * Math.sin((Math.PI * t) / (4 * beat)));
      this.wave = new Uint8Array(1024); this.t0 = performance.now(); this.last = -1;
      addEventListener('pointerdown', () => this.play());
    }
    play() {
      if (this.ctx) { this.ctx.state === 'running' ? this.ctx.suspend() : this.ctx.resume(); return; }
      const ctx = this.ctx = new (window.AudioContext || window.webkitAudioContext)({ sampleRate: this.sr });
      const b = ctx.createBuffer(1, this.len, this.sr); b.copyToChannel(this.buf, 0);
      const s = ctx.createBufferSource(), g = ctx.createGain(); g.gain.value = 0.6;
      s.buffer = b; s.loop = true; s.connect(g).connect(ctx.destination); s.start();
      this.began = ctx.currentTime;
      $('msg').textContent = '';
    }
    read() {
      const t = (this.ctx ? this.ctx.currentTime - this.began - (this.ctx.outputLatency || 0) : (performance.now() - this.t0) / 1000) + LEAD;
      const at = Math.max(0, Math.round(t * this.sr));
      for (let i = 0; i < 1024; i++) this.wave[i] = clamp(128 + 127 * this.buf[(at + i) % this.len], 0, 255);
      const n = Math.floor(t / this.beatLen), beat = n !== this.last; this.last = n;
      return { wave: this.wave, beat, down: beat && n % 4 === 0 };
    }
  }

  // ---------------------------------------------------------------- analysis: waveform -> bands and beats
  const NB = 32; // bands, low to high
  const an = { bands: new Float32Array(NB), bass: 0, mid: 0, high: 0, level: 0, kick: 0, beat: 0, seenBeats: 0 };
  {
    const N = 1024, re = new Float32Array(N), im = new Float32Array(N), win = new Float32Array(N), rev = new Uint16Array(N);
    const cos = new Float32Array(N / 2), sin = new Float32Array(N / 2), edges = [], raw = new Float32Array(NB), even = new Float32Array(NB), swell = new Float32Array(NB);
    let kick = 0, beatPulse = 0;
    for (let i = 0; i < N; i++) { win[i] = 0.5 - 0.5 * Math.cos((2 * Math.PI * i) / N); let r = 0; for (let b = 0; b < 10; b++) r |= ((i >> b) & 1) << (9 - b); rev[i] = r; }
    for (let i = 0; i < N / 2; i++) { cos[i] = Math.cos((2 * Math.PI * i) / N); sin[i] = -Math.sin((2 * Math.PI * i) / N); }
    for (let i = 0; i <= NB; i++) edges.push(1 * (300 / 1) ** (i / NB)); // FFT bins 1 to 300: about 40 Hz to 13 kHz
    let peak = 0.02, bassAvg = 0, lastKick = 0;
    an.update = (s, dt) => {
      raw.fill(0);
      if (s && s.wave && s.wave.length >= N) {
        for (let i = 0; i < N; i++) { re[rev[i]] = ((s.wave[i] - 128) / 128) * win[i]; }
        im.fill(0);
        for (let size = 2; size <= N; size *= 2) {
          const half = size / 2, step = N / size;
          for (let i = 0; i < N; i += size) for (let j = 0; j < half; j++) {
            const c = cos[j * step], d = sin[j * step], a = i + j, b = a + half;
            const xr = re[b] * c - im[b] * d, xi = re[b] * d + im[b] * c;
            re[b] = re[a] - xr; im[b] = im[a] - xi; re[a] += xr; im[a] += xi;
          }
        }
        const mag = (k) => Math.hypot(re[k], im[k]) / 256;
        for (let b = 0; b < NB; b++) {
          const lo = edges[b], hi = edges[b + 1]; let m = 0;
          if (hi - lo < 1.5) { const c = (lo + hi) / 2, k = Math.floor(c); m = mag(k) * (1 - c + k) + mag(k + 1) * (c - k); }
          else for (let k = Math.floor(lo); k < hi; k++) m = Math.max(m, mag(k));
          raw[b] = m * (1 + 3.2 * (b / NB) ** 1.4); // music gets quieter towards the top; even it out
        }
      }
      // follow the song's own loudness, so a quiet track still fills the screen
      const top = Math.max(...raw);
      peak = top > peak ? peak + (top - peak) * Math.min(1, dt * 6) : Math.max(0.02, peak * Math.exp(-dt / 9));
      let sum = 0;
      for (let b = 0; b < NB; b++) {
        // each band leans on its neighbours, so the shape is one rounded wave rather than separate spikes;
        // then two followers in a row, which ease in as well as out
        const at = (i) => raw[clamp(i, 0, NB - 1)];
        even[b] = (at(b - 2) + 3 * at(b - 1) + 4 * at(b) + 3 * at(b + 1) + at(b + 2)) / 12;
        const v = clamp(even[b] / peak, 0, 1) ** 0.75;
        swell[b] += (v - swell[b]) * (1 - Math.exp(-dt * (v > swell[b] ? 13 : 2.4)));
        an.bands[b] += (swell[b] - an.bands[b]) * (1 - Math.exp(-dt * 8));
        sum += an.bands[b];
      }
      const avg = (a, b) => { let t = 0; for (let i = a; i < b; i++) t += an.bands[i]; return t / (b - a); };
      an.bass = avg(0, 7); an.mid = avg(9, 20); an.high = avg(21, NB);
      an.level += (sum / NB - an.level) * (1 - Math.exp(-dt * 1.2));
      // kicks from the bass itself, for songs whose beats Music Assistant hasn't worked out (yet)
      const b = (raw[0] + raw[1] + raw[2] + raw[3] + raw[4]) / 5 / peak, t = performance.now();
      const kicked = b > 0.22 && b > bassAvg * 1.35 && t - lastKick > 210;
      if (kicked) lastKick = t;
      bassAvg += (b - bassAvg) * (1 - Math.exp(-dt * 9));
      if (s && s.beat) an.seenBeats = t;
      const beat = t - an.seenBeats < 3000 ? Boolean(s && s.beat) : kicked;
      kick = kicked ? 1 : kick * Math.exp(-dt * 3);
      an.kick += (kick - an.kick) * (1 - Math.exp(-dt * 7));
      beatPulse = beat ? 1 : beatPulse * Math.exp(-dt * 2.6);
      an.beat += (beatPulse - an.beat) * (1 - Math.exp(-dt * 7));
      return { beat, down: Boolean(s && s.down) };
    };
  }

  // ---------------------------------------------------------------- colours: from the album art
  const DEFAULT = [[0.16, 0.72, 0.62], [0.96, 0.42, 0.22], [0.48, 0.34, 0.95]];
  const pal = { now: DEFAULT.map((c) => [...c]), to: DEFAULT, fromArt: false };
  const toHsv = ([r, g, b]) => { const M = Math.max(r, g, b), d = M - Math.min(r, g, b); let h = 0; if (d) h = M === r ? ((g - b) / d + 6) % 6 : M === g ? (b - r) / d + 2 : (r - g) / d + 4; return [h / 6, M ? d / M : 0, M]; };
  const toRgb = ([h, s, v]) => [5, 3, 1].map((n) => { const k = (n + h * 6) % 6; return v - v * s * clamp(Math.min(k, 4 - k), 0, 1); });
  // three glowing colours for light on black: the art's own hues, made vivid
  function paletteOf(px) {
    const bins = Array.from({ length: 24 }, () => ({ w: 0, h: 0, s: 0 }));
    let grey = 0, total = 0;
    for (let i = 0; i < px.length; i += 4) {
      const [h, s, v] = toHsv([px[i] / 255, px[i + 1] / 255, px[i + 2] / 255]), w = s * s * v;
      total++; if (s < 0.18 || v < 0.12) { grey++; continue; }
      const b = bins[Math.floor(h * 24) % 24]; b.w += w; b.h += h * w; b.s += s * w;
    }
    const best = bins.filter((b) => b.w > 0).sort((a, b) => b.w - a.w);
    if (grey > total * 0.97 || !best.length) return [[0.95, 0.86, 0.72], [0.5, 0.66, 0.92], [0.82, 0.9, 1]]; // black and white cover
    const far = (a, b) => { const d = Math.abs(a - b) % 1; return Math.min(d, 1 - d); };
    const hs = (b) => [b.h / b.w, clamp((b.s / b.w) * 1.15, 0.5, 0.88)];
    const picks = [hs(best[0])];
    for (const b of best) if (picks.length < 3 && b.w > best[0].w * 0.04 && picks.every((p) => far(p[0], hs(b)[0]) > 0.09)) picks.push(hs(b));
    while (picks.length < 3) picks.push([(picks[0][0] + (picks.length === 1 ? 0.09 : 0.92)) % 1, picks[0][1] * 0.85]); // one-colour cover: its neighbours
    return picks.map(([h, s]) => toRgb([h, s, 1]));
  }
  function relayColours(c) {
    if (pal.fromArt) return;
    const px = [c.primary, c.accent, c.on_dark].filter((x) => Array.isArray(x) && x.length === 3).flatMap((x) => [...x, 255]);
    if (px.length) pal.to = paletteOf(px);
  }
  function loadArt(url) {
    pal.fromArt = false;
    if (!url) { pal.to = DEFAULT; return; }
    const img = new Image();
    img.onload = () => {
      if (live.art !== url) return;
      const c = document.createElement('canvas'); c.width = c.height = 48;
      const g = c.getContext('2d'); g.drawImage(img, 0, 0, 48, 48);
      try { pal.to = paletteOf(g.getImageData(0, 0, 48, 48).data); pal.fromArt = true; } catch { /* keep the colours we have */ }
    };
    img.src = url;
  }

  // ---------------------------------------------------------------- sharpness
  // How many lines to draw: as many as the screen has, fewer if its chip can't keep up (projectors are slow),
  // and back up when it can. Fed the time of every frame; "lines" changes at most every 3 seconds.
  class Sharpness {
    constructor(max, start) { this.max = max; this.lines = Math.round(clamp(start || Math.min(max, 1440), Math.min(360, max), max)); this.goal = 45; this.fps = 60; this.roof = Infinity; this.wait = 20; this.reset(); this.from = null; this.good = 0; this.since = 0; }
    reset() { this.time = 0; this.n = 0; }
    limit(max) { this.max = max; this.lines = Math.min(this.lines, max); this.reset(); }
    // one frame, in seconds; true if "lines" changed
    frame(s) {
      if (s > 0.25) return false; // a hidden window or a hiccup, not a slow chip
      this.time += s; this.n++; this.since += s;
      if (this.time < 3) return false;
      const fps = this.fps = this.n / this.time, was = this.lines; this.reset();
      if (fps < this.goal) {
        this.good = 0;
        if (!this.from) this.from = { fps, lines: was, steps: 0 };
        else if (this.from.steps >= 2 && fps < this.from.fps * 1.1) {
          // fewer lines didn't help, so the screen itself runs at this rate (an iPad saving battery: 30)
          this.goal = fps * 0.8; this.lines = this.from.lines; this.from = null; this.roof = Infinity;
          return this.lines !== was;
        }
        this.roof = was; this.since = 0;
        this.from.steps++;
        this.lines = Math.max(Math.min(360, this.max), Math.round(was * 0.8));
      } else {
        this.from = null;
        // each time it turns out too much, wait longer before trying again: 20 s, 40 s ... 10 minutes
        if (this.since > this.wait) { if (this.roof < Infinity) this.wait = Math.min(600, this.wait * 2); this.roof = Infinity; this.since = 0; }
        if (++this.good >= 3 && was < this.max && was * 1.25 < this.roof) { this.good = 0; this.lines = Math.min(this.max, Math.round(was * 1.25)); }
      }
      return this.lines !== was;
    }
  }

  // ---------------------------------------------------------------- drawing
  const canvas = $('c');
  const opts = { alpha: false, antialias: false, depth: false, stencil: false, powerPreference: 'high-performance' };
  const gl = canvas.getContext('webgl2', opts) || canvas.getContext('webgl', opts);
  if (!gl) { $('msg').textContent = "This screen's browser can't draw the visualizer (no WebGL)."; return; }
  const GL2 = typeof WebGL2RenderingContext !== 'undefined' && gl instanceof WebGL2RenderingContext;
  const HDR = GL2 && Boolean(gl.getExtension('EXT_color_buffer_float') || gl.getExtension('EXT_color_buffer_half_float'));

  const COMMON = `precision highp float;
    uniform float uT, uFlow, uBass, uMid, uHigh, uLevel, uKick, uBeat, uFade, uAspect, uPx, uRow, uRes;
    uniform vec3 uC1, uC2, uC3;
    vec3 tint(float x) { x = fract(x) * 3.0; return x < 1.0 ? mix(uC1, uC2, smoothstep(0.0, 1.0, x)) : x < 2.0 ? mix(uC2, uC3, smoothstep(0.0, 1.0, x - 1.0)) : mix(uC3, uC1, smoothstep(0.0, 1.0, x - 2.0)); }
  `;
  // sound history: x = band (low to high), age = 0 (now) to 1 (about 2.8 s ago)
  const HIST = `uniform sampler2D uHist;
    float heard(float band, float age) { return texture2D(uHist, vec2(clamp(band, 0.0, 1.0) * 0.9921875 + 0.00390625, uRow - age * 0.96)).r; }
    float mid(float x) { return sqrt(x * x + 0.006) - 0.04; } // distance from the middle, without a corner there
    float soft(float band, float age) {
      return 0.28 * heard(band, age + 0.02) + 0.20 * (heard(band - 0.035, age + 0.03) + heard(band + 0.035, age + 0.03))
        + 0.16 * (heard(band - 0.075, age + 0.055) + heard(band + 0.075, age + 0.055));
    }
  `;
  const compile = (type, src) => { const s = gl.createShader(type); gl.shaderSource(s, src); gl.compileShader(s); if (!gl.getShaderParameter(s, gl.COMPILE_STATUS)) throw new Error(gl.getShaderInfoLog(s)); return s; };
  function program(vs, fs) {
    const p = gl.createProgram();
    gl.attachShader(p, compile(gl.VERTEX_SHADER, vs)); gl.attachShader(p, compile(gl.FRAGMENT_SHADER, fs));
    gl.bindAttribLocation(p, 0, 'a'); gl.linkProgram(p);
    if (!gl.getProgramParameter(p, gl.LINK_STATUS)) throw new Error(gl.getProgramInfoLog(p));
    const u = {}, n = gl.getProgramParameter(p, gl.ACTIVE_UNIFORMS);
    for (let i = 0; i < n; i++) { const name = gl.getActiveUniform(p, i).name; u[name] = gl.getUniformLocation(p, name); }
    return { p, u };
  }
  const QUAD = 'attribute vec2 a; varying vec2 v; void main() { v = a * 0.5 + 0.5; gl_Position = vec4(a, 0.0, 1.0); }';
  // lines are thin strips; s runs -1..1 across, so the edge can be soft
  const LINE_FS = 'precision highp float; varying vec4 vCol; varying float vS; void main() { float e = 1.0 - vS * vS; gl_FragColor = vec4(vCol.rgb * e * e, vCol.a * e); }';

  // -- silk: a bundle of threads that lies still when it's quiet and fans open with the music
  const silk = program(COMMON + HIST + `attribute vec4 a; varying vec4 vCol; varying float vS;
    float curve(float x, float r) {
      float b = soft(mid(x) * 0.75, 0.14 * r + mid(x) * 0.35);
      float env = pow(max(0.0, cos(x * 1.30)), 0.8);
      float base = sin(x * 1.9 + uFlow * 0.50) * 0.30 + sin(x * 3.1 - uFlow * 0.41 + r * 1.5) * 0.15;
      float fan = (r - 0.5) * (0.30 + 2.3 * b + 0.55 * uBass) * (0.62 + 0.38 * sin(x * 2.3 + uFlow * 0.31 + r * 1.7));
      float fine = sin(x * 6.0 + uFlow * 0.9 + r * 4.0) * 0.05 * uMid;
      return (base * (0.7 + 0.5 * uBass) + fan + fine) * env;
    }
    void main() {
      float x = (a.x * 2.0 - 1.0) * 1.08, r = a.y;
      float y = curve(x, r), d = curve(x + 0.01, r) - y;
      vec2 n = normalize(vec2(-d, 0.01 * uAspect));
      float w = uPx * (1.3 + 0.5 * uKick * (1.0 - abs(r - 0.5)));
      gl_Position = vec4(x + n.x * a.z * w / uAspect, y + n.y * a.z * w, 0.0, 1.0);
      float b = soft(mid(x) * 0.75, 0.14 * r + mid(x) * 0.35);
      float glow = (0.12 + 0.75 * b + 0.10 * uBeat) * smoothstep(1.06, 0.35, abs(x));
      vCol = vec4(tint(r * 0.62 + x * 0.16 + uT * 0.012) * glow * uFade, 0.0); vS = a.z;
    }`, LINE_FS);

  // -- halo: rings on dark water; every sound starts at the middle and travels outward
  const halo = program(COMMON + HIST + `attribute vec4 a; varying vec4 vCol; varying float vS;
    vec3 at(float ang, float i) {
      float m = 0.5 - 0.5 * sin(ang);
      float h = soft(m * 0.85, i);
      float rad = 0.20 + 1.30 * i + 0.03 * uKick * (1.0 - i);
      return vec3(cos(ang) * rad, h * sqrt(h) * (0.95 - 0.40 * i), sin(ang) * rad);
    }
    vec2 eye(vec3 p) {
      float spin = uFlow * 0.07; p.xz = mat2(cos(spin), -sin(spin), sin(spin), cos(spin)) * p.xz;
      float t = 0.62 + 0.26 * sin(uT * 0.06); 
      vec3 q = vec3(p.x, p.y * cos(t) - p.z * sin(t), p.y * sin(t) + p.z * cos(t));
      float z = 2.5 - q.z; return vec2(q.x / uAspect, q.y) * 2.15 / z + vec2(0.0, -0.06);
    }
    void main() {
      float ang = a.x * 6.2831853, i = a.y;
      vec2 p = eye(at(ang, i)), p2 = eye(at(ang + 0.012, i));
      vec2 d = (p2 - p) * vec2(uAspect, 1.0); d = d / max(length(d), 1e-5);
      float w = uPx * (2.3 - 0.8 * i);
      gl_Position = vec4(p + vec2(-d.y / uAspect, d.x) * a.z * w, 0.0, 1.0);
      float m = 0.5 - 0.5 * sin(ang), h = soft(m * 0.85, i);
      float glow = (0.30 + 2.6 * h * h + 0.30 * uBeat * (1.0 - i)) * pow(1.0 - i, 0.9);
      vCol = vec4(mix(tint(i * 0.55 + uT * 0.015), vec3(1.0), 0.35 * h * h * h) * glow * uFade, 0.0); vS = a.z;
    }`, LINE_FS);

  // -- drift: a few thousand sparks carried by a slow current; the beat pushes them, high notes light them up
  const drift = program(COMMON + HIST + `attribute vec4 a; varying vec4 vCol;
    void main() {
      vec2 p = vec2(a.x * 2.0 - 1.0, a.y * 2.0 - 1.0) * vec2(1.7, 1.15);
      float t = uFlow * 0.16;
      p += 0.42 * vec2(sin(p.y * 2.3 + t + a.w * 0.7), cos(p.x * 2.0 - t * 0.9));
      p += 0.24 * vec2(sin(p.y * 4.1 - t * 1.4), cos(p.x * 3.7 + t * 1.2 + a.w));
      p += 0.11 * vec2(sin(p.y * 8.3 + t * 2.1), cos(p.x * 7.9 - t * 1.8));
      float r = length(p), b = heard(a.z, r * 0.30);
      p *= 1.0 + (0.05 * uKick + 0.16 * uBass) * exp(-r * 0.9);
      gl_Position = vec4(p.x / uAspect, p.y, 0.0, 1.0);
      float tw = 0.55 + 0.45 * sin(uT * (0.4 + 1.1 * a.w) + a.z * 40.0);
      gl_PointSize = (2.6 + 5.0 * b * b + 3.0 * a.w * a.w * a.w) * uPx * uRes;
      float glow = (0.42 * tw + 2.6 * b * b + 0.22 * uBeat * a.w) * exp(-r * r * 0.30);
      vCol = vec4(mix(tint(a.z * 0.5 + r * 0.28 + uT * 0.01), vec3(1.0), 0.4 * b * b * a.w) * glow * uFade, 0.0);
    }`, 'precision highp float; varying vec4 vCol; void main() { vec2 d = gl_PointCoord * 2.0 - 1.0; float e = max(0.0, 1.0 - dot(d, d)); gl_FragColor = vec4(vCol.rgb * e * e, 0.0); }');

  // -- horizon: ridges of sound rolling towards you under a moon that breathes with the bass
  const horizon = program(COMMON + HIST + `attribute vec4 a; varying vec4 vCol; varying float vS;
    float noise(float x, float s) { return 0.5 + 0.30 * sin(x * 5.0 + s * 0.35) + 0.20 * sin(x * 9.0 - s * 0.55); }
    vec2 ridge(float x, float i) {
      float age = 1.0 - i, z = 1.0 / (0.26 + 0.95 * age);
      float m = mid(x), h = soft(m * 0.8, age);
      float hill = (0.05 + 1.7 * h * h) * exp(-m * m * 1.5) * (0.75 + 0.5 * noise(x, i * 40.0));
      return vec2(x * (0.55 + 0.27 * z), -0.02 - 0.29 * (z - 0.82) + hill * (0.17 + 0.13 * z));
    }
    void main() {
      float x = (a.x * 2.0 - 1.0) * 1.35, i = a.y;
      vec2 p = ridge(x, i);
      if (a.w > 0.5) { // the dark body of the ridge, which hides what's behind it
        gl_Position = vec4(p.x, a.z > 0.0 ? p.y : min(p.y, -0.02 - 0.29 * (1.0 / (0.26 + 0.95 * (1.0 - i)) - 0.82)) - 0.16, 0.0, 1.0); vCol = vec4(0.0, 0.0, 0.0, 1.0); vS = 0.0; return;
      }
      vec2 d = (ridge(x + 0.01, i) - p) * vec2(uAspect, 1.0); d /= max(length(d), 1e-5);
      float w = uPx * (0.9 + 1.5 * i);
      gl_Position = vec4(p + vec2(-d.y / uAspect, d.x) * a.z * w, 0.0, 1.0);
      float h = heard(mid(x) * 0.8, 1.0 - i);
      float glow = (0.30 + 1.9 * h * exp(-x * x * 1.2) + 0.10 * uBeat * i) * (0.30 + 0.70 * i) * smoothstep(1.35, 0.5, abs(x));
      vCol = vec4(mix(tint(i * 0.45 + 0.05), vec3(1.0), 0.25 * h * h) * glow * uFade, 0.6); vS = a.z;
    }`, LINE_FS);
  const moon = program(QUAD, COMMON + `varying vec2 v;
    void main() {
      vec2 p = (v * 2.0 - 1.0 - vec2(0.0, 0.34)) * vec2(uAspect, 1.0);
      float r = 0.27 + 0.035 * uBass + 0.010 * uKick, d = length(p);
      float disc = smoothstep(r, r - 0.012, d), shade = 0.35 + 0.65 * smoothstep(-r, r, p.y + 0.25 * p.x);
      vec3 c = mix(uC2, uC1, smoothstep(-r, r, p.y)) * disc * shade * (0.55 + 0.35 * uBass);
      c += mix(uC1, uC2, 0.5) * exp(-max(d - r, 0.0) * (5.0 - 2.0 * uBass)) * (0.10 + 0.20 * uBass) * (1.0 - disc);
      gl_FragColor = vec4(c * uFade, 1.0);
    }`);

  // the last frame, moved a little and dimmed, under the new one: that's what makes the trails
  const trail = program(QUAD, `precision highp float; varying vec2 v; uniform sampler2D uTex; uniform vec4 uMove; uniform float uKeep, uAspect, uT, uCurl, uFloor;
    void main() {
      vec2 p = (v - 0.5) * vec2(uAspect, 1.0);
      p += uCurl * vec2(sin(p.y * 5.0 + uT * 0.31), cos(p.x * 4.3 - uT * 0.27));
      p = mat2(cos(uMove.y), -sin(uMove.y), sin(uMove.y), cos(uMove.y)) * p * uMove.x + uMove.zw;
      gl_FragColor = vec4(max(texture2D(uTex, p / vec2(uAspect, 1.0) + 0.5).rgb * uKeep - uFloor, 0.0), 1.0);
    }`);
  const blur = program(QUAD, `precision highp float; varying vec2 v; uniform sampler2D uTex; uniform vec2 uStep;
    void main() { vec3 c = texture2D(uTex, v).rgb * 0.227;
      c += (texture2D(uTex, v + uStep * 1.385).rgb + texture2D(uTex, v - uStep * 1.385).rgb) * 0.316;
      c += (texture2D(uTex, v + uStep * 3.231).rgb + texture2D(uTex, v - uStep * 3.231).rgb) * 0.0703;
      gl_FragColor = vec4(c, 1.0); }`);
  // glow, a soft shoulder instead of clipping, darker corners, and a little grain so gradients don't band
  const finish = program(QUAD, `precision highp float; varying vec2 v; uniform sampler2D uTex, uGlow; uniform float uT, uGlowAmt;
    void main() {
      vec3 c = texture2D(uTex, v).rgb + texture2D(uGlow, v).rgb * uGlowAmt;
      vec2 e = v - 0.5; c *= 1.0 - 0.55 * dot(e, e) * 1.6;
      c = 1.0 - exp(-c * 1.55);
      float n = fract(sin(dot(gl_FragCoord.xy + fract(uT) * 61.0, vec2(12.9898, 78.233))) * 43758.5453);
      gl_FragColor = vec4(c + (n - 0.5) / 255.0 * step(0.004, c.r + c.g + c.b) * 2.0, 1.0);
    }`);

  // geometry never changes; the shaders move it
  const buffer = (arr) => { const b = gl.createBuffer(); gl.bindBuffer(gl.ARRAY_BUFFER, b); gl.bufferData(gl.ARRAY_BUFFER, new Float32Array(arr), gl.STATIC_DRAW); return b; };
  function strips(rows, segs, fills) { // (along, row, side, kind)
    const out = [];
    const strip = (r, kind) => { for (let i = 0; i <= segs; i++) for (const s of [-1, 1]) { const vtx = [i / segs, r, s, kind]; if (!i && s < 0 && out.length) out.push(...out.slice(-4), ...vtx); out.push(...vtx); } };
    for (let r = 0; r < rows; r++) { if (fills) strip(r / (rows - 1), 1); strip(r / (rows - 1), 0); }
    return { b: buffer(out), n: out.length / 4, mode: gl.TRIANGLE_STRIP };
  }
  const quad = buffer([-1, -1, 1, -1, -1, 1, 1, 1]);
  const points = (() => { const o = []; let s = 11; const r = () => (s = (s * 16807) % 2147483647) / 2147483647; for (let i = 0; i < 7000 * 4; i++) o.push(r()); return { b: buffer(o), n: 7000, mode: gl.POINTS }; })();
  const LOOK = { // how the last frame is carried over: [zoom, turn, x, y], how much stays, how much it curls
    silk: { prog: silk, geo: strips(44, 150), fine: strips(44, 300), move: [0.9985, 0, 0, -0.0007], keep: 0.89, curl: 0.0007, glow: 0.75 },
    halo: { prog: halo, geo: strips(46, 200), fine: strips(46, 400), move: [0.995, 0, 0, 0], keep: 0.80, curl: 0, glow: 0.8 },
    drift: { prog: drift, geo: points, move: [0.9975, 0.0009, 0, 0], keep: 0.93, curl: 0.0016, glow: 0.9 },
    horizon: { prog: horizon, geo: strips(40, 170, true), fine: strips(40, 320, true), move: null, keep: 0, curl: 0, glow: 0.7 },
  };

  const histTex = gl.createTexture(), HW = NB * 4, HH = 64, FINE = GL2 && HDR, hist = new (FINE ? Float32Array : Uint8Array)(HW * HH * 4); // whole steps of 1/255 would show in slow waves
  gl.bindTexture(gl.TEXTURE_2D, histTex);
  gl.texImage2D(gl.TEXTURE_2D, 0, FINE ? gl.RGBA16F : gl.RGBA, HW, HH, 0, gl.RGBA, FINE ? gl.FLOAT : gl.UNSIGNED_BYTE, hist);
  for (const [k, v] of [[gl.TEXTURE_MIN_FILTER, gl.LINEAR], [gl.TEXTURE_MAG_FILTER, gl.LINEAR], [gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE], [gl.TEXTURE_WRAP_T, gl.REPEAT]]) gl.texParameteri(gl.TEXTURE_2D, k, v);
  let row = 0, rowTime = 0;
  const ROW_S = 0.045;
  // four points per band along a smooth curve (a cubic B-spline), so that sharp lines show no corners
  function writeRow(r) {
    const at = (i) => an.bands[clamp(i, 0, NB - 1)];
    for (let k = 0; k < HW; k++) {
      const x = (k / (HW - 1)) * (NB - 1), i = Math.floor(x), f = x - i, g = 1 - f;
      const v = (g ** 3 * at(i - 1) + (3 * f ** 3 - 6 * f * f + 4) * at(i) + (3 * g ** 3 - 6 * g * g + 4) * at(i + 1) + f ** 3 * at(i + 2)) / 6;
      hist[(r * HW + k) * 4] = clamp(v, 0, 1) * (FINE ? 1 : 255);
    }
    gl.texSubImage2D(gl.TEXTURE_2D, 0, 0, r, HW, 1, gl.RGBA, FINE ? gl.FLOAT : gl.UNSIGNED_BYTE, hist.subarray(r * HW * 4, (r + 1) * HW * 4));
  }
  function pushHistory(dt) {
    rowTime += dt;
    gl.activeTexture(gl.TEXTURE0); gl.bindTexture(gl.TEXTURE_2D, histTex);
    while (rowTime >= ROW_S) { rowTime -= ROW_S; row = (row + 1) % HH; writeRow(row); }
  }

  function target(w, h) {
    const tex = gl.createTexture(), fb = gl.createFramebuffer();
    gl.bindTexture(gl.TEXTURE_2D, tex);
    if (HDR) gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA16F, w, h, 0, gl.RGBA, gl.HALF_FLOAT, null);
    else gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, w, h, 0, gl.RGBA, gl.UNSIGNED_BYTE, null);
    for (const [k, v] of [[gl.TEXTURE_MIN_FILTER, gl.LINEAR], [gl.TEXTURE_MAG_FILTER, gl.LINEAR], [gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE], [gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE]]) gl.texParameteri(gl.TEXTURE_2D, k, v);
    gl.bindFramebuffer(gl.FRAMEBUFFER, fb);
    gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_2D, tex, 0);
    gl.clearColor(0, 0, 0, 1); gl.clear(gl.COLOR_BUFFER_BIT);
    return { tex, fb, w, h };
  }
  const drop = (t) => { if (t) { gl.deleteTexture(t.tex); gl.deleteFramebuffer(t.fb); } };
  const copy = program(QUAD, 'precision highp float; varying vec2 v; uniform sampler2D uTex; void main() { gl_FragColor = texture2D(uTex, v); }');
  // Up to the screen's own pixels, or about 4K. The sharpness that worked is remembered on this screen.
  const MAX_PIXELS = 8.3e6, KEPT = 'visualizerLines', fixed = Number(q.get('lines')) || 0;
  let A, B, G1, G2, halves = [], aspect = 16 / 9, sharp = null;
  function resize() {
    const dpr = window.devicePixelRatio || 1, w0 = Math.max(2, innerWidth * dpr), h0 = Math.max(2, innerHeight * dpr), k = Math.min(1, Math.sqrt(MAX_PIXELS / (w0 * h0)));
    const W = Math.round(w0 * k), H = Math.round(h0 * k);
    if (canvas.width !== W || canvas.height !== H) { canvas.width = W; canvas.height = H; }
    aspect = W / H;
    if (!sharp) { let kept = 0; try { kept = Number(localStorage.getItem(KEPT)); } catch { /* private window */ } sharp = new Sharpness(H, kept); } else sharp.limit(H);
    retarget();
  }
  function retarget() {
    const h = Math.min(fixed || sharp.lines, canvas.height), w = Math.round(h * aspect), old = A;
    [B, G1, G2, ...halves].forEach(drop); halves = [];
    A = target(w, h); B = target(w, h);
    // the glow is a soft copy about 225 lines high, reached by halving so that thin lines don't flicker in it
    let gw = w >> 1, gh = h >> 1;
    while (gh > 340) { halves.push(target(gw, gh)); gw >>= 1; gh >>= 1; }
    G1 = target(gw, gh); G2 = target(gw, gh);
    if (old) { gl.disable(gl.BLEND); uni(copy, {}); bind(0, old.tex); full(copy, A); drop(old); } // keep the trails
  }
  const uni = (p, set) => { gl.useProgram(p.p); for (const [k, v] of Object.entries(set)) { const l = p.u[k]; if (l === undefined) continue; if (typeof v === 'number') gl.uniform1f(l, v); else gl[`uniform${v.length}fv`](l, v); } };
  const bind = (unit, tex) => { gl.activeTexture(gl.TEXTURE0 + unit); gl.bindTexture(gl.TEXTURE_2D, tex); };
  function full(p, to) {
    gl.bindFramebuffer(gl.FRAMEBUFFER, to ? to.fb : null); gl.viewport(0, 0, to ? to.w : canvas.width, to ? to.h : canvas.height);
    gl.bindBuffer(gl.ARRAY_BUFFER, quad); gl.vertexAttribPointer(0, 2, gl.FLOAT, false, 0, 0); gl.drawArrays(gl.TRIANGLE_STRIP, 0, 4);
  }
  gl.enableVertexAttribArray(0);
  addEventListener('resize', resize); resize();

  // ---------------------------------------------------------------- which scene
  const pinned = SCENES.includes(q.get('scene')) ? q.get('scene') : null;
  let scene = pinned || (SCENES.includes(live.scene) ? live.scene : 'silk'), next = null, fade = 0, sceneAt = performance.now();
  const go = (name) => { if (name !== scene && name !== next) next = name; };
  const rotate = () => { if (!pinned && live.scene === 'auto') go(SCENES[(SCENES.indexOf(scene) + 1) % SCENES.length]); };

  // ---------------------------------------------------------------- every frame
  const src = DEMO ? new Demo() : new Relay();
  let last = performance.now(), T = 0, flow = 0, quiet = 0, awake = 1, checked = last;
  function frame(t) {
    requestAnimationFrame(frame);
    const real = Math.max(0.001, (t - last) / 1000), dt = Math.min(0.05, real); last = t;
    const hit = an.update(src.read(), dt);
    T += dt; flow += dt * (0.40 + 1.5 * an.level); // a current: it speeds up with the music, never in jerks
    // nothing playing: dim to embers, and to black after 10 minutes
    quiet = an.level > 0.02 ? 0 : quiet + dt;
    const wake = quiet < 4 ? 1 : quiet < 600 ? 0.4 : 0; awake += (wake - awake) * (1 - Math.exp(-dt * (wake > awake ? 3 : 0.5)));
    // a new scene for each song and every 2 to 3 minutes, on the first beat of a bar if we know it
    const age = t - sceneAt; if (!next && ((age > 120e3 && hit.down) || age > 170e3) && quiet < 4) rotate();
    fade = clamp(fade + (next ? -dt / 0.9 : dt / 1.6), 0, 1);
    if (next && fade === 0) { scene = next; next = null; sceneAt = t; }
    const ease = 1 - Math.exp(-dt * 0.9);
    pal.now.forEach((c, i) => c.forEach((v, k) => { c[k] = v + (pal.to[i][k] - v) * ease; }));
    pushHistory(dt);

    const look = LOOK[scene], f = fade * fade * (3 - 2 * fade) * awake;
    // The newest row arrives in steps; sliding between rows keeps the movement smooth.
    // finer threads on a sharper picture, brighter to make up for it; about 1.5 to 3 pixels wide
    const thin = clamp(A.h, 360, 720) + clamp(A.h - 720, 0, 1440) * 0.42, geo = (A.h > 800 && look.fine) || look.geo;
    const px = look.geo === points ? 1.15 / Math.min(A.h, 720) : 1 / thin; // sparks keep their size
    const u = { uT: T, uFlow: flow, uBass: an.bass, uMid: an.mid, uHigh: an.high, uLevel: an.level, uKick: an.kick, uBeat: an.beat, uFade: f * Math.max(1, thin / 720) ** 0.8, uAspect: aspect,
      uPx: px, uRes: A.h, uRow: (row + 0.5 - 1 + rowTime / ROW_S) / HH, uC1: pal.now[0], uC2: pal.now[1], uC3: pal.now[2] };
    gl.disable(gl.BLEND);
    if (look.move) {
      // written for 60 frames a second; k keeps the trails the same length at any rate
      const k = dt * 60;
      uni(trail, { uMove: [1 + (look.move[0] - 1) * k * (1 + 1.6 * an.bass), look.move[1] * k, look.move[2] * k, look.move[3] * k], uKeep: look.keep ** k, uAspect: aspect, uT: T, uCurl: look.curl * k, uFloor: HDR ? 0 : 0.6 / 255 });
      bind(0, A.tex); full(trail, B);
    } else { uni(moon, { ...u, uFade: f }); full(moon, B); }
    gl.enable(gl.BLEND); gl.blendFunc(gl.ONE, gl.ONE_MINUS_SRC_ALPHA); // alpha 0 adds light, alpha 1 covers
    bind(0, histTex); uni(look.prog, u);
    gl.bindBuffer(gl.ARRAY_BUFFER, geo.b); gl.vertexAttribPointer(0, 4, gl.FLOAT, false, 0, 0); gl.drawArrays(geo.mode, 0, geo.n);
    gl.disable(gl.BLEND);
    [A, B] = [B, A];
    let from = A;
    for (const half of halves) { uni(copy, {}); bind(0, from.tex); full(copy, half); from = half; }
    const spread = G1.h / 225; // the same glow on every screen, however many lines
    uni(blur, { uStep: [2 * spread / G1.w, 0] }); bind(0, from.tex); full(blur, G1);
    uni(blur, { uStep: [0, 1.6 * spread / G1.h] }); bind(0, G1.tex); full(blur, G2);
    uni(finish, { uT: T, uGlowAmt: look.glow }); gl.uniform1i(finish.u.uGlow, 1); bind(1, G2.tex); bind(0, A.tex); full(finish, null);

    if (sharp.frame(real) && !fixed) { retarget(); try { localStorage.setItem(KEPT, sharp.lines); } catch { /* private window */ } }
    if (t - checked > 3000) {
      checked = t;
      if (q.has('stats')) $('msg').textContent = `${scene} · ${sharp.fps.toFixed(0)} fps · ${A.w}×${A.h} of ${canvas.width}×${canvas.height} · ${HDR ? 'HDR' : '8-bit'} · clock ${DEMO ? '-' : src.offset === null ? 'not synced' : 'synced'} · ahead ${(src.ahead || 0).toFixed(2)} s · delay ${live.delayMs} ms · beats ${t - an.seenBeats < 3000 && an.seenBeats ? 'song' : 'bass'}`;
    }
  }

  // ---------------------------------------------------------------- song and settings, from our server
  let songTimer = null;
  function showSong(title, artist) {
    clearTimeout(songTimer); $('song').classList.remove('on');
    if (!title) return;
    songTimer = setTimeout(() => {
      $('title').textContent = title; $('artist').textContent = artist || ''; $('song').classList.add('on');
      songTimer = setTimeout(() => $('song').classList.remove('on'), 9000);
    }, 1200);
  }
  let build = null;
  async function poll() {
    try {
      const s = await fetch('/api/visualizer').then((r) => r.json());
      if (build && s.build && s.build !== build) return location.reload();
      build = s.build || build;
      const newSong = s.title !== live.title, newArt = s.art !== live.art, newScene = s.scene !== live.scene, first = live.title === null;
      const player = live.player;
      Object.assign(live, s, { art: s.art || null });
      if (newArt) loadArt(live.art);
      if (newSong) { showSong(live.title, live.artist); if (!first) rotate(); }
      if (newScene && !pinned && SCENES.includes(live.scene)) go(live.scene);
      if (s.player !== player && s.player) src.open(s.player);
      if (!q.has('stats')) $('msg').textContent = s.error || '';
    } catch { /* the server is restarting: keep drawing */ }
  }

  addEventListener('keydown', (e) => { if (e.key === ' ' || e.key === 'Enter' || e.key === 'ArrowRight') go(SCENES[(SCENES.indexOf(next || scene) + 1) % SCENES.length]); });
  let still = null;
  addEventListener('pointermove', () => { document.body.classList.remove('quiet'); clearTimeout(still); still = setTimeout(() => document.body.classList.add('quiet'), 2500); });
  document.body.classList.add('quiet');
  if (navigator.wakeLock) { const keep = () => navigator.wakeLock.request('screen').catch(() => {}); keep(); document.addEventListener('visibilitychange', () => { if (!document.hidden) keep(); }); }
  if (DEMO) { // the built-in tune comes with buttons for the scenes
    $('msg').textContent = 'Tap for sound';
    const bar = document.createElement('div'); bar.id = 'scenes';
    bar.innerHTML = SCENES.map((s) => `<button data-s="${s}">${s[0].toUpperCase() + s.slice(1)}</button>`).join('');
    bar.addEventListener('pointerdown', (e) => { e.stopPropagation(); if (e.target.dataset.s) { live.scene = e.target.dataset.s; go(live.scene); } });
    document.body.append(bar);
  }
  else { poll(); setInterval(poll, 3000); }
  requestAnimationFrame(frame);
})();
