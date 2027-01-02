#!/bin/bash
# Follows `main` on one Mac: build, tap through the app with the sample photos, take pictures, then wait for the next push.
# Results go to RESULTS_BRANCH in the repository that runs this. Ends after 40 idle minutes or 2 hours, or when a commit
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
vision() { # the real models, on this Mac, with the samples, the simulator's own photos and a near copy of one
  mkdir -p "$RUNNER_TEMP/real"; [ -f "$RUNNER_TEMP/real/done" ] && return
  find "$HOME/Library/Developer/CoreSimulator/Devices/$D/data/Media/DCIM" -iname 'IMG_0*' \( -iname '*.jpg' -o -iname '*.heic' \) 2> /dev/null | grep -vE 'IMG_00(0[7-9]|[1-9])' | head -8 | while read -r f; do cp "$f" "$RUNNER_TEMP/real/"; done
  cp Samples/00-gold.jpg "$RUNNER_TEMP/real/a-copy.jpg"; sips -c 1150 860 "$RUNNER_TEMP/real/a-copy.jpg" --out "$RUNNER_TEMP/real/b-copy.jpg" > /dev/null
  swiftc -O tools/vision_check.swift -o "$RUNNER_TEMP/check" 2>> "$out/vision_mac.txt" && limit 400 "$RUNNER_TEMP/check" Samples/*.jpg "$RUNNER_TEMP"/real/*.* >> "$out/vision_mac.txt" 2>&1
  touch "$RUNNER_TEMP/real/done"
}
ready() { # installs the app and lets it measure the sample photos first, because that keeps every core of this small Mac busy
  xcrun simctl terminate "$D" $BUNDLE_ID 2> /dev/null; xcrun simctl uninstall "$D" $BUNDLE_ID 2> /dev/null
  xcrun simctl install "$D" build/Build/Products/Debug-iphonesimulator/Curator.app; xcrun simctl privacy "$D" grant photos $BUNDLE_ID
  limit 60 xcrun simctl launch "$D" $BUNDLE_ID -plan pro -sampleAlbums YES > /dev/null
  local data; data=$(xcrun simctl get_app_container "$D" $BUNDLE_ID data)
  for i in $(seq 90); do
    if [ -f "$data/Library/Application Support/scanned" ]; then note "PHOTOS MEASURED"; timings; xcrun simctl terminate "$D" $BUNDLE_ID; return; fi
    # What the app is doing, if it's taking long.
    [ "$i" = 15 ] && { sample "$(pgrep -x Curator | head -1)" 3 -mayDie 2> /dev/null | head -150 > "$out/sample.txt"; ps -Ao pcpu,comm -r | head -12 >> "$out/sample.txt"; }
    sleep 4
  done
  note "PHOTOS NOT MEASURED"; timings; publish "Not measured"; return 1
}
timings() { limit 60 xcrun simctl spawn "$D" log show --last 8m --info --debug --style compact --predicate 'subsystem == "com.dg21032.curator"' 2> /dev/null | grep -oE "(SCAN|FAILED) .*" | sort | head -260 > "$out/vision.txt"; }
taps() { # folder for pictures, then test names
  local folder=$1; shift; mkdir -p "$folder"; local only=(); for t in "$@"; do only+=("-only-testing:CuratorUITests/CuratorUITests/$t"); done
  xcrun simctl keychain "$D" reset; ready || return 1 # without photos every test would fail
  TEST_RUNNER_SHOTS="$folder" limit 2100 xcodebuild test-without-building $project -destination "id=$D" "${only[@]}" CODE_SIGNING_ALLOWED=NO > test.log 2>&1
  grep -E "error: |Executed [0-9]+ test|TEST EXECUTE|passed \(|failed \(" test.log | sort -u | head -40 >> "$out/result.txt"
  for report in $(find ~/Library/Logs/DiagnosticReports -name 'Curator*.ips' -newer "$out/sha.txt" 2>/dev/null | head -2); do
    grep -oE '"(symbol|sourceFile|sourceLine|type|signal|indicator)" ?: ?("[^"]*"|[0-9]+)' "$report" | head -70 | tr '\n' ' ' >> "$out/crashes.txt"; echo >> "$out/crashes.txt"
  done
  mv "$folder"/missing-*.txt "$out/" 2> /dev/null
  grep -q "TEST EXECUTE SUCCEEDED" test.log
}

# iPhone Duo closed, open like a book, propped up, and folded in the middle of things. Apple has no command for folding the
# simulator. hinge is a small script, fixed to the version that was reviewed for Holdfast.
duo() { # folder for pictures
  local to=$1 hinge=$RUNNER_TEMP/hinge gone=""; mkdir -p "$to"
  [ -d "$hinge" ] || { git clone -q https://github.com/artemnovichkov/hinge "$hinge" && git -C "$hinge" checkout -q 8dd901d7042e2235d94ec0476f027571147d4c10; }
  export HINGE_DEVICE=$D
  fold() { limit 60 "$hinge/bin/hinge" "$@" > /dev/null 2>> "$out/duo.txt"; }
  show() { limit 60 xcrun simctl launch --terminate-running-process "$D" $BUNDLE_ID -plan pro -show "$1" "${@:3}" > /dev/null; sleep "${2:-8}"; }
  snap() { fold screenshot "$to/$1.png"; xcrun simctl spawn "$D" launchctl list | grep -q "UIKitApplication:$BUNDLE_ID" || gone="$gone $1"; }
  fold close --wait; fold orient portrait
  xcrun simctl terminate "$D" $BUNDLE_ID 2> /dev/null; show sets 25
  for s in set sets browse feed; do show $s; snap "closed-$s"; done
  fold open --wait; fold orient portrait; sleep 3
  for s in set sets browse feed; do show $s; snap "book-$s"; fold 100; sleep 3; snap "book-half-$s"; fold open; sleep 1; done
  fold orient landscape-left; sleep 3
  for s in set browse; do show $s; fold 100; sleep 3; snap "propped-$s"; fold open; sleep 1; done
  # The editor's other pages, open and propped up.
  for m in open crop style caption songs; do show set 8 -mode $m; snap "book-set-$m"; done
  for s in walkthrough guide; do show $s; snap "book-$s"; done
  fold orient landscape-left; show set 8 -mode style; fold 100; sleep 3; snap "propped-set-style"; fold open; fold orient portrait; sleep 2
  # Every page through opening and closing, without starting again. A page that measured wide must not stay wide.
  fold orient portrait; sleep 2
  for s in set sets browse gallery feed; do show $s; fold close --wait; sleep 3; snap "fold-$s-1-closed"; fold open --wait; sleep 3; snap "fold-$s-2-open"; done
  xcrun simctl spawn "$D" log show --last 15m --info --style compact --predicate 'subsystem == "com.dg21032.curator"' 2> /dev/null | grep -oE "OVERFLOW .*" | sort | uniq -c > "$out/overflow.txt"
  [ -s "$out/overflow.txt" ] && { note "A PAGE WAS TOO WIDE"; gone="$gone overflow"; }
  fold close --wait # the next tests take their pictures on the outside
  note "DUO DONE"; [ -z "$gone" ] || { echo "DUO: the app wasn't running for$gone" >> "$out/result.txt"; return 1; }
}

if [ -n "$UPLOADED_SHA" ]; then
  echo "$UPLOADED_SHA" > "$out/sha.txt"
  { echo "UPLOAD $UPLOAD of ${UPLOADED_SHA::7}"; [ "$UPLOAD" = success ] || grep -iE "error|create the|invalid|denied" "$RUNNER_TEMP/upload.log" | tail -25; } | tee "$out/result.txt" >> "$RUNNER_TEMP/uploads.txt"
  publish "Upload $UPLOAD"
fi
while :; do
  git fetch -q --depth 1 origin main; sha=$(git rev-parse FETCH_HEAD); now=$(date +%s)
  if [ "$sha" = "$done_sha" ]; then
    [ $((now - idle)) -gt 2400 ] || [ $((now - $(cat "$clock"))) -gt 7200 ] && break
    sleep 5; continue
  fi
  before=$(git hash-object tools/mac_session.sh); git checkout -qf FETCH_HEAD
  [ "$before" = "$(git hash-object tools/mac_session.sh)" ] || UPLOADED_SHA= exec bash tools/mac_session.sh # this script changed too
  rm -rf "${out:?}"/*.txt "${out:?}/shots"; echo "$sha" > "$out/sha.txt"; passed=""; message=$(git log -1 --format=%B)
  # [sdk] prints what the SDK really declares for newer APIs, because their documentation is thin.
  if echo "$message" | grep -qF "[sdk]"; then bash tools/sdk_look.sh > "$out/sdk.txt" 2>&1; publish "SDK ${sha::7}"; fi
  xcodegen -q
  if xcodebuild build-for-testing $project -destination 'generic/platform=iOS Simulator' $fast > build.log 2>&1; then
    note "BUILD OK"; grep "warning:" build.log | grep -v appintents | sort -u | head -20 >> "$out/result.txt"; publish "Built ${sha::7}"
    # Only when asked, because it's only for choosing words and limits.
    echo "$message" | grep -qF "[words]" && swiftc -O tools/words_check.swift -o "$RUNNER_TEMP/words" 2>> "$out/words.txt" && limit 200 "$RUNNER_TEMP/words" >> "$out/words.txt" 2>&1
    # Apple's labels on ordinary photos. They're downloaded for this check only, and never kept in the repository.
    if echo "$message" | grep -qF "[labels]"; then
      mkdir -p "$RUNNER_TEMP/known"
      for n in n02099601_golden_retriever n02094433_Yorkshire_terrier n02110185_Siberian_husky n02123045_tabby n02124075_Egyptian_cat n09428293_seashore n09332890_lakeside n09193705_alp n04507155_umbrella n07920052_espresso n07873807_pizza n03028079_church n02980441_castle n04146614_school_bus n04285008_sports_car n11939491_daisy n02834397_bib n04356056_sunglasses n03445777_golf_ball n02504458_African_elephant n04591157_Windsor_tie n03877472_pajama; do
        [ -f "$RUNNER_TEMP/known/$n.jpg" ] || curl -sfL -m 30 "https://raw.githubusercontent.com/EliSchwartz/imagenet-sample-images/master/$n.JPEG" -o "$RUNNER_TEMP/known/$n.jpg"
      done
      curl -sfL -m 30 https://github.com/pytorch/hub/raw/master/images/dog.jpg -o "$RUNNER_TEMP/known/x_dog.jpg"; curl -sfL -m 30 https://github.com/ultralytics/yolov5/raw/master/data/images/bus.jpg -o "$RUNNER_TEMP/known/x_street_people.jpg"
      swiftc -O tools/labels_check.swift -o "$RUNNER_TEMP/labels" 2>> "$out/labels.txt" && limit 300 "$RUNNER_TEMP/labels" "$RUNNER_TEMP"/known/*.jpg "$RUNNER_TEMP"/real/IMG* >> "$out/labels.txt" 2>&1
    fi
    if echo "$message" | grep -qF "[quick]"; then passed=1; else
      phone "iPhone Duo" # closed, it's like any other iPhone
      vision
      taps "$out/shots" testASetFromStartToFinish testASetFromAnAlbum testASetFromWords testThePlanForAFeed testSettingAVibe testTheGuide testSavingAndDeleting testSetsAreReady testTheFreePlanCountsSaves && passed=1
      note "TESTS DONE"; publish "Tested ${sha::7}"
      [ -n "$passed" ] && { duo "$out/shots/duo" || passed=""; }
    fi
    if [ -n "$passed" ] && echo "$message" | grep -qF "[store]"; then
      mkdir -p "$RUNNER_TEMP/store/APP_IPHONE_DUO"; n=0
      for s in closed-sets closed-set book-sets book-feed; do n=$((n + 1)); cp "$out/shots/duo/$s.png" "$RUNNER_TEMP/store/APP_IPHONE_DUO/$n-$s.png"; done
      xcrun simctl shutdown all; phone "iPhone 17 Pro Max"; taps "$RUNNER_TEMP/store/APP_IPHONE_67" testASetFromStartToFinish testASetFromAnAlbum testSetsAreReady testTheFreePlanCountsSaves || note "STORE PICTURES INCOMPLETE"
      # Apple refuses see-through pictures, so they become JPEGs.
      for f in "$RUNNER_TEMP"/store/*/*.png; do sips -s format jpeg -s formatOptions 95 "$f" --out "${f%.png}.jpg" > /dev/null && rm "$f"; done
    fi
    sips -Z 1100 "$out"/shots/*.png "$out"/shots/duo/*.png > /dev/null 2>&1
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
