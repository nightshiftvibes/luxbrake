import SwiftUI

/// EV value on the left, drone and camera choices on the right. When both do not
/// fit side by side ("held" grows with the text size), the camera lines move below.
struct EVHeader: View {
    /// Nil while there is no reading.
    let ev: Double?
    let isHeld: Bool
    let droneName: String
    let cameraSummary: String

    /// How far the camera lines may shrink.
    private static let minimumScale = 0.7
    /// The scale the single row must have room for. Text drawn at 0.7 is a little
    /// wider than 0.7 times its full width, so the row needs some reserve.
    private static let fittingScale = 0.75

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline) {
                evText
                if isHeld { heldLabel.lineLimit(1).fixedSize() }
                Spacer()
                CountsShrunk(scale: Self.fittingScale) { cameraLines(alignment: .trailing) }
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    evText
                    if isHeld { heldLabel.lineLimit(1).minimumScaleFactor(0.5) }
                }
                cameraLines(alignment: .leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 4)
    }

    private var evText: some View {
        Text(ev.map { String(localized: "EV \($0, format: .oneDecimal)") } ?? "EV –")
            .font(Theme.display(30, weight: .bold))
            .foregroundStyle(isHeld ? Theme.good : .primary)
            .contentTransition(.numericText())
            .animation(.snappy, value: ev.map { ($0 * 10).rounded() })
            .lineLimit(1)
            .layoutPriority(1)
    }

    private var heldLabel: some View {
        Text("held").font(.caption.weight(.semibold)).foregroundStyle(Theme.good)
    }

    private func cameraLines(alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 2) {
            Text(verbatim: droneName)
            Text(verbatim: cameraSummary)
        }
        .font(Theme.display(15, weight: .medium))
        .foregroundStyle(Theme.dim)
        .lineLimit(1)
        .minimumScaleFactor(Self.minimumScale)
    }
}

/// Reports the shrunk width as the ideal one. `ViewThatFits` compares ideal
/// widths, which ignore `minimumScaleFactor`; without this it would give up the
/// single row although the text still fits by shrinking.
private struct CountsShrunk: Layout {
    let scale: Double

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let content = subviews.first else { return .zero }
        var size = content.sizeThatFits(proposal)
        if proposal.width == nil { size.width *= scale }
        return size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}
