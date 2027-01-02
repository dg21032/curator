#!/bin/bash
# Prints declarations from the iOS SDK that Curator builds on.
F=$(xcrun --sdk iphoneos --show-sdk-path)/System/Library/Frameworks
echo "== MediaIntelligence"; ls "$F/MediaIntelligence.framework" "$F/MediaIntelligence.framework/Modules/"*; cat "$F"/MediaIntelligence.framework/Modules/MediaIntelligence.swiftmodule/arm64e-apple-ios.swiftinterface | head -400
S=$(xcrun --sdk iphonesimulator --show-sdk-path)/System/Library/Frameworks; echo "== in the simulator SDK:"; ls "$S" | grep -i MediaIntel
echo "== BackgroundTasks"; cat "$F/BackgroundTasks.framework/Headers/BGTaskRequest.h" "$F/BackgroundTasks.framework/Headers/BGTask.h" | grep -vE "^ *(///|\*|//)" | grep -v "^$"
grep -n "forTaskWithIdentifier" -B2 -A4 "$F/BackgroundTasks.framework/Headers/BGTaskScheduler.h" | tail -12
echo "== Photos"; grep -rnE "rating|Rating|addedDate" "$F/Photos.framework/Headers" | head -20
sed -n '/PHAssetCollectionSubtype)/,/};/p' "$F/Photos.framework/Headers/PhotosTypes.h" | grep -vE "^ *//"
