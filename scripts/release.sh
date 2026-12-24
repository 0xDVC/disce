#!/bin/zsh
# Builds Disce for others to download: build/Disce-<version>.dmg, with Disce.app and a shortcut to Applications.
#
#   scripts/release.sh 0.5~preview.12 273 [more xcodebuild settings, such as SWIFT_VERSION=5]
#
# The version is what people see (MARKETING_VERSION): 0.5~preview.12 for a preview of 0.5, and 0.5 for its release. The
# build number must go up with every one.
# The app carries no Anthropic key: readers add their own in Disce › Settings. The script stops if one slips in.
#
# Without a Developer ID the app is signed ad hoc, which is fine for your own Macs but macOS blocks it on others.
# With one, set these and the DMG is also notarised and stapled, so it opens anywhere without a warning:
#   DEVELOPER_ID="Developer ID Application: Neil Ohene (TEAMID)"
#   NOTARY_PROFILE=disce   # saved once with: xcrun notarytool store-credentials disce --key … --key-id … --issuer …
#
# Testers get the DMG from scripts/publish-test-build.sh, which also signs it for their updates.
set -euo pipefail

version=${1:?usage: scripts/release.sh <version> <build number>}
build=${2:?usage: scripts/release.sh <version> <build number>}
root=${0:A:h:h}
out=$root/build/release
dmg=$root/build/Disce-$version.dmg

cd $root/Disce
xcodegen generate --quiet
rm -rf $out && mkdir -p $out

# Ad hoc, the hardened runtime stays off. It lets the app load only code signed by its own team, an ad hoc app has no
# team, and so macOS refuses Sparkle and Disce quits at launch ("cannot be opened because of a problem").
signing=(CODE_SIGN_IDENTITY=- ENABLE_HARDENED_RUNTIME=NO)
if [[ -n ${DEVELOPER_ID:-} ]]; then
  team=${DEVELOPER_ID##*\(}; team=${team%\)}
  signing=(CODE_SIGN_STYLE=Manual "CODE_SIGN_IDENTITY=$DEVELOPER_ID" DEVELOPMENT_TEAM=$team OTHER_CODE_SIGN_FLAGS=--timestamp)
fi

echo "Archiving Disce $version ($build)"
xcodebuild archive -quiet -scheme Disce -configuration Release -destination 'generic/platform=macOS' \
  -archivePath $out/Disce.xcarchive -clonedSourcePackagesDirPath $root/build/packages \
  MARKETING_VERSION=$version CURRENT_PROJECT_VERSION=$build \
  DISCE_ANTHROPIC_KEY= DISCE_OPENROUTER_KEY= DISCE_ZERO_RETENTION_ORG= DISCE_ALLOW_30_DAY_RETENTION=YES \
  $signing "${@:3}"

app=$out/Disce.xcarchive/Products/Applications/Disce.app
for name in DisceAnthropicKey DisceOpenRouterKey; do
  key=$(/usr/libexec/PlistBuddy -c "Print :$name" $app/Contents/Info.plist 2>/dev/null || true)
  [[ -z $key ]] || { echo "Stopped: the app has a model key built in ($name)." >&2; exit 1; }
done
codesign --verify --strict $app

echo "Making $dmg"
mkdir $out/dmg
ditto $app $out/dmg/Disce.app
ln -s /Applications $out/dmg/Applications
rm -f $dmg
hdiutil create -quiet -volname "Disce $version" -srcfolder $out/dmg -fs HFS+ -format UDZO $dmg

if [[ -n ${DEVELOPER_ID:-} ]]; then
  codesign --sign "$DEVELOPER_ID" --timestamp $dmg
  echo "Notarising (2 to 15 minutes)"
  xcrun notarytool submit $dmg --keychain-profile ${NOTARY_PROFILE:-disce} --wait
  xcrun stapler staple $dmg
  spctl --assess --type open --context context:primary-signature --verbose $dmg
else
  echo "Signed ad hoc: opens on your Macs; others need a Developer ID build."
fi

echo "Done: $dmg"
