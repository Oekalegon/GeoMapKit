# GeoMapKit

A Swift mapping kit with its own vector renderer, for iOS, iPadOS, macOS and watchOS, used first for trail running. OpenStreetMap data (PBF) goes in; a lossless, spatially gridded feature store comes out and is drawn by the renderer.

Status: early. The design is in [docs/design/architecture.md](docs/design/architecture.md).

## Scope

- **v1:** map rendering only, on all platforms.
- **v2:** tracks (GPX, route following).
- **v3:** routing.

## Targets

| Target | Role |
|---|---|
| `GeoCore` | Web Mercator maths, tile coordinates, coordinates and bounding boxes |
| `OSMPBF` | PBF reader (nodes, ways, relations) and area cutting |
| `FeatureStore` | Own feature store (placeholder) |
| `MapStyle` | Style model (placeholder) |
| `MapRender` | Renderer (placeholder) |
| `Regions` | Region manifest, downloads, attribution (placeholder) |
| `MapBuilder` | The build pipeline (blocks, levels, open sea), shared by the tool and the apps |
| `MapLibrary` | The maps an app holds: files in one folder (a `.gmk` copied in, a folder of blocks or a very big file linked), a selection, and opening one map or all of them as one (`openAll()`) for drawing |
| `MapDownload` | Getting a map for an area into the library: a ready-made file from a server (`HostedMapIndex`), or built on the phone from Geofabrik region files (`GeofabrikPhoneBuilder`), with the plan, progress and cancel (`MapDownloadModel`) |
| `MapUI` | The SwiftUI map view (`MapView`): pan, zoom, turn, the scale ruler, a tap's coordinate (`onMapTap`) and overlays drawn with every frame (`mapLiveOverlays`) for drawing on the map |
| `Elevation` | Heights of places: the Copernicus DEM's GeoTIFF files read (`GeoTIFFElevationReader`, `CopernicusDEM`), and a small height grid per area to keep and send (`HeightGrid`); `HeightSource`, where a map gets its heights for hill shading and contour lines |
| `TrackMatching` | Matching a track to the paths (`TrackMatcher` on a `LineNetwork`), and the way along paths between two places (`PathRouter`) |
| `Tracks` | GPX files, the `Route` model (distances, projection) and activity tracks; no platform framework, so the Watch can read a route |
| `TrackOverlays` | Draws a `Route` over the map (`RouteOverlay`); `MapView(overlays:)` takes any `MapOverlay` |

All library targets build for iOS, iPadOS, macOS and watchOS 26, in Swift 6 language mode.

## Tools

`Tools/` is a separate package with the `geomapkit` command-line tool, used to measure the reader and the area cutter on real files. It never downloads anything; get a regional file from [Geofabrik](https://download.geofabrik.de) yourself.

```bash
swift run --package-path Tools -c release geomapkit scan region.osm.pbf
swift run --package-path Tools -c release geomapkit cut region.osm.pbf --center 59.9139,10.7522 --radius-km 15
```

`cut` prints the time per pass, peak memory (heap footprint and resident) and what the extract contains. `track info file.gpx` says what a GPX file holds and whether each track is an activity (points with times, in order). `border-scan` checks that the borders between countries survive the build (`geomapkit border-scan region.osm.pbf --bbox S,W,N,E`): it lists the ways of national border relations that are not stored as a border, and exits with 1 if there are any with no reason; run it on an area with land, river and sea borders after changing the border rules. The commands live in the `ToolCommands` library and return reports, so they are tested; the `geomapkit` executable only parses arguments and prints.

### The world overview

`world-overview` makes a small map of the whole world (about 1.5 MB, with the names of countries, one ordinary store file, for views from the whole world to about zoom 6 or 7) from Natural Earth GeoJSON, so an app can show where on the earth a region lies before it has any detailed map. It is made once and shipped with the app or fetched:

```bash
# the files come from github.com/nvkelso/natural-earth-vector (tag v5.1.2), folder geojson; keep them out of git
for f in ocean coastline lakes rivers_lake_centerlines admin_0_boundary_lines_land populated_places_simple admin_0_countries; do
  curl -sfLO https://raw.githubusercontent.com/nvkelso/natural-earth-vector/v5.1.2/geojson/ne_50m_$f.geojson; done
swift run --package-path Tools -c release geomapkit world-overview --input <folder> --output world.gmk
```

The file opens like any map (`MapView`, the map library) and the standard style draws it. See question 67 in `docs/design/architecture.md` for the choices and the measured sizes.

## Build and test

```bash
swift build
swift test
```

## Contributing

Git Flow: feature branches come from `develop` and merge into `develop` by pull request. `main` accepts only `release/*` and `hotfix/*`. PRs are reviewed with the `/geomapkit-pr-review` skill.

## Data

Map data is derived from OpenStreetMap, © OpenStreetMap contributors, available under the ODbL.

The world overview (`geomapkit world-overview`) is made from [Natural Earth](https://www.naturalearthdata.com) data, version 5.1.2 of [nvkelso/natural-earth-vector](https://github.com/nvkelso/natural-earth-vector), which is in the public domain (no permission or credit is needed; the file carries "Made with Natural Earth, public domain" as its attribution anyway).
