TARGET := iphone:clang:latest:14.0
ARCHS := arm64

include $(THEOS)/makefiles/common.mk

TWEAK_NAME := NYXRuntime

$(TWEAK_NAME)_FILES := src/main.mm src/sdk_impl.c
$(TWEAK_NAME)_CFLAGS := -fobjc-arc -std=c++17 -x objective-c++ -O2 -fvisibility=hidden -Wno-unused-function -Wno-deprecated-declarations
$(TWEAK_NAME)_CCFLAGS := -std=c++17 -O2 -fvisibility=hidden
$(TWEAK_NAME)_FRAMEWORKS := Foundation
$(TWEAK_NAME)_LDFLAGS := -Wl,-dead_strip

include $(THEOS_MAKE_PATH)/tweak.mk
