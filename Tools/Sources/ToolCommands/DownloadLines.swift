/// The redrawn lines of downloads that run at the same time: a line for each file that is coming in, at the bottom of the output,
/// and a finished file's line left above them.
public struct DownloadLines: Sendable {
    /// The files coming in, in the order they were first reported, with the line of each.
    private var running: [(id: String, line: String)] = []
    private var shownPercent: [String: Int] = [:]
    private var finished: Set<String> = []

    /// Creates the lines of a run that has drawn nothing yet.
    public init() {}

    /// What to write to the terminal for a report, or `nil` when nothing on it changes (less than 1 % more, or a finished file).
    /// The text ends without a line break while a file is coming in, so the cursor stays on the last line.
    public mutating func update(id: String, bytes: Int64, total: Int64, terminalWidth: Int) -> String? {
        guard total > 0, !finished.contains(id) else { return nil }
        let done = bytes >= total
        let percent = Int(bytes * 100 / total)
        guard done || percent > shownPercent[id, default: -1] else { return nil }
        shownPercent[id] = percent
        // Back to the start of the first line that was drawn, and clear from there down.
        var text = (running.count > 1 ? "\u{1B}[\(running.count - 1)A" : "") + "\r\u{1B}[J"
        // A line that wraps would make the count of lines to go back up wrong: it is cut one column short of the terminal.
        let full = ProgressBar.downloadLine(id: id, bytes: bytes, total: total, terminalWidth: terminalWidth)
        let line = String(full.prefix(max(terminalWidth - 1, 0)))
        if done {
            finished.insert(id)
            running.removeAll { $0.id == id }
            text += line + "\n"
        } else if let index = running.firstIndex(where: { $0.id == id }) {
            running[index].line = line
        } else {
            running.append((id, line))
        }
        return text + running.map(\.line).joined(separator: "\n")
    }
}
