%global __provides_exclude_from ^/usr/local/lib64/
%global overlay_ver %{version}

Name:           libfprint-2-omsmoc
Version:        1.94.100
Release:        6.omsmoc%{?dist}
Summary:        libfprint with the OMS match-on-chip fingerprint driver (33a7:2388)

License:        LGPL-2.1-or-later
URL:            https://github.com/zyp556678/OMS-fingerprint-linux
Source0:        https://gitlab.freedesktop.org/libfprint/libfprint/-/archive/v%{version}/libfprint-v%{version}.tar.gz
Source1:        oms-fingerprint-overlay-%{overlay_ver}.tar.gz

BuildRequires:  gcc
BuildRequires:  gcc-c++
BuildRequires:  meson
BuildRequires:  ninja-build
BuildRequires:  glib2-devel
BuildRequires:  libgusb-devel
BuildRequires:  libusb1-devel
BuildRequires:  cairo-devel
BuildRequires:  pixman-devel
BuildRequires:  nss-devel
BuildRequires:  openssl-devel
BuildRequires:  libgudev-devel
BuildRequires:  gobject-introspection-devel
BuildRequires:  umockdev-devel
BuildRequires:  umockdev
BuildRequires:  python3-gobject
BuildRequires:  systemd-rpm-macros

Requires:       python3
Requires:       python3-gobject
Requires:       gtk4
Requires:       libadwaita
Requires:       polkit
Recommends:     fprintd
Recommends:     python3-pyusb

%description
This package ships libfprint %{version} built with the "omsmoc" driver for the
OMS/OFilm match-on-chip fingerprint reader (USB 33a7:2388, e.g. in the
MECHREVO WUJIE14 Pro).

The library is shadow-installed into /usr/local/lib64 with an ld.so.conf.d
entry so the dynamic loader prefers it over the distribution libfprint without
conflicting with the distribution package.

Also installs a udev rule (the reader cannot survive USB autosuspend), the
"OMS Fingerprint Manager" GUI (oms-fprint-manager), and oms-import, its
privileged helper for mapping on-chip templates to fprintd storage.

%prep
%setup -q -T -b 0 -n libfprint-v%{version}
mkdir -p _overlay
tar -xzf %{SOURCE1} -C _overlay --strip-components=1

patch -p1 < _overlay/driver/libfprint-oms.patch
cp -a _overlay/driver/omsmoc.c libfprint/drivers/omsmoc.c
cp -a _overlay/driver/omsmoc.h libfprint/drivers/omsmoc.h
cp -a _overlay/driver/tools/oms-smoke.c examples/oms-smoke.c
rm -rf tests/omsmoc
cp -a _overlay/driver/tests/omsmoc tests/omsmoc

%build
meson setup build \
    --prefix=/usr/local \
    --libdir=/usr/local/lib64 \
    --buildtype=release \
    -Ddrivers=default \
    -Dintrospection=true \
    -Ddoc=false \
    -Dgtk-examples=false \
    -Dinstalled-tests=false \
    -Dudev_rules=disabled \
    -Dudev_hwdb=disabled
meson compile -C build

# Stage meson install so build-dir RPATHs are stripped cleanly
rm -rf _stage
DESTDIR="$PWD/_stage" meson install -C build

# Build oms-import against the patched libfprint headers and staged library
gcc %{optflags} %{?__global_ldflags} -Wall \
    -I"$PWD/libfprint" \
    -I"$PWD/build/libfprint" \
    -L"$PWD/_stage/usr/local/lib64" \
    -o _overlay/helper/oms-import \
    _overlay/helper/oms-import.c \
    -lfprint-2 \
    $(pkg-config --cflags --libs glib-2.0 gio-2.0 gobject-2.0)

%check
meson test -C build omsmoc --print-errorlogs

%install
# --- Shadow-installed libfprint in /usr/local/lib64 ------------------------
install -d -m 0755 %{buildroot}/usr/local/lib64
cp -a _stage/usr/local/lib64/libfprint-2.so* %{buildroot}/usr/local/lib64/

install -d -m 0755 %{buildroot}%{_sysconfdir}/ld.so.conf.d
echo "/usr/local/lib64" > %{buildroot}%{_sysconfdir}/ld.so.conf.d/00-libfprint-2-omsmoc.conf
chmod 0644 %{buildroot}%{_sysconfdir}/ld.so.conf.d/00-libfprint-2-omsmoc.conf

# --- Helper & GUI ----------------------------------------------------------
install -d -m 0755 %{buildroot}%{_bindir}
install -m 0755 _overlay/helper/oms-import %{buildroot}%{_bindir}/oms-import
install -m 0755 _overlay/gui/oms-fprint-manager.py %{buildroot}%{_bindir}/oms-fprint-manager

install -d -m 0755 %{buildroot}%{_datadir}/applications
install -m 0644 _overlay/gui/oms-fprint-manager.desktop \
    %{buildroot}%{_datadir}/applications/oms-fprint-manager.desktop

# --- udev rule -------------------------------------------------------------
install -d -m 0755 %{buildroot}%{_sysconfdir}/udev/rules.d
cat > %{buildroot}%{_sysconfdir}/udev/rules.d/60-oms-fingerprint.rules <<'EOF'
# OMS fingerprint module 33a7:2388: keep powered, disable persist, allow local user access
ACTION=="add|change", SUBSYSTEM=="usb", ATTR{idVendor}=="33a7", ATTR{idProduct}=="2388", TAG+="uaccess", ATTR{power/control}="on", ATTR{power/persist}="0"
EOF
chmod 0644 %{buildroot}%{_sysconfdir}/udev/rules.d/60-oms-fingerprint.rules

# --- Docs & license --------------------------------------------------------
cp -a _overlay/LICENSE _overlay/README.md _overlay/SETUP-NOTES.md .

%post
/sbin/ldconfig
if command -v restorecon >/dev/null 2>&1; then
    restorecon -R /usr/local/lib64/libfprint-2* \
        %{_sysconfdir}/ld.so.conf.d/00-libfprint-2-omsmoc.conf >/dev/null 2>&1 || :
fi
if command -v udevadm >/dev/null 2>&1; then
    udevadm control --reload-rules >/dev/null 2>&1 || :
    udevadm trigger --action=change --subsystem-match=usb \
        --attr-match=idVendor=33a7 --attr-match=idProduct=2388 >/dev/null 2>&1 || :
fi
if command -v authselect >/dev/null 2>&1; then
    if ! authselect current 2>/dev/null | grep -q 'with-fingerprint'; then
        authselect enable-feature with-fingerprint >/dev/null 2>&1 || :
    fi
fi
if command -v systemctl >/dev/null 2>&1; then
    systemctl try-restart fprintd.service >/dev/null 2>&1 || :
fi

%postun
/sbin/ldconfig
if command -v systemctl >/dev/null 2>&1; then
    systemctl try-restart fprintd.service >/dev/null 2>&1 || :
fi

%files
%license LICENSE
%doc README.md SETUP-NOTES.md
/usr/local/lib64/libfprint-2.so*
%config(noreplace) %{_sysconfdir}/ld.so.conf.d/00-libfprint-2-omsmoc.conf
%{_bindir}/oms-import
%{_bindir}/oms-fprint-manager
%{_datadir}/applications/oms-fprint-manager.desktop
%config(noreplace) %{_sysconfdir}/udev/rules.d/60-oms-fingerprint.rules

%changelog
* Tue Dec 01 2026 zyp556678 <taitanyunluo2@126.com> - 1.94.100-6.omsmoc
- Automatically enable authselect with-fingerprint feature in %%post if needed

* Tue Dec 01 2026 zyp556678 <taitanyunluo2@126.com> - 1.94.100-5.omsmoc
- Add Fedora/RPM packaging (shadow install to /usr/local/lib64 + ld.so.conf.d)
