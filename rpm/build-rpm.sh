#!/bin/bash
#
# build-rpm.sh — build the libfprint-2-omsmoc RPM for Fedora (via podman by
# default, or directly on the host with --local).
#
set -euo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HERE/.." && pwd)

LIBFPRINT_VER=1.94.100
IMAGE="${FEDORA_IMAGE:-registry.fedoraproject.org/fedora:45}"
MODE="auto"

while [ $# -gt 0 ]; do
    case "$1" in
        --local) MODE="local"; shift ;;
        --container) MODE="container"; shift ;;
        --image) IMAGE="$2"; shift 2 ;;
        -h|--help)
            echo "Usage: $0 [--local | --container] [--image IMAGE]"
            exit 0
            ;;
        *) echo "Unknown option: $1" >&2; exit 1 ;;
    esac
done

mkdir -p "$REPO/build" "$REPO/dist"
TARBALL="$REPO/build/libfprint-${LIBFPRINT_VER}.tar.gz"
if [ ! -f "$TARBALL" ]; then
    echo "==> Fetching libfprint v${LIBFPRINT_VER}"
    rm -f "${TARBALL}.part"
    if command -v git >/dev/null 2>&1; then
        clone_dir=$(mktemp -d)
        if git clone --depth 1 --branch "v${LIBFPRINT_VER}" \
            https://gitlab.freedesktop.org/libfprint/libfprint.git "$clone_dir"; then
            git -C "$clone_dir" archive --format=tar.gz \
                --prefix="libfprint-v${LIBFPRINT_VER}/" HEAD > "${TARBALL}.part"
        fi
        rm -rf "$clone_dir"
    fi
    if [ ! -s "${TARBALL}.part" ]; then
        curl -L --fail --retry 5 --retry-delay 3 -o "${TARBALL}.part" \
            "https://gitlab.freedesktop.org/libfprint/libfprint/-/archive/v${LIBFPRINT_VER}/libfprint-v${LIBFPRINT_VER}.tar.gz"
    fi
    gzip -t "${TARBALL}.part"
    mv "${TARBALL}.part" "$TARBALL"
fi

build_inside_host() {
    local topdir
    topdir=$(mktemp -d)
    trap 'rm -rf "$topdir"' RETURN
    mkdir -p "$topdir"/{BUILD,BUILDROOT,RPMS,SOURCES,SPECS,SRPMS}

    cp "$TARBALL" "$topdir/SOURCES/libfprint-v${LIBFPRINT_VER}.tar.gz"

    local ov="$topdir/oms-fingerprint-overlay-${LIBFPRINT_VER}"
    mkdir -p "$ov"
    cp -a "$REPO/driver" "$REPO/helper" "$REPO/gui" \
          "$REPO/LICENSE" "$REPO/README.md" "$REPO/SETUP-NOTES.md" "$ov/"
    rm -f "$ov/helper/oms-import"
    tar -C "$topdir" -czf "$topdir/SOURCES/oms-fingerprint-overlay-${LIBFPRINT_VER}.tar.gz" \
        "oms-fingerprint-overlay-${LIBFPRINT_VER}"
    cp "$HERE/libfprint-2-omsmoc.spec" "$topdir/SPECS/libfprint-2-omsmoc.spec"

    rpmbuild --define "_topdir $topdir" -ba "$topdir/SPECS/libfprint-2-omsmoc.spec"

    rm -f "$REPO/dist"/libfprint-2-omsmoc-*.rpm
    cp -a "$topdir"/RPMS/*/*.rpm "$topdir"/SRPMS/*.rpm "$REPO/dist/"
}

build_inside_container() {
    echo "==> Building RPM inside container ($IMAGE)"
    podman run --rm \
        --security-opt label=disable \
        -v "$REPO:/src" \
        "$IMAGE" \
        bash -euo pipefail -c '
            dnf install -y --setopt=install_weak_deps=False \
                rpm-build gcc gcc-c++ meson ninja-build patch tar gzip \
                glib2-devel libgusb-devel libusb1-devel cairo-devel \
                pixman-devel nss-devel openssl-devel libgudev-devel \
                gobject-introspection-devel umockdev-devel umockdev \
                python3-gobject systemd-rpm-macros
            /src/rpm/build-rpm.sh --local
        '
}

if [ "$MODE" = "local" ]; then
    build_inside_host
elif [ "$MODE" = "container" ]; then
    build_inside_container
else
    if command -v rpmbuild >/dev/null 2>&1 \
        && command -v meson >/dev/null 2>&1 \
        && command -v gcc >/dev/null 2>&1 \
        && pkg-config --exists glib-2.0 gusb libusb-1.0 cairo pixman-1 nss openssl gudev-1.0 gobject-introspection-1.0 umockdev-1.0 2>/dev/null; then
        build_inside_host
    else
        build_inside_container
    fi
fi

echo
echo "==> Built RPMs in $REPO/dist:"
ls -lh "$REPO/dist"/libfprint-2-omsmoc-*.rpm
