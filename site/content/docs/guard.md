# Turn on the background guard

Let FerroDisk watch the disk while you work, and tell you before it fills up.

The guard is called **Sentinel Disk Protector** in the app. **It is off until you turn it on.**

![The guard with its list of jobs. The guard is off, and every job is set to Observe & Alert.](/images/app-sentinel.avif)

## Turn it on

1. Go to **Sentinel**, then **Overview**.
2. Leave the mode on **Observe & Alert**.
3. Turn on the switch. macOS may ask you to allow it in Login Items.

## Get notifications

The guard sends a macOS notification when a job finds something or space runs low. macOS asks for permission the first time. Change it later in **System Settings**, under **Notifications**.

## Choose how much it may do

| Mode | What it may do |
|---|---|
| Observe & Alert | Only tells you. Nothing moves. This is the setting you start with. |
| Auto-Trash Safe | Moves files that pass every check to the Trash. |
| Guarded Reclaim | Can also **delete caches for good**, without using the Trash. |

The mode at the top is the most that any job may do. A job can be set lower, never higher.

> Guarded Reclaim is the one place where FerroDisk deletes without the Trash. Use it only for caches that your tools can rebuild. Jobs that run a tool’s own cleaner, such as `docker builder prune` or `brew cleanup`, also delete for good, so they run only in this mode. So do the [recipes you allow](guard-recipes#let-a-recipe-clean-by-itself).

## Try a job first

Go to **Sentinel**, then **Jobs**. Select a job and **Try it**, or select **Try without changes** for all of them. You see what each job would do today, and nothing moves.

## Put a playbook on trial

A playbook sorts your Git worktrees into groups and says what it would do with each. Playbooks only report. Nothing is removed.

1. Go to **Sentinel**, then **Playbooks**, and select **Start Trial**.
2. Open a group and select **Agree** or **Keep** beside a folder. You can also do nothing: FerroDisk notices when you go back to a suggested folder or remove it yourself.
3. If two or more suggestions were wrong in the same way, select **Use This Answer** to change the playbook.

A trial passes after 14 days with at least five right suggestions and no more than one wrong for every ten right. Changing an answer starts the 14 days again. The guard must be on for checks to run while FerroDisk is closed.

## What happens before it touches a file

Nine steps run in order. If one fails, the file stays.

1. Something happened that is worth looking at, such as low space or fast growth.
2. A job that is turned on covers the file.
3. That job has not just run.
4. The file is not in a [protected place](safety).
5. You have not asked FerroDisk to keep it.
6. It is not in iCloud or another synced folder.
7. No app has it open.
8. If it is a Git worktree, it is clean and merged.
9. The job is still under its limit for this run. A receipt is saved.

## Next

Change the jobs, or write your own, in [Guard jobs](guard-profiles).
