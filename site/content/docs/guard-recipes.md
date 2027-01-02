# Check known space users

See which caches, AI models, backups and other known items fill this Mac, and what you lose if you remove them.

Ask your coding agent: “Use FerroDisk recipes to show what is over its limit.” The report removes nothing, and no recipe cleans up by itself yet.

## What comes with the app

There are 36 recipes. Each one names its folders, a size limit, and what you lose.

| Area | Can be cleaned | Always your decision |
|---|---|---|
| Languages | .NET packages, C and C++ compiler caches, Composer, Deno, Go, Gradle, Hex, Node.js packages, Python packages, Rust, Swift packages, uv | Maven, npx tools |
| Developer tools | Android build cache, CocoaPods, Homebrew, Visual Studio Code, Xcode build data | Android emulators, Docker, JetBrains IDEs, OrbStack, Simulators, Test browsers, Virtual machines, Xcode archives, Xcode device support |
| AI | None | Coding agent sessions, Hugging Face models, LM Studio models, Ollama models |
| General | None | App logs, Downloads, iPhone and iPad backups, Trash |

“Can be cleaned” means that a tool can rebuild or download the files again. “Always your decision” means that you could lose something, or that other tools would stop working.

## What the report says

| State | Meaning |
|---|---|
| `over_limit` | It is over its limit, and nothing is using it |
| `busy` | It is over its limit, but a program is using it |
| `under_limit` | It is below its limit |
| `unmeasured` | FerroDisk has no size for at least one of its folders |

Sizes come from the saved disk index, so a recent change may be missing.

## Make your own

Save a file in `~/.config/ferrodisk/sentinel/recipes/`. Use the `id` of a recipe that comes with the app to replace it.

```toml
schema_version = 1
id = "render-output"
name = "Render output"
area = "tools"
treatment = "ask"
above_size_mb = 20480
paths = ["~/Movies/Renders"]
busy = ["Blender"]
note = "You have to render these files again."
```

| Key | What it sets |
|---|---|
| `area` | `languages`, `tools`, `ai` or `system` |
| `treatment` | `clean` or `ask` |
| `above_size_mb` | The size limit |
| `paths` | Exact folders. Wildcards are not allowed. |
| `rules` | Cleanup rules that come with the app, such as `dev.go-cache`. They supply the folders. |
| `busy` | Programs that must not be running |
| `cleaner` | The tool’s own cleaner, from a fixed list such as `uv_cache` |
| `note` | What you lose, in one sentence |

Use `ask` for your own folders. `clean` needs a verified rule or a cleaner from the fixed list, and at least one program in `busy`. A recipe can’t contain a command.

If a file has a mistake, FerroDisk leaves it out and the report says why.
