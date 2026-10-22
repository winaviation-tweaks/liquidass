SDKBINPATH := $(THEOS)/toolchain/linux/iphone/bin
PREFIX := $(SDKBINPATH)/
_THEOS_TARGET_USE_CLANG_TARGET_FLAG := $(_THEOS_TRUE)

include $(THEOS_MAKE_PATH)/targets/Darwin/simulator.mk

_THEOS_TARGET_CFLAGS += -Wno-unused-but-set-global
_THEOS_TARGET_LDFLAGS += -fuse-ld=/usr/bin/ld64.lld -Wl,-platform_version,ios-simulator,$(_THEOS_TARGET_OS_DEPLOYMENT_VERSION),$(_THEOS_TARGET_SDK_VERSION)
_THEOS_TARGET_LDFLAGS += $(THEOS)/lib/iphone_simulator/libclang_rt.iossim.a
