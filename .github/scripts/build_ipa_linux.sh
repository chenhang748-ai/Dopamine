#!/usr/bin/env bash
set -euo pipefail

BASEDIR="${BASEDIR:-$(pwd)}"
SDKROOT="${SDKROOT:?SDKROOT is not set}"
TERMINUS_SDKROOT="${TERMINUS_SDKROOT:-${SDKROOT}}"
PREBUILT_APP="${PREBUILT_APP:-/tmp/dopamine-prebuilt/extracted/Payload/Dopamine.app}"
SRC_DIR="${BASEDIR}/Application/Dopamine/Exploits/Terminus"
BUILD_DIR="${BASEDIR}/Application/build"
OBJ_DIR="${BUILD_DIR}/terminus_obj"
OUT_APP="${BUILD_DIR}/Build/Products/Debug-iphoneos/Dopamine.app"

if [ ! -d "${PREBUILT_APP}" ]; then
    echo "Official app shell not found at ${PREBUILT_APP}" >&2
    exit 1
fi

for required in \
    "${BASEDIR}/BaseBin/basebin.tar" \
    "${BASEDIR}/BaseBin/basebin.tc" \
    "${BASEDIR}/Application/Dopamine/Resources/LICENSE_Terminus.md"; do
    if [ ! -f "${required}" ]; then
        echo "Missing build output: ${required}" >&2
        exit 1
    fi
done

echo "Preparing libjailbreak headers"
mkdir -p "${BASEDIR}/BaseBin/.include/libjailbreak"
cp -f "${BASEDIR}"/BaseBin/libjailbreak/src/*.h "${BASEDIR}/BaseBin/.include/libjailbreak/"

echo "Compiling Terminus.framework"
rm -rf "${OBJ_DIR}" "${OUT_APP}"
mkdir -p "${OBJ_DIR}/ModuleCache" "${OUT_APP}"
cp -R "${PREBUILT_APP}/." "${OUT_APP}/"
rm -rf "${OUT_APP}/_CodeSignature"

SOURCES=(
    "Terminus.m"
    "krw/krw.m"
    "krw/krw_api.m"
    "krw/hwx_layout.m"
    "krw/target_profile.m"
    "krw/transport.m"
    "krw/libkrw_conformance.m"
    "kaslr/kaslr_slide.c"
    "kaslr/leak.c"
    "third_party/libgrabkernel2/src/appledb.m"
    "third_party/libgrabkernel2/src/grabkernel.m"
    "third_party/libgrabkernel2/src/utils.m"
    "third_party/partial/src/partial.m"
)

COMMON_FLAGS=(
    -arch arm64
    -isysroot "${TERMINUS_SDKROOT}"
    -miphoneos-version-min=15.0
    -fblocks
    -O2
    -I"${BASEDIR}/BaseBin/.include"
    -I"${SRC_DIR}"
    -I"${SRC_DIR}/krw"
    -I"${SRC_DIR}/kaslr"
    -I"${SRC_DIR}/third_party/libgrabkernel2/include"
    -I"${SRC_DIR}/third_party/partial/include"
)

OBJECTS=()
for src in "${SOURCES[@]}"; do
    obj="${OBJ_DIR}/${src//\//_}.o"
    flags=("${COMMON_FLAGS[@]}")
    case "${src}" in
        *.m) flags+=(-fobjc-arc) ;;
    esac
    echo "  CC ${src}"
    clang "${flags[@]}" -c "${SRC_DIR}/${src}" -o "${obj}"
    OBJECTS+=("${obj}")
done

FRAMEWORK_DIR="${OUT_APP}/Frameworks/Terminus.framework"
rm -rf "${FRAMEWORK_DIR}"
mkdir -p "${FRAMEWORK_DIR}/Headers" "${FRAMEWORK_DIR}/Modules"

echo "Linking Terminus.framework"
clang -arch arm64 \
    -isysroot "${TERMINUS_SDKROOT}" \
    -miphoneos-version-min=15.0 \
    -dynamiclib \
    -fobjc-arc \
    -fblocks \
    -Wl,-install_name,@rpath/Terminus.framework/Terminus \
    -L"${BASEDIR}/BaseBin/.build" \
    -ljailbreak \
    -framework Foundation \
    -framework UIKit \
    -framework IOKit \
    -framework IOSurface \
    -lcompression \
    -lz \
    "${OBJECTS[@]}" \
    -o "${FRAMEWORK_DIR}/Terminus"

install_name_tool -change "@loader_path/libjailbreak.dylib" "@executable_path/libjailbreak.dylib" "${FRAMEWORK_DIR}/Terminus"

echo "Assembling Terminus.framework resources and Info.plist"
cp -f "${SRC_DIR}/resources/"*.hwx "${FRAMEWORK_DIR}/"
cp -f "${SRC_DIR}/Terminus.h" "${FRAMEWORK_DIR}/Headers/"
cat > "${FRAMEWORK_DIR}/Modules/module.modulemap" <<'EOF'
framework module Terminus {
    umbrella header "Terminus.h"
    export *
    module * { export * }
}
EOF

python3 - "${SRC_DIR}/Info.plist" "${FRAMEWORK_DIR}/Info.plist" <<'PY'
import plistlib
import sys

with open(sys.argv[1], "rb") as f:
    info = plistlib.load(f)

info.update({
    "CFBundleDevelopmentRegion": "en",
    "CFBundleExecutable": "Terminus",
    "CFBundleIdentifier": "com.opa334.Terminus",
    "CFBundleInfoDictionaryVersion": "6.0",
    "CFBundleName": "Terminus",
    "CFBundlePackageType": "FMWK",
    "CFBundleShortVersionString": "1.0",
    "CFBundleSupportedPlatforms": ["iPhoneOS"],
    "CFBundleVersion": "1",
    "MinimumOSVersion": "15.0",
    "UIDeviceFamily": [1, 2],
})

with open(sys.argv[2], "wb") as f:
    plistlib.dump(info, f, fmt=plistlib.FMT_BINARY)
PY

echo "Updating app bundle contents from current source build"
cp -f "${BASEDIR}/BaseBin/basebin.tar" "${OUT_APP}/basebin.tar"
cp -f "${BASEDIR}/BaseBin/basebin.tc" "${OUT_APP}/basebin.tc"
cp -f "${BASEDIR}/BaseBin/.build/libjailbreak.dylib" "${OUT_APP}/libjailbreak.dylib"
cp -f "${BASEDIR}/BaseBin/.build/libchoma.dylib" "${OUT_APP}/libchoma.dylib"
cp -f "${BASEDIR}/BaseBin/.build/libxpf.dylib" "${OUT_APP}/libxpf.dylib"

for deb in \
    "${BASEDIR}/Packages/additional/launchctl_1_1.2.0_iphoneos-arm64.deb" \
    "${BASEDIR}/Packages/libkrw-provider/libkrw-dopamine.deb" \
    "${BASEDIR}/Packages/basebin-link/basebin-link.deb" \
    "${BASEDIR}/Packages/libroot/libroot.deb"; do
    if [ -f "${deb}" ]; then
        cp -f "${deb}" "${OUT_APP}/"
    else
        echo "Warning: package not built: ${deb}" >&2
    fi
done

cp -f "${BASEDIR}/Application/Dopamine/Resources/LICENSE_Terminus.md" "${OUT_APP}/LICENSE_Terminus.md"

python3 - "${OUT_APP}/Info.plist" <<'PY'
import plistlib
import sys

path = sys.argv[1]
with open(path, "rb") as f:
    info = plistlib.load(f)
info["CFBundleShortVersionString"] = "4.0.0"
with open(path, "wb") as f:
    plistlib.dump(info, f, fmt=plistlib.FMT_BINARY)
PY

echo "Signing app and embedded framework"
ldid -S"${BASEDIR}/Application/Dopamine/Dopamine.entitlements" "${OUT_APP}/Dopamine"
ldid -S "${FRAMEWORK_DIR}/Terminus"
ldid -S "${OUT_APP}/libjailbreak.dylib"
ldid -S "${OUT_APP}/libchoma.dylib"
ldid -S "${OUT_APP}/libxpf.dylib"
ldid -S"${BASEDIR}/Application/Dopamine/Dopamine.entitlements" "${OUT_APP}"

echo "Packaging IPA"
cd "${BASEDIR}/Application"
rm -rf Payload Dopamine.ipa Dopamine.tipa
mkdir Payload
cp -R "${OUT_APP}" Payload/Dopamine.app
zip -qry Dopamine.ipa Payload
rm -rf Payload
cp Dopamine.ipa Dopamine.tipa

echo "IPA created: ${BASEDIR}/Application/Dopamine.ipa"
unzip -l "${BASEDIR}/Application/Dopamine.ipa" | grep -E "Dopamine.app/(Dopamine|Info.plist|basebin.tar|Frameworks/Terminus.framework/Terminus)$" || true
