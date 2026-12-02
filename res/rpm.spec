Name:       flashdesk
Version:    1.5.3
Release:    0
Summary:    RPM package
License:    GPL-3.0
URL:        https://github.com/AlexsXia/FlashDesk
Vendor:     FlashDesk contributors
Requires:   gtk3 libxcb libXfixes alsa-lib libva2 gstreamer1-plugins-base
Recommends: libayatana-appindicator-gtk3 libxdo

# https://docs.fedoraproject.org/en-US/packaging-guidelines/Scriptlets/

%description
The best open-source remote desktop client software, written in Rust.

%prep
# we have no source, so nothing here

%build
# we have no source, so nothing here

%global __python %{__python3}

%install
mkdir -p %{buildroot}/usr/bin/
mkdir -p %{buildroot}/usr/share/flashdesk/
mkdir -p %{buildroot}/usr/share/flashdesk/files/
mkdir -p %{buildroot}/usr/share/icons/hicolor/256x256/apps/
mkdir -p %{buildroot}/usr/share/icons/hicolor/scalable/apps/
install -m 755 $HBB/target/release/rustdesk %{buildroot}/usr/bin/flashdesk
install $HBB/libsciter-gtk.so %{buildroot}/usr/share/flashdesk/libsciter-gtk.so
install $HBB/res/flashdesk.service %{buildroot}/usr/share/flashdesk/files/
install $HBB/res/128x128@2x.png %{buildroot}/usr/share/icons/hicolor/256x256/apps/flashdesk.png
install $HBB/res/scalable.svg %{buildroot}/usr/share/icons/hicolor/scalable/apps/flashdesk.svg
install $HBB/res/flashdesk.desktop %{buildroot}/usr/share/flashdesk/files/
install $HBB/res/flashdesk-link.desktop %{buildroot}/usr/share/flashdesk/files/

%files
/usr/bin/flashdesk
/usr/share/flashdesk/libsciter-gtk.so
/usr/share/flashdesk/files/flashdesk.service
/usr/share/icons/hicolor/256x256/apps/flashdesk.png
/usr/share/icons/hicolor/scalable/apps/flashdesk.svg
/usr/share/flashdesk/files/flashdesk.desktop
/usr/share/flashdesk/files/flashdesk-link.desktop
/usr/share/flashdesk/files/__pycache__/*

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
    rm /usr/share/applications/flashdesk.desktop || true
    rm /usr/share/applications/flashdesk-link.desktop || true
    update-desktop-database
  ;;
  1)
    # for upgrade
  ;;
esac
