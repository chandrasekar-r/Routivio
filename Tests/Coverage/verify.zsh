#!/bin/zsh
set -eu
: ${ANDROID_HOME:?Set ANDROID_HOME to the Android SDK root}
json=${JSON_JAR:-$(find ~/.gradle/caches/modules-2/files-2.1/org.json/json -name '*.jar' | head -1)}
test -f "$json"
out=$(mktemp -d)
ln -s "$PWD/Routivio/Directory/Stops" "$out/Stops"
mkdir -p Build/coverage/java
sources=(Routivio/{Models,APIModels,RoutingModels,TransitService,EuropeTransit,Drive,PlaceSearch,SavedTransit}.swift)
xcrun swiftc "${sources[@]}" Tests/Coverage/StopCheck.swift -o Build/coverage/StopCheck
xcrun swiftc "${sources[@]}" Tests/Coverage/StopFallback.swift -o "$out/check"
"$out/check"
javac -cp "$json:$ANDROID_HOME/platforms/android-34/android.jar" -d Build/coverage/java \
  Android/app/src/main/java/app/routivio/{MappedStops,Boards,Geo,Transit,LiftOutages}.java Android/tests/{StopFallback,StopCheck}.java
java -ea -cp "Build/coverage/java:$json" app.routivio.StopFallback
python3 -B Tests/Coverage/check_directory.py
