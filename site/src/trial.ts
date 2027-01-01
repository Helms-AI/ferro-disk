interface Piece {
  readonly name: string;
  readonly path: string;
  readonly size: number;
}

/** A sample disk. The sizes are made up; the refusals follow FerroDisk's own list of protected folders. */
const pieces: readonly Piece[] = [
  { name: 'macOS', path: '/System', size: 24 },
  { name: 'Photos', path: '~/Pictures', size: 118 },
  { name: 'Xcode builds', path: '~/Library/Developer/Xcode/DerivedData', size: 61 },
  { name: 'Containers', path: '~/Library/Containers/com.docker.docker', size: 74 },
  { name: 'Package cache', path: '~/.npm/_cacache', size: 19 },
  { name: 'Projects', path: '~/Code', size: 92 },
  { name: 'Downloads', path: '~/Downloads', size: 47 }
];
const refused = ['/System', '/usr', '/bin', '/sbin', '/Library/Apple', '/var/db', '/var/vm'];
const isRefused = (path: string): boolean => refused.some(root => path === root || path.startsWith(`${root}/`));

type Stage = 'pick' | 'rehearsed' | 'moved';

function find<T extends Element>(selector: string, type: new () => T): T {
  const element = document.querySelector(selector);
  if (!(element instanceof type)) throw new Error(`missing ${selector}`);
  return element;
}

const ring = (from: number, to: number, inner: number, outer: number): string => {
  const at = (angle: number, radius: number): string => `${(Math.cos(angle) * radius).toFixed(2)} ${(Math.sin(angle) * radius).toFixed(2)}`;
  const big = to - from > Math.PI ? 1 : 0;
  return `M${at(from, outer)}A${outer} ${outer} 0 ${big} 1 ${at(to, outer)}L${at(to, inner)}A${inner} ${inner} 0 ${big} 0 ${at(from, inner)}Z`;
};

export function startTrial(): void {
  const disk = find('#disk', SVGSVGElement);
  const total = find('#total', HTMLOutputElement);
  const what = find('#what', HTMLSpanElement);
  const list = find('#picked', HTMLUListElement);
  const says = find('#says', HTMLParagraphElement);
  const next = find('#next', HTMLButtonElement);
  const again = find('#again', HTMLButtonElement);
  const picked = new Set<Piece>();
  const shapes = new Map<Piece, SVGGElement>();
  let stage: Stage = 'pick';

  const whole = pieces.reduce((sum, piece) => sum + piece.size, 0);
  let angle = -Math.PI / 2;
  for (const piece of pieces) {
    const sweep = (piece.size / whole) * Math.PI * 2;
    const middle = angle + sweep / 2;
    const group = document.createElementNS('http://www.w3.org/2000/svg', 'g');
    group.setAttribute('role', 'button');
    group.setAttribute('tabindex', '0');
    group.setAttribute('aria-pressed', 'false');
    group.setAttribute('aria-label', `${piece.name}, ${piece.size} GB`);
    group.style.setProperty('--x', Math.cos(middle).toFixed(3));
    group.style.setProperty('--y', Math.sin(middle).toFixed(3));
    const path = document.createElementNS('http://www.w3.org/2000/svg', 'path');
    path.setAttribute('d', ring(angle + 0.012, angle + sweep - 0.012, 58, 170));
    group.append(path);
    // Words sit on a wide piece and beside a thin one.
    const isThin = sweep <= 0.35;
    const reach = isThin ? 182 : 118;
    piece.name.split(' ').forEach((word, index, words) => {
      const text = document.createElementNS('http://www.w3.org/2000/svg', 'text');
      text.setAttribute('x', (Math.cos(middle) * reach).toFixed(1));
      text.setAttribute('y', (Math.sin(middle) * reach + 4 + (index - (words.length - 1) / 2) * 14).toFixed(1));
      if (isThin) {
        text.setAttribute('class', 'outside');
        text.style.textAnchor = Math.cos(middle) < 0 ? 'end' : 'start';
      }
      text.textContent = word;
      group.append(text);
    });
    const choose = (): void => toggle(piece);
    group.addEventListener('click', choose);
    group.addEventListener('keydown', event => {
      if (event.key === 'Enter' || event.key === ' ') { event.preventDefault(); choose(); }
    });
    shapes.set(piece, group);
    disk.append(group);
    angle += sweep;
  }

  function toggle(piece: Piece): void {
    if (stage === 'moved') return;
    stage = 'pick';
    if (isRefused(piece.path)) {
      const shape = shapes.get(piece);
      shape?.classList.remove('refused');
      void shape?.getBoundingClientRect();
      shape?.classList.add('refused');
      says.textContent = `Refused. ${piece.path} is a protected folder.`;
      return;
    }
    if (!picked.delete(piece)) picked.add(piece);
    says.textContent = picked.size === 0 ? 'Choose a piece of the disk.' : 'This is a plan. Nothing has moved.';
    draw();
  }

  function draw(): void {
    const size = [...picked].reduce((sum, piece) => sum + piece.size, 0);
    total.textContent = `${size} GB`;
    what.textContent = stage === 'moved' ? 'moved to the Trash' : picked.size === 0 ? 'Nothing picked yet' : 'in the plan';
    list.replaceChildren(...[...picked].map(piece => {
      const item = document.createElement('li');
      const path = document.createElement('code');
      path.textContent = piece.path;
      const amount = document.createElement('span');
      amount.textContent = `${piece.size} GB`;
      item.append(path, amount);
      return item;
    }));
    for (const [piece, shape] of shapes) {
      const chosen = picked.has(piece);
      shape.setAttribute('aria-pressed', String(chosen));
      shape.classList.toggle('moved', chosen && stage === 'moved');
    }
    next.disabled = picked.size === 0;
    next.hidden = stage === 'moved';
    next.textContent = stage === 'rehearsed' ? 'Move to Trash' : 'Rehearse the plan';
    again.hidden = stage !== 'moved';
  }

  next.addEventListener('click', () => {
    if (stage === 'pick') {
      stage = 'rehearsed';
      says.textContent = 'Rehearsal passed. Still nothing has moved. Confirm to go on.';
      draw();
      return;
    }
    stage = 'moved';
    says.textContent = 'Done. The files are in the Trash, and the receipt is saved.';
    draw();
    again.focus();
  });
  again.addEventListener('click', () => {
    picked.clear();
    stage = 'pick';
    says.textContent = 'Choose a piece of the disk.';
    draw();
  });
}
