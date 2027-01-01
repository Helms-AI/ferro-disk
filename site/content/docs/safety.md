# What FerroDisk won’t touch

Some places are always refused, in the app, from an agent and in the background.

## Refused, with everything inside

- `/System`, `/usr`, `/bin` and `/sbin`
- `/Library/Apple`
- `/var/db` and `/var/vm`, also under `/private`

A link that leads to one of these is refused too, because FerroDisk checks where it really goes.

## Refused as a whole

You can clean things inside these, but never the folder itself:

- The top of the disk, `/`
- `/Applications`
- Your home folder
- Your Downloads folder
- The Trash

You can’t turn this off. Settings show it as **On · Protected**.

## Also left alone

- Folders you marked to [keep](memory).
- Worktrees with work that is not committed or not merged.
- In the background only: synced folders such as iCloud, and files that an app has open.

## Where files go

| Who cleans | Where files go |
|---|---|
| You, in the app | The Trash |
| A coding agent | The Trash |
| The background guard, in Auto-Trash Safe | The Trash |
| The background guard, in Guarded Reclaim | Caches can be **deleted for good** |
| A tool’s own cleaner, run by the guard | **Deleted for good** by that tool |

The guard is off until you turn it on, and starts by only telling you things. See [how much it may do](guard#choose-how-much-it-may-do).

## Put something back

Open the Trash, select the file, and choose **Put Back** from the File menu. This works until you empty the Trash.

## Receipts

Every cleanup and rehearsal adds a receipt to `~/Library/Application Support/FerroDisk`. In **Activity** you can copy the list or export it.
