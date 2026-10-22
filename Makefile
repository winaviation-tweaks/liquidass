export TARGET 			:= iphone:clang:16.5:13.0
export ARCHS 			:= arm64 arm64e
export USE_DEPS 		:= 1
THEOS_PACKAGE_SCHEME	?= rootless

UNAME_S := $(shell uname -s)

ifeq ($(UNAME_S),Darwin)
  CLANG_BIN   := $(shell xcrun -f clang)
  CLANGXX_BIN := $(shell xcrun -f clang++)
else
  CLANG_BIN   ?= $(shell command -v clang 2>/dev/null)
  CLANGXX_BIN ?= $(shell command -v clang++ 2>/dev/null)
endif

CCACHE := $(shell command -v ccache 2>/dev/null)

ifneq ($(CLANG_BIN),)
  export TARGET_CC  := $(strip $(CCACHE) $(CLANG_BIN))
endif
ifneq ($(CLANGXX_BIN),)
  export TARGET_CXX := $(strip $(CCACHE) $(CLANGXX_BIN))
endif

INSTALL_TARGET_PROCESSES = backboardd SpringBoard chronod WidgetRenderer-Default WidgetRenderer-CarPlay assistivetouchd
include $(THEOS)/makefiles/common.mk

TWEAK_NAME = liquidass

liquidass_FILES     = $(abspath Tweak.x) \
                      $(wildcard Hooks/*.x) \
                      $(wildcard LiquidAssPrefs/LGPrefsLiquid*.m) \
                      $(wildcard Shared/*.[xm]) $(abspath Shared/LGClockEditorField.mm)
liquidass_CFLAGS    = -fobjc-arc
liquidass_USE_MODULES = 0
liquidass_FRAMEWORKS = UIKit QuartzCore CoreText CoreGraphics CoreMotion
ifeq ($(THEOS_PACKAGE_SCHEME),roothide)
liquidass_LIBRARIES += roothide
endif


include $(THEOS)/makefiles/tweak.mk
SUBPROJECTS += LiquidAssBackboardd LiquidAssRWB LiquidAssPrefs
SUBPROJECTS += LiquidAssSettings
include $(THEOS_MAKE_PATH)/aggregate.mk
