import SwiftUI

/// Shown once: the start sequence clears onto it. The safety points, then what the camera is for,
/// because the question of iOS follows right after the button. Stands in place of the tabs; only
/// its button takes it away, the one way on and neutral, as Apple asks before a system question.
struct SafetyHint: View {
    let confirm: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Before you fly")
                    .font(.system(.title, design: .rounded, weight: .bold))
                    .accessibilityAddTraits(.isHeader)
                Card {
                    VStack(alignment: .leading, spacing: 16) {
                        point("camera.filters", "Choose filter and settings before take-off.")
                        point("hand.raised", "Do not use the app while the drone is moving. To read values, let it hover safely first.")
                        point("checkmark.circle", "The values are recommendations. Check the exposure in your flight app before you record.")
                    }
                }
                Card {
                    Text("Camera (optional)")
                        .font(.headline)
                        .accessibilityAddTraits(.isHeader)
                    Text("Next, iOS asks for camera access. Luxbrake only uses it to measure brightness and saves no images. Without the camera, use “Drone” or “Scene”.")
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 18)
        }
        .scrollBounceBehavior(.basedOnSize)
        // Outside the text that scrolls, so it is on screen at every text size.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Button(action: confirm) {
                Text("Continue")
                    .font(.headline)
                    .foregroundStyle(Theme.bg)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .background(Theme.bg)
        }
        .background(Theme.bg)
        .accessibilityAddTraits(.isModal)
        .onAppear { AccessibilityNotification.ScreenChanged().post() }
    }

    private func point(_ symbol: String, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            // Decoration only; very large text needs the full width.
            if !typeSize.isAccessibilitySize {
                Image(systemName: symbol)
                    .foregroundStyle(Theme.accent)
                    .frame(minWidth: 30)
                    .accessibilityHidden(true)
            }
            Text(text)
        }
    }
}

#Preview {
    SafetyHint {}
}
