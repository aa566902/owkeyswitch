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
#  构建命令（macOS + Xcode + Theos，或直接运行 build-macos.sh）：
#     make clean
#     THEOS_PACKAGE_SCHEME=rootless make package   # 无根：Dopamine / palera1n rootless
#     THEOS_PACKAGE_SCHEME=       make package     # 有根：留空即默认传统路径
#  注意：Theos 只内置 rootless 模块，有根版必须把 scheme 置空，不能写 'rootful'。
# =====================================================================

# 使用 Xcode 自带 SDK；最低系统 16.0
export TARGET = iphone:clang:latest:16.0
export ARCHS = arm64 arm64e
# THEOS_PACKAGE_SCHEME 由 build-macos.sh 显式传入：
#   rootless → 无根（多巴胺 Dopamine / palera1n rootless），安装到 /var/jb
#   置空     → 有根（rootful，传统越狱），安装到根目录（默认，不设此变量）
# Theos 只内置 rootless 模块，没有 rootful 模块，故有根版用空值而非 'rootful'。
export THEOS_PACKAGE_SCHEME

# 安装后让「设置」与主界面重新加载，入口即时可见
INSTALL_TARGET_PROCESSES = Preferences SpringBoard

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = LowKeyKeyboard
LowKeyKeyboard_FILES = Tweak.xm Core/LDDTheme.m Core/LDDThemeManager.m Core/LDDZipArchive.m
LowKeyKeyboard_CFLAGS = -fobjc-arc -I$(SRCROOT)/Core -Wno-unused-function -Wno-deprecated-declarations -Wno-unused-variable
# 新版 macOS ld64 不允许「shared cache eligible dylib 链接 ineligible 的 CydiaSubstrate」，
# 会以 ld: Shared cache eligible dylib cannot link to ineligible dylib 失败。
# 需显式退出 dyld shared cache 合规检查。
LowKeyKeyboard_LDFLAGS = -Wl,-not_for_dyld_shared_cache
LowKeyKeyboard_FRAMEWORKS = UIKit Foundation CoreGraphics QuartzCore
LowKeyKeyboard_LIBRARIES = z
# 关键（v1.0.4）：ElleKit（多巴胺 / palera1n rootless 的注入器）只会扫描
#   rootful  /usr/lib/TweakInject/
#   rootless /var/jb/usr/lib/TweakInject/
# 旧配置装到 /Library/MobileSubstrate/DynamicLibraries 是 Cydia Substrate 时代
# 的路径，ElleKit 完全不看 —— 这正是 dylib 从未被加载、皮肤永不生效的根因。
# Theos 在 rootless scheme 下会自动给该路径加 /var/jb 前缀。
LowKeyKeyboard_INSTALL_PATH = /usr/lib/TweakInject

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
