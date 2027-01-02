# Check known space users

See which caches, AI models, backups and other known items fill this Mac, and what you lose if you remove them.

In the app, go to **Sentinel**, then **Overview**. The list starts with what is over its limit. Select a row to see its folders and what you lose.

Or ask your coding agent: “Use FerroDisk recipes to show what is over its limit.” The report removes nothing. A recipe cleans up by itself only after you [allow it by name](#let-a-recipe-clean-by-itself).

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

## Let a recipe clean by itself

> This **deletes files for good**, without using the Trash.

Every recipe starts switched off, including those that an update adds. To allow one:

1. Turn on the [background guard](guard) and set it to **Guarded Reclaim**.
2. In **Sentinel > Overview**, select the recipe, then **Let Sentinel clean this…**, and confirm. Or name it to your coding agent: “Let the FerroDisk recipe `node` clean by itself.”

Your answer covers only the folders the recipe names at that time. If an update adds a folder or changes how the recipe cleans, it stops cleaning by itself. You get a reminder, at most once a week, until you allow it again or stop it.

Only recipes marked “Can be cleaned” can be allowed. To end it, stop it in the same place or ask your agent.

The guard checks allowed recipes about every 10 minutes. It cleans one only if all of these are true:

- It is over its limit.
- None of its programs is running, and no file in it is open.
- You have not asked FerroDisk to keep the folder, or anything in it.
- The folder is not in a [protected place](safety) or a synced folder, and no link leads to it.
- It was not cleaned in the last 24 hours, and its size was measured after that.

It checks your settings, the folders you keep and the running programs again before each folder, so a change you make during a cleanup counts at once. If FerroDisk can't read your settings or your kept folders, it cleans nothing.

It empties the folder and keeps the folder itself. If the recipe names the tool’s own cleaner, that cleaner runs instead. You get a notification, and the cleanup appears in your history. The space it reports is the change in free space, so other programs can make it a little off.

## Save your decision about a folder

When the [investigator](guard-investigate) finds a folder, tell your agent what to do with it. FerroDisk saves your answer as a recipe and doesn’t ask again.

| Answer | What happens |
|---|---|
| `keep` | FerroDisk never mentions it |
| `ask` | The report shows it when it is over the limit, which is 10 GB unless you choose another |
| `clean` | The guard may clean it by itself, under the rules above |

`clean` works only if FerroDisk can prove that the folder is a cache. Being ignored by Git is not enough: the folder also needs a usual build name, such as `node_modules` or `dist`, because Git ignores private data too. It checks the proof again before each cleanup.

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
| `treatment` | `clean`, `ask` or `keep` |
| `above_size_mb` | The size limit |
| `paths` | Exact folders. Wildcards are not allowed. |
| `rules` | Cleanup rules that come with the app, such as `dev.go-cache`. They supply the folders. |
| `busy` | Programs that must not be running |
| `cleaner` | The tool’s own cleaner, from a fixed list such as `uv_cache` |
| `proof` | What shows that your own folder is a cache: `cache_tag`, `build_output` or `in_cache_folder` |
| `note` | What you lose, in one sentence |

Use `ask` for your own folders. `clean` needs a verified rule, a cleaner from the fixed list or a `proof`, and at least one program in `busy`. A recipe can’t contain a command.

If a file has a mistake, FerroDisk leaves it out and the report says why.
