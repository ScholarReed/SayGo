#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
: "${SAYGO_DOWNLOAD_PREFIX:?Set an HTTPS URL ending in / for the published ZIP}"
[[ "${SAYGO_DOWNLOAD_PREFIX}" =~ '^https://[A-Za-z0-9.-]+/[A-Za-z0-9_./+-]*/$' && "${SAYGO_DOWNLOAD_PREFIX}" != *..* ]] || exit 2
identity="${PWD:A:t:l}"
bin="${SPARKLE_BIN:-.build/artifacts/${identity}/Sparkle/bin}"
[[ -x "${bin}/generate_appcast" && -x "${bin}/sign_update" && -x "${bin}/generate_keys" ]] || {
    echo 'Build the package first or point SPARKLE_BIN at the pinned Sparkle tools.' >&2
    exit 2
}
account="${SAYGO_UPDATE_ACCOUNT:-com.saygo.mac.updates}"
src="${SAYGO_BUILD_DIR:-dist}"
app="${src}/SayGo.app"
plist="${app}/Contents/Info.plist"
build="$(plutil -extract CFBundleVersion raw -o - "${plist}")"
[[ -f "${src}/SayGo.zip" ]]
[[ "$("${bin}/generate_keys" --account "${account}" -p)" == "$(plutil -extract SUPublicEDKey raw -o - "${plist}")" ]] || {
    echo 'The Sparkle signing key does not match the application.' >&2
    exit 2
}
stage="$(mktemp -d "${PWD}/.artifacts/feed.XXXXXXXX")"
ditto -x -k "${src}/SayGo.zip" "${stage}/test"
codesign --verify --strict --deep "${stage}/test/SayGo.app"
compareSignature() {
    codesign -dv --verbose=4 "${1}" 2>&1 | awk -F= '/^CDHash=/ { print $2 }'
}
[[ "$(compareSignature "${app}")" == "$(compareSignature "${stage}/test/SayGo.app")" ]]
"$(xcode-select --print-path)/usr/bin/stapler" validate "${stage}/test/SayGo.app"
mkdir -p "${stage}/publish"
cp "${src}/SayGo.zip" "${stage}/publish/SayGo.zip"
"${bin}/generate_appcast" --account "${account}" --maximum-deltas 0 \
    --download-url-prefix "${SAYGO_DOWNLOAD_PREFIX}" -o "${stage}/publish/appcast.xml" "${stage}/publish"
feed="${stage}/publish/appcast.xml"
"${bin}/sign_update" --account "${account}" --verify "${feed}"
signature="$(python3 Scripts/validate_feed.py "${feed}" "${plist}" "${SAYGO_DOWNLOAD_PREFIX}SayGo.zip")"
"${bin}/sign_update" --account "${account}" --verify "${src}/SayGo.zip" "${signature}"
mv "${feed}" "${src}/appcast.xml"
(cd "${src}" && shasum -a 256 SayGo.zip appcast.xml > SHA256SUMS)
echo "Signed update verified for build ${build}."
