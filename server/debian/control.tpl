Source: flashdesk-server
Section: net
Priority: optional
Maintainer: 夏仕嵩 <2582547412@qq.com>
Build-Depends: debhelper (>= 10), pkg-config
Standards-Version: 4.5.0
Homepage: https://github.com/rustdesk/rustdesk-server

Package: flashdesk-server-hbbs
Architecture: {{ ARCH }}
Depends: systemd ${misc:Depends}
Description: FlashDesk server
 Self-host your own FlashDesk server, it is free and open source.

Package: flashdesk-server-hbbr
Architecture: {{ ARCH }}
Depends: systemd ${misc:Depends}
Description: FlashDesk server
 Self-host your own FlashDesk server, it is free and open source.
 This package contains the FlashDesk relay server.

Package: flashdesk-server-utils
Architecture: {{ ARCH }}
Depends: ${misc:Depends}
Description: FlashDesk server
 Self-host your own FlashDesk server, it is free and open source.
 This package contains the flashdesk-utils binary.
