include tools/skip-xcrun.mk

LG_TOOLCHAIN ?= modern
ifeq ($(LG_TOOLCHAIN),legacy)
  export DEVELOPER_DIR := /Applications/Xcode-11.7.app/Contents/Developer
endif
export THEOS_OBJ_DIR_NAME ?= obj/$(LG_TOOLCHAIN)
export THEOS_STAGING_DIR_NAME ?= _/$(LG_TOOLCHAIN)
export THEOS_PACKAGE_DIR_NAME ?= packages/$(LG_TOOLCHAIN)
export TARGET := iphone:clang:16.5:$(if $(filter legacy,$(LG_TOOLCHAIN)),13.0,14.0)
export ARCHS 			:= arm64 arm64e
export USE_DEPS 		:= 1
THEOS_PACKAGE_SCHEME	?= rootless

ifndef UNAME_S
  export UNAME_S := $(shell uname -s)
endif

ifeq ($(UNAME_S),Darwin)
  ifndef CLANG_BIN
    export CLANG_BIN   := $(shell xcrun -f clang)
    export CLANGXX_BIN := $(shell xcrun -f clang++)
  endif
  ifeq ($(LG_TOOLCHAIN),modern)
    ifneq ($(findstring /Xcode-11.7.app/,$(CLANGXX_BIN)),)
      $(error Modern builds require Xcode 12 or newer)
    endif
  endif
else
  CLANG_BIN   ?= $(shell command -v clang 2>/dev/null)
  CLANGXX_BIN ?= $(shell command -v clang++ 2>/dev/null)
endif

ifeq ($(LG_TOOLCHAIN),legacy)
  export ADDITIONAL_CFLAGS += '-DNS_FORMAT_ARGUMENT(index)=' -D_Nullable_result=_Nullable
  export ADDITIONAL_CCFLAGS += -nostdinc++ -isystem $(abspath $(dir $(CLANGXX_BIN))/../include/c++/v1)
endif

ifndef CCACHE
  export CCACHE := $(shell command -v ccache 2>/dev/null)
endif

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
                      $(wildcard Hooks/*.x) $(wildcard Hooks/Clock/*.x) $(wildcard Hooks/Clock/*.m) \
                      $(wildcard LiquidAssPrefs/LGPrefsLiquid*.m) $(abspath LiquidAssPrefs/LGDiagnosticsExport.m) \
                      $(wildcard Shared/*.[xm]) $(abspath Shared/LGClockEditorField.mm)
liquidass_CFLAGS    = -fobjc-arc -DLG_PACKAGE_VERSION=@\"$(shell sed -n 's/^Version: //p' control | head -n 1)\"
liquidass_CCFLAGS   = -std=c++17
liquidass_USE_MODULES = 0
liquidass_FRAMEWORKS = UIKit QuartzCore CoreText CoreGraphics CoreMotion
ifeq ($(THEOS_PACKAGE_SCHEME),roothide)
liquidass_LIBRARIES += roothide
endif


include $(THEOS)/makefiles/tweak.mk
SUBPROJECTS += LiquidAssRWB LiquidAssPrefs LiquidAssSettings
include $(THEOS_MAKE_PATH)/aggregate.mk


LG_BACKBOARDD_VENDOR := vendor/LiquidAssBackboardd
LG_BACKBOARDD_VARIANT := $(LG_TOOLCHAIN)
ifneq (,$(findstring simulator,$(TARGET)))
LG_BACKBOARDD_VARIANT := simulator
endif

after-stage::
	@test -f $(LG_BACKBOARDD_VENDOR)/$(LG_BACKBOARDD_VARIANT)/LiquidAssBackboardd.dylib || \
		( echo "missing prebuilt backboardd for $(LG_BACKBOARDD_VARIANT)" >&2; exit 1 )
	@mkdir -p $(THEOS_STAGING_DIR)/Library/MobileSubstrate/DynamicLibraries
	@cp $(LG_BACKBOARDD_VENDOR)/$(LG_BACKBOARDD_VARIANT)/LiquidAssBackboardd.dylib $(THEOS_STAGING_DIR)/Library/MobileSubstrate/DynamicLibraries/LiquidAssBackboardd.dylib
	@cp $(LG_BACKBOARDD_VENDOR)/LiquidAssBackboardd.plist $(THEOS_STAGING_DIR)/Library/MobileSubstrate/DynamicLibraries/LiquidAssBackboardd.plist
	@mkdir -p $(THEOS_STAGING_DIR)/usr/include/LiquidAss
	@cp Shared/LGLiquidGlass.h $(THEOS_STAGING_DIR)/usr/include/LiquidAss/
