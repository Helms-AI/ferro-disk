import { reducedMotion } from './motion';
import { pieces } from './sample';

/** One filing stands for 10 MB, so a gigabyte is 100 filings. */
const perGigabyte = 100;
const groups = pieces.length;

const vertex = `#version 300 es
precision highp float;
layout(location=0) in vec2 corner;
layout(location=1) in vec4 whole;   // angle, radius, height, group
layout(location=2) in vec4 sorted;  // place across and down its bar, turn, chance
uniform vec2 view;
uniform vec3 disk;                  // centre and radius, in pixels
uniform vec4 bars[${groups}];       // left, top, width, height
uniform float hot[${groups}];
uniform float stage;                // 0 whole, 1 sorted, 2 cleaned
uniform vec3 magnet;                // pointer and its strength
uniform float unit;
out vec3 colour;
const float PI = 3.14159265;
float ease(float t) { t = clamp(t, 0., 1.); return t * t * (3. - 2. * t); }
void main() {
  int g = int(whole.w);
  float chance = sorted.w;
  // A folder moves as one body: its filings leave together, and only the folders take turns.
  float turn = float(g) / float(${groups}) * .3;
  float out1 = ease((stage - turn) / .7);
  float back = hot[g] > .5 ? 0. : ease((stage - 1. - turn) / .7);
  float away = out1 * (1. - back);
  float drop = hot[g] > .5 ? max(0., stage - 1.) : 0.;

  float a = whole.x;
  float tilt = .74;
  vec2 flat_ = vec2(cos(a), sin(a)) * whole.y;
  vec2 onDisk = disk.xy + vec2(flat_.x, flat_.y * tilt) * disk.z - vec2(0., whole.z * disk.z * .15);
  vec2 alongDisk = normalize(vec2(-sin(a), cos(a) * tilt) + (chance - .5) * .16);

  vec4 bar = bars[g];
  vec2 inBar = bar.xy + sorted.xy * bar.zw;
  vec2 alongBar = vec2(cos(sorted.z), sin(sorted.z));

  vec2 at = mix(onDisk, inBar, away);
  // The path bends, so that folders do not pass through each other in a straight line.
  float bend = sin(away * PI);
  at += vec2(-bend * .07, -bend * .1) * disk.z * (1. + chance * .25);
  vec2 along = normalize(mix(alongDisk, alongBar, away) + .0001);
  at.y += drop * drop * view.y * (1.1 + chance * .5) + drop * 12. * chance;
  at.x += drop * (chance - .5) * 90.;

  vec2 pull = magnet.xy - at;
  float far = length(pull);
  float reach = magnet.z * exp(-far * far / (disk.z * disk.z * .07));
  along = normalize(mix(along, pull / max(far, 1.), reach * .85));
  at += pull * reach * .16;

  // Turned steel shines where its grain crosses the light.
  float across = abs(along.x * .83 + along.y * .56);
  float shine = pow(across, 5.);
  float side = whole.z < .78 && whole.y > .985 ? .42 : 1.;
  float level = mix((.24 + .3 * chance * chance + .5 * shine * (.55 + .45 * chance)) * side, .2 + .4 * chance + .2 * shine, away);
  vec3 steel = mix(vec3(.30, .34, .41), vec3(.95, .97, 1.), level) * (.28 + level * .9);
  vec3 heat = mix(vec3(.42, .02, .02), vec3(1., .3, .16), chance * chance * .9 + shine * .12);
  colour = mix(steel, heat, hot[g] * ease((stage - .45) / .5));

  float size = mix(.75, 1.3, chance) * unit;
  vec2 p = at + along * corner.x * 4.2 * size + vec2(-along.y, along.x) * corner.y * .62 * size;
  float depth = mix(whole.z * .5 + whole.y * sin(a) * .2, chance * .5, away);
  gl_Position = vec4(p / view * vec2(2., -2.) + vec2(-1., 1.), -depth, 1.);
}`;

const fragment = `#version 300 es
precision mediump float;
in vec3 colour;
out vec4 shown;
void main() { shown = vec4(colour, 1.); }`;

function compile(gl: WebGL2RenderingContext): WebGLProgram | null {
  const program = gl.createProgram();
  for (const [type, source] of [[gl.VERTEX_SHADER, vertex], [gl.FRAGMENT_SHADER, fragment]] as const) {
    const shader = gl.createShader(type);
    if (!shader) return null;
    gl.shaderSource(shader, source);
    gl.compileShader(shader);
    gl.attachShader(program, shader);
  }
  gl.linkProgram(program);
  if (gl.getProgramParameter(program, gl.LINK_STATUS)) return program;
  console.error(gl.getProgramInfoLog(program));
  return null;
}

/** The same numbers on every visit, so that the disk always looks the same. */
function dice(): () => number {
  let seed = 20;
  return () => {
    seed = (seed + 0x6d2b79f5) | 0;
    let t = Math.imul(seed ^ (seed >>> 15), 1 | seed);
    t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}

function makeFilings(): Float32Array<ArrayBuffer> {
  const roll = dice();
  const whole = pieces.reduce((sum, piece) => sum + piece.size, 0);
  const data: number[] = [];
  let from = -Math.PI * 0.35;
  pieces.forEach((piece, group) => {
    const sweep = (piece.size / whole) * Math.PI * 2;
    for (let n = 0; n < piece.size * perGigabyte; n += 1) {
      const onRim = roll() < 0.13;
      const radius = onRim ? 0.985 + roll() * 0.015 : Math.sqrt(0.062 + roll() * 0.93);
      const gap = Math.min(0.007 / radius, sweep * 0.2);
      data.push(from + gap + roll() * (sweep - gap * 2), radius, onRim ? roll() : 0.8 + roll() * 0.2, group);
      // Filings lie thicker in the middle of a bar, so its edges stay loose.
      data.push(roll(), 0.5 + (roll() + roll() + roll() - 1.5) * 0.5, roll() * Math.PI, roll());
    }
    from += sweep;
  });
  return new Float32Array(data);
}

/** From the scroll through the scene to a stage, with a rest at each one. */
function stageAt(pin: number): number {
  const part = (from: number, to: number): number => Math.min(1, Math.max(0, (pin - from) / (to - from)));
  return part(0.1, 0.36) + part(0.6, 0.86);
}

/** Draws the disk as filings. Says false when this browser cannot, and the photographs stay. */
export function startFilings(): boolean {
  const scene = document.querySelector<HTMLElement>('.cut');
  const canvas = scene?.querySelector('canvas');
  const place = scene?.querySelector<HTMLElement>('.place');
  const tracks = [...document.querySelectorAll<HTMLElement>('.heaps .track')];
  const gl = canvas?.getContext('webgl2', { alpha: true, antialias: true, powerPreference: 'high-performance' });
  if (!scene || !canvas || !place || tracks.length !== groups || !gl) return false;
  const program = compile(gl);
  if (!program) return false;

  const filings = makeFilings();
  const count = filings.length / 8;
  const attach = (data: Float32Array<ArrayBuffer>): void => {
    gl.bindBuffer(gl.ARRAY_BUFFER, gl.createBuffer());
    gl.bufferData(gl.ARRAY_BUFFER, data, gl.STATIC_DRAW);
  };
  gl.bindVertexArray(gl.createVertexArray());
  attach(new Float32Array([-1, -1, 1, -1, -1, 1, 1, 1]));
  gl.enableVertexAttribArray(0);
  gl.vertexAttribPointer(0, 2, gl.FLOAT, false, 0, 0);
  attach(filings);
  for (const [index, offset] of [[1, 0], [2, 16]] as const) {
    gl.enableVertexAttribArray(index);
    gl.vertexAttribPointer(index, 4, gl.FLOAT, false, 32, offset);
    gl.vertexAttribDivisor(index, 1);
  }
  gl.useProgram(program);
  gl.enable(gl.DEPTH_TEST);
  gl.clearColor(0, 0, 0, 0);
  const uniform = (name: string): WebGLUniformLocation | null => gl.getUniformLocation(program, name);
  const at = { view: uniform('view'), disk: uniform('disk'), bars: uniform('bars'), stage: uniform('stage'), magnet: uniform('magnet'), unit: uniform('unit') };
  gl.uniform1fv(uniform('hot'), pieces.map(piece => (piece.remade ? 1 : 0)));

  let stage = 0;
  let goal = 0;
  let strength = 0;
  let wanted = 0;
  const pointer = { x: 0, y: 0 };
  let running = false;
  let last = 0;

  const measure = (): void => {
    const box = canvas.getBoundingClientRect();
    const ratio = Math.min(2, devicePixelRatio);
    canvas.width = Math.round(box.width * ratio);
    canvas.height = Math.round(box.height * ratio);
    gl.viewport(0, 0, canvas.width, canvas.height);
    gl.uniform2f(at.view, box.width, box.height);
    const spot = place.getBoundingClientRect();
    const radius = Math.min(spot.width / 2, spot.height / 1.63);
    gl.uniform3f(at.disk, spot.left - box.left + spot.width / 2, spot.top - box.top + spot.height / 2 + radius * 0.075, radius);
    gl.uniform1f(at.unit, Math.max(0.52, Math.min(1.25, radius / 400)));
    gl.uniform4fv(at.bars, tracks.flatMap((track, index) => {
      const bar = track.getBoundingClientRect();
      return [bar.left - box.left, bar.top - box.top, bar.width * ((pieces[index]?.size ?? 0) / 118), bar.height];
    }));
    wake();
  };

  const draw = (now: number): void => {
    const step = Math.min(0.05, (now - last) / 1000);
    last = now;
    stage = reducedMotion.matches ? goal : stage + (goal - stage) * (1 - Math.exp(-step * 9));
    strength += (wanted - strength) * (1 - Math.exp(-step * 7));
    gl.uniform1f(at.stage, stage);
    // The labels wait for the steel, so that no word crosses a moving filing.
    scene.toggleAttribute('data-sorted', Math.abs(stage - 1) < 0.02);
    gl.uniform3f(at.magnet, pointer.x, pointer.y, strength);
    gl.clear(gl.COLOR_BUFFER_BIT | gl.DEPTH_BUFFER_BIT);
    gl.drawArraysInstanced(gl.TRIANGLE_STRIP, 0, 4, count);
    // At rest nothing is drawn, so an open page does not use the battery.
    running = Math.abs(goal - stage) > 0.0005 || Math.abs(wanted - strength) > 0.002;
    if (running) requestAnimationFrame(draw);
  };
  function wake(): void {
    if (running) return;
    running = true;
    last = performance.now();
    requestAnimationFrame(draw);
  }

  const follow = (): void => {
    const box = scene.getBoundingClientRect();
    // With reduced motion the disk stays whole, and the list below it draws its own bars.
    const next = reducedMotion.matches ? 0 : stageAt(-box.top / Math.max(1, box.height - innerHeight));
    if (next !== goal || next !== stage) { goal = next; wake(); }
  };
  addEventListener('scroll', follow, { passive: true });
  scene.addEventListener('pointermove', event => {
    if (reducedMotion.matches || event.pointerType === 'touch') return;
    const box = canvas.getBoundingClientRect();
    pointer.x = event.clientX - box.left;
    pointer.y = event.clientY - box.top;
    wanted = 1;
    wake();
  }, { passive: true });
  scene.addEventListener('pointerleave', () => { wanted = 0; wake(); });
  canvas.addEventListener('webglcontextlost', () => scene.removeAttribute('data-filings'));
  reducedMotion.addEventListener('change', () => { wanted = 0; follow(); measure(); });
  scene.dataset['filings'] = '';
  new ResizeObserver(() => requestAnimationFrame(measure)).observe(canvas);
  void document.fonts.ready.then(measure);
  measure();
  follow();
  return true;
}
