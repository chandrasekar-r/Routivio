# Native iOS design refresh

Design reference: [Routivio iOS screens](https://www.figma.com/design/1UYgWoGDlm5hk814v65cWw?node-id=3-17).
This refresh uses native SwiftUI sheets, actual MapKit and transit data, SF Symbols and the original Routivio mark. The example content in the design is not bundled.

## Device acceptance checklist

Run `zsh Scripts/check_journey_origin.zsh` on macOS, then follow [BUILD_ON_MAC.md](../BUILD_ON_MAC.md) to sign and run on a paired iPhone. Use the existing signing settings; don't commit Local.xcconfig.

- [ ] Live map: status accurately distinguishes live, estimated, stale and connecting; zoom, GPS and map settings work.
- [ ] Search: destination query, map shortcuts, recent places and autocomplete work.
- [ ] Starting point: GPS default, manual address and map center; denied-location recovery.
- [ ] Routes: select a non-default route, switch travel mode, verify step-free option, and tap Show selected route; compare mapped geometry.
- [ ] Directions: board at the correct stop, highlight an available vehicle, view legs, alternatives and clear route.
- [ ] Nearby: saved stops, location vs viewport, station map and departures.
- [ ] Departures: countdown, scheduled-only times, cancelled trips, platform changes, notices, saved stop/share and cached-data states.
- [ ] Modes: toggle each product and dismiss; verify actual map markers update, and last mode cannot be disabled.
- [ ] Lines: filter, save, clear and see notices; verify alert settings.
- [ ] Tracking: open a vehicle, follow, camera toggle, underground and last-known states, end follow.
- [ ] Empty map: zoom or change modes, then verify vehicles return when coverage permits.
- [ ] On a small iPhone and with larger Dynamic Type: verify sheets scroll, no controls clip and VoiceOver labels announce selected rows.

No device or simulator run is implied by this checklist.

## Automated visual smoke checks

The branch workflow builds and launches the app with real map data first. Then
`ROUTIVIO_DESIGN_SCREENS=1` runs the 11 design screens plus trip tracker using
deterministic DEBUG-only fixtures. Each screenshot must contain key screen
labels (Vision OCR); the map check requires the full “8 vehicles” label.
Screenshots are uploaded even when a check fails. These are rendering checks,
not a substitute for actual touch interactions or device acceptance testing.
