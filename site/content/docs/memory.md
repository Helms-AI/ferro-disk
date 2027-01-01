# Teach it what to keep

FerroDisk remembers your decisions on your Mac, so it doesn’t ask about the same folder twice.

Go to **Settings**, then **Memory**.

## Keep, or clean first

- **Keep** a folder and FerroDisk stops suggesting it. Cleanup refuses it, in the app and from a coding agent.
- **Prefer to clean** a folder and it comes up first.

After you approve the same kind of cleanup twice, FerroDisk writes a rule for it. Protected folders never get a rule.

## What it remembers

- How the size of your folders changed in the last 90 days.
- Where your projects are.
- What you chose to keep or clean.

## Where it is stored

Everything stays on your Mac:

| File | What is in it |
|---|---|
| `~/Library/Application Support/FerroDisk` | Sizes, choices and receipts |
| `~/.config/ferrodisk/learned-rules.toml` | The rules it wrote from your approvals |

Delete one line with the button beside it, or select **Reset Learned Profile** to forget everything.
