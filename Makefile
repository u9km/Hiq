TARGET = iphone:clang:latest:14.0
ARCHS  = arm64
INSTALL_TARGET_PROCESSES = ShadowTrackerExtra

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = NyxAimbot
NyxAimbot_FILES = src/NyxLoader.mm
NyxAimbot_CFLAGS = -fobjc-arc -O2 -I src
NyxAimbot_LDFLAGS = -undefined dynamic_lookup
NyxAimbot_INSTALL_PATH = /Library/MobileSubstrate/DynamicLibraries

include $(THEOS_MAKE_PATH)/tweak.mk
