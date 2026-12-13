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

# Theos 对 rootful（scheme 为空）不会自动填 Architecture，导致 control 里该字段为空，
# 部分安装器会拒绝。打包后用 dpkg-deb 重建 control，按目标环境补齐正确架构。
fix_architecture() {
  local deb="$1" arch="$2" work
  work="$(mktemp -d)"
  dpkg-deb -R "$deb" "$work" >/dev/null 2>&1 || { rm -rf "$work"; return 0; }
  if grep -qE '^Architecture: *$' "$work/DEBIAN/control"; then
    # 用 python3 跨平台改写，避免 BSD/GNU sed -i 语法差异
    python3 - "$work/DEBIAN/control" "$arch" <<'PY'
import sys
path, arch = sys.argv[1], sys.argv[2]
with open(path, 'r', encoding='utf-8') as f:
    lines = f.readlines()
lines = [('Architecture: %s\n' % arch) if l.rstrip('\n').startswith('Architecture:') and not l.split(':', 1)[1].strip() else l for l in lines]
with open(path, 'w', encoding='utf-8') as f:
    f.writelines(lines)
PY
    local tmpdeb="${deb}.fixed"
    dpkg-deb -b "$work" "$tmpdeb" >/dev/null 2>&1 && mv -f "$tmpdeb" "$deb"
    echo "已修正 Architecture = ${arch} ($(basename "$deb"))"
  fi
  rm -rf "$work"
}

# 产物统一收集到 packages_final/，用明确文件名区分两种越狱环境
OUT_DIR="packages_final"
rm -rf "$OUT_DIR"
mkdir -p "$OUT_DIR"

echo "====== 构建 rootless / 无根 (多巴胺 Dopamine、palera1n rootless) ======"
echo "       安装路径前缀 /var/jb，Architecture=iphoneos-arm64"
make clean || true
THEOS_PACKAGE_SCHEME=rootless make package FINALPACKAGE=1
cp packages/*.deb "$OUT_DIR/LowKeyKeyboard-rootless.deb"
fix_architecture "$OUT_DIR/LowKeyKeyboard-rootless.deb" "iphoneos-arm64"
rm -f packages/*.deb

echo "====== 校验 rootless 安装路径 (/var/jb) ======"
ROOTLESS_LIST="$(dpkg-deb -c "$OUT_DIR/LowKeyKeyboard-rootless.deb" 2>/dev/null || true)"
if echo "$ROOTLESS_LIST" | grep -q "var/jb/"; then
  echo "rootless 路径正确: /var/jb"
else
  echo "警告: rootless deb 未包含 /var/jb 路径!" >&2
fi

echo "====== 构建 rootful / 有根 (传统越狱、palera1n rootful) ======"
echo "       THEOS_PACKAGE_SCHEME 置空 = 默认传统路径，Architecture=iphoneos-arm"
make clean || true
THEOS_PACKAGE_SCHEME= make package FINALPACKAGE=1
cp packages/*.deb "$OUT_DIR/LowKeyKeyboard-rootful.deb"
fix_architecture "$OUT_DIR/LowKeyKeyboard-rootful.deb" "iphoneos-arm"
rm -f packages/*.deb

echo "====== 校验 rootful 安装路径 (根目录) ======"
ROOTFUL_LIST="$(dpkg-deb -c "$OUT_DIR/LowKeyKeyboard-rootful.deb" 2>/dev/null || true)"
if echo "$ROOTFUL_LIST" | grep -q "var/jb/"; then
  echo "警告: rootful deb 意外包含 /var/jb 路径!" >&2
else
  echo "rootful 路径正确: 根目录（无 /var/jb 前缀）"
fi

echo "====== 校验 arm64e: chained fixups + PTR_ARM64E ======"
# 核心指标：arm64e 进程（设置 / Preferences）在 iOS 15+ 只接受
# LC_DYLD_CHAINED_FIXUPS，且每个段的 pointer_format 必须是 PTR_ARM64E 系列
# （1=PTR_ARM64E、9=PTR_ARM64E_USERLAND、12=PTR_ARM64E_USERLAND24）。
# LLVM 的 ld64.lld 只会写 PTR_64(2)，所以必须用 Xcode 的 Apple ld64 构建。
shopt -s nullglob
binaries=(.theos/obj*/LowKeyKeyboard.dylib .theos/obj*/*/LowKeyKeyboard.dylib .theos/obj*/*/*/LowKeyKeyboard.dylib)
if [[ ${#binaries[@]} -eq 0 ]]; then
  echo "提示：未找到 .theos/obj* 中间产物，跳过校验（打包已成功）。"
else
  for fat in "${binaries[@]}"; do
    command -v lipo >/dev/null 2>&1 || continue
    if lipo -info "$fat" 2>/dev/null | grep -q arm64e; then
      thin="$(mktemp)"; lipo -thin arm64e "$fat" -output "$thin"
      subtype="$(od -An -t x1 -j 8 -N 4 "$thin" | tr -d '[:space:]')"
      echo "$(basename "$fat") arm64e cpusubtype = $subtype"
      if [[ "$subtype" != "02000080" ]]; then
        echo "错误：arm64e cpusubtype 不是 0x80000002（实际 $subtype）。" >&2
        rm -f "$thin"; exit 1
      fi
      python3 - "$thin" <<'PYCHECK'
import struct, sys
d = open(sys.argv[1], 'rb').read()
ncmds = struct.unpack_from('<I', d, 16)[0]
off, lc = 32, None
for _ in range(ncmds):
    cmd, sz = struct.unpack_from('<II', d, off)
    if cmd == 0x80000034:
        lc = off
    off += sz
if lc is None:
    sys.exit('错误：arm64e 切片没有 LC_DYLD_CHAINED_FIXUPS')
dataoff = struct.unpack_from('<I', d, lc + 8)[0]
so = struct.unpack_from('<I', d, dataoff + 4)[0]
sii = dataoff + so
count = struct.unpack_from('<I', d, sii)[0]
fmts = set()
for i in range(count):
    o = struct.unpack_from('<I', d, sii + 4 + 4 * i)[0]
    if o == 0:
        continue
    fmts.add(struct.unpack_from('<H', d, sii + o + 6)[0])
print('  arm64e pointer_format =', sorted(fmts))
if not fmts or not fmts <= {1, 9, 12}:
    sys.exit('错误：pointer_format 必须是 1/9/12（PTR_ARM64E 系列），实际 %s' % sorted(fmts))
PYCHECK
      rm -f "$thin"
    fi
  done
fi

echo "====== 入口 plist 与架构自检 ======"
for deb in packages_final/*.deb; do
  echo "--- $(basename "$deb") ---"
  dpkg-deb -c "$deb" | grep -E "PreferenceLoader/Preferences/LowKeyKeyboard.plist" \
    && echo "  ✓ 含设置入口 plist" || echo "  ✗ 缺少设置入口 plist!" >&2
  # 关键：ElleKit 只扫描 usr/lib/TweakInject，装错目录 dylib 永远不会被加载
  dpkg-deb -c "$deb" | grep -E "usr/lib/TweakInject/LowKeyKeyboard\.(dylib|plist)" \
    && echo "  ✓ dylib/plist 位于 ElleKit 扫描目录 usr/lib/TweakInject" \
    || echo "  ✗ dylib 未安装到 usr/lib/TweakInject，ElleKit 不会加载!" >&2
  # filter 必须带真实条件，空 Filter 在 ElleKit 下等于不注入
  if dpkg-deb -c "$deb" | grep -q "usr/lib/TweakInject/LowKeyKeyboard.plist"; then
    tmpf="$(mktemp -d)"; dpkg-deb -x "$deb" "$tmpf"
    pf="$(find "$tmpf" -path "*TweakInject/LowKeyKeyboard.plist" | head -1)"
    if grep -q "com.apple.UIKit" "$pf"; then
      echo "  ✓ filter 含真实 Bundles 条件"
    else
      echo "  ✗ filter 缺少 Bundles/Classes 条件，ElleKit 将不注入!" >&2
    fi
    rm -rf "$tmpf"
  fi
done

echo "====== 完成 ======"
ls -lh packages_final/*.deb
