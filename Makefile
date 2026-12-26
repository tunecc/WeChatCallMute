TARGET := iphone:clang:latest:14.0
ARCHS := arm64e

FINALPACKAGE := 1
THEOS_PLATFORM_DEB_COMPRESSION_LEVEL := 6

include $(THEOS)/makefiles/common.mk

TWEAK_NAME := WeChatCallMute
WeChatCallMute_FILES := Tweak.x
WeChatCallMute_CFLAGS := -fobjc-arc

include $(THEOS_MAKE_PATH)/tweak.mk

before-package::
	@if [ -n "$(THEOS_STAGING_DIR)" ] && [ -d "$(THEOS_STAGING_DIR)" ]; then \
		find "$(THEOS_STAGING_DIR)" -type f \( -name '.DS_Store' -o -name '._*' \) -delete 2>/dev/null || true; \
		find "$(THEOS_STAGING_DIR)" -name '__MACOSX' -type d -prune -exec rm -rf {} + 2>/dev/null || true; \
	fi
