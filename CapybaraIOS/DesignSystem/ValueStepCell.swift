import SwiftUI
import UIKit
import CapybaraTraining

/// A compact value cell adjusted by vertical swipes (up = increase) or by tapping the
/// chevrons (accessibility path). The drag is `highPriorityGesture` — inside the small cell
/// the stepper wins over the paging ScrollView; scrolling starts anywhere outside the cells.
/// `fieldName` names the value for VoiceOver (e.g. "weight", "reps") so the chevrons announce
/// "Increase weight"/"Decrease weight" instead of a bare "Increase"/"Decrease".
///
/// When `onEditValue` is set, a touch-and-hold on the value swaps it for an inline decimal
/// keypad (for machines whose weight increments don't match the configured step). Wired at the
/// active set's weight/hold-time cells (touch-and-hold) and at the 1RM entry sheet's value cell
/// (`opensKeypadOnTap`, a plain tap — that cell's only job is entering one number, so there's no
/// row context menu for the touch-and-hold to fall through to).
///
/// The keypad commits LIVE: every `editText` change that parses is forwarded to `onEditValue`
/// immediately (issue #393), not only when the field loses focus. The cell's own chevron/drag
/// stepper already commits every single step immediately, so typing now behaves the same way —
/// a surrounding Save/Confirm reads a value that's current by construction instead of depending
/// on focus-loss ordering at the call site. Accepted consequence: intermediate keystrokes commit
/// intermediate values (1 → 14 → 140); the last keystroke always wins, and Cancel semantics are
/// unchanged (these cells were already write-through for chevron/drag steps).
struct ValueStepCell: View {
    let text: String
    var unit: String?
    /// Quiet line under the value in the read-only state (issue #408: "5+" on an AMRAP row).
    var detail: String?
    var isHighlighted = false
    var isEnabled = true
    /// Localized name of the value this cell steps (e.g. "weight", "reps") — read by the
    /// chevrons' accessibility labels. nil falls back to a generic "Increase"/"Decrease".
    var fieldName: String?
    let onStep: (Int) -> Void
    /// Touch-and-hold opens a decimal keypad; the parsed value (≤2 decimals) arrives here on
    /// commit. nil disables the keypad path (the drag/chevron stepper still works).
    var onEditValue: ((Double) -> Void)?
    /// When true, the touch-and-hold keypad parses `mm:ss` (e.g. "1:30") into seconds instead of
    /// a plain decimal — for hold-time cells. Falls back to a bare number of seconds.
    var parsesDuration = false
    /// When true (and `onEditValue` is set), a plain tap opens the keypad instead of requiring a
    /// touch-and-hold — for single-purpose cells whose only job is entering one number.
    var opensKeypadOnTap = false

    /// Vertical points per step while dragging.
    private let pointsPerStep: CGFloat = 24

    @State private var emittedSteps = 0
    @State private var feedbackTrigger = 0
    @State private var isEditing = false
    @State private var editText = ""
    /// Consumed by the very next `textDidBeginEditingNotification` (a global notification, not
    /// scoped to this field) after `beginEditing()` arms it — that's this cell's own field
    /// becoming first responder. Re-armed on every `beginEditing()` call, disarmed again by
    /// `commitEdit()` on every exit path so it never survives past the editing session it was
    /// armed for, and gated additionally by keyboard type AND by the notification's field
    /// currently holding this cell's own `editText` — keyboard type alone isn't an identity
    /// (`ValueStepCell` merely happens to own the app's only numeric fields today), so both
    /// checks together are what keeps a stray notification from some other field this cell
    /// doesn't own (e.g. a plain name `TextField`, or some future `.decimalPad` field, gaining
    /// focus while this keypad stays open) from being mistaken for this cell's own field and
    /// having its text selected out from under the user.
    @State private var awaitingSelectAll = false
    @FocusState private var fieldFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            chevron("chevron.up", direction: 1)
            valueLabel
            chevron("chevron.down", direction: -1)
        }
        .frame(minWidth: 56)
        .contentShape(Rectangle())
        // Masking RECOGNITION (not just guarding the handler) is what's needed here: while
        // editing, only the TextField's own subview gestures (tap-to-place-caret, long-press for
        // selection handles, handle drags) are recognized, so they reach the field instead of
        // being swallowed by this cell's drag-to-step gesture. Behaviour when NOT editing is
        // byte-identical to before (`.all`, the previous unconditional mask); the `!isEditing`
        // guards inside `dragGesture.onChanged`/`step(_:)` stay as belt-and-suspenders.
        .highPriorityGesture(dragGesture, including: isEditing ? .subviews : .all)
        .capyHaptic(.formStep, trigger: feedbackTrigger)
        .opacity(isEnabled ? 1 : 0.55)
        .onChange(of: isEditing) { _, editing in
            // Focus only once the TextField is in the hierarchy (this fires post-render).
            if editing { fieldFocused = true }
        }
        .onChange(of: editText) { _, _ in
            // Live commit (issue #393): forward every parseable keystroke immediately so a
            // surrounding Save/Confirm — which reads the consumer's own state, not `editText` —
            // is never stale while the keyboard is still up. Unparseable/blank text simply
            // doesn't forward; the previous committed value stands until a valid one arrives.
            guard isEditing, let value = parsedEditValue else { return }
            onEditValue?(value)
        }
        .onChange(of: fieldFocused) { _, focused in
            if !focused { commitEdit() }
        }
    }

    @ViewBuilder
    private var valueLabel: some View {
        if isEditing {
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                TextField("", text: $editText)
                    .keyboardType(editingKeyboardType)
                    .multilineTextAlignment(.trailing)
                    .font(.capyNum)
                    .foregroundStyle(CapyTheme.accentText)
                    .frame(minWidth: 44)
                    .fixedSize()
                    .focused($fieldFocused)
                    .toolbar {
                        ToolbarItemGroup(placement: .keyboard) {
                            Spacer()
                            Button("Done") { fieldFocused = false }
                        }
                    }
                    // SwiftUI's TextField selection binding doesn't survive focus landing on
                    // iOS 26, so select the field's contents via the underlying UITextField
                    // once it becomes first responder instead. This notification is GLOBAL —
                    // every UITextField in the app posts it, not just this one — so it's gated
                    // three ways: it fires at most once per `beginEditing()` (`awaitingSelectAll`,
                    // disarmed again in `commitEdit()` so it can't outlive the editing session it
                    // was armed for), only for a field whose keyboard type matches this cell's
                    // own, AND only when that field's current text equals this cell's own
                    // `editText`. Keyboard type alone isn't an identity — it discriminates
                    // correctly only because this cell happens to own the app's only numeric
                    // fields today — so the text-equality check is what actually ties the
                    // notification back to this specific field. Without all three, some unrelated
                    // field gaining focus while this keypad is open (e.g. a plain name TextField
                    // elsewhere on the same sheet, or a future `.decimalPad` field sharing this
                    // cell's keyboard type) would have its own text selected instead.
                    .onReceive(
                        NotificationCenter.default.publisher(for: UITextField.textDidBeginEditingNotification)
                    ) { notification in
                        guard awaitingSelectAll,
                              let field = notification.object as? UITextField,
                              field.keyboardType == editingKeyboardType,
                              field.text == editText
                        else { return }
                        awaitingSelectAll = false
                        field.selectAll(nil)
                    }
                if let unit {
                    Text(verbatim: unit)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(CapyTheme.muted)
                }
            }
        } else {
            // The unit suffix is kept visible even for an unset "—" value (unlike the plan rows,
            // which hide it), so opt out of the empty-value hide.
            let label = ReadOnlyValueLabel(
                text: text,
                unit: unit,
                detail: detail,
                isHighlighted: isHighlighted,
                hidesUnitForEmptyValue: false
            )
            // Only the editable (weight) cell claims the long-press; elsewhere it must fall
            // through to the row's own touch-and-hold (context menu on past/future rows).
            if onEditValue != nil {
                if opensKeypadOnTap {
                    label
                        .contentShape(Rectangle())
                        .onLongPressGesture { beginEditing() }
                        .onTapGesture { beginEditing() }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(editableValueAccessibilityLabel)
                        .accessibilityHint(editableValueAccessibilityHint)
                        .accessibilityAddTraits(.isButton)
                } else {
                    label
                        .contentShape(Rectangle())
                        .onLongPressGesture { beginEditing() }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(editableValueAccessibilityLabel)
                        .accessibilityHint(editableValueHoldAccessibilityHint)
                        // A named action gives VoiceOver an explicit way to open the keypad
                        // instead of relying on double-tap-and-hold passing through to the
                        // onLongPressGesture above. Deliberately no `.isButton` trait here (unlike
                        // the opensKeypadOnTap branch above): the affordance is a hold, not a tap,
                        // and the trait would promise VoiceOver a double-tap action this cell
                        // doesn't have.
                        .accessibilityAction(named: String(localized: "Enter a value")) { beginEditing() }
                }
            } else {
                label
            }
        }
    }

    private func chevron(_ systemImage: String, direction: Int) -> some View {
        Button {
            step(direction)
        } label: {
            Image(systemName: systemImage)
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(isEnabled ? CapyTheme.muted : CapyTheme.faint)
                .frame(maxWidth: .infinity)
                // Review L40: a little taller to hit, without crowding the value between them.
                .padding(.vertical, 6)
                .contentShape(Rectangle())
        }
        .buttonStyle(.capyPress)
        .disabled(!isEnabled)
        .accessibilityLabel(chevronLabel(direction: direction))
    }

    private func chevronLabel(direction: Int) -> String {
        guard let fieldName else {
            return direction > 0 ? String(localized: "Increase") : String(localized: "Decrease")
        }
        return direction > 0
            ? String(localized: "Increase \(fieldName)")
            : String(localized: "Decrease \(fieldName)")
    }

    /// VoiceOver label for an editable value (both the tap-to-edit `opensKeypadOnTap` branch and
    /// the touch-and-hold branch), naming the field and its current value — mirrors the
    /// `"Increase \(fieldName)"` chevron phrasing above.
    private var editableValueAccessibilityLabel: String {
        guard let fieldName else { return text }
        return String(localized: "\(fieldName) \(text)")
    }

    private var editableValueAccessibilityHint: String {
        String(localized: "Double tap to enter a value.")
    }

    /// VoiceOver hint for a touch-and-hold-to-edit value (the `else` branch above) — names the
    /// hold affordance instead of the tap phrasing above, since this cell has no tap action.
    private var editableValueHoldAccessibilityHint: String {
        String(localized: "Touch and hold to enter a value.")
    }

    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { value in
                guard isEnabled, !isEditing else { return }
                // Up = increase → negative translation.height.
                let steps = Int(-value.translation.height / pointsPerStep)
                if steps != emittedSteps {
                    let delta = steps - emittedSteps
                    emittedSteps = steps
                    step(delta)
                }
            }
            .onEnded { _ in
                emittedSteps = 0
            }
    }

    private func step(_ delta: Int) {
        guard isEnabled, !isEditing, delta != 0 else { return }
        feedbackTrigger += 1
        onStep(delta)
    }

    // MARK: - Inline keypad

    private func beginEditing() {
        guard onEditValue != nil, isEnabled else { return }
        editText = text == "—" ? "" : text
        awaitingSelectAll = true
        isEditing = true
    }

    /// The keyboard type the editing `TextField` above uses — and the discriminator
    /// `onReceive` uses to recognize this cell's own field among the global begin-editing
    /// notifications.
    private var editingKeyboardType: UIKeyboardType {
        parsesDuration ? .numbersAndPunctuation : .decimalPad
    }

    /// The current `editText`, parsed the same way `commitEdit()` and the live-commit
    /// `onChange(of: editText)` above both read it: duration cells (`parsesDuration`) parse
    /// `mm:ss` (e.g. "1:30" → 90) with a bare-number-of-seconds fallback ("45" → 45); other cells
    /// parse a comma-or-dot decimal. `nil` on blank/garbage text.
    private var parsedEditValue: Double? {
        let trimmed = editText.trimmingCharacters(in: .whitespaces)
        return parsesDuration
            ? ValueEntryParser.duration(trimmed)
            : ValueEntryParser.decimal(trimmed)
    }

    /// Exit-path commit — the field already commits LIVE on every keystroke via
    /// `onChange(of: editText)` above, so by the time this runs the last parseable value has
    /// already reached `onEditValue`. This call is idempotent (re-forwarding the same value is
    /// harmless) and stays as the belt-and-suspenders exit: it's what actually leaves edit mode
    /// and disarms `awaitingSelectAll` when focus is lost. Blank/garbage text simply leaves the
    /// previously-committed value in place — nothing is forwarded here in that case, same as it
    /// always was.
    private func commitEdit() {
        // Disarm alongside `isEditing` so it can never survive past the editing session it was
        // armed for — this runs on every exit path, including the early return below.
        defer {
            isEditing = false
            awaitingSelectAll = false
        }
        guard isEditing else { return }
        if let value = parsedEditValue {
            onEditValue?(value)
        }
    }
}
