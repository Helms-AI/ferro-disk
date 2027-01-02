type Beat = 'first' | 'second' | 'third';

function beatAt(pin: number): Beat {
  return pin < 0.18 ? 'first' : pin < 0.66 ? 'second' : 'third';
}

/** Changes the words at a point in the scroll. The fade then runs on its own, so nobody stops on half-faded text. */
export function startBeats(): void {
  const scene = document.querySelector<HTMLElement>('.cut');
  if (!scene) return;
  const read = (): void => {
    const box = scene.getBoundingClientRect();
    scene.dataset['beat'] = beatAt(-box.top / Math.max(1, box.height - innerHeight));
  };
  addEventListener('scroll', read, { passive: true });
  addEventListener('resize', read);
  read();
}
