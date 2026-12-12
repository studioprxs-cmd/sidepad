#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
pd_java="${JAVA_HOME:-$(/usr/libexec/java_home -v 17)}"
mkdir -p build/tests
"$pd_java/bin/javac" -d build/tests android/src/studio/prxs/paddisplay/TouchGesture.java android/src/studio/prxs/paddisplay/StreamStats.java android/src/studio/prxs/paddisplay/CursorPackets.java android/src/studio/prxs/paddisplay/AvcFormat.java android/src/studio/prxs/paddisplay/AirPlayFrames.java tests/TouchGestureTest.java tests/StreamStatsTest.java tests/CursorPacketsTest.java tests/AirPlayFramesTest.java android/src/studio/prxs/paddisplay/VideoPacketBuffer.java android/src/studio/prxs/paddisplay/AirPlayDrain.java tests/VideoBufferTest.java android/src/studio/prxs/paddisplay/ReleasePolicy.java tests/ReleasePolicyTest.java android/src/studio/prxs/paddisplay/UpdateFile.java tests/UpdateFileTest.java
"$pd_java/bin/java" -cp build/tests studio.prxs.paddisplay.TouchGestureTest
"$pd_java/bin/java" -cp build/tests studio.prxs.paddisplay.StreamStatsTest
"$pd_java/bin/java" -cp build/tests studio.prxs.paddisplay.CursorPacketsTest
"$pd_java/bin/java" -cp build/tests studio.prxs.paddisplay.AirPlayFramesTest
"$pd_java/bin/java" -cp build/tests studio.prxs.paddisplay.VideoBufferTest
"$pd_java/bin/java" -cp build/tests studio.prxs.paddisplay.ReleasePolicyTest
"$pd_java/bin/java" -cp build/tests studio.prxs.paddisplay.UpdateFileTest
for pd_name in pen touch audio layout foreground update updater-state receiver tuning cursor transport; do
  clang -fobjc-arc -fmodules -O2 "mac/test-$pd_name.m" -o "build/tests/test-$pd_name" -framework Cocoa -framework ApplicationServices
  "build/tests/test-$pd_name"
done
