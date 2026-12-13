#!/usr/bin/env bash
# =====================================================================
#  低调键盘 LowKeyKeyboard —— macOS / Xcode 云构建脚本
# ---------------------------------------------------------------------
#  为什么必须用 macOS + Theos：
#   1) Tweak.xm 使用 Logos 语法（%hook / %orig / %ctor），必须经 Theos
#      的 logos.pl 预处理，不能用裸 clang 直接编译。
#   2) iPhone XS 及以后的系统进程（含「设置」）是 arm64e，arm64e 切片
#      必须是 versioned ABI（objc 类指针带 PAC 签名，
#      cpusubtype=0x80000002）。这个只有 Xcode 自带 Apple clang + ld64
#      能产出。纯 arm64 的偏好面板 bundle 在 arm64e 的「设置」进程里
#      不会被加载 —— 这就是「装了但设置里不显示插件」的根本原因。
#
#  运行方式：GitHub Actions（macos runner）自动执行，或任意装了 Xcode
#  的 Mac 上：  chmod +x build-macos.sh && ./build-macos.sh
# =====================================================================
set -euo pipefail
cd "$(dirname "$0")"

echo "====== 环境信息 ======"
sw_vers
xcodebuild -version
xcrun --sdk iphoneos --show-sdk-path

echo "====== 安装构建依赖 ======"
# dpkg-deb 打包 / ldid 签名，GitHub macOS runner 未预装
command -v dpkg-deb >/dev/null 2>&1 || brew install dpkg
command -v ldid     >/dev/null 2>&1 || brew install ldid

# 安装 Theos（含 Logos 预处理器），优先使用已存在环境
if [[ -z "${THEOS:-}" || ! -f "${THEOS}/bin/logos.pl" ]]; then
  export THEOS="$HOME/theos"
  if [[ ! -f "$THEOS/bin/logos.pl" ]]; then
    echo "正在安装 Theos 到 $THEOS ..."
    git clone --depth 1 https://github.com/theos/theos.git "$THEOS"
    git -C "$THEOS" submodule update --init --depth 1
  fi
fi
export PATH="$THEOS/bin:$PATH"
echo "THEOS = $THEOS"

VERSION="$(sed -n 's/^Version: //p' control)"
echo "版本 = $VERSION"

echo "====== 构建 rootless (arm64 + arm64e) ======"
make clean || true
THEOS_PACKAGE_SCHEME=rootless make package

echo "====== 构建 rootful (arm64 + arm64e) ======"
make clean || true
THEOS_PACKAGE_SCHEME=rootful make package

echo "====== 校验 arm64e 带 PAC 签名 (versioned ABI) ======"
# 从打包前的 .dylib / bundle 中取 arm64e 切片，检查 cpusubtype
# Mach-O header 第 8 字节起 4 字节 = cpusubtype，小端应为 02 00 00 80
shopt -s nullglob
binaries=(.theos/obj*/LowKeyKeyboard.dylib .theos/obj*/LowKeyKeyboardPrefs.bundle/LowKeyKeyboardPrefs)
if [[ ${#binaries[@]} -eq 0 ]]; then
  echo "提示：未在 .theos/obj* 找到中间产物，跳过 cpusubtype 校验（打包已成功）。"
else
  for fat in "${binaries[@]}"; do
    command -v lipo >/dev/null 2>&1 || continue
    if lipo -info "$fat" 2>/dev/null | grep -q arm64e; then
      thin="$(mktemp)"; lipo -thin arm64e "$fat" -output "$thin"
      subtype="$(od -An -t x1 -j 8 -N 4 "$thin" | tr -d '[:space:]')"
      rm -f "$thin"
      echo "$(basename "$fat") arm64e cpusubtype = $subtype"
      if [[ "$subtype" != "02000080" ]]; then
        echo "警告：arm64e 可能未带 PAC 签名（期望 02000080，实际 $subtype）。" >&2
      fi
    fi
  done
fi

echo "====== 完成 ======"
ls -lh packages/*.deb
