import SwiftUI

/// First run, as a sheet over the library: meet the hound, watch it count your
/// screenshots, pick a style. Three steps, no forms.
struct OnboardingView: View {
    let done: () -> Void
    @EnvironmentObject var library: Library
    @ObservedObject private var progress = LibraryProgress.shared
    @State private var step = 0
    @State private var placement = Placement.library
    @State private var tidyExisting = false
    @State private var count = 0

    var body: some View {
        ZStack {
            Halftone(spacing: 13, origin: .bottom, energy: step == 1 ? 0.7 : 0.2)
                .opacity(0.5)
                .mask(LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom))
            VStack(spacing: 0) {
                Group {
                    switch step {
                    case 0: welcome
                    case 1: found
                    default: tips
                    }
                }
                .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity),
                                        removal: .move(edge: .leading).combined(with: .opacity)))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                HStack {
                    HStack(spacing: 6) {
                        ForEach(0..<3) { i in
                            Capsule().fill(i == step ? Brand.cobalt : Color.secondary.opacity(0.3))
                                .frame(width: i == step ? 18 : 6, height: 6)
                        }
                    }
                    Spacer()
                    if step > 0 { Button("Back") { go(step - 1) }.buttonStyle(SoftButtonStyle()) }
                    Button(step == 2 ? "Start Fetching" : "Continue") { step == 2 ? finish() : go(step + 1) }
                        .buttonStyle(SoftButtonStyle(prominent: true))
                        .keyboardShortcut(.defaultAction)
                }
                .padding(22)
            }
        }
        .frame(width: 640, height: 560)
        .onReceive(library.$stats) { st in
            withAnimation(.snappy) { count = st.total }
        }
    }

    private var welcome: some View {
        VStack(spacing: 18) {
            HoundGlyph(size: 150, mood: .happy)
                .shadow(color: Brand.cobalt.opacity(0.5), radius: 30)
            GlitchText(text: "Meet WoofStack", size: 34, jitter: 0.5)
            Text("Sit. Stay. Sorted.").font(.title3.weight(.semibold)).foregroundStyle(Brand.limeText)
            Text("It sniffs out every screenshot on your Mac, reads it, names it, tags it\nand fetches it into one tidy, searchable place. All on-device.")
                .multilineTextAlignment(.center).foregroundStyle(.secondary)
        }
        .padding(30)
    }

    private var found: some View {
        VStack(spacing: 16) {
            HStack(spacing: 18) {
                HoundGlyph(size: 70, mood: progress.scanning || progress.queued > 0 ? .sniffing : .happy)
                VStack(alignment: .leading, spacing: 2) {
                    Text(count.formatted())
                        .font(.system(size: 48, weight: .heavy, design: .rounded))
                        .contentTransition(.numericText(value: Double(count)))
                        .monospacedDigit()
                    Text(progress.scanning ? "screenshots sniffed out so far…" : "screenshots found on your Mac")
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.top, 20)
            Text("How should the hound handle new ones?").font(.headline).padding(.top, 6)
            VStack(spacing: 10) {
                ForEach(Placement.allCases) { p in
                    ChoiceCard(selected: placement == p, symbol: p == .library ? "tray.and.arrow.down.fill" : "mappin.and.ellipse",
                               title: p.title, blurb: p.blurb) { withAnimation(.snappy) { placement = p } }
                        .padding(12)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(placement == p ? Brand.cobalt.opacity(0.12) : Color.primary.opacity(0.04)))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(placement == p ? Brand.cobalt.opacity(0.6) : .clear))
                }
            }
            .frame(maxWidth: 480)
            Toggle(isOn: $tidyExisting) {
                Text("Also tidy the \(count.formatted()) I already have, once they're sniffed")
            }
            .toggleStyle(.checkbox).disabled(count == 0)
            Text("Everything can be undone. Nothing is ever deleted.").font(.caption).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 40)
    }

    private var tips: some View {
        VStack(alignment: .leading, spacing: 18) {
            GlitchText(text: "Good boy. A few tricks:", size: 24)
                .frame(maxWidth: .infinity)
                .padding(.bottom, 4)
            tip("command", "⇧⌘2 from anywhere", "Quick Find. Type a word you remember, press Return, paste the screenshot wherever you are.")
            tip("text.viewfinder", "Search what's *inside*", "Every word in every screenshot is searchable. Matches light up right in the picture.")
            tip("line.3.horizontal.decrease", "Talk to it", "receipts last week · app:slack · has:link · \"exact words\" · #taxes")
            tip("hand.point.up.left", "Drag it out", "Drag any screenshot straight into Slack, Mail or Figma. Space to preview, T to grab text.")
        }
        .padding(.horizontal, 60)
    }

    private func tip(_ symbol: String, _ title: LocalizedStringKey, _ body: LocalizedStringKey) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol).font(.system(size: 18, weight: .semibold)).foregroundStyle(Brand.cobalt)
                .frame(width: 36, height: 36).background(Circle().fill(Brand.cobalt.opacity(0.14)))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(body).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func go(_ s: Int) { withAnimation(.spring(response: 0.45, dampingFraction: 0.85)) { step = s } }

    private func finish() {
        Prefs.defaults.set(placement.rawValue, forKey: Prefs.Key.placement)
        Prefs.defaults.set(true, forKey: Prefs.Key.onboarded)
        if tidyExisting {
            // A one-time tidy, not a standing setting: what's ready now, and the rest of
            // this first sniff. "Rename screenshots I already had" stays off.
            let n = library.tidy(library.untidyIDs)
            if n > 0 { Toaster.shared.show(.tidied(n)) }
            library.tidyInitialScan = true
        }
        done()
    }
}
