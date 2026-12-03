TARGET := iphone:clang:15.6:15.0
ARCHS = arm64

# Package requirement: gzip-compressed .deb (Theos default would be lzma).
THEOS_PLATFORM_DEB_COMPRESSION_TYPE = gzip

# AGENTS.md: rootless packaging initially (/var/jb prefix, iphoneos-arm64).
THEOS_PACKAGE_SCHEME = rootless

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = RoundyCorners

RoundyCorners_FILES = Tweak.x
RoundyCorners_CFLAGS = -fobjc-arc
RoundyCorners_FRAMEWORKS = UIKit QuartzCore

# Reload SpringBoard after install so the overlay is picked up.
INSTALL_TARGET_PROCESSES = SpringBoard

SUBPROJECTS += prefs

include $(THEOS_MAKE_PATH)/tweak.mk
include $(THEOS_MAKE_PATH)/aggregate.mk
