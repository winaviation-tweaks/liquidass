#!/bin/bash
set -euo pipefail
DEVICE_TARGET="iphone:clang:16.5:13.0"
MODE="${1:-}"
ARCH_MODE="${2:-a3}"
CLEAN_MODE="${3:-c1}"
EXECUTION_MODE="${4:-local}"
if [[ "$MODE" == "sim" && ( "${2:-}" == "local" || "${2:-}" == "remote" ) ]]; then
    [[ $# -eq 2 ]] || { echo "Use sim [local|remote] or sim a1|a2|a3 c0|c1 local|remote" >&2; exit 1; }
    EXECUTION_MODE="$2"
    ARCH_MODE="a3"
fi

cd "$(dirname "$0")"

install_simulator() {
    mkdir -p /opt/simject/PreferenceBundles /opt/simject/PreferenceLoader/Preferences
    cp .theos/obj/iphone_simulator/debug/*.dylib /opt/simject/
    ldid -S /opt/simject/*.dylib
    ldid -S .theos/obj/iphone_simulator/debug/LiquidAssPrefs.bundle/LiquidAssPrefs
    cp -r .theos/obj/iphone_simulator/debug/LiquidAssPrefs.bundle /opt/simject/PreferenceBundles/
    cp LiquidAssPrefs/layout/Library/PreferenceLoader/Preferences/LiquidAssPrefs.plist /opt/simject/PreferenceLoader/Preferences/
    resim
}

case "$MODE" in
    ""|rootless|rootful|roothide|sim) ;;
    *) echo "Invalid build mode: $MODE" >&2; exit 1 ;;
esac

case "$EXECUTION_MODE" in
    local|remote) ;;
    *) echo "Invalid execution mode: $EXECUTION_MODE (expected local or remote)" >&2; exit 1 ;;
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

if [[ "$EXECUTION_MODE" == "remote" ]]; then
    command -v sshpass >/dev/null || { echo "Remote builds require sshpass" >&2; exit 1; }
    export SSHPASS="${SSHPASS:-123}"
    REMOTE_HOST="arch@100.69.139.82"
    REMOTE_DIR="liquidass-build"
    SSH_OPTIONS=(-o ConnectTimeout=10 -o StrictHostKeyChecking=accept-new)
    sshpass -e ssh "${SSH_OPTIONS[@]}" "$REMOTE_HOST" "mkdir -p $REMOTE_DIR"
    sshpass -e rsync -az --delete \
        --exclude='.git/' --exclude='.theos/' --exclude='packages/' \
        --exclude='.DS_Store' --exclude='*.log' \
        -e 'ssh -o ConnectTimeout=10 -o StrictHostKeyChecking=accept-new' \
        ./ "$REMOTE_HOST:$REMOTE_DIR/"
    if [[ "$MODE" == "sim" ]]; then
        SIMULATOR_SDK="$(xcrun --sdk iphonesimulator --show-sdk-path)"
        REMOTE_SDK_DIR="$(sshpass -e ssh "${SSH_OPTIONS[@]}" "$REMOTE_HOST" \
            'mkdir -p "${THEOS:-$HOME/theos}/sdks" "${THEOS:-$HOME/theos}/lib/iphone_simulator" && printf %s "${THEOS:-$HOME/theos}/sdks"')"
        sshpass -e rsync -azL \
            -e 'ssh -o ConnectTimeout=10 -o StrictHostKeyChecking=accept-new' \
            "$SIMULATOR_SDK" "$REMOTE_HOST:$REMOTE_SDK_DIR/"
        sshpass -e rsync -az \
            -e 'ssh -o ConnectTimeout=10 -o StrictHostKeyChecking=accept-new' \
            "$(xcrun clang --print-resource-dir)/lib/darwin/libclang_rt.iossim.a" \
            "$REMOTE_HOST:$REMOTE_SDK_DIR/../lib/iphone_simulator/"
        printf -v REMOTE_COMMAND \
            'cd "$HOME/%s" && LG_SIM_BUILD_ONLY=1 bash ./release.sh sim %q %q local' \
            "$REMOTE_DIR" "$ARCH_MODE" "$CLEAN_MODE"
        sshpass -e ssh "${SSH_OPTIONS[@]}" "$REMOTE_HOST" "$REMOTE_COMMAND"
        mkdir -p .theos/obj/iphone_simulator/debug
        sshpass -e rsync -az --delete \
            -e 'ssh -o ConnectTimeout=10 -o StrictHostKeyChecking=accept-new' \
            "$REMOTE_HOST:$REMOTE_DIR/.theos/obj/iphone_simulator/debug/" \
            .theos/obj/iphone_simulator/debug/
        install_simulator
        exit 0
    fi
    printf -v REMOTE_COMMAND \
        'cd "$HOME/%s" && mkdir -p packages && rm -f packages/*.deb && bash ./release.sh %q %q %q local' \
        "$REMOTE_DIR" "$MODE" "$ARCH_MODE" "$CLEAN_MODE"
    sshpass -e ssh "${SSH_OPTIONS[@]}" "$REMOTE_HOST" "$REMOTE_COMMAND"
    mkdir -p packages
    sshpass -e rsync -az \
        -e 'ssh -o ConnectTimeout=10 -o StrictHostKeyChecking=accept-new' \
        "$REMOTE_HOST:$REMOTE_DIR/packages/" packages/
    exit 0
fi

if [[ "$(uname -s)" == "Darwin" && -x /usr/local/opt/make/libexec/gnubin/make ]]; then
    export PATH="/usr/local/opt/make/libexec/gnubin:$PATH"
fi
if [[ "$(uname -s)" == "Linux" ]]; then
    export THEOS="${THEOS:-$HOME/theos}"
    export PATH="$THEOS/toolchain/linux/iphone/bin:$THEOS/bin:$PATH"
    if [[ "$MODE" == "sim" ]]; then
        [[ -x /usr/bin/clang && -x /usr/bin/ld64.lld ]] || {
            echo "Linux simulator builds require clang and lld (install with pacman -S clang lld)" >&2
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
    make -j"$BUILD_JOBS" ARCHS=x86_64 TARGET="simulator:clang:latest:13.0" TARGET_CODESIGN=true
    if [[ "${LG_SIM_BUILD_ONLY:-0}" != "1" ]]; then
        install_simulator
    fi
fi
