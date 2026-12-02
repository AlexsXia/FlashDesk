Name:       flashdesk
Version:    1.5.3
Release:    0
Summary:    RPM package
License:    GPL-3.0
URL:        https://github.com/AlexsXia/FlashDesk
Vendor:     FlashDesk contributors
Requires:   gtk3 libxcb1 libXfixes3 alsa-utils libXtst6 libva2 gstreamer-plugins-base gstreamer-plugin-pipewire
Recommends: libayatana-appindicator3-1 xdotool
Provides:   libdesktop_drop_plugin.so()(64bit), libdesktop_multi_window_plugin.so()(64bit), libfile_selector_linux_plugin.so()(64bit), libflutter_custom_cursor_plugin.so()(64bit), libflutter_linux_gtk.so()(64bit), libscreen_retriever_plugin.so()(64bit), libtray_manager_plugin.so()(64bit), liburl_launcher_linux_plugin.so()(64bit), libwindow_manager_plugin.so()(64bit), libwindow_size_plugin.so()(64bit), libtexture_rgba_renderer_plugin.so()(64bit)

# https://docs.fedoraproject.org/en-US/packaging-guidelines/Scriptlets/

%description
The best open-source remote desktop client software, written in Rust.

%prep
# we have no source, so nothing here

%build
# we have no source, so nothing here

# %global __python %{__python3}

%install

mkdir -p "%{buildroot}/usr/share/flashdesk" && cp -r ${HBB}/flutter/build/linux/x64/release/bundle/* -t "%{buildroot}/usr/share/flashdesk"
mkdir -p "%{buildroot}/usr/bin"
install -Dm 644 $HBB/res/flashdesk.service -t "%{buildroot}/usr/share/flashdesk/files"
install -Dm 644 $HBB/res/flashdesk.desktop -t "%{buildroot}/usr/share/flashdesk/files"
install -Dm 644 $HBB/res/flashdesk-link.desktop -t "%{buildroot}/usr/share/flashdesk/files"
install -Dm 644 $HBB/res/128x128@2x.png "%{buildroot}/usr/share/icons/hicolor/256x256/apps/flashdesk.png"
install -Dm 644 $HBB/res/scalable.svg "%{buildroot}/usr/share/icons/hicolor/scalable/apps/flashdesk.svg"

%files
/usr/share/flashdesk/*
/usr/share/flashdesk/files/flashdesk.service
/usr/share/icons/hicolor/256x256/apps/flashdesk.png
/usr/share/icons/hicolor/scalable/apps/flashdesk.svg
/usr/share/flashdesk/files/flashdesk.desktop
/usr/share/flashdesk/files/flashdesk-link.desktop

%changelog
# let's skip this for now

%pre
# can do something for centos7
case "$1" in
  1)
    # for install
  ;;
  2)
    # for upgrade
    systemctl stop flashdesk || true
  ;;
esac

%post
cp /usr/share/flashdesk/files/flashdesk.service /etc/systemd/system/flashdesk.service
cp /usr/share/flashdesk/files/flashdesk.desktop /usr/share/applications/
cp /usr/share/flashdesk/files/flashdesk-link.desktop /usr/share/applications/
ln -sf /usr/share/flashdesk/flashdesk /usr/bin/flashdesk
systemctl daemon-reload
systemctl enable flashdesk
systemctl start flashdesk
update-desktop-database

%preun
case "$1" in
  0)
    # for uninstall
    systemctl stop flashdesk || true
    systemctl disable flashdesk || true
    rm /etc/systemd/system/flashdesk.service || true
  ;;
  1)
    # for upgrade
  ;;
esac

%postun
case "$1" in
  0)
    # for uninstall
    rm /usr/bin/flashdesk || true
    rmdir /usr/lib/flashdesk || true
    rmdir /usr/local/flashdesk || true
    rmdir /usr/share/flashdesk || true
    rm /usr/share/applications/flashdesk.desktop || true
    rm /usr/share/applications/flashdesk-link.desktop || true
    update-desktop-database
  ;;
  1)
    # for upgrade
    rmdir /usr/lib/flashdesk || true
    rmdir /usr/local/flashdesk || true
  ;;
esac
