# Changelog

All notable changes to FerroDisk are documented in this file.

## [Unreleased]

## [0.6.0] - 2027-01-02

### Added
- FerroDisk follows the optional style file of an installed theme: menus and sheets, shadows, corners, borders, hovered, pressed and selected items, links, text, headings, icons, motion and chart colors. A change to the file shows at once. Without a style file, FerroDisk keeps its look.
- **Settings > Appearance** says why a style file is not used. The theme itself keeps working.

### Changed
- FerroDisk uses Ferro UI 0.10.0.
- Every prompt and search box has the same thin gray outline while you type, in every theme.

## [0.5.0] - 2027-01-02

### Added
- The develop build of this product can start with a copy of your data.
- Recipes for known space users, playbooks on trial and investigations of large unknown folders.
- Previews with their own name, icon, data, settings and background services. They run beside the normal app.
- Recipes can clean up by themselves. Each one stays off until you allow it by name, and the guard must be in Guarded Reclaim.
- Your decision about a folder can be saved as a recipe.
- **Sentinel > Overview** shows what fills this disk: the size and limit of each known space user, its folders, and what you lose if it is deleted. You can allow or stop automatic cleaning there.
- **Sentinel > Jobs** shows what each job watches, what it may do to your files, and what must be true first.

### Changed
- **System > Apps** is a list that shows when you last used each app. The headline says how many apps you have and how much they take.
- **Duplicates**, **Disk Sunburst**, the AI panel and **Settings** use plain words. The path in Disk Sunburst starts at your home folder and always shows the current folder.
- The Sentinel screen says in plain words what each mode does to your files. **Try without changes** replaces **Simulate** and is now in **Jobs**.
- In Sentinel, **Profiles** is now **Jobs**, **Proposals** is **Suggestions**, and **Activity** is **Log**.
- FerroDisk comes with nine jobs that suit any Mac. **Tart Virtual Machines** replaces **Tart VM & Scratch Watch**, and **ByteDesk Snapshot Guard** is gone. If you changed one of the old jobs, your copy stays.
- A job that you describe with the word “snapshot” watches the folder you name. If you name none, the draft asks you to change its placeholder.
- **System > Startup** is one list with a search. It says what starts each item, and when.
- **Deep Cleanup** opens the largest category first, and says that space is only free once you empty the Trash.
- **System > Processes** asks before it tells a process to quit, and says afterwards if it did. You choose the process first.
- **System > Health** says in one sentence if something needs a look. The drive has its own card.
- **Activity** groups entries by day and says what happened to your files.
- **Large Files** says what it found in one sentence, and when the list is cut off.
- Playbook drafts use the AI model you chose. FerroDisk no longer picks one.
- The app, its helpers and the plugin report one version. Before, some said 0.4.0 and others 0.4.1.
- The app is named FerroDisk in the Dock and menus, not FERRO.
- `ferro-kit` builds and checks every release.
- An installed theme now changes corners, spacing, motion, fonts and status colors across the app, not only the main colors. A theme with square corners is square everywhere.
- Disk Sunburst, app footprints and activity charts use the theme's chart colors. Each folder in the sunburst matches the color of its bar in the list.

### Fixed
- **Apps**, **Large Files** and **Duplicates** no longer choose the first item for you. **Move to Trash** works only on something you chose.
- **Apps** asks you to quit an open app before you move it to the Trash.
- An app without a record of its last use no longer counts as unused, or says “Never opened”.
- **Settings > Safety** no longer says that apps can’t be moved, or that nothing is ever deleted for good. Sentinel can do that in Guarded Reclaim.
- The app shows the right number of agent tools.
- Small red words and links are readable in the dark Ferro theme. They are now coral. Icons, fills, borders and large numbers keep the red accent.
- **Deep Cleanup** no longer ticks Xcode Archives, or anything else marked **Caution**, for you. Archives are the builds of apps you shipped, and no tool can make them again. If they were ticked before, the update unticks them.
- In Auto-Trash Safe, a job no longer runs a tool’s own cleaner, such as `docker builder prune`. Those cleaners delete for good, so they now need Guarded Reclaim.
- **Processes** can no longer quit a process you didn’t choose. Before, if you had chosen none, or yours had ended, the button acted on the first one in the list.
- **Activity** shows the free space that was measured. Before, it added the size of files that were still in the Trash. Older entries keep their old numbers.
- Dry runs no longer count as cleaned up, in the total or in the 30-day chart.
- **Health** no longer shows a DNS result that nothing had checked, or warns about the snapshots that Time Machine normally keeps.
- **Startup** lists every item. Before, it left out everything after the first 24 in a folder without saying so.
- **Startup** marks items whose program is gone, and shows which items of the whole Mac are running.
- Sentinel offers **Show in Trash** only for files that it moved there.
- Sentinel measures again when FerroDisk has finished reading the disk. Before, sizes could stay unknown until you refreshed.
- Sentinel obeys its profile limits and notifies about findings.
- Text fields show a focus ring while you type.
- The app footprint bar no longer runs past the edge of its panel.

## [0.4.1] - 2027-01-01

- The first release as a notarized disk image.
