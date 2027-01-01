# FerroDisk page performance

## Reproduce the navigation workload

Run `swift test --package-path macos-swiftui` on macOS with a graphical session. The file page test switches an unordered hosting window between 1,354 file rows and a group of 1,233 copies. Each synchronous layout must finish in less than 250 ms. The Apps test covers cold and warm batches. These tests exercise the SwiftUI hierarchy without scanning the user's home directory.

For the development build, build the core and Swift executables from the same checkout.

```sh
mkdir -p .build
ferro build --plugger plugger.lock --target macos-arm64 src/main.ferro -o .build/ferro-mangodisk-core
swift build --package-path macos-swiftui -c release -Xswiftc -warnings-as-errors
```

Run the development app from the checkout with a disposable test account. Use preview mode for cleanup verification and work only on copies of disposable fixtures. Keep personal file names, recordings and caches out of issue reports.

## What to verify

1. Launch with no cache, warm caches and a stale cache. The capacity read should proceed independently. Cleanup should show progress or saved estimates. Saved rows should remain readable with removal disabled until a scan verifies them.
2. Switch between Large Files and Duplicates. Search, sort, scroll, use the arrow keys, invoke Quick Look and change each keeper rule. Test an empty folder, a missing folder, a stop followed by a tab change and a changed exclusion. A completed empty scan should be distinct from a failed or stopped scan.
3. Restart after a completed duplicate scan. The first visit should fetch group summaries and the selected copies. Older installs can read the original cache on their first visit. The new archive is written in the background after a successful scan.
4. Change the selected file or replace a test copy after opening a confirmation. Verify that the stale action cannot execute. Check the same behavior when changing the scope, leaving the tab or starting a new scan.
5. Switch between Apps, Startup, Health, Activity, AI and Settings. Check that missing readings stay unknown, stopped indexing stays stopped and a slow diagnostic leaves other results available. On Sentinel, switch tabs rapidly and select Playbooks while the core is connected. A late reply must not change the active tab.

## Recording and acceptance

In Instruments, filter the Points of Interest or signpost trace to subsystem `ai.helms.ferrodisk` and category `Page performance`. Correlate navigation and SwiftUI lifecycle events with the screen recording, Time Profiler, frame hitches and file activity. Appearance can precede actual display. Scan intervals record termination and whether the page was selected at completion.

For each condition, warm up five times and record 30 transitions per route. Compare the median, nearest-rank p95 and maximum. Measure request to first usable content separately from scan completion. Repeat at 1080 × 708 and 1683 × 1083 points with the index idle and busy. Include pointer and keyboard input. For cached pages, aim for p95 below 250 ms from input to content with no severe hangs. Confirm that slow jobs display progress within 100 ms. Repeat on a lower-memory Mac and the signed app before release.
