import SwiftUI

/// Settings row to switch between the app icons.
struct AppIconRow: View {
    @State private var selection = Self.systemChoice

    private static var systemChoice: AppIconChoice {
        AppIconChoice(alternateIconName: UIApplication.shared.alternateIconName)
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) {
                Text("App icon")
                Spacer()
                tiles
            }
            VStack(alignment: .leading, spacing: 10) {
                Text("App icon")
                tiles
            }
        }
        .padding(.vertical, 4)
        .onAppear { selection = Self.systemChoice }
    }

    private var tiles: some View {
        HStack(alignment: .top, spacing: 16) {
            ForEach(AppIconChoice.allCases, id: \.self, content: tile)
        }
    }

    private func tile(_ choice: AppIconChoice) -> some View {
        let isSelected = choice == selection
        let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)
        return Button { select(choice) } label: {
            VStack(spacing: 6) {
                Image(choice.previewImageName)
                    .resizable()
                    .frame(width: 56, height: 56)
                    .clipShape(shape)
                    .overlay(shape.strokeBorder(Theme.stroke))
                    .padding(4)
                    .overlay {
                        if isSelected {
                            RoundedRectangle(cornerRadius: 17, style: .continuous)
                                .strokeBorder(Theme.accent, lineWidth: 2)
                        }
                    }
                label(choice)
                    .font(.caption.weight(isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? Theme.accent : Theme.dim)
            }
        }
        // Plain: otherwise a tap anywhere in the form row would trigger both.
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func label(_ choice: AppIconChoice) -> Text {
        switch choice {
        case .new: Text("New")
        case .classic: Text("Classic")
        }
    }

    private func select(_ choice: AppIconChoice) {
        guard choice != Self.systemChoice else { return }
        selection = choice
        Task {
            try? await UIApplication.shared.setAlternateIconName(choice.alternateIconName)
            // On failure this goes back to the icon the system still shows.
            selection = Self.systemChoice
        }
    }
}
