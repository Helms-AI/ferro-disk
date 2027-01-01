/** The line between the cold wall and the heated one. The slider moves it, and so does a mouse or pen over the picture. */
export function startWall(): void {
  const wall = document.querySelector<HTMLElement>('#wall');
  const pull = document.querySelector<HTMLInputElement>('#pull');
  if (!wall || !pull) return;
  const draw = (): void => wall.style.setProperty('--at', `${pull.value}%`);
  pull.addEventListener('input', draw);
  wall.addEventListener('pointermove', event => {
    // A finger on the picture scrolls the page. The slider below is for touch.
    if (event.pointerType === 'touch') return;
    const box = wall.getBoundingClientRect();
    pull.value = String(Math.round(((event.clientX - box.left) / box.width) * 100));
    draw();
  });
  draw();
}
