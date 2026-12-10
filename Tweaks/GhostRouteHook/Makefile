TARGET := iphone:clang:latest:15.0
ARCHS = arm64 arm64e
INSTALL_TARGET_PROCESSES = SpringBoard

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = GhostRouteHook

GhostRouteHook_FILES = Tweak.xm
GhostRouteHook_CFLAGS = -fobjc-arc -Wno-deprecated-declarations
GhostRouteHook_FRAMEWORKS = Foundation UIKit CoreLocation

include $(THEOS_MAKE_PATH)/tweak.mk

after-install::
	install.exec "killall -9 SpringBoard || true"
