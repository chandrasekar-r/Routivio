#!/bin/sh
printf '%s\n' "$@" > /Users/rc/Downloads/BerlinLive/Spikes/blood-native/tools/ld-args.log
for a in "$@"; do
  case "$a" in
    @*) cp "${a#@}" /Users/rc/Downloads/BerlinLive/Spikes/blood-native/tools/last.rsp 2>/dev/null; printf '\n\n=== rsp file %s ===\n' "$a" >> /Users/rc/Downloads/BerlinLive/Spikes/blood-native/tools/ld-args.log; cat "${a#@}" >> /Users/rc/Downloads/BerlinLive/Spikes/blood-native/tools/ld-args.log 2>/dev/null;;
  esac
done
exit 1
