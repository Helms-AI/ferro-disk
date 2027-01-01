/** Shows the screen whose name is chosen. */
export function startTour(): void {
  const tour = document.querySelector<HTMLElement>('#tour');
  if (!tour) return;
  const screens = [...tour.querySelectorAll<HTMLElement>('[data-screen]')];
  const show = (name: string): void => { for (const screen of screens) screen.hidden = screen.dataset['screen'] !== name; };
  tour.addEventListener('change', event => { if (event.target instanceof HTMLInputElement) show(event.target.value); });
  show(tour.querySelector<HTMLInputElement>('input:checked')?.value ?? 'map');
}
