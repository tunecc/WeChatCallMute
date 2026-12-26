#!/bin/bash
# 正式打包入口：仅构建 roothide 产物线。
# 按《越狱插件打包规范（rootful / rootless / roothide）》：
# - 显式传入 THEOS_PACKAGE_SCHEME=roothide，不依赖 Makefile 默认 scheme；
# - 产物收敛到 out/ 并按 <DisplayName>_<Version>_<Scheme>_<ShortArch>.deb 命名；
# - 兜底解包 -> 清理宿主元数据 -> 修正权限 -> dpkg-deb 数字 0:0 重打包。
# 注意：dpkg-deb 重打包仅用于清洁性/权限/归属兜底，不是体积优化。

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
cd "$PROJECT_DIR"

export COPYFILE_DISABLE=1
THEOS="${THEOS:-/opt/theos}"
export THEOS
export PATH="$THEOS/bin:$PATH"

SCHEME="roothide"
ARCHS_VALUE="arm64e"
DISPLAY_NAME="WeChatCallMute"
SHORT_ARCH="arm64e"
EXPECTED_PACKAGE="com.tune.wechatcallmute"
EXPECTED_ARCH="iphoneos-arm64e"
PKG_DIR_REL="packages/roothide"
PKG_DIR="$PROJECT_DIR/$PKG_DIR_REL"
OUT_DIR="$PROJECT_DIR/out"

# 构建锁：同一项目同一时间只允许一个正式打包流程运行
LOCK_DIR="${TMPDIR:-/tmp}/$(basename "$PROJECT_DIR").build.lock"
if [ -f "$LOCK_DIR/pid" ]; then
    old_pid="$(cat "$LOCK_DIR/pid" 2>/dev/null || true)"
    if [ -n "$old_pid" ] && ! kill -0 "$old_pid" 2>/dev/null; then
        rm -rf "$LOCK_DIR"
    fi
fi
while ! mkdir "$LOCK_DIR" 2>/dev/null; do
    sleep 2
done
echo "$$" > "$LOCK_DIR/pid"

unpack_dir=""
check_dir=""
cleanup() {
    rm -rf "$unpack_dir" "$check_dir" "$LOCK_DIR" 2>/dev/null || true
}
trap cleanup EXIT

# 清理目录（短重试，规避 macOS 偶发 Directory not empty）
clean_dir() {
    local target="$1"
    local i
    for i in 1 2 3 4 5; do
        [ ! -e "$target" ] && return 0
        rm -rf "$target" 2>/dev/null || true
        [ ! -e "$target" ] && return 0
        sleep 1
    done
    if [ -e "$target" ]; then
        echo "ERROR: failed to clean $target" >&2
        return 1
    fi
}

# 清理宿主系统元数据
clean_host_metadata() {
    local target_path
    for target_path in "$@"; do
        [ -e "$target_path" ] || continue
        find "$target_path" -type f \( -name '.DS_Store' -o -name '._*' \) -exec rm -f {} +
        find "$target_path" -name '__MACOSX' -type d -prune -exec rm -rf {} +
    done
}

# 权限修正：普通文件默认 644；dylib 755；DEBIAN 普通文件 644，维护脚本 755；目录 755
sanitize_permissions() {
    local dir="$1"
    [ -d "$dir/DEBIAN" ] || { echo "ERROR: missing DEBIAN directory" >&2; return 1; }
    find "$dir" -type f -exec chmod 644 {} +
    find "$dir" -type f -name '*.dylib' -exec chmod 755 {} +
    find "$dir/DEBIAN" -type f -exec chmod 644 {} +
    local script
    for script in preinst postinst prerm postrm extrainst_ config; do
        if [ -f "$dir/DEBIAN/$script" ]; then
            chmod 755 "$dir/DEBIAN/$script"
        fi
    done
    find "$dir" -type d -exec chmod 755 {} +
}

echo "==> [roothide] make clean"
make clean THEOS="$THEOS"

echo "==> [roothide] make package (FINALPACKAGE=1, ARCHS=$ARCHS_VALUE)"
clean_dir "$PKG_DIR"
mkdir -p "$PKG_DIR" "$OUT_DIR"

make package \
    FINALPACKAGE=1 \
    THEOS_PACKAGE_SCHEME="$SCHEME" \
    ARCHS="$ARCHS_VALUE" \
    THEOS_PACKAGE_DIR="$PKG_DIR_REL" \
    THEOS="$THEOS"

# 本次构建必须且只能生成一个 deb，不使用 find | head 选包
shopt -s nullglob
debs=("$PKG_DIR"/*.deb)
shopt -u nullglob
if [ "${#debs[@]}" -ne 1 ]; then
    echo "ERROR: expected exactly 1 deb in $PKG_DIR, found ${#debs[@]}" >&2
    exit 1
fi
built_deb="${debs[0]}"
echo "==> built deb: $built_deb"

PKG_NAME="$(dpkg-deb -f "$built_deb" Package)"
PKG_VERSION="$(dpkg-deb -f "$built_deb" Version)"
PKG_ARCH="$(dpkg-deb -f "$built_deb" Architecture)"
if [ -z "$PKG_NAME" ] || [ -z "$PKG_VERSION" ] || [ -z "$PKG_ARCH" ]; then
    echo "ERROR: missing Package/Version/Architecture in $built_deb" >&2
    exit 1
fi
case "$PKG_VERSION" in
    *+debug*)
        echo "ERROR: debug package version $PKG_VERSION (FINALPACKAGE=1 required)" >&2
        exit 1
        ;;
esac
if [ "$PKG_NAME" != "$EXPECTED_PACKAGE" ]; then
    echo "ERROR: expected package $EXPECTED_PACKAGE, got $PKG_NAME" >&2
    exit 1
fi
if [ "$PKG_ARCH" != "$EXPECTED_ARCH" ]; then
    echo "ERROR: expected architecture $EXPECTED_ARCH, got $PKG_ARCH" >&2
    exit 1
fi

size_before="$(stat -f %z "$built_deb" 2>/dev/null || stat -c %s "$built_deb")"

# 兜底：解包 -> 清洁宿主元数据 -> 修正权限 -> 数字归属 0:0 重打包
unpack_dir="$(mktemp -d)"
dpkg-deb -R "$built_deb" "$unpack_dir"
clean_host_metadata "$unpack_dir"
sanitize_permissions "$unpack_dir"
dpkg-deb -b --root-owner-group --no-uniform-compression "$unpack_dir" "$built_deb"
rm -rf "$unpack_dir"
unpack_dir=""

size_after="$(stat -f %z "$built_deb" 2>/dev/null || stat -c %s "$built_deb")"

# 收敛输出：<DisplayName>_<Version>_<Scheme>_<ShortArch>.deb
OUT_DEB="$OUT_DIR/${DISPLAY_NAME}_${PKG_VERSION}_${SCHEME}_${SHORT_ARCH}.deb"
rm -f "$OUT_DEB"
cp "$built_deb" "$OUT_DEB"
echo "==> output: $OUT_DEB"

# 校验最终 out 包头与字段
OUT_PKG="$(dpkg-deb -f "$OUT_DEB" Package)"
OUT_VER="$(dpkg-deb -f "$OUT_DEB" Version)"
OUT_ARCH="$(dpkg-deb -f "$OUT_DEB" Architecture)"
if [ "$OUT_PKG" != "$PKG_NAME" ] || [ "$OUT_VER" != "$PKG_VERSION" ] || [ "$OUT_ARCH" != "$EXPECTED_ARCH" ]; then
    echo "ERROR: out deb header mismatch: $OUT_PKG $OUT_VER $OUT_ARCH" >&2
    exit 1
fi
echo "==> dpkg-deb -f: Package=$OUT_PKG Version=$OUT_VER Architecture=$OUT_ARCH"

for field in Package Version Architecture Maintainer Description Installed-Size; do
    val="$(dpkg-deb -f "$OUT_DEB" "$field" || true)"
    if [ -z "$val" ]; then
        echo "ERROR: missing control field: $field" >&2
        exit 1
    fi
done
echo "==> control fields OK (Package/Version/Architecture/Maintainer/Description/Installed-Size)"

# 解包检查：清洁性、文件清单、权限与数字归属、架构、运行时语义
check_dir="$(mktemp -d)"
dpkg-deb -R "$OUT_DEB" "$check_dir"

# 1) 宿主元数据必须为空
bad_meta="$(find "$check_dir" -name '.DS_Store' -o -name '._*' -o -name '__MACOSX')"
if [ -n "$bad_meta" ]; then
    echo "ERROR: host metadata found in package:" >&2
    echo "$bad_meta" >&2
    exit 1
fi

# 2) 不得以 var/jb 为安装根；不得含 var/ 或 tmp/ 下 Mach-O
if [ -e "$check_dir/var/jb" ]; then
    echo "ERROR: var/jb install root found" >&2
    exit 1
fi
if [ -d "$check_dir/var" ] || [ -d "$check_dir/tmp" ]; then
    echo "ERROR: unexpected var/ or tmp/ directory in package" >&2
    exit 1
fi

# 3) 预期文件集合
expected_files="DEBIAN/control
Library/MobileSubstrate/DynamicLibraries/WeChatCallMute.dylib
Library/MobileSubstrate/DynamicLibraries/WeChatCallMute.plist"
actual_files="$(cd "$check_dir" && find . -type f | sed 's|^\./||' | sort)"
if [ "$actual_files" != "$(printf '%s\n' "$expected_files" | sort)" ]; then
    echo "ERROR: unexpected package file set:" >&2
    echo "$actual_files" >&2
    exit 1
fi

# 4) dylib 单切片 arm64e 与 .jbroot 运行时语义
dylib="$check_dir/Library/MobileSubstrate/DynamicLibraries/WeChatCallMute.dylib"
archs="$(lipo -archs "$dylib")"
if [ "$archs" != "arm64e" ]; then
    echo "ERROR: expected single arm64e slice, got: $archs" >&2
    exit 1
fi
if ! otool -L "$dylib" | grep -q '@loader_path/.jbroot'; then
    echo "ERROR: dylib missing @loader_path/.jbroot runtime semantics" >&2
    exit 1
fi

# 5) 权限与数字归属检查（data 与 control 归档）
check_tar() {
    local kind="$1"
    if [ "$kind" = "data" ]; then
        dpkg-deb --fsys-tarfile "$OUT_DEB"
    else
        dpkg-deb --ctrl-tarfile "$OUT_DEB"
    fi | python3 -I -c '
import sys, tarfile
bad = []
with tarfile.open(fileobj=sys.stdin.buffer, mode="r|") as tf:
    for m in tf:
        mode = m.mode & 0o777
        if m.isdir():
            if mode != 0o755:
                bad.append(f"bad-dir-mode {oct(mode)} {m.name}")
        elif m.isfile():
            if mode not in (0o644, 0o755):
                bad.append(f"bad-file-mode {oct(mode)} {m.name}")
        if (m.uid, m.gid) != (0, 0):
            bad.append(f"bad-owner {m.uid}:{m.gid} {m.name}")
if bad:
    print("\n".join(bad), file=sys.stderr)
    sys.exit(1)
'
}
check_tar data
check_tar control
echo "==> permissions (644/755, dirs 755) and numeric ownership 0:0 OK"

# 6) 压缩类型与字典：data 为 xz 且字典 8 MiB；control 为 gzip
deb_members="$(ar t "$OUT_DEB")"
if ! printf '%s\n' "$deb_members" | grep -qx 'data.tar.xz'; then
    echo "ERROR: expected data.tar.xz in deb, got: $deb_members" >&2
    exit 1
fi
if ! printf '%s\n' "$deb_members" | grep -qx 'control.tar.gz'; then
    echo "ERROR: expected control.tar.gz in deb, got: $deb_members" >&2
    exit 1
fi
tmp_xz="$(mktemp -t data_tar)"
ar p "$OUT_DEB" data.tar.xz > "$tmp_xz"
xz_info="$(xz -lvv "$tmp_xz")"
rm -f "$tmp_xz"
if ! printf '%s\n' "$xz_info" | grep -q -- '--lzma2=dict=8MiB'; then
    echo "ERROR: expected xz dictionary 8MiB (level 6), got:" >&2
    printf '%s\n' "$xz_info" >&2
    exit 1
fi

echo "==> compression: Theos dm.pl lzma level 6 (8 MiB dict) -> dpkg-deb repack xz level 6 (8 MiB dict), control.tar.gz"
echo "==> size: before repack=${size_before} B, after repack=${size_after} B (delta=$((size_after - size_before)) B); repack is for cleanliness/ownership, not size optimization"
echo "==> verified environment: roothide, iPhone16,2 / iOS 17.1 / WeChat 8.0.72 (arm64e single slice, A12 and newer; A11 and older unsupported)"
echo "==> known limitation: only verified on WeChat 8.0.72; other WeChat versions not covered"
echo "==> build_packages.sh completed successfully"
