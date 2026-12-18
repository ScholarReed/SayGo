#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
: "${SAYGO_NOTARY_PROFILE:?Set a Keychain profile for notarytool}"
destination="${SAYGO_BUILD_DIR:-dist}"
app="${destination}/SayGo.app"
build="$(plutil -extract CFBundleVersion raw -o - "${app}/Contents/Info.plist")"
tools="$(xcode-select --print-path)/usr/bin"
codesign --verify --deep --strict "${app}"
metadata="$(codesign -dv --verbose=4 "${app}" 2>&1)"
printf '%s\n' "${metadata}" | grep '^Authority=Developer ID Application'
hash="$(printf '%s\n' "${metadata}" | awk -F= '/^CDHash=/{print $2}')"
[[ -n "${hash}" ]]
stage="${PWD}/.artifacts/notary/${hash}"
mkdir -p "${stage}"
receipt="${stage}/submission.json"
if [[ -n "${SAYGO_SUBMISSION_ID:-}" ]]; then
    "${tools}/notarytool" info "${SAYGO_SUBMISSION_ID}" --keychain-profile "${SAYGO_NOTARY_PROFILE}" --output-format json > "${stage}/lookup.json"
    [[ "$(plutil -extract name raw -o - "${stage}/lookup.json")" == "SayGo-${build}.zip" ]]
    cp "${stage}/lookup.json" "${receipt}"
elif [[ ! -s "${receipt}" ]]; then
    if [[ -f "${stage}/pending" ]]; then
        echo 'Check notary history and supply SAYGO_SUBMISSION_ID to resume.' >&2
        exit 3
    fi
    ditto -c -k --keepParent "${app}" "${stage}/SayGo-${build}.zip"
    touch "${stage}/pending"
    "${tools}/notarytool" submit "${stage}/SayGo-${build}.zip" --keychain-profile "${SAYGO_NOTARY_PROFILE}" --output-format json > "${receipt}"
fi
request="$(plutil -extract id raw -o - "${receipt}")"
"${tools}/notarytool" wait "${request}" --keychain-profile "${SAYGO_NOTARY_PROFILE}" --timeout "${SAYGO_WAIT:-2h}" --output-format json > "${stage}/result.json"
plutil -extract status raw -o - "${stage}/result.json" | grep '^Accepted$'
codesign -dv --verbose=4 "${app}" 2>&1 | grep -Fx "CDHash=${hash}"
"${tools}/stapler" staple "${app}"
"${tools}/stapler" validate "${app}"
spctl --assess --type execute --verbose=2 "${app}"
work="$(mktemp -d "${stage}/output.XXXXXXXX")"
ditto -c -k --keepParent "${app}" "${work}/SayGo.zip"
ditto -x -k "${work}/SayGo.zip" "${work}/unpack"
codesign --verify --deep --strict "${work}/unpack/SayGo.app"
"${tools}/stapler" validate "${work}/unpack/SayGo.app"
mv "${work}/SayGo.zip" "${destination}/SayGo.zip"
shasum -a 256 "${destination}/SayGo.zip"
