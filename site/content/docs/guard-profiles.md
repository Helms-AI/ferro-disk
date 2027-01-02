# Write a guard job

Change what the background guard watches with one small file for each job.

## The jobs you start with

Ten come with the app. Seven are on and three are off, and none of them moves a file until you [raise the mode](guard#choose-how-much-it-may-do).

| Job | What it watches | Starts |
|---|---|---|
| Low-Disk Emergency Brake | Free space below 15%, 10% and 5% | On |
| Runaway Growth Sentinel | A folder growing faster than 5 GB an hour | On |
| Inode & Temp Pressure Guard | Temporary folders with too many files | On |
| Developer Cache Hygiene | Xcode, npm, uv, Homebrew, Go and Gradle caches | On |
| Git Worktree Janitor | Old worktrees that are clean and merged | On |
| Docker & Xcode Simulators | The Docker build cache and unused simulators | On |
| Downloads Installer Sweep | Installers over 14 days old, for apps you already have | On |
| ByteDesk Snapshot Guard | Snapshot folders in `~/.config` | Off |
| Local LLM Models Watch | Local AI models you have not used | Off |
| Tart VM & Scratch Watch | Stopped virtual machines and scratch folders | Off |

## Make your own

Go to **Sentinel**, then **Jobs**, and select **New job**. Start from an example, import a file, or describe what you want in a sentence and check the draft. Your jobs are saved in `~/.config/ferrodisk/sentinel/profiles/`.

## What is in the file

This is the middle of the job that watches developer caches:

```toml
schema_version = 1
id = "dev-cache-hygiene"
name = "Developer Cache Hygiene"
category = "caches"
enabled = true
priority = 20
mode = "observe_only"

[[triggers]]
kind = "path_watch"
path_glob = "~/Library/Caches/{Homebrew,pip,uv,go-build,com.apple.dt.Xcode}"
min_growth_mb = 1024
window_hours = 24

[guards]
min_age_hours = 72
require_no_open_handles = true
exclude_globs = []

[action]
kind = "trash_paths"

[budget]
max_bytes_per_run = 21474836480
max_files_per_run = 50000
cooldown_minutes = 360
```

| Part | What it sets |
|---|---|
| `mode` | `observe_only`, `auto_trash` or `guarded_reclaim` |
| `[[triggers]]` | What to watch, and the limits that wake the job up |
| `[guards]` | How old a file must be, and what to leave out |
| `[action]` | `notify_only`, `trash_paths`, `direct_unlink_cache`, `prune_git_worktrees` or `tool_adapter` |
| `[budget]` | The most one run may take, and how long to wait before the next |

### Limits

A trigger fires when any of its limits is reached. Without a limit, any growth is enough.

| Limit | Fires when the folder |
|---|---|
| `above_size_mb` | Is at least this large, even if it isn't growing |
| `min_growth_mb` | Grew by this much within `window_hours` |
| `min_inode_delta` | Gained this many files and folders within `window_hours` |

`window_hours` is 24 unless you set it. The guard only counts growth it measured itself, so a new job may need some time before a growth limit can fire.

A `notify_only` job never waits for builds, file age or the budget, because it doesn't touch your files. The same alert repeats only after `cooldown_minutes`, and never within 15 minutes.

A job can’t run a command of your choice. `tool_adapter` runs only in Guarded Reclaim, and only accepts cleaners from a fixed list: Homebrew, uv, npm, Go, Docker and Xcode simulators. A job that points at a protected system folder is refused.

## Check it

Ask for a simulation from the app, or from a coding agent with `ferro_sentinel_simulate`.
