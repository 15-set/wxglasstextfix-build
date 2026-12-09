TARGET := iphone:clang:latest:15.0
ARCHS := arm64
INSTALL_TARGET_PROCESSES = WeChat

THEOS_PACKAGE_SCHEME := rootless
PACKAGE_ARCH := iphoneos-arm64

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = WXGlassTextFix
WXGlassTextFix_FILES = Tweak.xm
WXGlassTextFix_FRAMEWORKS = UIKit Foundation
WXGlassTextFix_LIBRARIES = substrate
WXGlassTextFix_CFLAGS = -fobjc-arc

include $(THEOS)/makefiles/tweak.mk
