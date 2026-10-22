include $(THEOS)/makefiles/common.mk

TWEAK_NAME = LiquidAssRWB

LiquidAssRWB_FILES = $(abspath $(wildcard *.x)) ../Shared/LGSharedSupport.m
LiquidAssRWB_CFLAGS = -fobjc-arc -I$(THEOS_PROJECT_DIR)
LiquidAssRWB_FRAMEWORKS = UIKit
ifeq ($(THEOS_PACKAGE_SCHEME),roothide)
LiquidAssRWB_LIBRARIES += roothide
endif

include $(THEOS_MAKE_PATH)/tweak.mk
