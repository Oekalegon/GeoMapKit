import FeatureStore
import FeatureStoreBuilder
import Foundation
import ToolSupport

extension ToolRunner {
    /// Builds the world overview from the Natural Earth files in a folder, verifies it and writes it.
    ///
    /// - Parameters:
    ///   - input: The folder with the GeoJSON files (`ne_50m_ocean.geojson` and the others).
    ///   - output: Where to write the store file. The write is atomic and the file is verified before it replaces anything.
    ///   - builder: The scale, the cell zoom and the simplification zoom.
    /// - Returns: What was read and written.
    /// - Throws: `ToolError` for a missing input folder or an unwritable output path, `WorldOverviewError`, or whatever
    ///   `FeatureStoreFile.verify()` throws.
    public static func worldOverview(input: URL, output: URL, builder: WorldOverviewBuilder = WorldOverviewBuilder()) throws -> WorldOverviewReport {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: input.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw ToolError("Input folder does not exist: \(input.path)")
        }
        try checkWritable(output)
        let result = try builder.build(fromFolder: input)
        try FeatureStoreFile(data: result.data).verify()
        do {
            try result.data.write(to: output, options: .atomic)
        } catch {
            throw ToolError("Cannot write \(output.path): \(error.localizedDescription)")
        }
        try FeatureStoreFile(contentsOf: output).verify()
        return result.report
    }

    /// The report as text for the terminal.
    public static func text(for report: WorldOverviewReport) -> String {
        var lines = ["World overview: \(report.bytes) bytes, \(report.cells) cells, \(report.pieces) pieces, \(report.vertices) vertices"]
        for (name, count) in report.featuresRead.sorted(by: { $0.key < $1.key }) { lines.append("  read \(count) features from \(name)") }
        for (name, count) in report.piecesByClass.sorted(by: { $0.key < $1.key }) { lines.append("  \(name): \(count) pieces") }
        if report.featuresSkipped > 0 { lines.append("  \(report.featuresSkipped) features skipped (no geometry, or a type that is not read)") }
        for name in report.missingFiles { lines.append("  not found, left out: \(name)") }
        return lines.joined(separator: "\n")
    }
}
