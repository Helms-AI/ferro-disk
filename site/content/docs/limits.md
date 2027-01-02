# Known limits

What FerroDisk doesn’t do yet.

- **The download is for Apple silicon.** There is none for Intel Macs, and nobody has tested FerroDisk on one.
- **It is only for Mac.** macOS 14 or later.
- **Moving to the Trash doesn’t free space.** You get the space when you empty it.
- **Space can take a while to appear.** Time Machine keeps local snapshots, and macOS clears them when it needs to. `ferro_check_apfs_snapshots` lists them.
- **Sizes don’t match Finder exactly.** FerroDisk counts [the space files really take](disk-map#sizes-count-what-the-disk-really-uses). Copies made by duplicating a file in Finder can share space, so deleting one may free less than it says.
- **Cleaning a cache can slow you down once.** The next build or download has to fill it again.

Found something else? [Open an issue](https://github.com/Helms-AI/ferro-disk/issues).
