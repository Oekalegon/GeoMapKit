import FeatureStore
import FeatureStoreBuilder
import Foundation
import GeoCore
import MapBuilder
import OSMPBF
import ToolSupport

/// Turns reports into the text the tool prints.
public enum ReportFormatter {
    /// The text for a scan.
    public static func text(for report: ScanReport) -> String {
        var lines = [
            "File:      \(report.fileName), \(Formatting.bytes(report.fileSize))",
            "Header:    \(report.header.writingProgram ?? "unknown writer"), features \(report.header.requiredFeatures + report.header.optionalFeatures)",
        ]
        if let box = report.header.boundingBox {
            lines.append("Header box: south \(box.south), west \(box.west), north \(box.north), east \(box.east)")
        }
        lines.append("Objects:   \(Formatting.count(report.nodes)) nodes, \(Formatting.count(report.ways)) ways, \(Formatting.count(report.relations)) relations in \(Formatting.count(report.blocks)) blocks")
        lines.append("Decode:    \(Formatting.seconds(report.decodeTime)), \(rate(report.fileSize, report.decodeTime)) of file")
        lines.append(memoryLine(footprint: report.peakFootprint, resident: report.peakResident))
        return lines.joined(separator: "\n")
    }

    /// The text for a cut.
    public static func text(for report: CutReport) -> String {
        let area = report.area
        var lines = [
            "File: \(report.fileName), \(Formatting.bytes(report.fileSize))",
            "Area: south \(area.south), west \(area.west), north \(area.north), east \(area.east)",
            "",
            "\(pad("Pass", 24)) \(pad("time", 9, left: true)) \(pad("file rate", 11, left: true))   peak memory so far",
        ]
        for timing in report.passes {
            let isFilePass = timing.pass != .assembly
            let fileRate = isFilePass ? rate(report.fileSize, timing.duration) : "-"
            lines.append("\(pad(describe(timing.pass), 24)) \(pad(Formatting.seconds(timing.duration), 9, left: true)) \(pad(fileRate, 11, left: true))   \(Formatting.bytes(timing.peakMemoryAtStart))")
        }
        lines.append("Total: \(Formatting.seconds(report.totalTime))")
        lines.append(memoryLine(footprint: report.peakFootprint, resident: report.peakResident))
        let summary = report.summary
        lines += [
            "",
            "Extract",
            "  nodes:     \(Formatting.count(summary.nodes)) (\(Formatting.count(summary.taggedNodes)) tagged, \(Formatting.count(summary.nodesOutsideBox)) outside the box)",
            "  ways:      \(Formatting.count(summary.ways))",
            "  relations: \(Formatting.count(summary.relations)) (\(Formatting.count(summary.incompleteRelations)) incomplete)",
            "  nodes referenced but missing from the file: \(summary.missingNodes)",
            "  way vertices: \(Formatting.count(summary.wayVertices))",
            "  extract in memory: \(Formatting.bytes(Int64(summary.memoryBytes)))",
        ]
        return lines.joined(separator: "\n")
    }

    /// The text for a render.
    public static func text(for report: RenderReport) -> String {
        var lines = [
            "Render",
            "  image: \(report.outputName), \(report.pixelWidth) x \(report.pixelHeight) px, \(Formatting.bytes(Int64(report.pngBytes)))",
            "  scene: \(Formatting.seconds(report.sceneTime)), \(report.band) band, \(report.cellCount) cells, \(Formatting.count(report.featureCount)) features in \(report.stepCount) steps",
            "  draw:  \(Formatting.seconds(report.drawTime)) (draw and PNG encode)",
        ]
        if let built = report.outdatedRuleTable, let current = report.currentRuleTable {
            lines.append("")
            lines.append("note: the store was built with rule table \(built), this tool builds with \(current). Classes and bands added since (the sea, sidewalks, road areas, streets and buildings at zoom 14, water outlines, park borders, piers, names of borders and the side each name is on) may be missing, and borders may be drawn the old way; rebuild the store to get them.")
        }
        return lines.joined(separator: "\n")
    }

    /// The text for the source files of an area.
    public static func text(for report: SourcesReport) -> String {
        let area = report.area
        var lines = [
            report.blockCount.map { "Blocks: \($0), in south \(area.south), west \(area.west), north \(area.north), east \(area.east)" }
                ?? "Area: south \(area.south), west \(area.west), north \(area.north), east \(area.east) (whole cells)",
            "Cache: \(report.cacheDirectory.path)",
            "",
            "Source files (the one that covers most of the area first)",
        ]
        for item in report.plan.items {
            let size = item.size.map(Formatting.bytes) ?? "size unknown"
            let state: String
            switch item.action {
            case .useCached: state = item.checkFailure == nil ? "in the cache" : "in the cache (could not be checked: \(item.checkFailure ?? ""))"
            case .download: state = report.downloaded ? "downloaded" : "to download"
            case .update: state = report.downloaded ? "updated" : "newer on the server, to download"
            }
            var line = "  \(pad(item.region.name, 28)) \(pad(item.region.id, 20)) \(pad(state, 34)) \(size)"
            if item.alreadyDownloaded > 0, !report.downloaded { line += " (\(Formatting.bytes(item.alreadyDownloaded)) already there)" }
            lines.append(line)
        }
        if report.blockCount == nil {
            lines.append("  The outlines of these regions cover \(Int((report.plan.coveredShare * 100).rounded())) % of the area.")
        }
        lines.append("")
        if report.downloaded {
            lines.append("Downloaded in \(report.downloadTime.map(Formatting.seconds) ?? "-").")
        } else if report.plan.needsDownload {
            let bytes = Formatting.bytes(report.plan.bytesToDownload)
            lines.append("To download: \(report.plan.hasUnknownSizes ? "at least " : "")\(bytes). Nothing was downloaded; run 'geomapkit fetch' with the same area and --yes to get it.")
        } else {
            lines.append("Everything is in the cache.")
        }
        return lines.joined(separator: "\n")
    }

    /// The text for a comparison of two stores.
    public static func text(for comparison: StoreComparison) -> String {
        var lines = [
            "Cells in both stores: \(Formatting.count(comparison.cellsCompared)), identical: \(Formatting.count(comparison.cellsIdentical)), different: \(Formatting.count(comparison.cellsCompared - comparison.cellsIdentical))",
            "Cells only in the first store: \(Formatting.count(comparison.cellsOnlyInFirst))"
                + (comparison.cellsSkippedNearEdge > 0 ? "; left out near its edge: \(Formatting.count(comparison.cellsSkippedNearEdge))" : ""),
            "Features that differ: \(Formatting.count(comparison.differenceCount))",
        ]
        for difference in comparison.differences {
            lines.append("  cell \(difference.cell.x)/\(difference.cell.y), \(difference.band): only in the \(difference.onlyIn) store: \(difference.feature)")
        }
        if comparison.differenceCount > comparison.differences.count {
            lines.append("  ... and \(comparison.differenceCount - comparison.differences.count) more")
        }
        return lines.joined(separator: "\n")
    }

    /// One line for a block that is done.
    public static func line(for outcome: BlockOutcome, blockZoom: Int) -> String {
        let name = "block \(blockZoom)/\(outcome.x)/\(outcome.y)"
        let regions = outcome.regions.isEmpty ? "" : " (\(outcome.regions.joined(separator: ", ")))"
        switch outcome.status {
        case .built(let bytes, let cells, let seconds):
            return "\(name): built, \(Formatting.bytes(bytes)), \(Formatting.count(cells)) cells, \(String(format: "%.1f", seconds)) s\(regions)"
        case .upToDate: return "\(name): up to date, left as it is\(regions)"
        case .empty: return "\(name): nothing to store\(regions)"
        }
    }

    /// One line for a level block that is done.
    public static func line(for outcome: LevelOutcome) -> String {
        let name = "level \(outcome.topZoom) block \(outcome.x)/\(outcome.y)"
        switch outcome.status {
        case .built(let bytes, let features, let seconds):
            let open = outcome.openAreaChains > 0 ? ", \(outcome.openAreaChains) open area chain\(outcome.openAreaChains == 1 ? "" : "s")" : ""
            return "\(name): built, \(Formatting.bytes(bytes)), \(Formatting.count(features)) features, \(String(format: "%.1f", seconds)) s\(open)"
        case .upToDate: return "\(name): up to date, left as it is"
        case .empty: return "\(name): nothing to store"
        }
    }

    /// The text for a finished `merge-maps` run.
    public static func text(for report: MapMergeReport) -> String {
        var lines = ["Merged map: \(report.blocks) blocks, \(report.written) written\(report.replaced > 0 ? " (\(report.replaced) replaced a smaller block)" : ""), levels: \(report.hasLevels ? "kept" : "none")"]
        if !report.overlaps.isEmpty {
            lines.append("Tiles that more than one map had: \(report.overlaps.count)")
            for overlap in report.overlaps.prefix(20) {
                let others = zip(overlap.dropped, overlap.droppedBytes).map { "\($0) \(Formatting.bytes($1))" }.joined(separator: ", ")
                lines.append("  \(overlap.x)/\(overlap.y): kept \(overlap.kept) \(Formatting.bytes(overlap.keptBytes)); left out \(others)")
            }
            if report.overlaps.count > 20 { lines.append("  … and \(report.overlaps.count - 20) more") }
        }
        for warning in report.warnings { lines.append("Note: \(warning)") }
        for step in report.nextSteps { lines.append("Next: \(step)") }
        return lines.joined(separator: "\n")
    }

    /// The text for a finished `build-levels` run.
    public static func text(for report: LevelRunReport) -> String {
        var built = 0, upToDate = 0, empty = 0
        for outcome in report.outcomes {
            switch outcome.status {
            case .built: built += 1
            case .upToDate: upToDate += 1
            case .empty: empty += 1
            }
        }
        var lines = ["", "Level blocks: \(report.outcomes.count), \(built) built, \(upToDate) up to date, \(empty) with nothing to store"]
        for summary in report.summaries {
            lines.append("  level \(summary.topZoom) (cells of zoom \(summary.storageZoom)): \(summary.blocks) block\(summary.blocks == 1 ? "" : "s"), \(Formatting.bytes(summary.bytes))")
        }
        lines.append("Area chains that did not close (drawn as outlines): \(report.openAreaChains); area ends joined to another chain: \(report.areaEndsJoined), \(report.areaEndsJoinedAlongBorder) of them along a border; chains closed on a small gap: \(report.areaChainsClosedBySmallGap)")
        lines.append("Manifest: \(report.manifestURL.path)")
        lines.append("Total: \(Formatting.seconds(report.totalTime)), peak memory footprint \(report.peakFootprint.map(Formatting.bytes) ?? "n/a")")
        return lines.joined(separator: "\n")
    }

    /// The text for a finished `build-region` run.
    public static func text(for report: BlockRunReport, blockZoom: Int) -> String {
        var built = 0, upToDate = 0, empty = 0
        var bytes: Int64 = 0
        for outcome in report.outcomes {
            switch outcome.status {
            case .built(let size, _, _): built += 1; bytes += size
            case .upToDate: upToDate += 1
            case .empty: empty += 1
            }
        }
        var lines = [
            "",
            "Blocks (zoom \(blockZoom)): \(report.outcomes.count) in the area, \(built) built (\(Formatting.bytes(bytes))), \(upToDate) up to date, \(empty) with nothing to store",
            "Manifest: \(report.manifestURL.path)",
            "Total: \(Formatting.seconds(report.totalTime)), peak memory footprint \(report.peakFootprint.map(Formatting.bytes) ?? "n/a")",
        ]
        if let sea = report.openSea, sea.changed || !sea.conflicting.isEmpty {
            lines.insert(
                "Open sea: \(sea.created.count) blocks added, \(sea.extended.count) completed with sea, \(sea.conflicting.count) left because their neighbours disagree",
                at: 2)
        }
        for warning in report.warnings { lines.append("warning: \(warning)") }
        return lines.joined(separator: "\n")
    }

    /// The text for an inspection.
    public static func text(for report: InspectReport) -> String {
        let total = report.objectsByClass.reduce(0) { $0 + $1.objects }
        var lines = ["Objects in \(report.fileName) by class (\(Formatting.count(total)) in all)"]
        for row in report.objectsByClass {
            lines.append("  \(pad(row.name, 14)) \(pad(Formatting.count(row.objects), 11, left: true))")
        }
        if let name = report.inspectedClass {
            lines.append("")
            lines.append("Most common tags in class \(name)")
            for row in report.topTags { lines.append("  \(pad(Formatting.count(row.objects), 9, left: true))  \(row.tag)") }
            lines.append("")
            lines.append("Most common keys in class \(name)")
            for row in report.topKeys { lines.append("  \(pad(Formatting.count(row.objects), 9, left: true))  \(row.tag)") }
        }
        return lines.joined(separator: "\n")
    }

    /// The text for a GPX file: its tracks (with whether each is an activity), routes and waypoints.
    public static func text(for report: TrackInfoReport) -> String {
        var lines = ["File:      \(report.fileName), \(Formatting.bytes(report.fileSize))" + (report.creator.map { ", created by \($0)" } ?? "")]
        if let name = report.name { lines.append("Name:      \(name)") }
        func quoted(_ name: String?) -> String { name.map { "\"\($0)\"" } ?? "(no name)" }
        func kilometres(_ metres: Double?) -> String { metres.map { String(format: "%.2f km", $0 / 1000) } ?? "length unknown" }
        lines.append("Tracks:    \(report.tracks.count)")
        for (index, track) in report.tracks.enumerated() {
            let type = track.type.map { " (\($0))" } ?? ""
            lines.append("  \(index + 1). \(quoted(track.name))\(type): \(Formatting.count(track.points)) points in \(track.segments) segment\(track.segments == 1 ? "" : "s"), \(kilometres(track.length))")
            if let box = track.box {
                lines.append(String(format: "     Box: %.5f,%.5f to %.5f,%.5f", box.south, box.west, box.north, box.east))
            }
            if let problem = track.routeProblem { lines.append("     Problem: \(problem)") }
            lines.append("     Times: \(Int((track.timedFraction * 100).rounded())) % of the points have a time")
            switch track.activity {
            case .success(let activity):
                let hours = Int(activity.duration) / 3600, minutes = Int(activity.duration) % 3600 / 60, seconds = Int(activity.duration) % 60
                let formatter = ISO8601DateFormatter()
                lines.append(String(
                    format: "     Activity: yes, started %@, %d:%02d:%02d, %.2f km, id %@", formatter.string(from: activity.startDate), hours, minutes,
                    seconds, activity.distance / 1000, activity.id))
            case .failure(let reason):
                lines.append("     Activity: no, \(reason.localizedDescription)")
            }
        }
        lines.append("Routes:    \(report.routes.count)")
        for (index, route) in report.routes.enumerated() {
            lines.append("  \(index + 1). \(quoted(route.name)): \(Formatting.count(route.points)) points, \(kilometres(route.length))" + (route.routeProblem.map { " (\($0))" } ?? ""))
        }
        lines.append("Waypoints: \(report.waypoints)" + (report.waypoints > 0 ? " (\(report.waypointsNearATrack) within 100 m of a track)" : ""))
        return lines.joined(separator: "\n")
    }

    /// The text for a border scan: the counts, the ways that are no border for a reason, and the ones that are no border and should be.
    public static func text(for report: BorderScanReport) -> String {
        let audit = report.audit
        var lines = [
            "Area:      \(report.cut.fileName), cut \(Formatting.seconds(report.cut.totalTime)), audit \(Formatting.seconds(report.auditTime))",
            "Ways of national border relations (admin_level=2): \(Formatting.count(audit.memberWays))",
            "  stored as countryBorder:         \(Formatting.count(audit.stored))",
        ]
        for reason in BorderAuditReport.Expected.allCases {
            let count = audit.expected[reason, default: 0]
            guard count > 0 else { continue }
            let text = reason == .coastline ? "a coastline (no border)" : "the limit of one country's waters (no border)"
            lines.append("  \(pad(text + ":", 32)) \(Formatting.count(count))")
        }
        lines.append("  outside the stored area:         \(Formatting.count(audit.outsideStoredArea))")
        lines.append("  not in the extract:              \(Formatting.count(audit.notInExtract))")
        if audit.memberWays == 0 {
            lines.append("No national border relation in the area; nothing was checked.")
        } else if audit.isClean {
            lines.append("Every border way in the area is stored or has a reason not to be.")
        } else {
            lines.append("")
            lines.append("NOT STORED AS A BORDER, WITH NO REASON: \(Formatting.count(audit.unexpectedCount)) ways")
            for group in audit.unexpected {
                lines.append("  \(pad(Formatting.count(group.count), 7, left: true))  \(group.signature)")
                for example in group.examples {
                    lines.append("           way \(example.wayID) in \(example.relations.joined(separator: " | "))")
                }
            }
        }
        return lines.joined(separator: "\n")
    }

    /// The text for a build: the cut, then the file and what went into it.
    public static func text(for report: BuildCommandReport) -> String {
        let statistics = report.statistics
        let counters = report.report
        var lines = [
            text(for: report.cut),
            "",
            "Build (\(report.profile == .full ? "full" : "watch") profile)",
            "  cut:   \(Formatting.seconds(report.cut.totalTime))",
            "  build: \(Formatting.seconds(report.buildTime))",
            "  file:  \(report.outputName), \(Formatting.bytes(Int64(statistics.fileBytes))), \(Formatting.count(statistics.cellCount)) cells written (verified)",
            "  extent: \(extentText(report.storedExtent))\(report.cut.area == report.requestedArea ? "" : " (the cut box was widened to whole cells)")",
            "  parts: cells \(Formatting.bytes(Int64(statistics.cellBytes))), strings \(Formatting.bytes(Int64(statistics.stringTableBytes))) (\(Formatting.count(statistics.stringCount)) strings), relations \(Formatting.bytes(Int64(statistics.relationTableBytes)))",
            "",
            "\(pad("Band", 8)) \(pad("bytes", 12, left: true)) \(pad("features", 10, left: true))",
        ]
        for band in ZoomBand.allCases {
            let bytes = statistics.bandBytes[band, default: 0]
            let features = statistics.featureCounts[band, default: 0]
            lines.append("\(pad(String(describing: band), 8)) \(pad(Formatting.bytes(Int64(bytes)), 12, left: true)) \(pad(Formatting.count(features), 10, left: true))")
        }
        lines += ["", "Features per class (detail band)"]
        let byClass = statistics.detailFeaturesByClass.sorted { $0.key < $1.key }
        for (rawValue, count) in byClass {
            let name = FeatureClass(rawValue: rawValue).map { String(describing: $0) } ?? "unknown(\(rawValue))"
            lines.append("  \(pad(name, 16)) \(pad(Formatting.count(count), 9, left: true))")
        }
        lines += [
            "",
            "Builder",
            "  nodes stored:     \(Formatting.count(counters.nodesStored))",
            "  ways:             \(Formatting.count(counters.waysStored)) stored, \(Formatting.count(counters.waysSuppressed)) suppressed (multipolygon members)",
            "  relations stored: \(Formatting.count(counters.relationsStored))",
            "  multipolygons:    \(Formatting.count(counters.multipolygonsAssembled)) assembled (\(Formatting.count(counters.multipolygonsWithRolesFromGeometry)) with roles from the geometry), \(Formatting.count(counters.multipolygonsIncomplete)) incomplete",
            "  footways beside roads: \(Formatting.count(counters.footwaysBesideRoads)) taken for sidewalks, \(Formatting.count(counters.footwaysInTown)) more in built-up areas (from \(Formatting.count(counters.townAreas)) built-up and \(Formatting.count(counters.greenAreas)) green areas)",
            "  sea:              \(Formatting.count(counters.coastlineWays)) coastline ways, \(Formatting.count(counters.seaPolygons)) sea polygons, \(Formatting.count(counters.seaIslands)) islands",
            "  coastline gaps:   \(Formatting.count(counters.seaGapsClosed)) closed with a straight line (longest \(String(format: "%.0f", counters.seaLongestGap)) m), \(Formatting.count(counters.seaEndsExtended)) ends at a country border carried on to the edge, \(Formatting.count(counters.coastlineWaysSkipped)) ways left out for a missing node",
            "  shores:           \(Formatting.count(counters.coastlineStretchesInRivers)) stretches of coastline in rivers and \(Formatting.count(counters.waterLineStretchesInWater)) of river centre lines in water areas left out, \(Formatting.count(counters.parkBorderStretchesInSea)) stretches of park borders in the sea",
            "  overlays:         \(Formatting.count(counters.overlayFeatures)) ways stored again as a border, a reserve border or a piste, \(Formatting.count(counters.waysTakingBorderFromRelation)) ways that took their border class from a relation, \(Formatting.count(counters.areaPoints)) points inside areas, \(Formatting.count(counters.waterLineStretchesInThinWater)) river stretches in thin water areas",
            "  pieces outside the cells: \(Formatting.count(counters.piecesOutsideCells))",
            "  rings too small for the mid band: \(Formatting.count(counters.ringsTooSmallForMid))",
            "  features skipped by the profile: \(Formatting.count(counters.featuresSkippedByProfile))",
        ]
        lines += extentWarning(for: report)
        if counters.seaOpenEnds > 0 {
            lines += [
                "",
                "warning: no sea was drawn. \(Formatting.count(counters.seaOpenEnds)) coastline end(s) lie inside the stored area and could not be joined with a straight line (too far apart, across another coastline, or a way with a missing node that is the only coastline), so the side the water is on cannot be followed to the edge of the area. Move the box edge out of the border area, or accept a map without the sea fill.",
            ]
        }
        return lines.joined(separator: "\n")
    }

    private static func extentText(_ box: BoundingBox) -> String {
        String(format: "south %.4f, west %.4f, north %.4f, east %.4f", box.south, box.west, box.north, box.east)
    }

    /// The warning lines for a file that does not cover the box it was asked for, or none.
    ///
    /// Only cells that lie completely inside the box are written, so a box edge that cuts through a cell drops the
    /// whole cell. The fix is a wider box.
    private static func extentWarning(for report: BuildCommandReport) -> [String] {
        let width = ExtentShortfall.oneCellInDegrees
        if report.statistics.cellCount == 0 {
            return ["", "warning: no cell lies completely inside the box, so nothing was stored. Use a box at least \(String(format: "%.3f", 2 * width)) degrees wide and high."]
        }
        let shortfall = report.shortfall
        guard !shortfall.isEmpty else { return [] }
        var sides: [String] = []
        for (name, degrees) in [("south", shortfall.south), ("west", shortfall.west), ("north", shortfall.north), ("east", shortfall.east)]
        where degrees > 0 {
            sides.append("\(name) by \(String(format: "%.3f", degrees))")
        }
        return [
            "",
            "warning: the file covers less than the box you asked for (\(sides.joined(separator: ", ")) degrees).",
            "         Only cells that lie completely inside the box are written, so a box edge that cuts a cell drops that cell.",
            String(format: "         Widen the box by about one cell (%.3f degrees) on those sides to cover it.", width),
        ]
    }

    private static func rate(_ bytes: Int64, _ duration: Duration) -> String {
        Throughput.megabytesPerSecond(bytes: bytes, duration: duration).map { String(format: "%.0f MB/s", $0) } ?? "-"
    }

    private static func memoryLine(footprint: Int64?, resident: Int64) -> String {
        "Peak memory: footprint \(footprint.map(Formatting.bytes) ?? "n/a") (heap, what the cut needs); resident \(Formatting.bytes(resident)) (includes touched pages of the mapped file)"
    }

    private static func pad(_ text: String, _ width: Int, left: Bool = false) -> String {
        let padding = String(repeating: " ", count: max(0, width - text.count))
        return left ? padding + text : text + padding
    }

    private static func describe(_ pass: AreaCutter.Pass) -> String {
        switch pass {
        case .insideNodes: "1 nodes inside box"
        case .ways: "2 ways touching box"
        case .relations: "3 relations"
        case .memberWays: "4 relation member ways"
        case .outsideNodes: "5 nodes outside box"
        case .assembly: "assembly (in memory)"
        }
    }
}
