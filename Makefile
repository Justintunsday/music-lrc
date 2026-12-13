ARCHS = arm64 arm64e
TARGET = iphone:clang:latest:16.0
THEOS_PACKAGE_SCHEME = rootless
INSTALL_TARGET_PROCESSES = Music
include $(THEOS)/makefiles/common.mk
TWEAK_NAME = MusicLRC
MusicLRC_FILES = Tweak.x Tracks.m
MusicLRC_CFLAGS = -fobjc-arc
MusicLRC_FRAMEWORKS = Foundation UIKit MediaPlayer
include $(THEOS_MAKE_PATH)/tweak.mk
