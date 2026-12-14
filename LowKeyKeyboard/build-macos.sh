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

# 维护者脚本位必须可执行。GitHub 网页上传 / 某些 checkout 配置会把 mode 重置成
# 644，dpkg-deb 打包时会直接失败：
#   ERROR: maintainer script 'preinst' has bad permissions 644 (must be >=0555)
# 在打包前统一纠正，避免每次都要手动 chmod。
for _s in preinst postinst postrm; do
  [ -f "layout/DEBIAN/$_s" ] && chmod 0755 "layout/DEBIAN/$_s"
done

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
# LC_DYLD_CHAINED_FIXUPS，且段的 pointer_format 必须是 PTR_ARM64E 系列
# （1=PTR_ARM64E、9=PTR_ARM64E_USERLAND、12=PTR_ARM64E_USERLAND24）。
# LLVM 的 ld64.lld 只会写 PTR_64_OFFSET(6)，所以必须用 Xcode 的 Apple ld64。
# 这里直接查最终 deb 里的两个 Mach-O：tweak dylib 与设置面板 bundle 的二进制。
python3 - packages_final/*.deb <<'PYCHECK'
import glob, os, shutil, struct, subprocess, sys, tempfile

CPU_ARM64 = 0x0100000C
SUBTYPE_ARM64E = 0x80000002
LC_DYLD_CHAINED_FIXUPS = 0x80000034
LC_DYLD_INFO = {0x22, 0x80000022}
ALLOWED = {1: 'PTR_ARM64E', 9: 'PTR_ARM64E_USERLAND', 12: 'PTR_ARM64E_USERLAND24'}
TARGETS = ['LowKeyKeyboard.dylib', 'LowKeyKeyboardPrefs']


def slices(data):
    """返回 [(cputype, cpusubtype, bytes)]，兼容 thin 与 fat。"""
    magic = data[:4]
    if magic in (b'\xca\xfe\xba\xbe', b'\xca\xfe\xba\xbf'):
        wide = magic == b'\xca\xfe\xba\xbf'
        n = struct.unpack_from('>I', data, 4)[0]
        out = []
        for i in range(n):
            if wide:
                ct, cst, off, size = struct.unpack_from('>iiQQ', data, 8 + 32 * i)
            else:
                ct, cst, off, size = struct.unpack_from('>iiII', data, 8 + 20 * i)
            out.append((ct, cst, data[off:off + size]))
        return out
    ct, cst = struct.unpack_from('<ii', data, 4)
    return [(ct, cst, data)]


def check_arm64e(blob, where):
    ncmds = struct.unpack_from('<I', blob, 16)[0]
    off, fix = 32, None
    legacy = False
    for _ in range(ncmds):
        cmd, size = struct.unpack_from('<II', blob, off)
        if cmd == LC_DYLD_CHAINED_FIXUPS:
            fix = off
        if cmd in LC_DYLD_INFO:
            legacy = True
        off += size
    if legacy:
        sys.exit('%s: 仍有 legacy LC_DYLD_INFO，arm64e 进程会拒绝加载该镜像' % where)
    if fix is None:
        sys.exit('%s: 缺少 LC_DYLD_CHAINED_FIXUPS' % where)
    dataoff, datasize = struct.unpack_from('<II', blob, fix + 8)
    b = blob[dataoff:dataoff + datasize]
    version, starts = struct.unpack_from('<II', b, 0)
    seg_count = struct.unpack_from('<I', b, starts)[0]
    formats, pages = set(), 0
    for i in range(seg_count):
        rel = struct.unpack_from('<I', b, starts + 4 + 4 * i)[0]
        if rel == 0:
            continue
        pos = starts + rel
        formats.add(struct.unpack_from('<H', b, pos + 6)[0])
        pages += struct.unpack_from('<H', b, pos + 20)[0]
    names = [ALLOWED.get(f, str(f)) for f in sorted(formats)]
    print('  %s: fixups_version=%d pointer_format=%s pages=%d' % (where, version, names, pages))
    if not formats or not formats <= set(ALLOWED):
        sys.exit('%s: pointer_format 必须是 PTR_ARM64E 系列 %s，实际 %s'
                 % (where, sorted(ALLOWED), sorted(formats)))
    if pages == 0:
        sys.exit('%s: 链没有任何页，fixup 表为空' % where)


checked = 0
for deb in sys.argv[1:]:
    tmp = tempfile.mkdtemp()
    try:
        subprocess.run(['dpkg-deb', '-x', deb, tmp], check=True)
        base = os.path.basename(deb)
        for target in TARGETS:
            paths = glob.glob(os.path.join(tmp, '**', target), recursive=True)
            paths = [p for p in paths if os.path.isfile(p)]
            if not paths:
                if target == 'LowKeyKeyboardPrefs':
                    sys.exit('%s: 缺少设置面板二进制 %s（bundle 没打进包里）' % (base, target))
                sys.exit('%s: 包内没有 %s' % (base, target))
            data = open(paths[0], 'rb').read()
            found = False
            for ctype, csub, blob in slices(data):
                if ctype != CPU_ARM64 or (csub & 0xFFFFFFFF) != SUBTYPE_ARM64E:
                    continue
                found = True
                check_arm64e(blob, '%s %s arm64e' % (base, target))
                checked += 1
            if not found:
                sys.exit('%s: %s 没有 arm64e 切片' % (base, target))
    finally:
        shutil.rmtree(tmp, ignore_errors=True)

if checked == 0:
    sys.exit('没有校验到任何 arm64e 切片')
print('  ✓ %d 个 arm64e 切片格式合格' % checked)
PYCHECK

echo "====== 包内容自检 ======"
# 先把文件清单整份读进来再判断：dpkg-deb -c 走 tar，管道里用 grep -q 会提前
# 关闭读端导致 tar 报 Broken pipe，进而把整条检查误判成失败。
for deb in packages_final/*.deb; do
  echo "--- $(basename "$deb") ---"
  LIST="$(dpkg-deb -c "$deb")"
  has() { case "$LIST" in *"$1"*) return 0;; *) return 1;; esac; }

  has "PreferenceLoader/Preferences/LowKeyKeyboard.plist" \
    && echo "  ✓ 含设置入口 plist" || { echo "  ✗ 缺少设置入口 plist" >&2; exit 1; }
  # 入口 plist 里写的是 bundle 名，bundle 必须真的在包里，否则 PreferenceLoader
  # 会整条丢弃（这就是 1.0.9~1.0.16 入口一直不出现的形态）。
  has "PreferenceBundles/LowKeyKeyboardPrefs.bundle/LowKeyKeyboardPrefs" \
    && echo "  ✓ 含设置面板 bundle 二进制" || { echo "  ✗ 缺少设置面板 bundle 二进制" >&2; exit 1; }
  has "PreferenceBundles/LowKeyKeyboardPrefs.bundle/Info.plist" \
    && echo "  ✓ 含 bundle Info.plist" || { echo "  ✗ 缺少 bundle Info.plist" >&2; exit 1; }
  has "PreferenceBundles/LowKeyKeyboardPrefs.bundle/Root.plist" \
    && echo "  ✓ 含面板 Root.plist" || { echo "  ✗ 缺少面板 Root.plist" >&2; exit 1; }
  has "usr/lib/TweakInject/LowKeyKeyboard.dylib" \
    && echo "  ✓ dylib 位于 ElleKit 扫描目录 usr/lib/TweakInject" \
    || { echo "  ✗ dylib 未安装到 usr/lib/TweakInject" >&2; exit 1; }

  # 入口 plist 必须指向存在的 bundle 名，且带 filter 的真实条件
  tmpf="$(mktemp -d)"; dpkg-deb -x "$deb" "$tmpf"
  python3 - "$tmpf" <<'PYENTRY'
import glob, plistlib, sys
root = sys.argv[1]
paths = glob.glob(root + '/**/PreferenceLoader/Preferences/*.plist', recursive=True)
if not paths:
    sys.exit('找不到入口 plist')
d = plistlib.load(open(paths[0], 'rb'))
e = d.get('entry') or {}
print('    entry label = %r, bundle = %r, detail = %r, isController = %r'
      % (e.get('label'), e.get('bundle'), e.get('detail'), e.get('isController')))
# 1.0.18 起强制校验：PreferenceLoader 只把「bundle + detail + isController」
# 齐全的 PSLinkCell 当成有效入口，缺一个键整条 entry 会被静默丢弃（1.0.17 的坑）。
if not e.get('bundle'):
    sys.exit('入口没有 bundle 键，这种纯 plist 入口在本环境不被识别')
if not e.get('detail'):
    sys.exit('入口缺少 detail（控制器类名），PreferenceLoader 会丢弃整条 entry')
if e.get('isController') is not True:
    sys.exit('入口缺少 isController=true，PreferenceLoader 会丢弃整条 entry')
# detail 类必须真的在 bundle 二进制里，否则点进去就是空白/闪退
bd = glob.glob(root + '/**/PreferenceBundles/%(b)s.bundle' % {'b': e['bundle']}, recursive=True)
if not bd:
    sys.exit('入口指向的 bundle 不在包内：%s' % e['bundle'])
binp = glob.glob(bd[0] + '/' + e['bundle'])
if not binp:
    sys.exit('bundle 里没有同名可执行文件')
blob = open(binp[0], 'rb').read()
if e['detail'].encode() not in blob:
    sys.exit('bundle 二进制里找不到控制器类 %s' % e['detail'])
print('    ✓ 入口结构完整，detail 类在二进制中存在')
PYENTRY
  rm -rf "$tmpf"
done

echo "====== 完成 ======"
ls -lh packages_final/*.deb
