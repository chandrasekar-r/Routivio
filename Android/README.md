# Routivio for Android

This native Java preview targets Android 8.0 and newer. It uses a flat OpenStreetMap basemap and draws animated vehicles with Android Canvas. See the [iOS version](../README.md) for the MapKit 3D view.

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
2. Drag the map or pinch to zoom. Zoom closer if the header asks you to. Tap **Where to? → Explore cities** to try another region without a geocoder.
3. Tap a vehicle to follow its movement or isolate its line. Use **Lines** and **Modes** to filter the map. **Settings** includes an animation toggle and a way to clear filters.
4. Choose **Nearby** for departures around the map center. Search for a destination to plan transit journeys from the map center. Times use the device time zone.

## Data and limitations

Berlin uses BVG radar with VBB as a fallback. The app fetches route geometry separately for buses and selected trips. If geometry is unavailable, vehicles move directly between fixes. Outside Berlin, the app estimates movement from Transitous timetables and available delays. Some regions have no service data.

The app requests only foreground location permissions. The Android geocoder handles place and city searches. Tile requests reveal the viewed region to OpenStreetMap, and the HTTP cache stores tiles on the device. Open-Meteo gets rounded map coordinates. Transit providers receive the area, stop, trip or route endpoints needed for a request. See the [service credits](../CREDITS.md).

The Android preview has no tilted 3D buildings, satellite view, dedicated walking or driving directions, or full trip stopover sheet. Place search depends on an Android geocoding service. Use public endpoints lightly and review their terms before distributing a fork.

## Offline geometry check

Run from the Android directory with JDK 17. This checks map projection, route decoding, position matching and delayed reports without an emulator.

```sh
out=$(mktemp -d)
javac -d "$out" app/src/main/java/app/routivio/Geo.java tests/GeoTest.java
java -ea -cp "$out" app.routivio.GeoTest
```
