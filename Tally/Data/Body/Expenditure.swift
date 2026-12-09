import Foundation

/// How many calories you burn a day, learned from what you eat and how your weight moves.
///
/// Energy balance: over a stretch of days, calories eaten − calories burned = energy stored. So
/// burned = average intake − (kg change per day × kcal per kg). Each 28-day block gives one such
/// measurement. Weight change is the least-squares slope of the daily weigh-ins over the block (no
/// lag, unlike a smoothed trend), and kcal per kg comes from body composition (`BodyMath.energyDensity`).
///
/// The measurements are combined with a Kalman filter: it starts from the formula estimate (±350
/// kcal), lets the true value drift a little between blocks, and weighs each block by how noisy it is,
/// using the slope's standard error and the spread of the intake. A block with few logged days or
/// weigh-ins doesn't count. Early on the estimate stays near the formula; after a couple of months of
/// steady logging it follows your data.
enum Expenditure {
    static let blockDays = 28
    /// How many blocks back the filter reads (about 7½ months).
    static let maxBlocks = 8
    static let startSigma = 350.0
    /// How far real expenditure may move between blocks (adaptation, activity changes).
    static let driftSigma = 100.0
    static let minLoggedDays = 10
    static let minWeighInDays = 4
    static let minWeighInSpan = 10
    /// Days with less than this share of the running estimate are taken as not fully logged and left out.
    static let incompleteShare = 0.5
    /// Day-to-day scale noise never counts as less than this (kg), so a few identical weigh-ins don't
    /// look certain.
    static let minWeightNoise = 0.25
    /// Logging misses even on logged days (portion guesses, a forgotten snack): kcal/day.
    static let loggingError = 60.0

    /// One block's measurement.
    struct Block: Hashable, Sendable {
        var start: Date
        var end: Date
        /// Average kcal on the days that count.
        var intake: Double
        var loggedDays: Int
        /// Days with some food but under `incompleteShare` of expenditure.
        var partialDays: Int
        var weighInDays: Int
        var slopeKgPerDay: Double
        var storedKcalPerDay: Double
        var observed: Double
        var sigma: Double
    }

    /// Why a block didn't count.
    enum Shortfall: Hashable, Sendable {
        case food(logged: Int), weighIns(days: Int, span: Int)
    }

    /// Food and weight data the filter reads.
    struct Data: Sendable {
        /// kcal per day, keyed by the start of the day, for days with food logged.
        var intake: [Date: Double]
        /// Average weight per day, oldest first.
        var weights: [DayValue]
    }

    /// Estimates expenditure through `end` (the last full day, usually yesterday).
    static func estimate(_ data: Data, through end: Date, start: Double, energyDensity: Double,
                         calendar: Calendar = .current) -> ExpenditureEstimate {
        let last = calendar.startOfDay(for: end)
        var blocks: [(start: Date, end: Date)] = []
        for i in 0..<maxBlocks {
            guard let blockEnd = calendar.date(byAdding: .day, value: -i * blockDays, to: last),
                  let blockStart = calendar.date(byAdding: .day, value: 1 - blockDays, to: blockEnd) else { break }
            blocks.insert((blockStart, blockEnd), at: 0)
        }

        var kcal = start
        var variance = startSigma * startSigma
        var latest: Block?
        var latestShortfall: Shortfall?
        var counted = 0
        for (i, b) in blocks.enumerated() {
            // Expenditure can drift between blocks; before any data the formula's spread is all there is.
            if counted > 0 { variance += driftSigma * driftSigma }
            switch observe(data, from: b.start, to: b.end, expenditure: kcal, energyDensity: energyDensity, calendar: calendar) {
            case .success(let block):
                let gain = variance / (variance + block.sigma * block.sigma)
                kcal += gain * (block.observed - kcal)
                variance *= 1 - gain
                counted += 1
                if i == blocks.count - 1 { latest = block }
            case .failure(let why):
                if i == blocks.count - 1 { latestShortfall = why.shortfall }
            }
        }
        // The estimate never runs away from what a body can plausibly burn.
        kcal = min(6000, max(1000, kcal))
        return ExpenditureEstimate(kcal: (kcal / 10).rounded() * 10, plusMinus: variance.squareRoot(), start: start,
                                   countedBlocks: counted, latest: latest, shortfall: latestShortfall)
    }

    private struct Missing: Error { let shortfall: Shortfall }

    private static func observe(_ data: Data, from start: Date, to end: Date, expenditure: Double, energyDensity: Double,
                                calendar: Calendar) -> Result<Block, Missing> {
        // Food: days with something logged in the block, leaving out ones that look partly logged.
        var counted: [Double] = []
        var partial = 0
        var day = start
        while day <= end {
            if let kcal = data.intake[day], kcal > 0 {
                if kcal >= expenditure * incompleteShare { counted.append(kcal) } else { partial += 1 }
            }
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        guard counted.count >= minLoggedDays else { return .failure(Missing(shortfall: .food(logged: counted.count))) }

        // Weight: least-squares slope of the daily weights in the block.
        let points = data.weights.filter { $0.date >= start && $0.date <= end }
        let span = points.count > 1 ? calendar.dateComponents([.day], from: points.first!.date, to: points.last!.date).day ?? 0 : 0
        guard points.count >= minWeighInDays, span >= minWeighInSpan else {
            return .failure(Missing(shortfall: .weighIns(days: points.count, span: span)))
        }
        let x = points.map { Double(calendar.dateComponents([.day], from: start, to: $0.date).day ?? 0) }
        let y = points.map(\.value)
        let fit = regression(x: x, y: y)

        let n = Double(counted.count)
        let mean = counted.reduce(0, +) / n
        let sd = (counted.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / max(1, n - 1)).squareRoot()
        let intakeSigma = (sd * sd / n + loggingError * loggingError).squareRoot()
        let stored = fit.slope * energyDensity
        let sigma = ((fit.slopeError * energyDensity) * (fit.slopeError * energyDensity) + intakeSigma * intakeSigma).squareRoot()
        return .success(Block(start: start, end: end, intake: mean, loggedDays: counted.count, partialDays: partial,
                              weighInDays: points.count, slopeKgPerDay: fit.slope, storedKcalPerDay: stored,
                              observed: mean - stored, sigma: sigma))
    }

    /// Ordinary least squares: slope and its standard error.
    static func regression(x: [Double], y: [Double]) -> (slope: Double, slopeError: Double) {
        let n = Double(x.count)
        let mx = x.reduce(0, +) / n, my = y.reduce(0, +) / n
        let sxx = x.map { ($0 - mx) * ($0 - mx) }.reduce(0, +)
        guard sxx > 0 else { return (0, .infinity) }
        let slope = zip(x, y).map { ($0 - mx) * ($1 - my) }.reduce(0, +) / sxx
        let residuals = zip(x, y).map { $1 - (my + slope * ($0 - mx)) }
        let noise = max(minWeightNoise, (residuals.map { $0 * $0 }.reduce(0, +) / max(1, n - 2)).squareRoot())
        return (slope, noise / sxx.squareRoot())
    }
}

/// Expenditure as the algorithm sees it today.
struct ExpenditureEstimate: Hashable, Sendable {
    /// kcal a day.
    var kcal: Double
    /// One standard deviation, kcal.
    var plusMinus: Double
    /// The formula (or typed) estimate it started from.
    var start: Double
    /// Blocks of data that counted.
    var countedBlocks: Int
    /// The most recent block, when it counted.
    var latest: Expenditure.Block?
    /// Why the most recent block didn't count.
    var shortfall: Expenditure.Shortfall?

    /// Still on the starting estimate: no block has counted yet.
    var isLearning: Bool { countedBlocks == 0 }
}
