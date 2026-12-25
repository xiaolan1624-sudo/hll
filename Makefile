THEOS_PACKAGE_SCHEME = rootless
ARCHS = arm64
TARGET := iphone:clang:latest:14.0

include $(THEOS)/makefiles/common.mk

DAI_VERSION := 1.0.3
DAI_BUILD_TIME := $(shell TZ=Asia/Shanghai date '+%Y-%m-%d_%H:%M')

TWEAK_NAME = HJJHelper

HJJHelper_FILES = Tweak.xm \
	Sources/DAIConfig.m \
	Sources/DAISafeHook.m \
	Sources/DAITheme.m \
	Sources/DAIVideoExtractor.m \
	Sources/DAIApiClient.m \
	Sources/DAINoticeView.m \
	Sources/DAIFloatingCard.m \
	Sources/DAISettingsController.m \
	Sources/DAIFloatingButton.m \
	Sources/DAISettingsInjector.m \
	Sources/DAIFollowCleaner.m \
	Sources/DAIMusicRecognizer.m \
	Sources/DAIPlaybackEnhance.m \
	Sources/DAIRecallGuard.m \
	Sources/DAIMediaSaver.m \
	Sources/DAIWorkInspector.m \
	Sources/DAILongPressInjector.m \
	Sources/DAILiveLocalGift.m \
	Sources/DAIConfirmGuard.m \
	Sources/DAIAutoSpark.m \
	Sources/DAIVideoMetaLabel.m \
	Sources/DAIMiniAppAdSkip.m \
	Sources/DAITopBarCleaner.m \
	Sources/DAICacheCleaner.m \
	Sources/DAIUpdateChecker.m \
	Sources/DAIOpenSourceStubs.m

HJJHelper_CFLAGS = -fobjc-arc -ISources -Wno-deprecated-declarations \
	-DDAI_VERSION=\"$(DAI_VERSION)\" \
	-DDAI_BUILD_TIME=\"$(DAI_BUILD_TIME)\"
HJJHelper_FRAMEWORKS = UIKit Foundation CoreGraphics QuartzCore CoreText AVFoundation Photos

include $(THEOS_MAKE_PATH)/tweak.mk
