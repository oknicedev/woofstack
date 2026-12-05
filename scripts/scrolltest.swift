// Asks a running `WoofStack --perf` to run its scroll benchmark; results land in
// ~/Library/Logs/WoofStack/perf.log as a "scrolltest" line.
//   swift scripts/scrolltest.swift [grid|sidebar|inspector]
import Foundation
let target = CommandLine.arguments.dropFirst().first ?? "grid"
DistributedNotificationCenter.default().postNotificationName(
    Notification.Name("dev.oknice.woofstack.perf.scrolltest"), object: target, userInfo: nil, deliverImmediately: true)
print("asked WoofStack to scroll the \(target); see ~/Library/Logs/WoofStack/perf.log")
