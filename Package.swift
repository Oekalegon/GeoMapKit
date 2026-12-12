// swift-tools-version: 6.2

import PackageDescription

// GeoMapKit v1 scope: map rendering only (see docs/design/architecture.md).
// Every library target must build for iOS, iPadOS, macOS and watchOS.
// Tracks (GPX, the Route model, activities) are the first v2 target; routing comes in v3.

let package = Package(
    name: "GeoMapKit",
    platforms: [
        .iOS(.v26),
        .macOS(.v26),
        .watchOS(.v26),
    ],
    products: [
        .library(name: "GeoCore", targets: ["GeoCore"]),
        .library(name: "OSMPBF", targets: ["OSMPBF"]),
        .library(name: "FeatureStore", targets: ["FeatureStore"]),
        .library(name: "FeatureStoreBuilder", targets: ["FeatureStoreBuilder"]),
        .library(name: "MapStyle", targets: ["MapStyle"]),
        .library(name: "MapRender", targets: ["MapRender"]),
        .library(name: "MapUI", targets: ["MapUI"]),
        .library(name: "Regions", targets: ["Regions"]),
        .library(name: "MapBuilder", targets: ["MapBuilder"]),
        .library(name: "MapLibrary", targets: ["MapLibrary"]),
        .library(name: "MapDownload", targets: ["MapDownload"]),
        .library(name: "Tracks", targets: ["Tracks"]),
        .library(name: "TrackOverlays", targets: ["TrackOverlays"]),
        .library(name: "TrackMatching", targets: ["TrackMatching"]),
        .library(name: "TrackStorage", targets: ["TrackStorage"]),
        .library(name: "TrackImport", targets: ["TrackImport"]),
        .library(name: "TrackHeatMap", targets: ["TrackHeatMap"]),
        .library(name: "Elevation", targets: ["Elevation"]),
    ],
    targets: [
        // Web Mercator maths, tile coordinates, geometry.
        .target(name: "GeoCore"),

        // PBF reader, area cutting, OSMDataSource.
        .target(name: "OSMPBF", dependencies: ["GeoCore"]),

        // Own spatially gridded feature store: writer, memory-mapped reader.
        .target(name: "FeatureStore", dependencies: ["GeoCore"]),

        // Builds feature store files from an OSM extract (iOS and macOS; the Watch only reads).
        .target(name: "FeatureStoreBuilder", dependencies: ["GeoCore", "OSMPBF", "FeatureStore"]),

        // Style model with zoom-dependent values.
        .target(name: "MapStyle", dependencies: ["FeatureStore"]),

        // Renderer protocol and the Canvas / Core Graphics backend; hill shade and contour lines from Elevation's heights.
        .target(name: "MapRender", dependencies: ["GeoCore", "FeatureStore", "MapStyle", "Elevation"]),

        // SwiftUI map view: cached image, pan and zoom. Builds for all four platforms.
        .target(name: "MapUI", dependencies: ["GeoCore", "FeatureStore", "MapStyle", "MapRender", "Elevation"]),

        // Region manifest, downloads, attribution.
        .target(name: "Regions", dependencies: ["GeoCore", "FeatureStore"]),

        // The build pipeline: blocks, levels and open sea from source files in the cache. Shared by the command-line tool and the apps.
        .target(name: "MapBuilder", dependencies: ["GeoCore", "OSMPBF", "FeatureStore", "FeatureStoreBuilder", "MapStyle", "Regions"]),

        // The maps an app holds: files in one folder (copied in, or linked to a folder of blocks or a very big file), a selection, opening
        // a map for drawing. Builds for all four platforms.
        .target(name: "MapLibrary", dependencies: ["GeoCore", "FeatureStore"]),

        // Getting a map for an area into the library: one from the library itself, a ready-made one from a server, or one built on the
        // phone from OpenStreetMap data, with the plan, progress and cancel an app shows. Depends on the build pipeline; it builds for
        // all four platforms, but the Watch never downloads or builds.
        .target(name: "MapDownload", dependencies: ["GeoCore", "FeatureStore", "MapLibrary", "Regions", "MapBuilder"]),

        // GPX files, the Route model and activity tracks (v2). Free of any platform framework, so the Watch can read a Route.
        .target(name: "Tracks", dependencies: ["GeoCore"]),

        // Overlays that draw tracks and routes over the map (a `Route` as a line with start, end and waypoint markers).
        .target(name: "TrackOverlays", dependencies: ["GeoCore", "MapRender", "MapStyle", "Tracks", "TrackMatching"]),

        // Matching recorded tracks to the lines of a map (v2): the line network of a map area and, later, the matcher. Runs on the phone and the Mac.
        // `Tracks` is for the matcher (step b2); the line network does not use it yet.
        .target(name: "TrackMatching", dependencies: ["GeoCore", "FeatureStore", "Tracks"]),
        // The segment database. TrackMatching is for TrackLeg, the unit that is stored.
        .target(name: "TrackStorage", dependencies: ["GeoCore", "Tracks", "TrackMatching"]),
        // From an app's activities to the store: category suggestions, bulk selection, clean, match, legs, add.
        // The heat map and its time-lapse: the counts of the store on the ways of a map, as overlays.
        .target(name: "TrackHeatMap", dependencies: ["GeoCore", "FeatureStore", "MapRender", "TrackMatching", "TrackStorage", "TrackOverlays"]),
        .target(name: "TrackImport", dependencies: ["GeoCore", "Tracks", "TrackMatching", "TrackStorage"]),

        // Heights (question 73): the Copernicus DEM's files read, and the small height grid kept with a map block. Builds for
        // all four platforms.
        .target(name: "Elevation", dependencies: ["GeoCore"]),

        // Builds small PBF files for tests (test-only; no product).
        .target(name: "PBFTestSupport", path: "Tests/PBFTestSupport"),

        .testTarget(name: "GeoCoreTests", dependencies: ["GeoCore"]),
        .testTarget(name: "ElevationTests", dependencies: ["Elevation", "GeoCore"]),
        .testTarget(name: "MapLibraryTests", dependencies: ["MapLibrary", "FeatureStore", "GeoCore"]),
        .testTarget(name: "MapDownloadTests", dependencies: ["MapDownload", "MapLibrary", "FeatureStore", "Regions", "GeoCore"]),
        .testTarget(name: "OSMPBFTests", dependencies: ["OSMPBF", "GeoCore", "PBFTestSupport"]),
        .testTarget(name: "FeatureStoreBuilderTests", dependencies: ["FeatureStoreBuilder", "FeatureStore", "GeoCore", "OSMPBF", "PBFTestSupport"]),
        .testTarget(name: "MapStyleTests", dependencies: ["MapStyle", "FeatureStore"]),
        .testTarget(name: "MapRenderTests", dependencies: ["MapRender", "MapStyle", "FeatureStore", "GeoCore", "Elevation"]),
        .testTarget(name: "MapUITests", dependencies: ["MapUI", "MapRender", "MapStyle", "FeatureStore", "GeoCore", "Elevation"]),
        .testTarget(name: "FeatureStoreTests", dependencies: ["FeatureStore", "GeoCore"]),
        .testTarget(name: "MapBuilderTests", dependencies: ["MapBuilder", "MapStyle", "FeatureStore", "FeatureStoreBuilder", "GeoCore", "OSMPBF", "Regions"]),
        .testTarget(name: "RegionsTests", dependencies: ["Regions", "GeoCore"]),
        .testTarget(name: "TracksTests", dependencies: ["Tracks", "GeoCore"]),
        .testTarget(name: "TrackMatchingTests", dependencies: ["TrackMatching", "FeatureStore", "FeatureStoreBuilder", "Tracks", "GeoCore"]),
        .testTarget(name: "TrackHeatMapTests", dependencies: ["TrackHeatMap", "MapRender", "TrackOverlays", "TrackStorage", "TrackMatching", "FeatureStore", "FeatureStoreBuilder", "GeoCore", "Tracks"]),
        .testTarget(name: "TrackImportTests", dependencies: ["TrackImport", "TrackStorage", "TrackMatching", "FeatureStore", "FeatureStoreBuilder", "Tracks", "GeoCore"]),
        .testTarget(name: "TrackStorageTests", dependencies: ["TrackStorage", "TrackMatching", "Tracks", "GeoCore"]),
        .testTarget(name: "TrackOverlaysTests", dependencies: ["TrackOverlays", "TrackMatching", "FeatureStore", "MapRender", "MapStyle", "Tracks", "GeoCore"]),
    ],
    swiftLanguageModes: [.v6]
)
