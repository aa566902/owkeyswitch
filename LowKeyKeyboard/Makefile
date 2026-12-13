# =====================================================================
#  低调键盘 LowKeyKeyboard —— 构建配置（macOS / Xcode 云构建）
# ---------------------------------------------------------------------
#  关键修复（v1.0.1）：
#   1) ARCHS 由纯 arm64 改为 arm64 + arm64e。iPhone XS 及以后的机型
#      系统进程（含「设置」）是 arm64e，只编 arm64 的偏好面板 bundle
#      不会被加载 —— 这正是「装了但设置里不显示」的根因。
#   2) 去掉 -fuse-ld=lld，改用 Xcode 自带 ld64，产出带 PAC 签名的
#      versioned arm64e ABI（cpusubtype=0x80000002），可读类、不闪退。
#   3) INSTALL_TARGET_PROCESSES 加入 Preferences，安装后设置项立即刷新。
#
#  构建命令（macOS + Xcode + Theos）：
#     make clean
#     THEOS_PACKAGE_SCHEME=rootless make package   # Dopamine / palera1n rootless
#     THEOS_PACKAGE_SCHEME=rootful  make package   # palera1n rootful
# =====================================================================

# 使用 Xcode 自带 SDK；最低系统 16.0
export TARGET = iphone:clang:latest:16.0
export ARCHS = arm64 arm64e
# 使用 ?= 以便 build-macos.sh 通过环境变量切换 rootless / rootful；
# 若直接 make package 未指定，则默认 rootless（多巴胺 / palera1n rootless）。
THEOS_PACKAGE_SCHEME ?= rootless
export THEOS_PACKAGE_SCHEME

# 安装后让「设置」与主界面重新加载，入口即时可见
INSTALL_TARGET_PROCESSES = Preferences SpringBoard

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = LowKeyKeyboard
LowKeyKeyboard_FILES = Tweak.xm Core/LDDTheme.m Core/LDDThemeManager.m Core/LDDZipArchive.m
LowKeyKeyboard_CFLAGS = -fobjc-arc -I$(SRCROOT)/Core -Wno-unused-function -Wno-deprecated-declarations -Wno-unused-variable
LowKeyKeyboard_FRAMEWORKS = UIKit Foundation CoreGraphics QuartzCore
LowKeyKeyboard_LIBRARIES = z
LowKeyKeyboard_INSTALL_PATH = /Library/MobileSubstrate/DynamicLibraries

BUNDLE_NAME = LowKeyKeyboardPrefs
LowKeyKeyboardPrefs_FILES = Prefs/LDDRootListController.m Core/LDDTheme.m Core/LDDThemeManager.m Core/LDDZipArchive.m
LowKeyKeyboardPrefs_CFLAGS = -fobjc-arc -I$(SRCROOT)/Core -Wno-deprecated-declarations -Wno-unused-variable
LowKeyKeyboardPrefs_FRAMEWORKS = UIKit Foundation CoreGraphics QuartzCore UniformTypeIdentifiers
LowKeyKeyboardPrefs_LIBRARIES = z
LowKeyKeyboardPrefs_LDFLAGS = -undefined dynamic_lookup
LowKeyKeyboardPrefs_INSTALL_PATH = /Library/PreferenceBundles
LowKeyKeyboardPrefs_RESOURCE_DIRS = Prefs/Resources

include $(THEOS_MAKE_PATH)/tweak.mk
include $(THEOS_MAKE_PATH)/bundle.mk
