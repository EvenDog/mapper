#!/bin/zsh
# release.zsh — builds the Mac app for other people and publishes it on GitHub.
# Usage (from the project folder):   zsh Tools/release.zsh
#
# Add --draft to check the assets on GitHub before publishing with gh release edit.
# What it does, in order:
#   1. Builds Mapper.app in Release mode, signed with the Developer ID certificate.
#   2. Sends it to Apple to be "notarized" (Apple scans it; afterwards any Mac opens it without warnings).
#      This uses the Apple account you are signed into in Xcode (Xcode → Settings → Accounts).
#   3. Zips the notarized app and writes appcast.xml — the small file Sparkle (the in-app updater) reads
#      to learn that a new version exists. The zip is signed with the Sparkle key in your login Keychain.
#   4. Makes Mapper.dmg, the branded disk image people download from the README link (see Tools/make-dmg.zsh).
#   5. Creates a GitHub release named after the version, with the dmg, the zip and appcast.xml attached.
#
# Before running: raise MARKETING_VERSION and CURRENT_PROJECT_VERSION in project.yml, run
# `xcodegen generate`, and commit + push. Sparkle only offers an update when CURRENT_PROJECT_VERSION is higher.
set -eu
set -o pipefail
cd "${0:A:h}/.."

publish_args=()
if [[ ${1:-} == --draft ]]; then
    publish_args+=(--draft)
elif (( $# )); then
    echo "Usage: zsh Tools/release.zsh [--draft]" >&2
    exit 2
fi
commit=$(git rev-parse HEAD)
version=$(sed -n 's/.*MARKETING_VERSION: "\(.*\)"/\1/p' project.yml)
tag="v$version"
work=$(mktemp -d)
echo "Releasing Mapper $version (working folder: $work)"

# 1. Build and sign.
xcodebuild -project Mapper.xcodeproj -scheme MapperMac -configuration Release \
    -derivedDataPath "$work/dd" -archivePath "$work/Mapper.xcarchive" archive | grep -E "error:|ARCHIVE"

# 2. Notarize. "destination: upload" hands the app to Apple; then we ask every 30 seconds whether it is ready.
cat > "$work/upload.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>destination</key><string>upload</string>
<key>method</key><string>developer-id</string>
<key>signingStyle</key><string>manual</string>
<key>teamID</key><string>57NLMSPMRR</string>
<key>signingCertificate</key><string>Developer ID Application</string>
</dict></plist>
PLIST
xcodebuild -exportArchive -archivePath "$work/Mapper.xcarchive" -exportPath "$work/upload" \
    -exportOptionsPlist "$work/upload.plist" -allowProvisioningUpdates | grep -E "error|EXPORT|Uploaded"
echo "Waiting for Apple to notarize (usually a few minutes)…"
until xcodebuild -exportNotarizedApp -archivePath "$work/Mapper.xcarchive" -exportPath "$work/notarized" >/dev/null 2>&1; do
    sleep 30
done
spctl --assess --type execute -v "$work/notarized/Mapper.app"      # prints "accepted … Notarized Developer ID"

# 3. Zip (ditto keeps the app's signature intact) and write the appcast.
mkdir "$work/updates"
ditto -c -k --keepParent "$work/notarized/Mapper.app" "$work/updates/Mapper-$version.zip"
"$work/dd/SourcePackages/artifacts/sparkle/Sparkle/bin/generate_appcast" \
    --download-url-prefix "https://github.com/EvenDog/mapper/releases/download/$tag/" "$work/updates"

# 4. Disk image for people downloading by hand. It keeps the same file name in every release so the
#    README's "latest/download/Mapper.dmg" link always points at the newest one.
zsh Tools/make-dmg.zsh "$work/notarized/Mapper.app" "$work/Mapper.dmg"      # the branded "drag to Applications" window

# 5. Publish.
gh release create "$tag" "$work/Mapper.dmg" "$work/updates/Mapper-$version.zip" "$work/updates/appcast.xml" \
    --target "$commit" --title "Mapper $version" --generate-notes "${publish_args[@]}"
echo "Done: https://github.com/EvenDog/mapper/releases/tag/$tag"
