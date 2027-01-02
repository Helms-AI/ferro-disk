# Every agent tool

All 25 tools in `ferrodisk-mcp` 0.4.0, and whether each one can change anything.

## Look

These only read.

| Tool | What it returns |
|---|---|
| `ferro_get_dossier` | Free space, permissions, the biggest folders and what it has learned |
| `ferro_drill_directory` | The largest items in one folder |
| `ferro_scan_dev_footprints` | Worktrees, build folders, containers, models and Xcode files |
| `ferro_search_large_files` | The largest files under a folder |
| `ferro_find_duplicates` | Files that match byte for byte |
| `ferro_scan_cleanup_strata` | The size of the standard cleanup groups |
| `ferro_scan_apps_and_startup` | Installed apps, and what starts with your Mac |
| `ferro_system_health` | Disk health, encryption, Spotlight, memory and busy processes |
| `ferro_check_apfs_snapshots` | Local Time Machine snapshots |
| `ferro_operation_history` | Receipts from cleanups and rehearsals |
| `ferro_help` | Help, presets and safety rules |

## Clean

| Tool | What it does |
|---|---|
| `ferro_plan_cleanup` | Makes a plan with sizes, refused items and a token. Changes nothing. |
| `ferro_execute_cleanup` | Carries out a plan. A rehearsal unless told otherwise. |

Plan with a list of `paths`, or with one `preset`: `dev_caches`, `system_caches`, `logs`, `xcode_derived`, `stale_merged_worktrees`, `build_artifacts` or `safe_sweep`.

## Look after the Mac

| Tool | What it does |
|---|---|
| `ferro_maintenance_action` | Checks permissions, opens System Settings, clears the DNS cache, or rehearses thinning snapshots |
| `ferro_memory_manage` | Reads what it has learned, or marks a folder to keep or to clean |

## Run the background guard

| Tool | What it does | Can change things |
|---|---|---|
| `ferro_sentinel_status` | Shows if the guard runs, and how much space is left | No |
| `ferro_sentinel_recipes` | Checks this Mac against the [recipes](guard-recipes) for known space users, and saves which ones may clean by themselves | Yes, if you allow a recipe: the guard then deletes its files for good |
| `ferro_sentinel_investigate` | Asks the AI model you chose about [large folders that no recipe covers](guard-investigate). Never removes files. | Yes, only your choice of model |
| `ferro_sentinel_simulate` | Rehearses one job or all of them | No |
| `ferro_sentinel_generate_profile` | Drafts a job from a sentence. Doesn’t save it. | No |
| `ferro_sentinel_profiles` | Lists, makes, changes or deletes [jobs](guard-profiles) | Yes |
| `ferro_sentinel_playbooks` | Sorts Git worktrees into groups, and drafts new ways to sort them. Never removes files. | Yes, only its own settings and drafts |
| `ferro_sentinel_proposals` | Lists suggestions, and approves or dismisses them | Yes, with `confirm` |
| `ferro_sentinel_service` | Turns the guard on or off | Yes, with `confirm` |

## Try one without an agent

The server reads one JSON message a line, so you can test it in a terminal:

```sh
echo '{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"ferro_help","arguments":{}}}' | ~/.local/bin/ferrodisk-mcp
```
