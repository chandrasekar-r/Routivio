# Routivio for Android

This native Java preview targets Android 8.0 and newer. Its perspective camera projects OpenStreetMap streets, extruded OpenFreeMap building footprints and shaded vehicle models onto Android Canvas. Buildings appear at street level (zoom 15.75 and closer) where geometry is available. Vehicles and route lines draw above the city for visibility.

## Build a debug APK

Use JDK 17, Gradle 8.9, Android SDK Platform 34 and Build Tools 34.0.0. Set `ANDROID_HOME` to the SDK directory and `JAVA_HOME` to the JDK directory. The project uses Android Gradle Plugin 8.5.2. The first build needs network access if the Gradle dependencies are not already cached.

From the repository root, run

```sh
cd Android
gradle :app:assembleDebug :app:lintDebug
```

The debug-signed APK is at `app/build/outputs/apk/debug/app-debug.apk`. This is a development build. Keep your signing key and SDK paths out of Git.

With a connected Android test device and USB debugging enabled, run

```sh
adb install -r app/build/outputs/apk/debug/app-debug.apk
```

## Explore

1. Allow foreground location access, or stay on the Berlin overview. Use **GPS** to return to your position.
2. Drag to pan, pinch to zoom or twist two fingers to rotate. Tap **2D** or **3D** to switch perspective and reset north. Zoom closer if the header asks you to. **Where to?** opens an as-you-type search dialog: bundled city matches appear immediately, then debounced Android Geocoder addresses biased to the current map view appear after a short pause. Typed queries and results are cached in memory for ten minutes per coarse map area. **Explore cities** stays available at the bottom of the dialog to browse another region without a geocoder.
3. Tap a vehicle or any trailing car to follow its movement or isolate its line. In 3D, Follow centers the lead car, tilts the map to 59° and eases into turns. Use **Lines** and **Modes** to filter the map. **Settings** includes an animation toggle and a way to clear filters.
4. Open **Nearby** to find and save stops. Add **Routivio departures** from your launcher, then use **Use for departure widget** on a saved stop to choose its board. Countdown estimates and the timestamp update when the widget refreshes.
5. Search for a destination to plan trips from the map center. In Berlin, **Step-free transit** requests accessible trips and excludes boarding or alighting at stations with known BrokenLifts outages. Check conditions before travelling. Times use the device time zone.

## Data and limitations

Berlin uses BVG radar with VBB as a fallback. The app fetches route geometry separately for buses and selected trips. If geometry is unavailable, vehicles move directly between fixes. Outside Berlin, the app estimates movement from Transitous timetables and available delays. Some regions have no service data.

The app requests only foreground location permissions. Place search first matches the bundled city directory, then sends the typed query to the Android geocoder with the visible map bounds as a hint. The Android geocoder handles address search; missing or offline geocoder results fall back to the local city matches. Tile requests reveal the viewed region to OpenStreetMap and OpenFreeMap, and the HTTP cache stores tiles on the device. Open-Meteo gets rounded map coordinates. Transit providers receive the area, stop, trip or route endpoints needed for a request. See the [service credits](../CREDITS.md).

Android uses Transitous for walking and driving directions and displays trip stops when the selected provider supplies them. The preview has no satellite view. Place search depends on an Android geocoding service. Use public endpoints lightly and review their terms before distributing a fork.

## Animation

Vehicle motion uses the display clock, samples the route ahead and behind the vehicle to steer, and carries speed into the next live report. A delayed Berlin bus report gets 7.5 seconds of gentle braking after the expected update. The bus stops at the last confirmed fix. Estimated trips keep their heading between scheduled segments.

Rail vehicles use individual solid cars with side windows, cab faces and couplings. Berlin profiles include eight-car S-Bahn trains, six- or eight-car U-Bahn trains and five- or seven-section trams. The models approximate typical vehicles, and actual service formations vary. Cars use the same perspective and scale as their spacing. Near a route start, sections appear as enough track becomes available. With a heading but no geometry, the cars line up straight. With neither, the line badge stays visible.

## Offline geometry and motion checks

Run from the Android directory with JDK 17 and the Android SDK. These tests cover projection, matching, simulated 60/90/120 Hz turns, a 1.26 second interruption and segment changes. They do not measure device frame rates.

```sh
out=$(mktemp -d)
sdk="$ANDROID_HOME/platforms/android-34/android.jar"
javac -cp "$sdk" -d "$out" app/src/main/java/app/routivio/{Actor,Buildings,Camera3D,Geo,Rail,Transit}.java tests/{Geo,Scene,Rail}Test.java
java -ea -cp "$out" app.routivio.GeoTest
java -ea -cp "$out:$sdk" app.routivio.SceneTest
java -ea -cp "$out:$sdk" app.routivio.RailTest
```

Place-search matching and its LRU/TTL cache are pure Java and need only the JDK. Run them from the Android directory:

```sh
out=$(mktemp -d)
javac -d "$out" app/src/main/java/app/routivio/{Geo,SearchResult,SearchCache,SearchIndex}.java tests/SearchTest.java
java -ea -cp "$out" app.routivio.SearchTest
```

## Wear OS

The standalone departure board supports Wear OS 3 and later. It uses on-watch
location permission to find nearby stops. Berlin Alexanderplatz is available
without location access.

```sh
gradle :wear:assembleDebug :wear:lintDebug
```

The watch APK is at `wear/build/outputs/apk/debug/wear-debug.apk`.

## Next ride on Android

Open a transit route to see the next boarding stop, departure countdown, and
the estimated time between connecting services. The map highlights the vehicle
when a current position matches the journey's provider and trip ID. Tap the
route banner to center the matching vehicle.
