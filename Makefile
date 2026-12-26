THEOS_PACKAGE_SCHEME = rootless
ARCHS = arm64
TARGET := iphone:clang:latest:14.0

include $(THEOS)/makefiles/common.mk

DAI_VERSION := 1.0.3
DAI_BUILD_TIME := $(shell TZ=Asia/Shanghai date '+%Y-%m-%d_%H:%M')

TWEAK_NAME = HJJHelper

HJJHelper_FILES = Tweak.xm \
	Sources/DAIConfig.m \
	Sources/DAIAuthorGate.m \
	Sources/DAISafeHook.m \
	Sources/DAIDiagnosticLog.m \
	Sources/DAITheme.m \
	Sources/DAIGlassTheme.m \
	Sources/DAIJokerProfile.m \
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
	Sources/DAIExtraEnhance.m \
	Sources/DAIRecallStore.m \
	Sources/DAIRecallGuard.m \
	Sources/DAIMediaSaver.m \
	Sources/DAIWorkInspector.m \
	Sources/DAILongPressInjector.m \
	Sources/DAILiveLocalGift.m \
	Sources/DAILiveEnhance.m \
	Sources/DAIConfirmGuard.m \
	Sources/DAIAutoSpark.m \
	Sources/DAIVideoMetaLabel.m \
	Sources/DAIMiniAppAdSkip.m \
	Sources/DAITopBarCleaner.m \
	Sources/DAICacheCleaner.m \
	Sources/DAIServerClient.m \
	Sources/DAIUpdateChecker.m

HJJHelper_CFLAGS = -fobjc-arc -ISources -Wno-deprecated-declarations \
	-DDAI_VERSION=\"$(DAI_VERSION)\" \
	-DDAI_BUILD_TIME=\"$(DAI_BUILD_TIME)\"
HJJHelper_FRAMEWORKS = UIKit Foundation CoreGraphics QuartzCore CoreText AVFoundation Photos Security MediaPlayer ImageIO
HJJHelper_LIBRARIES = sqlite3

include $(THEOS_MAKE_PATH)/tweak.mk
