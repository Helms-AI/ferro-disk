# Look into unknown folders

Find out what a large folder is when no [recipe](guard-recipes) covers it.

Ask your coding agent: “Use FerroDisk to investigate what else is filling my disk.” The report removes nothing.

## Choose a model first

The investigator asks an AI model, and it doesn’t run until you choose one. There is no standard choice.

| Model | What leaves your Mac | Cost |
|---|---|---|
| Any local Ollama model | Nothing | Free, but it uses several gigabytes of memory while it works |
| Claude Haiku | The facts below, sent to Anthropic | Counts toward your Claude Code usage |
| GPT-6 Luna | The facts below and your global `AGENTS.md` file, sent to OpenAI | Counts toward your Codex usage |

The same model writes playbook drafts. It then gets your goal and folder counts, not paths or names.

Your choice is saved in `~/.config/ferrodisk/sentinel/model.json`. To change it, ask your agent to choose another model.

## What the model sees

- The folder’s path, with `~` in place of your home folder
- Its size, its number of files, and the days since it last changed
- The names and sizes of the eight largest items in it
- The program that is using it, if any
- Facts that FerroDisk checked, such as “Git ignores this build output”

Folder and file names can include client or project names. The model never gets the contents of a file, and it runs without tools, so it can’t open one.

FerroDisk sends nothing about Desktop, Documents, Pictures, Movies, Music, Mail, Messages or cloud folders. They are always your decision.

## How answers are checked

The model picks one of four suggestions. FerroDisk changes the first two to `ask` if the facts don’t support them.

| Suggestion | Meaning | FerroDisk also needs |
|---|---|---|
| `delete_cache` | A program makes or downloads it again | Proof: a cache tag, build output that Git ignores, or a place in a cache folder |
| `trash` | Nothing needs it | No Git project in it or around it |
| `ask` | Your decision | |
| `keep` | A program needs it | |

Both also need a confident answer, a folder that nothing is using, and a folder that is unexplained as a whole. `changed_because` gives the reason for a change.

The descriptions come from an AI model and can be wrong. Check a folder yourself before you remove it.

## Next

[Save your decision](guard-recipes#save-your-decision-about-a-folder), so FerroDisk doesn’t ask about the folder again.
