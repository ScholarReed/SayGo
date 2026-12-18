#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
identity="${SAYGO_SIGN_IDENTITY:--}"
destination="${SAYGO_BUILD_DIR:-dist}"
mkdir -p .artifacts "${destination}"
stage="$(mktemp -d "${PWD}/.artifacts/package.XXXXXXXX")"
app="${stage}/SayGo.app"
contents="${app}/Contents"
zsh Scripts/bootstrap.sh
swift build -c release -debug-info-format none -Xswiftc -file-prefix-map -Xswiftc "${PWD}=."
bin="$(swift build -c release --show-bin-path)"
mkdir -p "${contents}/"{MacOS,Helpers,Resources,Frameworks}
cp Resources/Info.plist "${contents}/"
if [[ -n "${SAYGO_UPDATE_PUBLIC_KEY:-}" ]]; then
    [[ "$(printf '%s' "${SAYGO_UPDATE_PUBLIC_KEY}" | base64 -D | wc -c)" -eq 32 ]] || exit 2
    plutil -replace SUPublicEDKey -string "${SAYGO_UPDATE_PUBLIC_KEY}" "${contents}/Info.plist"
fi
if [[ -n "${SAYGO_FEED_URL:-}" ]]; then
    [[ "${SAYGO_FEED_URL}" =~ '^https://[A-Za-z0-9.-]+/[A-Za-z0-9_./+-]+[.]xml$' ]] && [[ "${SAYGO_FEED_URL}" != *..* ]] || {
        echo 'Set SAYGO_FEED_URL to an HTTPS appcast URL.' >&2
        exit 2
    }
    plutil -replace SUFeedURL -string "${SAYGO_FEED_URL}" "${contents}/Info.plist"
fi
cp Resources/AppIcon.icns "${contents}/Resources/"
install -m 755 "${bin}/SayGo" "${contents}/MacOS/SayGo"
install -m 755 "${bin}/saygoctl" "${contents}/Helpers/saygoctl"
for program in "${contents}/MacOS/SayGo" "${contents}/Helpers/saygoctl"; do
    while IFS= read -r route; do
        if [[ "${route}" == /* ]]; then
            install_name_tool -delete_rpath "${route}" "${program}"
        fi
    done < <(otool -l "${program}" | awk '/cmd LC_RPATH/ {getline; getline; sub(/^ *path /,""); sub(/ [(]offset [0-9]+[)]$/,""); print}')
done
for bundle in SayGo_SayGo SayGo_SayGoCore; do
    dest="${contents}/Resources/${bundle}.bundle"
    ditto "${bin}/${bundle}.bundle" "${dest}"
    # 部分 Xcode 版本生成的是扁平资源包，codesign 不认，这里补成标准结构。
    if [[ ! -d "${dest}/Contents" ]]; then
        mv "${dest}" "${dest}.flat"
        mkdir -p "${dest}/Contents"
        mv "${dest}.flat" "${dest}/Contents/Resources"
    fi
    if [[ ! -f "${dest}/Contents/Info.plist" ]]; then
        info="${dest}/Contents/Info.plist"
        plutil -create xml1 "${info}"
        plutil -insert CFBundleIdentifier -string "com.saygo.mac.resources.${bundle//_/-}" "${info}"
        plutil -insert CFBundleName -string "${bundle}" "${info}"
        plutil -insert CFBundlePackageType -string BNDL "${info}"
        plutil -insert CFBundleInfoDictionaryVersion -string 6.0 "${info}"
    fi
done
for framework in Sparkle whisper; do
    ditto "${bin}/${framework}.framework" "${contents}/Frameworks/${framework}.framework"
done
opts=(--force --sign "${identity}")
if [[ -n "${SAYGO_SIGN_KEYCHAIN:-}" ]]; then
    opts+=(--keychain "${SAYGO_SIGN_KEYCHAIN}")
fi
if [[ "${identity}" != "-" ]]; then
    opts+=(--timestamp --options runtime)
fi
sparkle="${contents}/Frameworks/Sparkle.framework"
for nested in XPCServices/Downloader.xpc XPCServices/Installer.xpc Autoupdate Updater.app; do
    codesign "${opts[@]}" "${sparkle}/Versions/Current/${nested}"
done
for part in "${sparkle}" "${contents}/Frameworks/whisper.framework" "${contents}/Helpers/saygoctl" \
        "${contents}/Resources/SayGo_SayGo.bundle" "${contents}/Resources/SayGo_SayGoCore.bundle"; do
    codesign "${opts[@]}" "${part}"
done
codesign "${opts[@]}" --entitlements Resources/Entitlements.plist "${app}"
codesign --verify --deep --strict --verbose=2 "${app}"
"${contents}/Helpers/saygoctl" --version
"${contents}/MacOS/SayGo" --self-check
if [[ -e "${destination}/SayGo.app" ]]; then
    mv "${destination}/SayGo.app" "${stage}/previous.app"
fi
mv "${app}" "${destination}/"
codesign -dv --verbose=2 "${destination}/SayGo.app"
