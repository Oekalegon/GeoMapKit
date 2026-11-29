import Foundation

/// Lets a progress value through only when it has moved enough to show, so a download that reports every chunk does not make the main
/// thread draw a progress bar thousands of times a second.
///
/// `@unchecked Sendable`: a download reports from its own thread, and every access to the state is behind `lock`.
final class ProgressThrottle: @unchecked Sendable {
    private let lock = NSLock()
    private let step: Double
    private var last: Double?
    private var reportedUnknown = false

    /// - Parameter step: How far a fraction has to move (0 to 1) before it is reported again.
    init(step: Double = 0.005) { self.step = step }

    /// Whether to report `fraction`: the first one, an unknown one the first time, 1 always, and others when they moved by `step`.
    func shouldReport(_ fraction: Double?) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let fraction else {
            defer { reportedUnknown = true }
            return !reportedUnknown
        }
        if let last, fraction < 1, abs(fraction - last) < step { return false }
        last = fraction
        return true
    }
}
