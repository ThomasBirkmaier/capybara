import SwiftUI

/// The tinted "Add exercise" ghost card after the exercise cards of a day plan.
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
