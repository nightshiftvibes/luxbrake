import Foundation
import SwiftData

@Model
final class NDFilter {
    /// Strength in stops (ND8 = 3, ND64 = 6, ND1000 = 10).
    var stops: Int
    var brand: String
    var isPolarizer: Bool
    var createdAt: Date

    init(stops: Int, brand: String = "", isPolarizer: Bool = false) {
        self.stops = stops
        self.brand = brand
        self.isPolarizer = isPolarizer
        createdAt = .now
    }

    var label: String {
        Exposure.ndLabel(stops: stops) + (isPolarizer ? "/PL" : "")
    }

    /// Whether removing these with one tap needs a question: they hold more than the tap
    /// that adds a plain filter would bring back.
    static func removalNeedsQuestion(_ filters: [NDFilter]) -> Bool {
        filters.count > 1 || filters.contains { !$0.brand.isEmpty || $0.isPolarizer }
    }
}

extension ModelContext {
    /// Makes one change to the filters and stores it at once: the automatic saving can take
    /// half a minute, and a crash before it would lose the change. If saving fails, the change
    /// is undone. Every change is saved or undone, so there is nothing else to undo with it.
    /// - Parameter save: stores the change; tests replace it to make that fail.
    func changeFilters(save: (ModelContext) throws -> Void = { try $0.save() }, _ change: (ModelContext) -> Void) throws {
        change(self)
        do {
            try save(self)
        } catch {
            rollback()
            throw error
        }
    }
}
