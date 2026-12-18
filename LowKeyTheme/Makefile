# Theos 根目录：本机（dsh-theos Linux）默认 /opt/theos；
# 其他环境（macOS / GitHub Actions）通过环境变量 THEOS 覆盖。
THEOS ?= /opt/theos
export THEOS

TARGET := iphone:clang:16.5:16.0

# 适配 iOS 16-17 全设备：arm64（iPhone 8/X 等）+ arm64e（A12+，需 PAC 签名）。
# 本机 dsh-theos（Linux 版 ld64.lld）不支持 arm64e 的 AUTH/chained-fixups 重定位，
# 在本机出包请临时改成 ARCHS := arm64；
# macOS 官方 Theos / GitHub Actions（ld64 + ldid PAC 签名）保持双架构直接 make package 即可。
ARCHS := arm64 arm64e

# 本机 dsh-theos 的 Linux 工具链路径（其他环境忽略，不参与构建）
SDKBINPATH := /opt/theos/toolchain/linux/iphone/bin

# ---- 构建参数 ----
PACKAGE_FORMAT := deb
THEOS_PACKAGE_SCHEME := rootless
THEOS_USE_PARALLEL_BUILDING := 0
STRIP := 1
TARGET_DSYMUTIL :=
DEBUG := 0

# 链接器：仅本机 Linux 环境走 ld64.lld；macOS 用系统 ld64
ifeq ($(shell uname -s),Linux)
LDFLAGS := -fuse-ld=lld --ld-path=/usr/bin/ld64.lld
endif

include $(THEOS)/makefiles/common.mk

INSTALL_TARGET_PROCESSES := SpringBoard Preferences

# ================= 注入端：主题引擎 =================
TWEAK_NAME := LowKeyTheme
LowKeyTheme_FILES := Tweak.xm
# 安全版：图标 hook 已用 #if 0 关闭，相关专属函数保留但不调用，允许 unused 以免 -Werror 报错
LowKeyTheme_CFLAGS := -fobjc-arc -Wno-unused-function -fvisibility=hidden
LowKeyTheme_FRAMEWORKS := UIKit Foundation CoreGraphics
# 标准 Logos 生成器（默认）：%orig 由 CydiaSubstrate/ElleKit 管理，
# 正确处理 arm64e PAC 签名——internal 生成器在 A12+/arm64e 上因自管函数指针导致崩溃。
LowKeyTheme_LIBRARIES := substrate

# ================= 偏好面板：设置版面 + ZIP 导入 =================
BUNDLE_NAME := LowKeyThemePrefs
LowKeyThemePrefs_FILES := LKTRootController.m LKTCells.m MiniUnzip.m
LowKeyThemePrefs_INSTALL_PATH := /Library/PreferenceBundles
LowKeyThemePrefs_FRAMEWORKS := UIKit Foundation UniformTypeIdentifiers QuartzCore
# Preferences 私有框架不在公开 SDK 中，接口已在 LKTPrefs.h 手写声明，
# 运行时由 Preferences 进程提供实现（-undefined dynamic_lookup），无需链接。
LowKeyThemePrefs_LIBRARIES := z
LowKeyThemePrefs_CFLAGS := -fobjc-arc -I./PSHeaders
# PSListController/PSSpecifier 是 Preferences 进程运行时的类：
# 允许动态解析，避免某些 SDK 缺私有框架 tbd 时链接失败
LowKeyThemePrefs_LDFLAGS += -Wl,-undefined,dynamic_lookup

include $(THEOS_MAKE_PATH)/tweak.mk
include $(THEOS_MAKE_PATH)/bundle.mk

after-install::
	install.exec "killall -9 SpringBoard"
