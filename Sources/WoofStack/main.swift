import AppKit

Migration.fromSnapHound()
Prefs.register()

let arguments = Array(CommandLine.arguments.dropFirst())
if arguments.first == "--analyze" {
    CLI.analyze(Array(arguments.dropFirst()))
    exit(0)
}

if arguments.first == "--bench" {
    MainActor.assumeIsolated { CLI.bench() }
    exit(0)
}

WoofStackApp.main()
