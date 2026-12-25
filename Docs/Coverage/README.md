# Transport coverage · 23 December 2026

Routivio uses BVG with VBB failover for Berlin radar. Other areas use Transitous for timetable segments, stops, departures and routing where available. Positions outside Berlin are estimates even when delays are available. The map only requests a local window. The desktop audit downloads timetable data separately.

See the [107-location follow-up](Supplements.md) for additional stop records, frequency boards and unresolved service gaps.

## Initial rollout

|Order|Area|What the check established|
|---|---|---|
|1|[Germany](Germany.md)|Scheduled travel in 16 state capitals and 16 secondary samples. Berlin and Hamburg use a second district.|
|2|[Europe](Europe.md)|49 of 52 sample areas have nearby stops. This includes Germany, Guernsey, Kosovo and transcontinental countries.|
|3|[Asia](Asia.md)|16 of 44 country or territory entries have a stop sample.|
|4|[Africa](Africa.md)|12 of 54 have a stop sample.|
|5|[North America](NorthAmerica.md)|8 of 26 have a stop sample.|
|6|[South America](SouthAmerica.md)|8 of 12 have a stop sample.|
|7|[Oceania](Oceania.md)|2 of 14 have a stop sample.|

Each of the 202 entries belongs to one group. There are 95 positive stop samples. The other 107 entries include 104 outside Europe with no selected Transitous timetable and three European gaps. Targeted Transitous stop lookups in Valletta, San Marino and Astana returned empty lists. Yerevan uses the railway station because the original city center was beyond 2 km. The Rome feed supplies the sample near Vatican City. A border sample cannot establish service within that country.

Cities outside Europe are representative network locations, sometimes near a terminal instead of the city center. For example, the shortcuts for Phnom Penh, Islamabad, Managua and Caracas use stop areas after the initial locations returned no nearby stops. A sample does not establish nationwide coverage, timetable validity today or current operation. No location was classified as live based on a catalogue listing.

## Work by data type

1. **Stops and schedules** — Use published GTFS stops for discovery. Germany also joins route IDs, trips, service dates, exceptions and consecutive stop times. The national DELFI extract alone missed Hanover. Adding VBN and VBB brought the German result to 32/32.
2. **Vehicle positions** — Verify measured coordinates, age, trip identity and removal of stale vehicles separately from timing estimates. Direct vehicle feeds outside Berlin still need integration.
3. **Delays and cancellations** — Preserve the original calendar and projected times. A Hanover map sample returned 127 segments with 91 realtime flags. A Tokyo sample returned 143 with no realtime flags. These are counts of segments in single responses, not vehicles on screen.
4. **Alerts, accessibility and additional providers** — [Candidate inventory](Candidates.md) separates schedules, vehicle positions, trip updates and alerts. Review terms, authentication, rate limits, agency overlap, accessibility fields and coverage before activation. Ecuador, Guatemala, Honduras and the Dominican Republic have additional schedule leads in this inventory.
5. **Application checks** — Replay 32 actual German bus stop pairs with synthetic dates and two-minute durations through the Swift and Java timetable decoders. Check motion, center anchoring and directory coordinates. These offline tests do not establish device frame rates or validate every live endpoint. A full operational check still needs local departures, trip details, routing and actual vehicle evidence per network.

## Reproduce

Use the repository root, Python 3.10+, curl, JDK 17 and Xcode. Use a fresh cache when updating the snapshot. German archives total roughly 575 MB. Audit downloads are separate from the app. Avoid repeated automated journey API calls and follow the [Transitous usage policy](https://transitous.org/api/).

```sh
mkdir -p Build/coverage
ua='Routivio/1.0 (https://github.com/chandrasekar-r/Routivio)'
for source in DELFI VBN VBB; do
  curl -fsSL -A "$ua" "https://api.transitous.org/gtfs/de_${source}.gtfs.zip" -o "Build/coverage/$source.zip" || exit 1
done
curl -fsSL -A "$ua" https://api.transitous.org/gtfs/license.json -o Build/coverage/license.json
curl -fsSL 'https://storage.googleapis.com/storage/v1/b/mdb-csv/o/sources.csv?alt=media' -o Build/coverage/mobility.csv
python3 Tests/Coverage/germany.py &&
python3 Tests/Coverage/replay.py &&
python3 Tests/Coverage/audit.py Europe Asia Africa 'North America' 'South America' Oceania &&
python3 Tests/Coverage/catalogue.py
```

The audit requests the stops member of selected archives using HTTP ranges. Feed names can change with timetable years. Review unverified entries, update Tests/Coverage/feeds.txt and retain failing evidence. The summary above is a dated snapshot. The scripts regenerate the regional tables.

Run the app checks in zsh with a desktop org.json JAR on the Java classpath. The Android app itself uses the system JSON parser.

```zsh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
out=$(mktemp -d)
sources=(Routivio/{Models,APIModels,RoutingModels,TransitService,EuropeTransit,Drive,PlaceSearch,SavedTransit}.swift)
xcrun swiftc "${sources[@]}" Tests/Coverage/Replay.swift -o "$out/replay" && "$out/replay"
json=$(find ~/.gradle/caches/modules-2/files-2.1/org.json/json -name '*.jar' | head -1)
javac -cp "$json" -d "$out" Android/app/src/main/java/app/routivio/{Actor,Camera3D,Geo,Rail,Transit}.java Android/tests/CoverageTest.java
java -ea -cp "$out:$json" app.routivio.CoverageTest
```

See [service and data credits](../../CREDITS.md).
