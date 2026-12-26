#!/bin/sh
printf '%s\n' "$@" >> /Users/rc/Downloads/BerlinLive/Spikes/blood-native/tools/cc-args.log
exec /usr/bin/clang "$@"
