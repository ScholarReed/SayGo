#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
: "${SAYGO_REPOSITORY:=ScholarReed/SayGo}"
: "${SAYGO_SIGN_IDENTITY:?Set a Developer ID Application identity}"
: "${SAYGO_NOTARY_PROFILE:?Set the notarization profile}"
[[ "${SAYGO_REPOSITORY}" =~ '^[A-Za-z0-9-]+/[A-Za-z0-9_.-]+$' ]]
version="$(plutil -extract CFBundleShortVersionString raw -o - Resources/Info.plist)"
build="$(plutil -extract CFBundleVersion raw -o - Resources/Info.plist)"
base="https://github.com/${SAYGO_REPOSITORY}/releases"
export SAYGO_BUILD_DIR="${SAYGO_BUILD_DIR:-dist/build-${build}}"
export SAYGO_DOWNLOAD_PREFIX="${base}/download/v${version}/"
export SAYGO_FEED_URL="${base}/latest/download/appcast.xml"
zsh Scripts/package.sh
zsh Scripts/notarize.sh
zsh Scripts/appcast.sh
