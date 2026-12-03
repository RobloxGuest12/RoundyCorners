TARGET := iphone:clang:15.6:15.0
ARCHS = arm64

# Must match the root project so the bundle's install name gets the /var/jb prefix.
THEOS_PACKAGE_SCHEME = rootless

include $(THEOS)/makefiles/common.mk

BUNDLE_NAME = RoundyCornersPrefs

RoundyCornersPrefs_FILES = RoundyCornersRootListController.m
RoundyCornersPrefs_FRAMEWORKS = UIKit
RoundyCornersPrefs_PRIVATE_FRAMEWORKS = Preferences
RoundyCornersPrefs_INSTALL_PATH = /Library/PreferenceBundles
RoundyCornersPrefs_CFLAGS = -fobjc-arc

include $(THEOS_MAKE_PATH)/bundle.mk
