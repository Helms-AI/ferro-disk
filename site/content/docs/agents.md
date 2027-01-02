# Use FerroDisk from a coding agent

Let a coding agent find what fills your disk, and keep the decision to clean for yourself.

## Connect it

The [installer](install) does this for you. To do it again, for example after you add a new agent:

```sh
~/.local/bin/ferrodisk-mcp install
```

It knows Claude Code, Codex, Antigravity, Gemini CLI, Cursor, Kiro, GitHub Copilot, OpenCode, Windsurf and Zed. Your other servers stay as they are. Add `--dry-run` to see the changes first.

To check what is connected:

```sh
~/.local/bin/ferrodisk-mcp status
```

## Add it by hand

For an agent that isn’t in the list, add this to its MCP settings. Use the full path, because many agents don’t understand `~`:

```json
{
  "mcpServers": {
    "ferrodisk": {
      "command": "/full/path/to/.local/bin/ferrodisk-mcp",
      "args": []
    }
  }
}
```

## Ask for something

Start with one of these:

- “My Mac is nearly full. What can go safely?”
- “Which of my projects have old build folders?”
- “Find duplicates in Downloads, and show me before you move any.”

## A cleanup takes two steps

An agent can’t go straight to moving files. This is a real run on a folder of sample files:

```
ferro_plan_cleanup      paths: old-portfolio/node_modules, Weather-abc, /System/Library/Fonts
                        2 items, 543 MB
                        refused: /System/Library/Fonts, “Protected macOS system path”
                        plan_token: plan_e039fb5a81d0433a

ferro_execute_cleanup   plan_token: plan_e039fb5a81d0433a
                        status: Dry Run, nothing moved

ferro_execute_cleanup   plan_token: plan_e039fb5a81d0433a, dry_run: false
                        refused: “Live Trash execution requires both dry_run=false and confirm=true.”
```

- A plan is good for 10 minutes.
- It can be rehearsed as often as you like, but carried out only once.
- The agent has to send `confirm: true`. **It is the agent that sends it, so tell yours to ask you first,** and keep its own permission prompts on.
- Files go to the Trash, never straight to deletion.

## Ready-made instructions

Agents that support MCP prompts also get five playbooks:

| Playbook | What it walks through |
|---|---|
| `ferro_low_disk_rescue` | What to do when the disk is nearly full |
| `ferro_dev_environment_cleanup` | Worktrees, build folders, containers and models |
| `ferro_duplicate_cleanup` | Finding copies and keeping one of each |
| `ferro_system_health_audit` | A check of the whole Mac |
| `ferro_unaccounted_space_detective` | Space that no folder seems to explain |

## Take the tools out again

```sh
~/.local/bin/ferrodisk-mcp uninstall
```

This removes `ferrodisk` from every agent’s settings. It leaves the program in `~/.local/bin`.

**Keep that program if you still use the app.** When it is missing, the app puts it back the next time it opens, and connects your agents again. An update of the app can do the same.
