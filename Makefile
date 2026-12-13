ARCHS = arm64 arm64e
TARGET = iphone:clang:latest:16.0
THEOS_PACKAGE_SCHEME = rootless
INSTALL_TARGET_PROCESSES = Music
include $(THEOS)/makefiles/common.mk
TWEAK_NAME = JTTrackCaption
JTTrackCaption_FILES = Tweak.x Tracks.m CaptionClient.m Catalog.swift
JTTrackCaption_CFLAGS = -fobjc-arc
JTTrackCaption_FRAMEWORKS = Foundation UIKit QuartzCore Security MusicKit
include $(THEOS_MAKE_PATH)/tweak.mk
