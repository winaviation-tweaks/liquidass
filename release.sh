#!/bin/bash
set -euo pipefail
DEVICE_TARGET="iphone:clang:16.5:14.0"
MODE="${1:-}"
ARCH_MODE="${2:-a3}"
CLEAN_MODE="${3:-c1}"

case "$ARCH_MODE" in
    a1) ARCHS_VAL="arm64" ;;
    a2) ARCHS_VAL="arm64e" ;;
    a3) ARCHS_VAL="arm64 arm64e" ;;
    *)
        echo "Invalid arch mode: $ARCH_MODE (expected a1, a2, or a3)" >&2
        exit 1
        ;;
esac

case "$CLEAN_MODE" in
    c0|c1) ;;
    *)
        echo "Invalid clean mode: $CLEAN_MODE (expected c0 or c1)" >&2
        exit 1
        ;;
esac

do_clean() {
    if [[ "$CLEAN_MODE" == "c1" ]]; then
        make clean
    fi
}

if [[ "$MODE" == "rootless" || -z "$MODE" ]]; then
    do_clean
    make package -j8 ARCHS="$ARCHS_VAL" TARGET="$DEVICE_TARGET" FINALPACKAGE=1 THEOS_PACKAGE_SCHEME=rootless
fi
if [[ "$MODE" == "rootful" || -z "$MODE" ]]; then
    do_clean
    make package -j8 ARCHS="$ARCHS_VAL" TARGET="$DEVICE_TARGET" FINALPACKAGE=1 THEOS_PACKAGE_SCHEME=
fi
# this only works if you got the roothide theos fork: https://github.com/roothide/theos
# bash -c "$(curl -fsSL https://raw.githubusercontent.com/roothide/theos/master/bin/install-theos)"
if [[ "$MODE" == "roothide" || -z "$MODE" ]]; then
    do_clean
    make package -j8 ARCHS="$ARCHS_VAL" TARGET="$DEVICE_TARGET" FINALPACKAGE=1 THEOS_PACKAGE_SCHEME=roothide
fi

if [[ "$MODE" == "sim" ]]; then
    do_clean
    make -j8 ARCHS=x86_64 TARGET="simulator:clang:latest:14.0"
    cp .theos/obj/iphone_simulator/debug/*.dylib /opt/simject/
    ldid -S /opt/simject/*.dylib
    cp -r .theos/obj/iphone_simulator/debug/LiquidAssPrefs.bundle /opt/simject/PreferenceBundles/
    cp LiquidAssPrefs/layout/Library/PreferenceLoader/Preferences/LiquidAssPrefs.plist /opt/simject/PreferenceLoader/Preferences/
    resim
fi
