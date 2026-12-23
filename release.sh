#!/bin/bash
set -euo pipefail
if [[ "${1:-}" == "sim" ]]; then set -- modern "$@"; fi
TOOLCHAIN_MODE="${1:-}"
if [[ "$TOOLCHAIN_MODE" != "modern" && "$TOOLCHAIN_MODE" != "legacy" ]]; then
    echo "Usage: ./release.sh modern|legacy rootless|rootful|roothide|sim [a1|a2|a3] [c0|c1]" >&2
    exit 1
fi
shift
[[ $# -le 3 ]] || { echo "Too many build arguments" >&2; exit 1; }

MODE="${1:-}"
ARCH_MODE="${2:-a3}"
CLEAN_MODE="${3:-c1}"
cd "$(dirname "$0")"

if [[ "$TOOLCHAIN_MODE" == "legacy" ]]; then
    [[ "$(uname -s)" == "Darwin" ]] || { echo "Legacy builds require macOS with Xcode 11.7" >&2; exit 1; }
    [[ -d /Applications/Xcode-11.7.app/Contents/Developer ]] || { echo "Xcode 11.7 was not found at /Applications/Xcode-11.7.app" >&2; exit 1; }
    export DEVELOPER_DIR=/Applications/Xcode-11.7.app/Contents/Developer
    [[ "$MODE" != "sim" ]] || { echo "Simulator builds use the modern toolchain" >&2; exit 1; }
    DEVICE_TARGET="iphone:clang:16.5:13.0"
else
    DEVICE_TARGET="iphone:clang:16.5:14.0"
    if [[ "$(uname -s)" == "Darwin" ]]; then
        if ! xcrun clang --version | grep -Eq 'Apple clang version (1[2-9]|[2-9][0-9])'; then
            echo "Modern builds require Xcode 12 or newer; select it with xcode-select or DEVELOPER_DIR" >&2
            exit 1
        fi
    fi
fi
export LG_TOOLCHAIN="$TOOLCHAIN_MODE"
if [[ "$MODE" == "sim" ]]; then
    export THEOS_OBJ_DIR_NAME="obj/$TOOLCHAIN_MODE/simulator"
else
    export THEOS_OBJ_DIR_NAME="obj/$TOOLCHAIN_MODE"
fi
export THEOS_STAGING_DIR_NAME="_/$TOOLCHAIN_MODE"
export THEOS_PACKAGE_DIR="packages/$TOOLCHAIN_MODE"
SIM_BUILD_DIR=".theos/$THEOS_OBJ_DIR_NAME/x86_64"

install_simulator() {
    mkdir -p /opt/simject/PreferenceBundles /opt/simject/PreferenceLoader/Preferences
    cp "$SIM_BUILD_DIR/liquidass.dylib" /opt/simject/
    cp "$SIM_BUILD_DIR/LiquidAssRWB.dylib" /opt/simject/
    cp "$SIM_BUILD_DIR/LiquidAssSettings.dylib" /opt/simject/
    cp vendor/LiquidAssBackboardd/simulator/LiquidAssBackboardd.dylib /opt/simject/
    cp vendor/LiquidAssBackboardd/LiquidAssBackboardd.plist /opt/simject/
    ldid -S /opt/simject/*.dylib
    ldid -S "$SIM_BUILD_DIR"/LiquidAssPrefs.bundle/LiquidAssPrefs
    cp -r "$SIM_BUILD_DIR"/LiquidAssPrefs.bundle /opt/simject/PreferenceBundles/
    cp LiquidAssPrefs/layout/Library/PreferenceLoader/Preferences/LiquidAssPrefs.plist /opt/simject/PreferenceLoader/Preferences/
    resim
}

case "$MODE" in
    ""|rootless|rootful|roothide|sim) ;;
    *) echo "Invalid build mode: $MODE" >&2; exit 1 ;;
esac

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

PRIVATE_BUILD="../private/LiquidAssBackboardd/build.sh"
if [[ -x "$PRIVATE_BUILD" ]]; then
    private_target=device
    [[ "$MODE" != "sim" ]] || private_target=sim
    "$PRIVATE_BUILD" "$TOOLCHAIN_MODE" "$private_target" "$ARCH_MODE" "$CLEAN_MODE"
fi

if [[ "$(uname -s)" == "Darwin" && -x /usr/local/opt/make/libexec/gnubin/make ]]; then
    export PATH="/usr/local/opt/make/libexec/gnubin:$PATH"
fi
if [[ "$(uname -s)" == "Linux" ]]; then
    export THEOS="${THEOS:-$HOME/theos}"
    export PATH="$THEOS/toolchain/linux/iphone/bin:$THEOS/bin:$PATH"
    if [[ "$MODE" == "sim" ]]; then
        [[ -x /usr/bin/clang && -x /usr/bin/ld64.lld ]] || {
            echo "Linux simulator builds require clang and lld" >&2
            exit 1
        }
        export CLANG_BIN=/usr/bin/clang CLANGXX_BIN=/usr/bin/clang++
        export TARGET_LD="/usr/bin/clang++ -fuse-ld=/usr/bin/ld64.lld"
        cp tools/simulator-linux.mk "$THEOS/makefiles/targets/Linux/simulator.mk"
    fi
fi

BUILD_JOBS="$(nproc 2>/dev/null || sysctl -n hw.ncpu 2>/dev/null || echo 1)"

do_clean() {
    if [[ "$CLEAN_MODE" == "c1" ]]; then
        make clean
    fi
}

if [[ "$MODE" == "rootless" || -z "$MODE" ]]; then
    do_clean
    make package -j"$BUILD_JOBS" ARCHS="$ARCHS_VAL" TARGET="$DEVICE_TARGET" FINALPACKAGE=1 THEOS_PACKAGE_SCHEME=rootless
fi
if [[ "$MODE" == "rootful" || -z "$MODE" ]]; then
    do_clean
    make package -j"$BUILD_JOBS" ARCHS="$ARCHS_VAL" TARGET="$DEVICE_TARGET" FINALPACKAGE=1 THEOS_PACKAGE_SCHEME=
fi
# this only works if you got the roothide theos fork: https://github.com/roothide/theos
# bash -c "$(curl -fsSL https://raw.githubusercontent.com/roothide/theos/master/bin/install-theos)"
if [[ "$MODE" == "roothide" || -z "$MODE" ]]; then
    do_clean
    make package -j"$BUILD_JOBS" ARCHS="$ARCHS_VAL" TARGET="$DEVICE_TARGET" FINALPACKAGE=1 THEOS_PACKAGE_SCHEME=roothide
fi

if [[ "$MODE" == "sim" ]]; then
    do_clean
    make -j"$BUILD_JOBS" ARCHS=x86_64 TARGET="simulator:clang:latest:14.0" TARGET_CODESIGN=true
    if [[ "${LG_SIM_BUILD_ONLY:-0}" != "1" ]]; then
        install_simulator
    fi
fi
