import Foundation

/// Decimal formats that follow the device locale ("12.3" in English, "12,3" in German).
extension FormatStyle where Self == FloatingPointFormatStyle<Double> {
    /// One decimal, e.g. "12.3".
    static var oneDecimal: Self { .number.precision(.fractionLength(1)) }
    /// One decimal with a sign, also for zero, e.g. "+0.4" (like `%+.1f`).
    static var signedOneDecimal: Self {
        .number.precision(.fractionLength(1)).sign(strategy: .always(includingZero: true))
    }
}
