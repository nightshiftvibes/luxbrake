/// Calms the readings of the iPhone meter, which come five times a second. It counts readings
/// and needs no clock, so every case can be tested.
struct LightSmoothing {
    /// A change of the light this large shows at once, still a little behind the scene.
    private static let jump = 0.3
    /// The value has settled once it stayed this close to one value for `calmReadings`, about
    /// 3 s. A shorter stretch would follow every slow wobble of the light.
    private static let calmBand = 0.05
    private static let calmReadings = 15
    /// What a settled value has to be off before the shown one moves again; more than noise.
    private static let drift = 0.15

    /// Smoothed EV100.
    private(set) var ev: Double?
    /// The value to show and to calculate with. It follows large changes, then takes over the
    /// settled value once, so the recommendation does not flicker between two filters.
    private(set) var stable: Double?
    private var hasSettled = false
    /// The smoothed value when it last left the calm band, and the readings since.
    private var calm = (ev: 0.0, readings: 0)

    mutating func add(_ measured: Double) {
        guard measured.isFinite else { return } // One such reading would stay in the smoothed value for good.
        let ev = ev.map { $0 * 0.75 + measured * 0.25 } ?? measured
        self.ev = ev

        if calm.readings > 0, abs(ev - calm.ev) < Self.calmBand {
            calm.readings += 1
        } else {
            calm = (ev, 1)
        }
        if calm.readings >= Self.calmReadings, !hasSettled || abs(ev - (stable ?? ev)) > Self.drift {
            stable = ev
            hasSettled = true
        }
        if stable.map({ abs($0 - ev) > Self.jump }) ?? true {
            stable = ev
            hasSettled = false
        }
    }
}
