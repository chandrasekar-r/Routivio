# Follow-up on the 107 gaps

The [initial audit](README.md) measured one Transitous schedule source per sample. The [supplementary directory](Directory.md) tests local fallbacks for the 107 gaps. These are separate measures.

## Results on 23 December 2026

- [The original map samples](MappedStops.md) yielded named or referenced ground or ferry stops in 90 areas within 2 km. Another 14 had results only in a wider 5 km search. Where the original view was empty, the shortcut moves to the nearest sampled boarding point. The Koror, Palau check found two locations after Melekeok had none. Overall, 105 areas supplied 4,155 mapped objects. Stations and platforms can be distinct records for the same interchange.
- In order, the first three checks were Valletta (201), San Marino (60) and Astana (72). The first two extracts had line references at 181 and 53 objects respectively. Astana's had none. No open, verified live position feed was established for those three. Operator links in the stop details open the official websites.
- Guatemala City has 361 boarding points on 15 routes and Cuenca has 1,048 on 38 routes. These frequency-based GTFS feeds specify approximate intervals, not exact departures. The boards use the operator's local date, service exceptions and time from the route origin to the boarding stop. Terminal-only stops are excluded. The current calendars end on 27 September and 31 December 2027 respectively. Outside those dates no frequency data is shown. Quito retains its mapped stop shortcut and Cuenca appears in Other cities.
- The airport directory supplies 772 locations in 105 of the 107 countries or territories. For Micronesia and Tuvalu the verified shortcuts are Pohnpei International Airport and Funafuti International Airport. Their inclusion does not establish ground transport service.
- The new data is available under **Nearby** if the scheduled provider returns no stops or fails. Usable provider results retain priority. The search reads local files for relevant areas and returns up to 40 entries within 2 km. Local IDs never enter the departure API. No new position data is inferred from the directory.

## Outstanding source checks

The [Mobility Database inventory](Candidates.md), [Transitland Atlas](https://github.com/transitland/transitland-atlas), [GBFS registry](https://github.com/MobilityData/gbfs/blob/master/systems.csv) and operator searches are discovery tools. They cannot establish completeness across all agencies.

- The Dominican Republic candidate covers Santiago de los Caballeros and its calendar ended in 2019. The [Honduras candidate](https://github.com/Heysoybruno09/honduras-transit-gtfs) ended in 2025. Neither calendar is presented as current service.
- Five Saudi Dott discovery documents were reachable. Three availability samples were empty. The others cover rentals. The version 2.3 system records did not supply a reuse license and [the integration documentation](https://ridedott.dev/docs/services/gbfs/introduction/) describes authenticated access. They are excluded from this public-transit build.
- Inactive catalogue entries, unconfirmed reuse permissions, trip updates, disruption notices, real-time vehicle positions and journey planning still require network-by-network validation. A successful directory check is not a test of those capabilities.

## Testing

From the repository root with Xcode, JDK 17, Android SDK 34 and a desktop org.json JAR, run the following offline checks. Set JSON_JAR if the JAR is outside the Gradle cache.

```zsh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
zsh Tests/Coverage/verify.zsh
```

The tests use the Swift and Java readers sequentially for each shortcut. They check coordinates, distance order, duplicates, provider priority, failed and empty responses, local ID isolation, holiday exceptions and expiry. A successful test does not imply live API or physical device verification.

## Refreshing the snapshot

Use a separate working copy because the extraction scripts regenerate the index and data files. Run the offline checks first to build the reader executables. Use Python 3.11 or later. Cache the OpenFreeMap planet TileJSON as `Build/coverage/planet.json`, the OurAirports CSV as `airports.csv` and the two licensed GTFS archives as `GT.zip` and `EC.zip` under the same directory. Check [source terms](../../CREDITS.md) and review any provider changes first. Archive or clear stale source caches before a new snapshot.

1. Run `python3 -B Tests/Coverage/gaps.py` for the geographic audit. It uses sequential Overpass and OpenFreeMap queries and halts on download or validation errors. The test data is cached for retries.
2. Run `python3 Tests/Coverage/intervals.py GT EC` to compile the active frequency boards. Check service dates before proceeding.
3. Run `python3 -B Tests/Coverage/supplements.py` to regenerate the directory and run both readers before moving between locations. Repeat the offline checks and inspect the two native packages before shipping.
