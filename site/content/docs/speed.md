# How fast it is

Measurements from the project’s own record, and what they mean for your Mac.

| What | Result |
|---|---|
| Looking for large files | 1.36 million files in 6.86 seconds |
| Measuring a disk for the map | 2.11 million files in 12.58 seconds |
| Comparing duplicates in Downloads | 11.55 GB in 0.83 seconds, on a second run |
| Stopping a scan | Under half a millisecond |
| Waiting in the background | 0.0% of the processor, 38 MB of memory |

These come from one Mac. Yours will differ with the age of the disk, the number of files and what else is running. The first scan after a restart is slower, because nothing is in memory yet.

The full record is in the [benchmark ledger](https://github.com/Helms-AI/ferro-disk/blob/main/OPTIMIZATION_LEDGER.md).

## Why it is quick

- It asks macOS for a whole folder of file sizes at once, instead of one file at a time.
- Several workers share the folders, and a worker that runs out takes work from another.
- For duplicates, it compares a small part of each file first, and reads the whole file only when those match.

## Make a slow scan faster

- Turn on [Full Disk Access](permissions), so macOS doesn’t refuse folders one by one.
- Scan a folder instead of the whole disk.
- Leave out network disks.
