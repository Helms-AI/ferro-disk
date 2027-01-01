# Clear developer files

Find what your tools made and can make again, and leave your work alone.

## What FerroDisk looks for

| Kind | Examples | How you get it back |
|---|---|---|
| Xcode | DerivedData, simulators, device support, archives | Xcode builds it again. **Archives are not rebuilt.** |
| Rust | `target/` beside a `Cargo.toml` | `cargo build` |
| Swift packages | `.build/` beside a `Package.swift` | `swift build` |
| Node | `node_modules/`, `.next/`, `dist/` beside a `package.json` | Install or build again |
| Python | `.venv/` beside a `pyproject.toml`, `requirements.txt` or `setup.py` | Make it again with `uv` or `venv` |
| Gradle | `.gradle/` beside a Gradle build file | The next Gradle sync |
| CocoaPods | `Pods/` beside a `Podfile` | `pod install` |
| Containers | Docker, OrbStack, Colima, UTM | Pull or build again. **Data in volumes is not rebuilt.** |
| Models | Ollama, Hugging Face, LM Studio | Download again |

A folder only counts as a build folder when the project file is beside it. A folder of your own that happens to be called `target` is left out.

## Git worktrees

Extra [worktrees](https://git-scm.com/docs/git-worktree) fill a disk quickly, because each one has its own build folders. FerroDisk checks each one with Git, without changing it, and protects three kinds:

- Worktrees with changes you have not committed.
- Worktrees with commits that are not merged.
- Worktrees on a main branch, such as `main` or `develop`.

## Where to do this

- In the app, select **AI** and ask what is using your space.
- From a coding agent, use [`ferro_scan_dev_footprints`](agent-tools#look).
- For the usual caches, use [Deep Cleanup](first-cleanup).
