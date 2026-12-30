import SwiftData
import XCTest
@testable import Luxbrake

final class NDFilterTests: XCTestCase {
    /// A tap on a strength removes all its filters; only one plain filter goes without a question.
    func testWhichRemovalsNeedAQuestion() {
        let plain = NDFilter(stops: 6)
        let brand = NDFilter(stops: 6, brand: "Freewell")
        let polarizer = NDFilter(stops: 6, isPolarizer: true)
        XCTAssertFalse(NDFilter.removalNeedsQuestion([]))
        XCTAssertFalse(NDFilter.removalNeedsQuestion([plain]))
        XCTAssertTrue(NDFilter.removalNeedsQuestion([brand]))
        XCTAssertTrue(NDFilter.removalNeedsQuestion([polarizer]))
        XCTAssertTrue(NDFilter.removalNeedsQuestion([plain, NDFilter(stops: 6)]))
        XCTAssertTrue(NDFilter.removalNeedsQuestion([plain, brand]))
    }

    private struct SaveFailure: Error {}

    /// A store in a temporary folder; the tests' own context never saves by itself.
    private func makeContext() throws -> ModelContext {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let context = ModelContext(try ModelContainer(for: NDFilter.self, configurations: ModelConfiguration(url: folder.appending(path: "filters.store"))))
        context.autosaveEnabled = false
        return context
    }

    /// What is stored, as a second context reads it.
    private func stored(_ context: ModelContext) throws -> [String] { try brands(ModelContext(context.container)) }

    private func brands(_ context: ModelContext) throws -> [String] {
        try context.fetch(FetchDescriptor<NDFilter>()).map(\.brand).sorted()
    }

    func testAChangeIsStoredAtOnce() throws {
        let context = try makeContext()
        let filter = NDFilter(stops: 4, brand: "Freewell", isPolarizer: true)
        try context.changeFilters { $0.insert(filter) }
        XCTAssertEqual(try stored(context), ["Freewell"])
        try context.changeFilters { $0.delete(filter) }
        XCTAssertEqual(try stored(context), [])
    }

    func testAFailedSaveUndoesTheAddition() throws {
        let context = try makeContext()
        try context.changeFilters { $0.insert(NDFilter(stops: 4, brand: "Freewell")) }
        XCTAssertThrowsError(try context.changeFilters(save: { _ in throw SaveFailure() }) { $0.insert(NDFilter(stops: 6, brand: "K&F")) })
        XCTAssertEqual(try brands(context), ["Freewell"])
        XCTAssertFalse(context.hasChanges, "nothing left for a later save")
        XCTAssertEqual(try stored(context), ["Freewell"])
    }

    func testAFailedSaveUndoesTheRemoval() throws {
        let context = try makeContext()
        let filters = [NDFilter(stops: 4, brand: "Freewell"), NDFilter(stops: 4, brand: "K&F")]
        try context.changeFilters { filters.forEach($0.insert) }
        XCTAssertThrowsError(try context.changeFilters(save: { _ in throw SaveFailure() }) { filters.forEach($0.delete) })
        XCTAssertEqual(try brands(context), ["Freewell", "K&F"])
        XCTAssertFalse(context.hasChanges, "nothing left for a later save")
        XCTAssertEqual(try stored(context), ["Freewell", "K&F"])
        try context.changeFilters { filters.forEach($0.delete) }
        XCTAssertEqual(try stored(context), [], "the same filters can go later")
    }
}
