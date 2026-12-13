# =====================================================================
#  低调键盘 LowKeyKeyboard —— 构建配置（macOS / Xcode 云构建）
# ---------------------------------------------------------------------
#  为什么必须用 macOS：
#    arm64e 的指针修复表（LC_DYLD_CHAINED_FIXUPS + PTR_ARM64E）只有
#    Xcode 自带的 Apple ld64 能生成。LLVM 的 ld64.lld 只实现了 PTR_64
#    （lld/MachO/SyntheticSections.cpp: pointer_format = DYLD_CHAINED_PTR_64），
#    18/20/21 三个版本都没有 arm64e 分支，本地 Linux 链接出来的 arm64e
#    要么被 dyld 拒绝加载，要么（伪造 cpusubtype 时）直接崩 SpringBoard。
#
#  构建命令（macOS + Xcode + Theos）：
#     ./build-macos.sh                       # 一次产出 rootless + rootful
#   或手动：
#     make clean && THEOS_PACKAGE_SCHEME=rootless make package
#     make clean && THEOS_PACKAGE_SCHEME=        make package
# =====================================================================

export TARGET = iphone:clang:latest:16.0
export ARCHS = arm64 arm64e
# rootless → /var/jb（Dopamine / palera1n rootless）；置空 → 传统根目录
export THEOS_PACKAGE_SCHEME

# 装完只重启「设置」和键盘进程。
# 不要写 SpringBoard：killall SpringBoard 等于注销，用户明确要求不自动注销；
# 而且 SpringBoard 是 arm64e，本插件完全不需要注入它。
INSTALL_TARGET_PROCESSES = Preferences kbd

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = LowKeyKeyboard
LowKeyKeyboard_FILES = Tweak.xm Core/LDDTheme.m Core/LDDThemeManager.m Core/LDDZipArchive.m
LowKeyKeyboard_CFLAGS = -fobjc-arc -I$(SRCROOT)/Core -Wno-unused-function -Wno-deprecated-declarations -Wno-unused-variable
# -fixup_chains：强制 Apple ld64 写 LC_DYLD_CHAINED_FIXUPS。
# arm64e 进程（设置 / Preferences）在 iOS 15+ 只接受这种格式；没有它，
# dylib 在设置进程里会静默不加载（bad bind opcode），入口永远不会出现。
# -not_for_dyld_shared_cache：避免新版 ld64 因链接 CydiaSubstrate 报
#   "Shared cache eligible dylib cannot link to ineligible dylib"。
LowKeyKeyboard_LDFLAGS = -Wl,-fixup_chains -Wl,-not_for_dyld_shared_cache
LowKeyKeyboard_FRAMEWORKS = UIKit Foundation CoreGraphics QuartzCore
LowKeyKeyboard_LIBRARIES = z
# ElleKit（Dopamine / palera1n rootless）只扫 /usr/lib/TweakInject，
# rootless scheme 下 Theos 会自动加 /var/jb 前缀。
LowKeyKeyboard_INSTALL_PATH = /usr/lib/TweakInject

# 设置面板是纯 plist（layout/Library/PreferenceLoader/Preferences），
# 不再编译 PreferenceBundle：没有 Mach-O 二进制，就没有架构 / dyld 绑定风险。
include $(THEOS_MAKE_PATH)/tweak.mk
