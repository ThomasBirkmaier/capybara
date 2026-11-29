import SwiftUI
import CapybaraTraining

/// Generic snap-card stack shared by `TrainingCardStack` and `PlanDayScreen`: card-aligned
/// scrolling, home-screen style. Rest selection is the plain SYSTEM view-aligned behavior
/// (`.viewAligned(limitBehavior: .alwaysByOne)`) — pure native physics, identical on the
/// simulator and on device. Every custom `ScrollTargetBehavior` previously layered on top to
/// force exactly one card per gesture (issues #200/#203/#221/#230/#231) re-derived rest targets
/// from callback-timing state and broke on real hardware, so there is deliberately none now: a
/// hard fling may occasionally cross more than one card, which is standard iOS card behavior.
/// View-aligned snapping needs every card to have a valid rest position, so every card is capped
/// at the viewport (minus a peek strip) via `capyCardMaxHeight` — a card whose content outgrows
/// the cap scrolls INSIDE its frame (see `CapyCard`), and the peek strip keeps the next card
/// grabbable so an over-tall focused card can still be paged either way.
/// Focus mode: only the snapped-in card is fully present and interactive, the rest stay
/// visible but dimmed and inert, so a drag on them scrolls instead of editing/acting on
/// them. Deliberately non-lazy: the runway math needs the last card's frame up front, and
/// a day holds only a handful of cards. Runway padding lets the last card rest at the top
/// anchor even when the trailing content is short.
///
/// Optional hold-and-drag reorder (issue #267, floating drag issue #289, `reorder`): since
/// paging rules out a free drag-to-position, reordering is a step-wise long-press → lift → drag
/// gesture on the FOCUSED card only — non-focused cards are already hit-test-disabled, so they
/// never see it. A ~0.4s hold lifts the card (`.floating` `capyLift` styling — scale UP, a
/// heavier shadow/bloom throw, as if picked up off the stack; scroll disabled underneath), and
/// it then floats under the finger 1:1 (`ReorderDrag.visualOffset`, damped past the swap
/// threshold so an over-drag at either end of the list reads as rubber-banding rather than
/// teleporting) while its neighbor in the drag direction eases toward the slot it would take
/// (`ReorderDrag.nudgeFraction`). A vertical drag past ±0.35× the lifted card's height swaps it
/// with that neighbor, repeatably within the one gesture — the model write, the per-swap
/// programmatic `ScrollViewReader.scrollTo(id, anchor: .top)` (keeps the moved card seated while
/// its neighbors reflow — `scrolledID` already IS the lifted card, so writing it again would be
/// a value no-op), and the neighbor reflow all animate together in one transaction, so cards
/// visibly slide into place instead of teleporting; release commits once and settles the
/// float/nudge back to rest in that same animated transaction. A lift can never outlive the
/// gesture that created it (issue #410): the rendered/scroll-gating lift is derived
/// (`ReorderLiftState`) from BOTH the stored lifted id and the gesture's own `@GestureState`
/// liveness, so a presentation stealing the touch mid-press — `SetLogSheet`, the exercise-name
/// context menu — cannot leave the card stack's scrolling switched off for good. Reduce Motion
/// drops all of this spatial choreography and keeps the pre-#289 behavior as the accessible
/// fallback: an un-animated, instant reflow on every swap and on settle. `nil` turns the feature
/// off entirely (read-only training sessions).
struct SnapCardStack<Item: Identifiable, Card: View, Trailing: View>: View where Item.ID == UUID {
    let items: [Item]
    @Binding var scrolledID: UUID?
    /// Read-only hides the trailing slot and ends the content at the last card
    /// (its measurement never fires).
    var isReadOnly: Bool
    /// Hold-and-drag reorder support (issue #267); `nil` disables the gesture and the
    /// accessibility "Move up"/"Move down" actions entirely.
    var reorder: SnapCardReorder?
    /// Per-item card content. The Bool is the item's focus state — TrainingCardStack's
    /// card content depends on it (the gear menu only on the focused/expanded card).
    @ViewBuilder let card: (Item, Bool) -> Card
    /// Trailing content below the cards (the add-exercise card); measured for runway math.
    @ViewBuilder let trailing: () -> Trailing

    init(
        items: [Item],
        scrolledID: Binding<UUID?>,
        isReadOnly: Bool = false,
        reorder: SnapCardReorder? = nil,
        @ViewBuilder card: @escaping (Item, Bool) -> Card,
        @ViewBuilder trailing: @escaping () -> Trailing
    ) {
        self.items = items
        self._scrolledID = scrolledID
        self.isReadOnly = isReadOnly
        self.reorder = reorder
        self.card = card
        self.trailing = trailing
    }

    @State private var cardFrames: [UUID: CGRect] = [:]
    @State private var trailingContentBottom: Double = 0
    @State private var viewportHeight: Double = 0
    @State private var containerHeight: Double = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The card currently lifted by the hold-and-drag reorder gesture, if any.
    @State private var liftedItemID: UUID?
    /// The lifted card's drag translation.height at the last successful swap — deltas are
    /// measured relative to this baseline so a continued drag can step again.
    @State private var swapBaseline: CGFloat = 0
    /// The lifted card's live `DragGesture.Value.translation.height` (issue #289) — a plain,
    /// un-animated 1:1 tracking of the finger, updated on every gesture change. Combined with
    /// `swapBaseline` in `reorderOffset(for:)` to drive the floating card's offset and its
    /// neighbor's nudge; 0 whenever nothing is lifted.
    @State private var dragTranslation: CGFloat = 0
    @State private var liftFeedback = 0
    @State private var swapFeedback = 0
    /// Mirrors the reorder gesture's own liveness (issue #410): `@GestureState` is the one signal
    /// SwiftUI guarantees to reset — to `false` — when the gesture that owns it ends OR is
    /// interrupted, unlike `liftedItemID` above which only ever clears from the gesture's own
    /// `.onEnded` (`handleReorderEnd`). A presentation stealing the touch (`SetLogSheet`, the
    /// exercise-name context menu) prevents `.onEnded` from ever arriving, but still resets this —
    /// confirmed by instrumented capture (issue #410 diagnosis). `ReorderLiftState` derives the
    /// actually-rendered/scroll-gating lift from both this and `liftedItemID` rather than from the
    /// stored id alone, so an orphaned gesture can never leave scrolling disabled forever.
    ///
    /// `resetTransaction`'s animation deliberately takes the Reduce-Motion-safe crossfade
    /// (`move(reduceMotion: true)`, the same degrade every other animation in this gesture path
    /// branches to under Reduce Motion) rather than the full spatial spring: a property wrapper
    /// initializer can't read `@Environment(\.accessibilityReduceMotion)` to branch like those
    /// call sites do, and the reset can fire under either motion setting (it's what animates
    /// `effectiveLiftID` away on the orphan path, where `liftedItemID` stays stuck), so with no
    /// way to know which is active this takes the strictly conservative option instead of hard-
    /// coding the full spring. The normal completed-reorder settle is unaffected: it's driven by
    /// `handleReorderEnd`'s own `withAnimation(CapyTheme.Motion.move)` clearing `liftedItemID`,
    /// measured to fire before this reset lands.
    @GestureState(
        resetTransaction: Transaction(animation: CapyTheme.Motion.move(reduceMotion: true))
    ) private var isLiftGestureLive = false

    /// Long-press duration that lifts the focused card.
    private static var liftDuration: Double { 0.4 }
    /// Fraction of the lifted card's height a drag must cross (relative to the baseline)
    /// before it steps the swap.
    private static var swapThresholdFraction: Double { 0.35 }
    /// Absolute floor for the swap threshold, in points: 0.35× of a short card (a finished
    /// exercise folded to its header line, issue #508) is far too twitchy, so a drag must always
    /// cross at least this far. Inert on full cards, where 0.35× their height already exceeds it.
    private static var swapThresholdFloor: Double { 40 }

    var body: some View {
        // ScrollViewReader is the outermost view so `proxy` can drive a real programmatic
        // scroll from the reorder gesture (issue #267 fix): the lifted card is always the
        // focused card, so `scrolledID` already equals its id — reassigning `scrolledID` on
        // a swap is a value no-op and never scrolls anything. `proxy.scrollTo` is threaded
        // as a plain parameter through the gesture path instead of being cached in `@State`.
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 14) {
                    // Deliberately non-lazy: the runway math needs the last card's frame up
                    // front, and a day holds only a handful of cards. Only the cards are snap
                    // targets — the trailing add card is outside the target layout, so the
                    // stack can never rest on a mostly-empty "add" page; the runway sizes the
                    // maximum scroll offset to the last card's top and the add card shows
                    // beneath it.
                    VStack(spacing: 14) {
                        ForEach(items) { item in
                            card(item, isFocused(item.id))
                                .id(item.id)
                                // Focus look, animated in its own scope: `animation(_:body:)` animates
                                // only the modifiers inside the closure, so a focus change never drags
                                // the card's CONTENT along (a set logged in the same update as the
                                // auto-advance used to spring with the stack). Same curve as every
                                // programmatic scroll jump, Reduce-Motion aware.
                                .animation(focusAnimation) { content in
                                    content
                                        // Focus: only the snapped-in card is fully present; neighbors
                                        // stay visible below but dimmed until they are scrolled in.
                                        // Dimmed cards are inert (see `allowsHitTesting` below), so a
                                        // drag starting anywhere on them scrolls and values can never
                                        // change off-focus.
                                        .opacity(isFocused(item.id) ? 1 : 0.6)
                                        // Motion-coupled depth (issue #184): the focused card lifts off
                                        // the stack (shadow/bloom via CapyLift) and rises 2pt; Reduce
                                        // Motion keeps the lift crossfade but drops the spatial deltas
                                        // (rise + recede scale), so focus reads through opacity + depth
                                        // alone. `.floating` layers the hold-and-drag reorder's picked-up
                                        // styling (issue #289) on top of focus — the lifted card scales
                                        // UP instead of the focus rise's subtler recede.
                                        .capyLift(
                                            intensity: isFocused(item.id) ? 1 : 0,
                                            variant: effectiveLiftID == item.id ? .floating : .none,
                                            // Matches the cards' `.rim` corner (issue #526).
                                            radius: CapyTheme.radiusCardRim
                                        )
                                        .offset(y: isFocused(item.id) && !reduceMotion ? -2 : 0)
                                        .scaleEffect(isFocused(item.id) || reduceMotion ? 1 : 0.97)
                                }
                                // Floating drag (issue #289): the lifted card follows the finger and its
                                // neighbor eases toward the vacated slot — `reorderOffset(for:)` returns
                                // 0 for every other card, and for everyone once Reduce Motion is on (the
                                // accessible fallback keeps the instant reflow with no floating at all).
                                // `zIndex` keeps the lifted card above its neighbors while it floats over
                                // them; the focused-but-not-lifted card sits above the dimmed rest so its
                                // rise (-2pt above) doesn't clip under a neighbor's shadow.
                                .offset(y: reorderOffset(for: item.id))
                                .zIndex(effectiveLiftID == item.id ? 2 : (isFocused(item.id) ? 1 : 0))
                                // Hold-and-drag reorder (issue #267): a plain `.gesture` — never
                                // `.highPriorityGesture` — placed BEFORE `allowsHitTesting` so it shares
                                // that same gate (dimmed cards never see it) and still loses locally to
                                // inner controls (`SwipeableRow`'s simultaneous drag, `ValueStepCell`'s
                                // high-priority drag/long-press, the exercise-name context menu) — a
                                // quick swipe/tap cancels the long-press (default `maximumDistance` 10pt)
                                // before it ever lifts anything. `isEnabled: reorder != nil` is a second
                                // belt-and-braces gate: with reorder off, this view's own gesture
                                // recognition is skipped entirely and every touch falls straight through
                                // to those inner controls.
                                .gesture(reorderGesture(for: item.id, proxy: proxy), isEnabled: reorder != nil)
                                .allowsHitTesting(isFocused(item.id))
                                // VoiceOver walks the accessibility tree, not the hit-test tree — an
                                // inert dimmed card must also leave the a11y tree, or swipe navigation
                                // lands on controls that do nothing.
                                .accessibilityHidden(!isFocused(item.id))
                                .reorderAccessibilityActions(reorder, id: item.id)
                                // Measured LAST, after the focus/reorder transforms above: opacity/
                                // capyLift/offset/scaleEffect/zIndex don't affect layout geometry, but
                                // placing the measurement before them (in the render tree) made it read
                                // RENDERED coordinates instead — a focused card measured minY = -2 (the
                                // rise), dimmed cards measured ~3% short (the scale), and both churned
                                // during the focus spring; a floating card mid-drag (issue #289) would
                                // similarly measure its own live offset and corrupt the swap threshold
                                // it's supposed to be measured against. `cardFrames` must hold stable
                                // layout frames so the runway padding doesn't chase the animation
                                // (issue #203).
                                .onGeometryChange(for: CGRect.self) { geometryProxy in
                                    geometryProxy.frame(in: .named(Self.cardSpace))
                                } action: { frame in
                                    cardFrames[item.id] = frame
                                }
                        }
                    }
                    .scrollTargetLayout()
                    if !isReadOnly {
                        trailing()
                            .onGeometryChange(for: CGFloat.self) { geometryProxy in
                                geometryProxy.frame(in: .named(Self.cardSpace)).maxY
                            } action: { maxY in
                                trailingContentBottom = maxY
                            }
                    }
                }
                .padding(.horizontal, CapyTheme.screenMargin)
                .padding(.bottom, runwayPadding)
                .coordinateSpace(.named(Self.cardSpace))
            }
            .scrollPosition(id: $scrolledID, anchor: .top)
            // A lifted card owns the vertical drag while the reorder gesture is live (issue #267) —
            // paging underneath it would fight the swap-stepping math. Issue #410: gated through
            // `ReorderLiftState` rather than `liftedItemID` alone, so an orphaned gesture (the id
            // stuck because a presentation stole the touch before `.onEnded` could clear it) can't
            // leave scrolling disabled forever — `isLiftGestureLive` resets on its own the moment
            // the gesture ends OR is interrupted.
            .scrollDisabled(ReorderLiftState.scrollDisabled(liftedID: liftedItemID, isGestureLive: isLiftGestureLive))
            // Headroom above the rest position: the focused card's rise (-2pt) + 1pt rim +
            // bloom must stay inside the clip when it snaps flush to the viewport top
            // (issue #191 verification finding).
            .contentMargins(.top, 6, for: .scrollContent)
            // Plain system card-aligned snapping, nothing layered on top (issue #561).
            // `.alwaysByOne` keeps deceleration stepping to one card at a time; a hard fling can
            // still cross more than one, which is standard iOS card behavior. Every custom
            // behavior that re-derived rest targets (issues #200/#203/#221/#230/#231) broke on
            // real hardware, and PR #253 removed the last one — don't wrap or replace this.
            // Not even with a pure delegate (issue #437, measured): a custom behavior whose
            // `updateTarget` forwarded verbatim to `ViewAlignedScrollTargetBehavior(.alwaysByOne)`
            // lost the by-one limit, so a short drag over the short planner cards rested two cards
            // on every time. From the first card the stack then only ever rested on even indices,
            // and the penultimate of seven cards stayed dimmed and unreachable.
            .scrollTargetBehavior(.viewAligned(limitBehavior: .alwaysByOne))
            // Every card must fit the viewport or view-aligned snapping has no valid rest
            // position for it (the historical stall that motivated the custom behavior);
            // CapyCard turns an over-tall card into an interior scroller at this cap.
            .environment(\.capyCardMaxHeight, cardHeightCap)
            .onScrollGeometryChange(for: ViewportMetrics.self) { geometry in
                ViewportMetrics(
                    visibleHeight: geometry.containerSize.height
                        - geometry.contentInsets.top - geometry.contentInsets.bottom,
                    containerHeight: geometry.containerSize.height
                )
            } action: { _, new in
                // Rarely changes (layout/rotation) — feeds the runway padding and the card
                // cap; deliberately carries no per-frame offset, so scrolling never re-renders
                // the screen.
                viewportHeight = new.visibleHeight
                containerHeight = new.containerHeight
            }
            // Reorder haptics (issue #267): a firmer tap on lift, a lighter click per successful
            // swap step — mirrors the `.selection` idiom `ValueStepCell`/`MuscleDistributionCard`
            // already use for stepper feedback.
            .sensoryFeedback(.impact(weight: .medium), trigger: liftFeedback)
            .sensoryFeedback(.selection, trigger: swapFeedback)
        }
    }

    // MARK: - Hold-and-drag reorder (issue #267)

    /// Long-press (lift) → drag (step) → release (commit) sequence attached to every card, gated
    /// to the focused one by `allowsHitTesting` and `isEnabled: reorder != nil` at the call site.
    /// `handleReorderChange`'s own `reorder != nil` guard is the second line of defense.
    private func reorderGesture(for id: UUID, proxy: ScrollViewProxy) -> some Gesture {
        LongPressGesture(minimumDuration: Self.liftDuration)
            // The drag must be measured in a space that stays stable across both the card's
            // own reflow after a swap AND the programmatic re-anchor scroll: the default local
            // space shifts by one slot per swap (the card reflows under the finger), and the
            // named `cardSpace` content space moves with the re-anchor scroll itself — either
            // one re-corrupts `translation` mid-gesture. `.global` tracks the finger only and
            // is unaffected by both, so it's the one stable choice here.
            .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .global))
            // Issue #410: mirrors the gesture's own liveness — true once the long press
            // completes, false the instant the gesture ends OR is interrupted (a presentation
            // stealing the touch counts as interrupted). `ReorderLiftState` combines this with
            // `liftedItemID` so a lift can never outlive the gesture that created it.
            .updating($isLiftGestureLive) { value, state, _ in
                switch value {
                case .first(let completed):
                    state = completed
                case .second:
                    state = true
                }
            }
            .onChanged { value in handleReorderChange(value, id: id, proxy: proxy) }
            .onEnded { _ in handleReorderEnd(id: id, proxy: proxy) }
    }

    private func handleReorderChange(
        _ value: SequenceGesture<LongPressGesture, DragGesture>.Value, id: UUID, proxy: ScrollViewProxy
    ) {
        guard reorder != nil else { return }
        switch value {
        case .first(true):
            beginLift(id)
        case .second(true, let drag):
            guard let drag, liftedItemID == id else { return }
            // Plain, un-animated 1:1 tracking (issue #289) — this write must NOT be wrapped in
            // `withAnimation`, or the floating card would lag a spring behind the finger instead
            // of following it directly.
            dragTranslation = drag.translation.height
            stepIfPastThreshold(drag, id: id, proxy: proxy)
        default:
            break
        }
    }

    /// The long press completed: lift the card (haptic + `.floating` `capyLift` styling, issue
    /// #289) and start the per-swap baseline — and the drag-follow origin — at 0, so the drag
    /// that follows is measured from here. Outside Reduce Motion the lift itself springs in via
    /// `CapyTheme.Motion.move` (the card visibly rises into its floating state); Reduce Motion
    /// assigns `liftedItemID` un-animated, keeping the pre-#289 instant reflow.
    ///
    /// The guard reads `effectiveLiftID` rather than `liftedItemID` (issue #410): if a previous
    /// gesture on this same card was orphaned (a presentation stole the touch before `.onEnded`
    /// could clear `liftedItemID`), the stored id is stale but no longer live, and a fresh long
    /// press on that same card must be able to lift it again — reading the raw stored id here
    /// would block that re-lift forever.
    ///
    /// The `swapBaseline`/`dragTranslation` reset below is deliberately UNCONDITIONAL — it runs
    /// before the guard, not inside it (issue #410 finding 3). `.first(true)` is delivered
    /// exactly once per gesture, so this can never clobber an in-progress drag's own baseline;
    /// but SwiftUI gives no guarantee about whether `.updating`'s write to `isLiftGestureLive`
    /// (which feeds `effectiveLiftID`) is observed before or after this call for the SAME
    /// gesture-start event. If it lands first — with a stale, not-yet-cleared `liftedItemID`
    /// still equal to this card's `id` from an orphaned previous gesture — the guard below would
    /// short-circuit, and a reset gated behind it would silently skip: the new gesture's swap
    /// stepping and floating offset would then be measured against the orphaned gesture's
    /// leftover baseline (measured: a corrupted swap fired on far less drag than the real
    /// threshold, in the wrong-looking direction relative to the tiny actual finger movement).
    /// Resetting first makes the fix independent of that ordering entirely: whichever way
    /// `.updating` and this call race, the new gesture always starts from a clean baseline.
    private func beginLift(_ id: UUID) {
        swapBaseline = 0
        dragTranslation = 0
        guard effectiveLiftID != id else { return }
        if reduceMotion {
            liftedItemID = id
        } else {
            withAnimation(CapyTheme.Motion.move) {
                liftedItemID = id
            }
        }
        liftFeedback += 1
    }

    /// One continuous drag can step the swap repeatedly: each time the translation relative to
    /// `swapBaseline` crosses ±`swapThreshold(for:)` (`ReorderDrag.step`), `move` is attempted and
    /// the baseline resets to the current translation so the next crossing starts fresh. Shares the
    /// one floored threshold definition with the floating-render damping so both agree.
    private func stepIfPastThreshold(_ drag: DragGesture.Value, id: UUID, proxy: ScrollViewProxy) {
        let delta = drag.translation.height - swapBaseline
        let threshold = swapThreshold(for: id)
        guard let step = ReorderDrag.step(delta: delta, threshold: threshold) else { return }
        attemptSwap(id: id, by: step, dragTranslation: drag.translation.height, proxy: proxy)
    }

    /// Attempts one step; on success, re-packs the model order, scrolls the moved card back to
    /// the top anchor via `ScrollViewProxy.scrollTo` so it stays seated while its neighbors
    /// reflow around it, and resets the baseline for the next step. The lifted card IS the
    /// focused card, so `scrolledID` already equals `id` — re-assigning it (the former approach)
    /// is a value no-op that never scrolls; only a real `proxy.scrollTo` call moves the viewport.
    /// Issue #289: outside Reduce Motion, the model write (`reorder.move`) sits INSIDE the same
    /// `withAnimation(CapyTheme.Motion.move)` transaction as the baseline reset and the scrollTo —
    /// that's what makes the neighbor reflow slide instead of teleporting, since the reflow is
    /// driven by the model write itself. Reduce Motion keeps the pre-#289 shape: an un-animated
    /// move, with only the scrollTo animated (`CapyTheme.Motion.move(reduceMotion:)`, which
    /// degrades to a crossfade-friendly `easeInOut`).
    private func attemptSwap(id: UUID, by step: Int, dragTranslation: CGFloat, proxy: ScrollViewProxy) {
        guard let reorder else { return }
        if reduceMotion {
            guard reorder.move(id, step) else { return }
            swapBaseline = dragTranslation
            swapFeedback += 1
            withAnimation(CapyTheme.Motion.move(reduceMotion: reduceMotion)) {
                proxy.scrollTo(id, anchor: .top)
            }
            return
        }
        withAnimation(CapyTheme.Motion.move) {
            guard reorder.move(id, step) else { return }
            swapBaseline = dragTranslation
            swapFeedback += 1
            proxy.scrollTo(id, anchor: .top)
        }
    }

    /// Gesture end or cancel: commit the final order once, clear the lifted state (re-enabling
    /// scrolling via `scrollDisabled` above). A no-op if this id was never lifted (e.g. the long
    /// press never completed). If at least one swap happened (`swapBaseline != 0` — it only ever
    /// moves on a successful swap), a final `scrollTo` re-settles the moved card at the anchor in
    /// case the last per-swap animation was interrupted by the gesture ending mid-flight. Issue
    /// #289: outside Reduce Motion, clearing `liftedItemID` (the `.floating` → focused styling
    /// crossfade) and resetting `dragTranslation`/`swapBaseline` (the float/nudge offsets ease
    /// back to 0) share the final `scrollTo`'s `withAnimation(CapyTheme.Motion.move)` transaction,
    /// so the settle reads as one continuous motion. `reorder?.commit()` stays OUTSIDE the
    /// animation — it's plain SwiftData persistence, not a view transition. Reduce Motion keeps
    /// the pre-#289 un-animated clearing.
    private func handleReorderEnd(id: UUID, proxy: ScrollViewProxy) {
        guard liftedItemID == id else { return }
        let settleReanchor = swapBaseline != 0
        if reduceMotion {
            if settleReanchor {
                withAnimation(CapyTheme.Motion.move(reduceMotion: reduceMotion)) {
                    proxy.scrollTo(id, anchor: .top)
                }
            }
            liftedItemID = nil
            swapBaseline = 0
            dragTranslation = 0
        } else {
            withAnimation(CapyTheme.Motion.move) {
                if settleReanchor {
                    proxy.scrollTo(id, anchor: .top)
                }
                liftedItemID = nil
                swapBaseline = 0
                dragTranslation = 0
            }
        }
        reorder?.commit()
    }

    // MARK: - Floating drag rendering (issue #289)

    /// Neighbor "making room" nudge cap, in points — the lifted card's neighbor eases toward the
    /// slot it would take, up to this many points, tracking `ReorderDrag.nudgeFraction`.
    private static var neighborNudgeCap: Double { 16 }

    /// The lifted card's own measured height drives the swap threshold (the same one
    /// `stepIfPastThreshold` uses), floored at `swapThresholdFloor` so short folded cards need a
    /// real drag; 0 (never crossed) until a first measurement lands.
    private func swapThreshold(for id: UUID) -> Double {
        guard let height = cardFrames[id]?.height, height > 0 else { return 0 }
        return max(Self.swapThresholdFraction * Double(height), Self.swapThresholdFloor)
    }

    /// Render-only y-offset for one card during an active reorder drag: the lifted card floats
    /// under the finger (`ReorderDrag.visualOffset`), its neighbor in the drag direction eases
    /// toward the slot it would take (`ReorderDrag.nudgeFraction`, scaled by `neighborNudgeCap`),
    /// and every other card stays put. 0 whenever nothing is lifted or Reduce Motion is on — the
    /// accessible fallback keeps the pre-#289 instant reflow with no floating/nudging at all.
    /// Reads `effectiveLiftID` (issue #410) so an orphaned lift stops floating/nudging the instant
    /// its gesture goes stale, rather than staying visually stuck mid-drag forever.
    private func reorderOffset(for id: UUID) -> CGFloat {
        guard !reduceMotion, let effectiveLiftID,
              let liftedIndex = items.firstIndex(where: { $0.id == effectiveLiftID })
        else { return 0 }
        let threshold = swapThreshold(for: effectiveLiftID)
        let delta = Double(dragTranslation - swapBaseline)

        if id == effectiveLiftID {
            return CGFloat(ReorderDrag.visualOffset(delta: delta, threshold: threshold))
        }

        let neighborIndex = delta > 0 ? liftedIndex + 1 : liftedIndex - 1
        guard items.indices.contains(neighborIndex), items[neighborIndex].id == id else { return 0 }
        // `nudgeFraction` is already signed with the drag direction (negative when dragging up),
        // so negating it (rather than branching on `delta`'s sign) is what sends the neighbor
        // TOWARD the vacated slot in both directions: down-drag → positive fraction → negative
        // (upward) offset; up-drag → negative fraction → positive (downward) offset.
        let fraction = ReorderDrag.nudgeFraction(delta: delta, threshold: threshold)
        return CGFloat(-fraction * Self.neighborNudgeCap)
    }

    /// Coordinate space of the card stack; card frames measured here are inset-normalized
    /// content coordinates (0 = the first card resting below the top content margin).
    /// Frames are LAYOUT frames, transform-free: the per-card `.onGeometryChange` above
    /// sits after the focus opacity/capyLift/offset/scaleEffect modifiers so it measures
    /// outside them.
    /// Computed, not a `static let`: generic types can't hold static stored properties.
    private static var cardSpace: String { "snapCardStack" }

    /// How much of the next card stays visible below a viewport-capped card — the visual
    /// hint that more follows, and the grab area that pages an over-tall focused card
    /// (whose own surface scrolls its interior) forward or backward.
    private static var overflowPeek: Double { 56 }

    /// The cap `CapyCard` turns into interior scrolling; nil until the viewport has a
    /// meaningful measurement (mid-presentation values would flicker the cards through
    /// the capped branch).
    private var cardHeightCap: CGFloat? {
        viewportHeight > 300 ? viewportHeight - Self.overflowPeek : nil
    }

    /// The reorder lift actually rendered/acted on (issue #410) — see `ReorderLiftState`. `nil`
    /// whenever the gesture that produced `liftedItemID` is no longer live, even if that stored id
    /// itself hasn't been cleared yet (an orphaned gesture, e.g. `SetLogSheet` presenting mid-long-
    /// press).
    private var effectiveLiftID: UUID? {
        ReorderLiftState.effectiveLiftID(liftedID: liftedItemID, isGestureLive: isLiftGestureLive)
    }

    /// Curve of the focus look's animation scope. Under Reduce Motion a reorder lift (and its
    /// settle) stays instant, as before the scope existed: the lifted `.floating` look scales the
    /// card, and the reorder handlers deliberately skip animating it there. The lift counts as
    /// present while either the stored id or the gesture is live, so the settle update, where
    /// the id clears before the gesture state resets, stays instant too.
    private var focusAnimation: Animation? {
        if reduceMotion && (liftedItemID != nil || isLiftGestureLive) { return nil }
        return CapyTheme.Motion.move(reduceMotion: reduceMotion)
    }

    /// The one fully-present, interactive, lifted card: the card the scroll position is anchored
    /// on (before the first anchor resolves on a fresh open, nothing is dimmed).
    private func isFocused(_ id: UUID) -> Bool {
        scrolledID == nil || scrolledID == id
    }

    /// Bottom of the trailing content in `cardSpace` coordinates. Read-only hides the
    /// trailing slot, so its measurement never fires — the content then ends at the
    /// last card.
    private var contentBottom: Double {
        guard let last = items.last, let lastFrame = cardFrames[last.id] else { return 0 }
        return isReadOnly ? lastFrame.maxY : trailingContentBottom
    }

    /// Dynamic bottom padding so the LAST card can rest at the top anchor and become
    /// focused — sized against the FULL container height, not the inset-reduced visible
    /// height: programmatic `scrollPosition` writes clamp at contentHeight − containerHeight
    /// (they never scroll into the bottom-inset credit gestures may use), so a runway sized
    /// for the visible height leaves the last card short of the anchor on anchored jumps
    /// (issue #203). The excess never becomes a rest position — view-aligned snapping only
    /// rests on card tops.
    private var runwayPadding: Double {
        guard let last = items.last, let lastFrame = cardFrames[last.id] else { return 32 }
        return CardSnapResolver.trailingRunway(
            viewportHeight: containerHeight,
            lastPageTop: lastFrame.minY,
            contentBottom: contentBottom,
            minimum: 32
        )
    }
}

/// Hold-and-drag reorder wiring for `SnapCardStack` (issue #267), supplied by the two call
/// sites — `PlanDayScreen` (always) and `TrainingCardStack` (only when not read-only).
struct SnapCardReorder {
    /// Attempts one ±1 step for the given card id; returns whether the order actually changed
    /// (`false` at either end of the list — the gesture just stops stepping that direction).
    let move: (UUID, Int) -> Bool
    /// Persists the final order — called once, at gesture end (or after an accessibility step).
    let commit: () -> Void
}

private extension View {
    /// VoiceOver-reachable equivalent of the hold-and-drag reorder gesture (issue #267): "Move
    /// up"/"Move down" actions that step and commit immediately, since there is no discrete
    /// "gesture end" for an accessibility action. `nil` reorder omits both actions entirely
    /// rather than exposing dead controls.
    @ViewBuilder
    func reorderAccessibilityActions(_ reorder: SnapCardReorder?, id: UUID) -> some View {
        if let reorder {
            self
                .accessibilityAction(named: Text("Move up")) {
                    if reorder.move(id, -1) { reorder.commit() }
                }
                .accessibilityAction(named: Text("Move down")) {
                    if reorder.move(id, 1) { reorder.commit() }
                }
        } else {
            self
        }
    }
}

/// Equatable payload for `onScrollGeometryChange` (fires the action only on change): the
/// heights the runway math and the card cap need — no offset, nothing per-frame.
private struct ViewportMetrics: Equatable {
    var visibleHeight: Double
    var containerHeight: Double
}

/// The tinted "Add exercise" ghost card both snap surfaces append after the exercise cards.
struct AddExerciseCard: View {
    let action: () -> Void

    var body: some View {
        Button {
            action()
        } label: {
            Label("Add exercise", systemImage: "plus.circle.fill")
                .font(.headline)
                .foregroundStyle(CapyTheme.accent)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
                .background(
                    RoundedRectangle(cornerRadius: CapyTheme.radiusCardRim, style: .continuous)
                        .fill(CapyTheme.accentTintQuiet)
                )
        }
        .buttonStyle(.plain)
    }
}
