<p align="center">
  <img src="Routivio/Assets.xcassets/RoutivioMark.imageset/Mark.png" width="86" alt="Routivio logo">
</p>

# Routivio

Explore public transport on a moving map. Follow a bus through Berlin, check the next departures near you, or jump to Vienna and see where a tram is expected to be along its route.

<p align="center">
  <img src="Docs/Berlin.png" width="32%" alt="Berlin with live BVG vehicles in the Routivio map">
  &nbsp;&nbsp;
  <img src="Docs/Vienna.png" width="32%" alt="Vienna with estimated tram and bus positions">
</p>

<p align="center"><em>iOS simulator · Berlin and Vienna</em></p>

## Choose a platform

| Platform | Map and navigation | Build guide |
| --- | --- | --- |
| iOS 17+ | 3D Apple Maps, live vehicle tracking, transit, walking and driving | [Xcode](BUILD_ON_MAC.md) |
| Android 8.0+ preview | 3D buildings and vehicles, follow camera, nearby departures and transit routes | [Build an APK](Android/README.md) |

## Try it on iPhone or iPad

Use a Mac with Xcode, an iOS 17 or newer simulator, and an internet connection. The app uses SwiftUI, MapKit and Core Animation with no external Swift packages.

```sh
git clone https://github.com/chandrasekar-r/Routivio.git
cd Routivio
open Routivio.xcodeproj
```

Select the **Routivio** scheme and an iPhone simulator, then press **⌘R**. To explore without sharing your location, decline the location prompt and use **Where to?**. For a repeatable demonstration, add `-BerlinPreview` or `-ViennaPreview` under **Edit Scheme → Run → Arguments Passed On Launch** in a Debug build. Remove the argument to return to GPS.

[Device signing, simulator commands and tests](BUILD_ON_MAC.md)

## Explore the iOS map

- **Find a city.** Type in **Where to?** to see live suggestions as you type, plus recent destinations and bundled city matches. Tap a suggestion or a place (or the map icon beside a result) to pick a destination. The header follows the visible map center. Zoom in to start loading vehicles.
- **Follow a trip.** Tap a vehicle to see the next stop, available delays and platforms. Choose **Follow vehicle** to move the camera with it, or **Show trip on map** to inspect the route.
- **Narrow the view.** Use **Lines** for a particular service or **Modes** to filter buses, trams, rail and ferries. The layers menu controls road paths, nearby stops and the map style.
- **Plan a journey.** Tap a destination name to compare transit, walking and driving options. The origin switches to the map center when you browse away from your location. Choosing a route draws it on the map, narrows the live vehicles to its lines and lists them under **Active on this route** in the route details.
- **Control motion.** With iOS Reduce Motion enabled, turn on **Animate vehicles** in the layers menu to animate vehicles independently of camera motion.

## Coverage

Both apps share a destination list for Germany’s 16 state capitals and selected cities on six continents. Follow keeps the vehicle centered while the map moves underneath. Open the [coverage report](Docs/Coverage/README.md) for German timetable checks, regional stop samples, gaps and candidate feeds.

Open **Nearby** at a destination to see available stops. When the main provider has no results, a [supplementary directory](Docs/Coverage/Supplements.md) can provide mapped stops, airport locations or local bus intervals. Guatemala City and Cuenca use estimates from frequency timetables. See [data terms](CREDITS.md) before redistributing.

## Reading the feed

| Map status | What it means |
| --- | --- |
| **Live BVG** | Berlin's primary radar feed via transport.rest. The app animates between reported positions. |
| **Live VBB** | The backup feed is serving the same map area after a failed or stale BVG response. |
| **Estimated** | Outside Berlin, Routivio uses Transitous stop times, route shapes and available delays to estimate progress. |
| **Last known** | A refresh failed. Previously displayed positions can be out of date while the app retries. |

The app requests a bounding box around the visible area and clips vehicles to the map footprint. A valid empty Berlin response stays empty. At wide zoom levels, requests pause until you zoom in. Coverage varies by operator, time and region. Animated movement and headings are estimates even when the underlying reports are live.

## How it works

| iOS source | Responsibility |
| --- | --- |
| [TransitMapView](Routivio/TransitMapView.swift) | Bridges SwiftUI and MapKit, projects vehicles onto the map and updates the camera at display refresh time. |
| [Drive](Routivio/Drive.swift) and [Components](Routivio/Components.swift) | Match positions to route geometry, turn the vehicle models and ease toward the last confirmed position when updates arrive late. |
| [TransitService](Routivio/TransitService.swift) | Handles Berlin radar failover, stops, trips, departures, journeys and weather. |
| [EuropeTransit](Routivio/EuropeTransit.swift) | Decodes MOTIS shapes and caches a short timetable window so positions can update locally. |
| [PlaceSearch](Routivio/PlaceSearch.swift) | Streams MapKit autocomplete suggestions, matches bundled city destinations, caches searches and cancels superseded requests. |
| [AppViewModel](Routivio/AppViewModel.swift) | Coordinates viewport changes, request cancellation, route vehicle filters, map filters and feed status. |

## Location and data services

Location access is optional and foreground-only. Routivio does not maintain a location history. Browsing can send map bounds, stop or trip identifiers, approximate weather coordinates and journey endpoints to the relevant providers. On iOS, Apple handles maps, city lookups, place search, walking and driving directions. Berlin journey planning asks Transitous and VBB in parallel and keeps the first non-empty answer; outside Berlin, Transitous alone is used. Android uses its system geocoder (biased to the visible map) plus the bundled city list and caches OpenStreetMap and OpenFreeMap tiles locally.

The public [Transitous API](https://transitous.org/api/) is for light, noncommercial, open-source use. Before distributing a fork, give it its own contact URL in the User-Agent and review provider terms. See [Transitous sources](https://transitous.org/sources/), [© OpenStreetMap contributors](https://www.openstreetmap.org/copyright) and [all service credits](CREDITS.md).

## Contributing

Run the [iOS checks](BUILD_ON_MAC.md) or [Android checks](Android/README.md) for the platform you changed. For a transit issue, include the city, line, approximate local time, feed label and what you expected to see. Please remove home locations, device identifiers, signing details and private logs from reports.

## Blood rewrite research

We are evaluating a rewrite of the iOS app in [Blood](https://github.com/anomalyco/blood). The options, simulator evidence and phased plan are in [Docs/Blood/README.md](Docs/Blood/README.md); the runnable spikes are in [Spikes](Spikes/README.md). Phase 1 is live: Berlin radar decode runs in Blood — see [Blood/README.md](Blood/README.md).

## License

Routivio's source code is available under the [MIT License](LICENSE). Map imagery, transit feeds and hosted services have their own terms.
