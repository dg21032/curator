#!/bin/bash
# Follows `main` on one Mac: build, tap through the app with the sample photos, take pictures, then wait for the next push.
# Results go to RESULTS_BRANCH in the repository that runs this. Ends after 20 idle minutes or 2 hours, or when a commit
# marked [testflight] passes, so the next step can upload it. [quick] skips the tests, for code that already passed.
# [store] also takes App Store pictures.
export BUNDLE_ID=com.dg21032.curator TEAM_ID=""
project="-project Curator.xcodeproj -scheme Curator -derivedDataPath build"
fast="ARCHS=arm64 ONLY_ACTIVE_ARCH=YES COMPILER_INDEX_STORE_ENABLE=NO CODE_SIGNING_ALLOWED=NO"
: "${RUNNER_TEMP:?}"
clock=$RUNNER_TEMP/started; [ -f "$clock" ] || date +%s > "$clock"
idle=$(date +%s); done_sha=$UPLOADED_SHA
out=$(mktemp -d "$RUNNER_TEMP/results.XXXXXX"); git init -q "$out"
git -C "$out" config user.name github-actions; git -C "$out" config user.email github-actions@users.noreply.github.com
auth="AUTHORIZATION: basic $(printf 'x-access-token:%s' "$RESULTS_TOKEN" | base64 | tr -d '\n')"
publish() {
  [ -f "$RUNNER_TEMP/uploads.txt" ] && cp "$RUNNER_TEMP/uploads.txt" "$out/uploads.txt"
  # Store pictures last for the whole session, because each push replaces the other results.
  [ -d "$RUNNER_TEMP/store" ] && cp -R "$RUNNER_TEMP/store" "$out/"
  git -C "$out" add -A; git -C "$out" commit -qm "$1" --allow-empty
  git -C "$out" -c "http.https://github.com/.extraheader=$auth" push -qf "https://github.com/$GITHUB_REPOSITORY" "HEAD:refs/heads/$RESULTS_BRANCH"
}
note() { echo "$1 $(( $(date +%s) - now ))s" >> "$out/result.txt"; }
limit() { perl -e 'alarm shift; exec @ARGV' "$@"; } # macOS has no timeout command

phone() { # name: starts that simulator with the sample photos in it
  D=$(xcrun simctl list devices available | grep -E "^ *$1 \(" | tail -1 | grep -oE '[0-9A-F-]{36}') || D=$(xcrun simctl create "$1" "$1")
  xcrun simctl list devices booted | grep -q "$D" && return
  limit 60 xcrun simctl boot "$D"
  limit 420 xcrun simctl bootstatus "$D" -b > /dev/null || { note "SIMULATOR STUCK"; xcrun simctl shutdown "$D"; xcrun simctl erase "$D"; xcrun simctl boot "$D"; limit 420 xcrun simctl bootstatus "$D" -b > /dev/null; }
  xcrun simctl status_bar "$D" override --time 9:41 --batteryState charged --batteryLevel 100 --wifiBars 3 --cellularBars 4 || true
  limit 180 xcrun simctl addmedia "$D" Samples/*.jpg
  note "SIMULATOR UP"
}
taps() { # folder for pictures, then test names
  local folder=$1; shift; mkdir -p "$folder"; local only=(); for t in "$@"; do only+=("-only-testing:CuratorUITests/CuratorUITests/$t"); done
  xcrun simctl uninstall "$D" $BUNDLE_ID 2> /dev/null; xcrun simctl keychain "$D" reset
  xcrun simctl install "$D" build/Build/Products/Debug-iphonesimulator/Curator.app; xcrun simctl privacy "$D" grant photos $BUNDLE_ID
  TEST_RUNNER_SHOTS="$folder" limit 1500 xcodebuild test-without-building $project -destination "id=$D" "${only[@]}" CODE_SIGNING_ALLOWED=NO > test.log 2>&1
  grep -E "error: |Executed [0-9]+ test|TEST EXECUTE|passed \(|failed \(" test.log | sort -u | head -40 >> "$out/result.txt"
  for report in $(find ~/Library/Logs/DiagnosticReports -name 'Curator*.ips' -newer "$out/sha.txt" 2>/dev/null | head -2); do
    grep -oE '"(symbol|sourceFile|sourceLine|type|signal|indicator)" ?: ?("[^"]*"|[0-9]+)' "$report" | head -70 | tr '\n' ' ' >> "$out/crashes.txt"; echo >> "$out/crashes.txt"
  done
  grep -q "TEST EXECUTE SUCCEEDED" test.log
}

if [ -n "$UPLOADED_SHA" ]; then
  echo "$UPLOADED_SHA" > "$out/sha.txt"
  { echo "UPLOAD $UPLOAD of ${UPLOADED_SHA::7}"; [ "$UPLOAD" = success ] || grep -iE "error|create the|invalid|denied" "$RUNNER_TEMP/upload.log" | tail -25; } | tee "$out/result.txt" >> "$RUNNER_TEMP/uploads.txt"
  publish "Upload $UPLOAD"
fi
while :; do
  git fetch -q --depth 1 origin main; sha=$(git rev-parse FETCH_HEAD); now=$(date +%s)
  if [ "$sha" = "$done_sha" ]; then
    [ $((now - idle)) -gt 1200 ] || [ $((now - $(cat "$clock"))) -gt 7200 ] && break
    sleep 5; continue
  fi
  before=$(git hash-object tools/mac_session.sh); git checkout -qf FETCH_HEAD
  [ "$before" = "$(git hash-object tools/mac_session.sh)" ] || UPLOADED_SHA= exec bash tools/mac_session.sh # this script changed too
  rm -rf "${out:?}"/*.txt "${out:?}/shots"; echo "$sha" > "$out/sha.txt"; passed=""; message=$(git log -1 --format=%B)
  xcodegen -q
  if xcodebuild build-for-testing $project -destination 'generic/platform=iOS Simulator' $fast > build.log 2>&1; then
    note "BUILD OK"; grep "warning:" build.log | grep -v appintents | sort -u | head -20 >> "$out/result.txt"; publish "Built ${sha::7}"
    if echo "$message" | grep -qF "[quick]"; then passed=1; else
      phone "iPhone 17"
      taps "$out/shots" testASetFromStartToFinish testTheFreePlanStopsAtThree && passed=1
      note "TESTS DONE"
    fi
    if [ -n "$passed" ] && echo "$message" | grep -qF "[store]"; then
      xcrun simctl shutdown all; phone "iPhone 17 Pro Max"; taps "$RUNNER_TEMP/store/APP_IPHONE_67" testASetFromStartToFinish testTheFreePlanStopsAtThree || note "STORE PICTURES INCOMPLETE"
    fi
    sips -Z 1100 "$out"/shots/*.png > /dev/null 2>&1
  else
    { echo "BUILD FAILED"; grep "error:" build.log | sort -u | head -80; } >> "$out/result.txt"
  fi
  echo "ALL DONE" >> "$out/result.txt"; publish "Finished ${sha::7}"; done_sha=$sha; idle=$(date +%s)
  if [ -n "$passed" ] && echo "$message" | grep -qF "[testflight]"; then
    xcrun simctl shutdown all # a running simulator starves the upload's build
    { echo "release=true"; echo "sha=$sha"; } >> "$GITHUB_OUTPUT"; exit 0
  fi
done
exit 0
