// Asks a running `WoofStack --perf` to click, double-click and right-click a grid cell;
//   swift scripts/clicktest.swift previewclose   checks clicks reach the grid right after closing the preview
//   swift scripts/clicktest.swift toastwindow    saves the real Copied and Fetched toasts to ~/Library/Logs/WoofStack/toast-*.png
//   swift scripts/clicktest.swift trashundo  trashes a WoofStack-trashtest* screenshot, undoes it, logs whether it came back
//   swift scripts/clicktest.swift previewkeys  opens the preview, sends ← → ↑ ↓, logs what it shows and the grid width
//   swift scripts/clicktest.swift multitags  bulk-removes throwaway tags from 3 shots, draws the multi inspector
//   swift scripts/clicktest.swift sensitive  marks a shot (not) sensitive by hand, re-sniffs, checks it stuck, restores
//   swift scripts/clicktest.swift snapshot   saves the window to ~/Library/Logs/WoofStack/window.png
// results land in ~/Library/Logs/WoofStack/perf.log as "clicktest" lines.
import Foundation
DistributedNotificationCenter.default().postNotificationName(
    Notification.Name("dev.oknice.woofstack.perf.clicktest"), object: CommandLine.arguments.dropFirst().first, userInfo: nil, deliverImmediately: true)
print("asked WoofStack to click; see ~/Library/Logs/WoofStack/perf.log")
