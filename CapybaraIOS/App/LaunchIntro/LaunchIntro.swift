import SwiftUI

/// The launch intro "Line" (issue #641): on a cold start the app icon's line draws itself, the
/// bars grow, the mark dissolves and Today rises into place: the surface is gone after about
/// 1.7 s, Today has settled after about 2.4 s. It never holds the app back: `RootTabView` sits
/// under it from the first frame and loads as before, and nothing waits for it. While the mark
/// still covers the screen a tap ends the intro (rather than hitting a button nobody can see
/// yet); once the mark leaves, every touch goes through.
///
/// Plays once per process, so a return from the background (or a rebuilt scene) shows nothing.
/// Not with `StorageErrorView`, not with the DEBUG launch arguments that open a screen
/// (`-open…`, `-start…`) or `-skipIntro` (UI tests, screenshots), and a file that opens the app
/// (`.capyplan`, an activity) ends it at once. Reduce Motion shows the finished mark and fades.
@Observable final class LaunchIntro {
    /// The overlay is in the hierarchy. True from the first frame when the intro will play, so
    /// the launch screen's background flows straight into it.
    private(set) var isOverlayPresent: Bool
    /// Today's sections stand in place. False only while the intro still covers them.
    private(set) var isContentRevealed: Bool

    init() {
        let plays = !LaunchIntroLedger.hasPlayed && Self.launchAllowsIntro
        isOverlayPresent = plays
        isContentRevealed = !plays
    }

    /// Claims this process's one intro. False when another scene already played it.
    func claim() -> Bool {
        guard !LaunchIntroLedger.hasPlayed else { return false }
        LaunchIntroLedger.hasPlayed = true
        return true
    }

    /// The mark leaves: Today's sections rise.
    func revealContent() {
        isContentRevealed = true
    }

    /// The intro has run: the overlay leaves the hierarchy.
    func finish() {
        isContentRevealed = true
        isOverlayPresent = false
    }

    /// A tap, a file that opened the app or a sheet at launch: no reason to keep anyone waiting
    /// behind the mark.
    func skip() {
        LaunchIntroLedger.hasPlayed = true
        guard isOverlayPresent else { return }
        isContentRevealed = true
        withAnimation(CapyTheme.Motion.introSkip) { isOverlayPresent = false }
    }

    private static var launchAllowsIntro: Bool {
        #if DEBUG
        let skips = CommandLine.arguments.contains { argument in
            argument == "-skipIntro" || argument.hasPrefix("-open") || argument.hasPrefix("-start")
        }
        return !skips
        #else
        return true
        #endif
    }
}

/// Process-wide memory of the intro, outside the observed model.
private enum LaunchIntroLedger {
    /// Set by the first intro of this process; later scenes skip theirs.
    static var hasPlayed = false
}

/// Wraps the app's root in the launch intro: the content as is, the intro laid over it.
struct LaunchIntroHost<Content: View>: View {
    @State private var intro = LaunchIntro()
    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        content
            .environment(intro)
            .overlay {
                if intro.isOverlayPresent {
                    LaunchIntroOverlay(intro: intro)
                        .transition(.opacity)
                }
            }
    }
}

/// The intro's surface and mark. Every element runs on its own `CapyTheme.Motion.intro…`
/// animation, all started together in `play()` and staggered by their delays.
private struct LaunchIntroOverlay: View {
    let intro: LaunchIntro

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var outline: CGFloat = 0
    @State private var bars: [CGFloat] = [0, 0, 0]
    @State private var face: Double = 0
    @State private var markExit: Double = 0
    @State private var veil: Double = 1

    /// The mark's width (the 730-pt view box of the icon grid).
    private static let markSize: CGFloat = 168
    /// Sits a little above centre, where the eye expects a logo.
    private static let markLift: CGFloat = -24

    var body: some View {
        ZStack {
            CapyTheme.background
                .ignoresSafeArea()
            // Reduce Motion: the finished mark from the first frame, no drawing or growing.
            CapybaraMark(
                outline: reduceMotion ? 1 : outline,
                bars: reduceMotion ? [1, 1, 1] : bars,
                face: reduceMotion ? 1 : face
            )
            .frame(width: Self.markSize, height: Self.markSize)
            .scaleEffect(1 + 0.08 * markExit)
            .opacity(1 - markExit)
            .offset(y: Self.markLift)
        }
        .opacity(veil)
        // While the mark covers Today a tap ends the intro; afterwards touches pass through.
        .contentShape(Rectangle())
        .onTapGesture { intro.skip() }
        .allowsHitTesting(!intro.isContentRevealed)
        .accessibilityHidden(true)
        // Starts once the scene is active (a cold launch may render before that). Leaving the app
        // mid-intro cancels the waits below, so it ends at once; a later activation finds the
        // intro claimed and only clears the overlay.
        .task(id: scenePhase == .active) {
            guard scenePhase == .active else { return }
            await play()
        }
        // Whatever removed the overlay, Today must never stay hidden.
        .onDisappear { intro.finish() }
    }

    private func play() async {
        guard intro.claim() else {
            intro.finish()
            return
        }
        if reduceMotion {
            intro.revealContent()
            let hold = CapyTheme.Motion.introReducedHold, fade = CapyTheme.Motion.introReducedFade
            withAnimation(.linear(duration: fade).delay(hold)) { veil = 0 }
            await pause(hold + fade)
            intro.finish()
            return
        }
        withAnimation(CapyTheme.Motion.introOutline) { outline = 1 }
        for index in bars.indices {
            withAnimation(CapyTheme.Motion.introBar(index: index)) { bars[index] = 1 }
        }
        withAnimation(CapyTheme.Motion.introFace) { face = 1 }
        withAnimation(CapyTheme.Motion.introMarkExit) { markExit = 1 }
        withAnimation(CapyTheme.Motion.introVeil) { veil = 0 }
        await pause(CapyTheme.Motion.introExitStart)
        intro.revealContent()
        await pause(CapyTheme.Motion.introVeilDuration + 0.05)
        intro.finish()
    }

    /// Waits; a cancelled wait (the overlay was skipped) simply returns, and the calls after it
    /// only repeat what `skip()` already did.
    private func pause(_ seconds: Double) async {
        do {
            try await Task.sleep(for: .seconds(seconds))
        } catch {
            return
        }
    }
}

extension View {
    /// Today's section `index` (0 header, 1 sessions, 2 "This week") rises 16 pt into place and
    /// fades in as the launch intro's mark leaves (issue #641). Without an intro, or under
    /// Reduce Motion, it simply stands in place.
    func capyIntroRise(index: Int) -> some View {
        modifier(LaunchIntroRise(index: index))
    }
}

private struct LaunchIntroRise: ViewModifier {
    let index: Int

    @Environment(LaunchIntro.self) private var intro: LaunchIntro?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let waiting = !(intro?.isContentRevealed ?? true) && !reduceMotion
        content
            .animation(CapyTheme.Motion.introRise(index: index)) { view in
                view.offset(y: waiting ? 16 : 0)
            }
            .animation(CapyTheme.Motion.introRiseFade(index: index)) { view in
                view.opacity(waiting ? 0 : 1)
            }
    }
}
