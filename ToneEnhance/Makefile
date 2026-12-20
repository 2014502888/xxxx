TARGET := iphone:clang:16.5:15.0
ARCHS = arm64 arm64e
THEOS_PACKAGE_SCHEME = rootless

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = ToneEnhance
ToneEnhance_FILES = Tweak.xm
ToneEnhance_FRAMEWORKS = UIKit Foundation AudioToolbox
ToneEnhance_LIBRARIES = substrate
ToneEnhance_CFLAGS = -fno-objc-arc -DTE_DEBUG_TRIGGER

include $(THEOS_MAKE_PATH)/tweak.mk

after-install::
	install.exec "killall -9 SpringBoard"