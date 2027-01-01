# Install FerroDisk

Build the app on your own Mac with one command. There is no ready-made download yet.

## What you need

- macOS 14 or later.
- Xcode or the Xcode command line tools, with Swift 6.
- Git.

## Build and open it

```sh
git clone https://github.com/Helms-AI/ferro-disk && cd ferro-disk && ./install.sh && open dist/FerroDisk.app
```

The build takes about a minute on a recent Mac. The app ends up in `dist/FerroDisk.app`, and you can drag it to your Applications folder.

## What the installer changes

The installer does more than build the app. It also sets up the [tool server for coding agents](agents):

1. It builds and signs `dist/FerroDisk.app`.
2. It copies `ferrodisk-mcp` to `~/.local/bin`.
3. It adds `ferrodisk` to the settings of every coding agent it finds on your Mac, and leaves your other servers alone.

The last lines tell you what it registered:

```
Registered 3/3 detected harnesses:
  [OK] Claude Code (claude): registered
  [OK] OpenAI Codex (codex): registered
  [OK] Cursor (cursor): registered
Done.
```

The app does steps 2 and 3 itself the first time it opens, and again after some updates. If you don’t want your agents to have these tools, [take them out](agents#take-the-tools-out-again).

## Installer options

| Option | What it does |
|---|---|
| `--applications` | Also copies the app to `/Applications`. It replaces any FerroDisk that is already there. |
| `--skip-build` | Packages the last build again without compiling. |
| `FERRO_CODESIGN_IDENTITY=-` | Signs the app for this Mac only. Without it, the installer uses your Developer ID if you have one. |

## Update

```sh
cd ferro-disk && git pull && ./install.sh
```

## Remove it

Take the tools out of your coding agents first, then delete the files:

```sh
~/.local/bin/ferrodisk-mcp uninstall && rm ~/.local/bin/ferrodisk-mcp
```

Then move `FerroDisk.app` to the Trash. Its records are in `~/Library/Application Support/FerroDisk` and `~/.config/ferrodisk`. Delete those two folders if you want nothing left. If you turned on the [background guard](guard), turn it off in the app before you remove it.
