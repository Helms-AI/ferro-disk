# Remove duplicate files

Find files that are exactly the same, and keep one of each.

Go to **Files**, then **Duplicates**, and select **Scan**. Then choose a file in the list to see its copies.

![Two copies of one archive. The newest is marked Kept and the other is ticked.](/images/app-duplicates.avif)

## What counts as a duplicate

Two files are duplicates only when every byte matches. FerroDisk compares part of each file first, then a SHA-256 fingerprint of the whole file. Two photos that only look alike are never grouped. Names don’t matter.

## Choose which copy to keep

| Rule | Keeps |
|---|---|
| Keep newest | The copy that changed last |
| Keep oldest | The copy that changed first |
| Keep shortest path | The copy nearest the top of your folders |

The rule marks every other copy in the group for the Trash, and always keeps one. You can’t mark copies one by one. To keep a particular copy, pick the rule that keeps it, or move the others yourself in Finder.

## Two things to know

- Small files are left out at first. Change **200 KB or more** to include them.
- Some apps need their own copy of a file. Be careful with duplicates inside app folders and projects.
