# Your first cleanup

Rehearse a cleanup, read the receipt, then do it for real.

## 1. Rehearse

Open **Settings**, then **Safety**, and set **Deletion Mode** to **Dry-Run Only**. In this mode no button in the app can move a file.

![The Safety settings. Deletion Mode is set to Dry-Run Only, and protected system paths are always on.](/images/app-safety.avif)

## 2. Choose what to clean

Go to **Storage**, then **Deep Cleanup**. FerroDisk measures four groups when the app opens:

| Group | What is in it | Starts |
|---|---|---|
| Developer & Build Caches | Xcode builds, simulators, Cargo, Homebrew, npm, pnpm, uv and pip | On |
| System & App Caches | Temporary files that apps and browsers keep for you | On |
| Diagnostic & Crash Logs | Old logs and crash reports | On |
| Downloads & Trash Bins | Old installers, and what is already in the Trash | Off |

![Deep Cleanup with four groups and a switch for each. The button says how much space they hold together.](/images/app-cleanup.avif)

Open a group with its arrow to see each folder. Turn off anything you want to keep.

## 3. Read the receipt

Select **Preview Reclaim**, then **Preview it**. Nothing moves. Go to **Activity** to see the receipt.

![The Activity screen with a dry run selected. It says that nothing was moved.](/images/app-receipt.avif)

It says **Nothing was moved**, and how many items a real run would move. Dry runs don’t count in the total above the list.

## 4. Do it for real

Set **Deletion Mode** back to **Move to Trash**. The button now says **Reclaim**. Your files go to the Trash, where you can still put them back.

**You get the space when you empty the Trash.** Until then the files are still on your disk.

## Next

- See [where the rest of your space went](disk-map).
- Read [what FerroDisk refuses to touch](safety).
