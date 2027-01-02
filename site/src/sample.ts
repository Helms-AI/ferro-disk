export interface Piece {
  readonly name: string;
  readonly path: string;
  /** In gigabytes. */
  readonly size: number;
  /** A tool can make these files again. */
  readonly remade?: true;
}

/** A sample disk. The sizes are made up; the refusals follow FerroDisk's own list of protected folders. */
export const pieces: readonly Piece[] = [
  { name: 'macOS', path: '/System', size: 24 },
  { name: 'Photos', path: '~/Pictures', size: 118 },
  { name: 'Xcode builds', path: '~/Library/Developer/Xcode/DerivedData', size: 61, remade: true },
  { name: 'Containers', path: '~/Library/Containers/com.docker.docker', size: 74 },
  { name: 'Package cache', path: '~/.npm/_cacache', size: 19, remade: true },
  { name: 'Projects', path: '~/Code', size: 92 },
  { name: 'Downloads', path: '~/Downloads', size: 47 }
];
