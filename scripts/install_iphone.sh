#!/bin/sh
# Builds Tally (Release) and installs it on your iPhone, then opens it.
# With a free Apple ID the install stops opening after 7 days: run this again to renew it.
# Re-installing keeps your diary, foods and the grocery pack.
#
#   scripts/install_iphone.sh            # the first paired, connected iPhone
#   scripts/install_iphone.sh <UDID>     # a specific one (see: xcrun devicectl list devices)
#
# The phone needs to be unlocked, on the same Wi-Fi as the Mac or plugged in, with Developer Mode on.
set -eu
cd "$(dirname "$0")/.."

device="${1:-}"
if [ -z "$device" ]; then
  json="$(mktemp)"
  xcrun devicectl list devices --json-output "$json" >/dev/null
  device="$(python3 -I - "$json" <<'EOF'
import json, sys
devices = json.load(open(sys.argv[1]))["result"]["devices"]
for d in devices:
    hw = d.get("hardwareProperties", {})
    if hw.get("platform") == "iOS" and hw.get("deviceType") == "iPhone" and hw.get("reality") == "physical" \
            and d.get("connectionProperties", {}).get("pairingState") == "paired":
        print(hw["udid"])
        break
EOF
)"
  rm -f "$json"
  if [ -z "$device" ]; then
    echo "No paired iPhone found. Plug it in once, trust this Mac, and turn on Developer Mode." >&2
    exit 1
  fi
fi

dd="$HOME/Library/Developer/Xcode/DerivedData/Tally-iphone"
# Xcode can keep Siri's old phrases after they change, so build Tally from scratch every time.
app="$dd/Build/Products/Release-iphoneos/Tally.app"
rm -rf "$app" "$dd/Build/Intermediates.noindex/Tally.build"
echo "Building for $device"
xcodebuild -project Tally.xcodeproj -scheme Tally -configuration Release \
  -destination "id=$device" -derivedDataPath "$dd" -allowProvisioningUpdates -quiet build

if ! grep -q "LogSpokenFoodIntent" "$app/Metadata.appintents/root.ssu.yaml" 2>/dev/null; then
  echo "Siri's phrases weren't built. Delete $dd and run this again." >&2
  exit 1
fi

echo "Installing"
xcrun devicectl device install app --device "$device" "$dd/Build/Products/Release-iphoneos/Tally.app" >/dev/null
xcrun devicectl device process launch --device "$device" com.tally.BeckerHockenbrock >/dev/null
expires="$(security cms -D -i "$dd/Build/Products/Release-iphoneos/Tally.app/embedded.mobileprovision" 2>/dev/null \
  | plutil -extract ExpirationDate raw -o - - 2>/dev/null || true)"
if [ -n "$expires" ]; then
  expires="$(date -r "$(date -j -u -f '%Y-%m-%dT%H:%M:%SZ' "$expires" +%s)" '+%a %b %-d, %-I:%M %p')"
  echo "Installed and opened Tally. It stops opening $expires; run this again before then."
else
  echo "Installed and opened Tally."
fi
