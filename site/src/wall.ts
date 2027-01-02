/** The lamp follows a mouse or pen, and warms the pieces it passes. The button lights the whole wall, for touch and keyboard. */
export function startWall(): void {
  const wall = document.querySelector<HTMLElement>('#wall');
  const heat = wall?.querySelector<HTMLElement>('.heat');
  const lamp = document.querySelector<HTMLButtonElement>('#lamp');
  if (!wall || !heat || !lamp) return;
  wall.addEventListener('pointermove', event => {
    // A finger on the picture scrolls the page.
    if (event.pointerType === 'touch') return;
    const box = heat.getBoundingClientRect();
    heat.style.setProperty('--x', `${Math.round(event.clientX - box.left)}px`);
    heat.style.setProperty('--y', `${Math.round(event.clientY - box.top)}px`);
  }, { passive: true });
  lamp.addEventListener('click', () => {
    const all = lamp.getAttribute('aria-pressed') !== 'true';
    lamp.setAttribute('aria-pressed', String(all));
    wall.toggleAttribute('data-lit', all);
  });
}
