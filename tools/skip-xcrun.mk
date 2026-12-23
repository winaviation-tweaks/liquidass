ifeq ($(shell uname -s),Darwin)
ifndef SKIPXCRUN_DONE

_SDK_NAME ?= iphoneos
_FIND     := xcrun -sdk $(_SDK_NAME) -f

export TARGET_CC                 := $(shell $(_FIND) clang)
export TARGET_CXX                := $(shell $(_FIND) clang++)
export TARGET_LD                 := $(shell $(_FIND) clang++)
export TARGET_STRIP              := $(shell $(_FIND) strip)
export TARGET_LIPO               := $(shell $(_FIND) lipo)
export TARGET_DSYMUTIL           := $(shell $(_FIND) dsymutil)
export TARGET_SWIFTC             := $(shell $(_FIND) swiftc)
export TARGET_CODESIGN_ALLOCATE  := $(shell $(_FIND) codesign_allocate)

export SKIPXCRUN_DONE := 1

endif
endif
