# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 hongfu553
# line-for-linux 套件的安裝與打包（指令也叫 line-for-linux，line-wine 是別名；安裝路徑仍是 share/line-wine）。
#   make install [PREFIX=/usr] [DESTDIR=...]   安裝到系統（套件打包用）
#   make dist                                  產生通用原始碼壓縮檔 dist/line-for-linux-<版本>.tar.gz
#   make deb                                   產生 Debian / Ubuntu 套件 dist/line-for-linux_<版本>_all.deb
#   make rpm-spec / make arch-pkgbuild         （見 packaging/，需在對應的發行版上用 rpmbuild / makepkg 建置）
#   make check                                 shellcheck + 語法檢查（有 shellcheck 才會跑）
PKG      := line-for-linux
VERSION  := $(shell cat VERSION)
PREFIX   ?= /usr
DESTDIR  ?=
BINDIR    = $(PREFIX)/bin
LIBDIR    = $(PREFIX)/share/line-wine
APPDIR    = $(PREFIX)/share/applications
MANDIR    = $(PREFIX)/share/man/man1
DOCDIR    = $(PREFIX)/share/doc/$(PKG)

SCRIPTS   = install.sh line.sh sign-dlls.sh uninstall.sh backup.sh build-wine-portal.sh \
            explorer-shim.sh open-shim.sh hide-shadow.py tray.py font-placeholder.py doctor.sh
# 聊天圖片修正：附上編好的 DLL 和它的原始碼（重新編譯：psapi/build.sh）
PSAPI     = psapi/psapi.dll psapi/psapi.c psapi/psapi.def
DIST_FILES = $(SCRIPTS) icons psapi $(PKG) VERSION Makefile README.md README.zh-TW.md README.ja.md docs tests LICENSE .gitignore packaging
DEB_ROOT   = build/deb/$(PKG)_$(VERSION)_all
DEB        = dist/$(PKG)_$(VERSION)_all.deb

.PHONY: all install uninstall dist deb check clean rpm-spec arch-pkgbuild

all:
	@echo "沒有需要編譯的東西。make install / make dist / make deb"

install:
	install -d $(DESTDIR)$(BINDIR) $(DESTDIR)$(LIBDIR) $(DESTDIR)$(APPDIR) \
	    $(DESTDIR)$(MANDIR) $(DESTDIR)$(DOCDIR)
	sed -e 's|@LIBDIR@|$(LIBDIR)|g' -e 's|@VERSION@|$(VERSION)|g' $(PKG) \
	    > $(DESTDIR)$(BINDIR)/$(PKG)
	chmod 755 $(DESTDIR)$(BINDIR)/$(PKG)
	ln -sfn $(PKG) $(DESTDIR)$(BINDIR)/line-wine
	install -m 755 $(SCRIPTS) $(DESTDIR)$(LIBDIR)/
	install -m 644 VERSION $(DESTDIR)$(LIBDIR)/VERSION
	install -d $(DESTDIR)$(LIBDIR)/psapi
	install -m 644 $(PSAPI) $(DESTDIR)$(LIBDIR)/psapi/
	install -d $(DESTDIR)$(LIBDIR)/icons
	install -m 644 icons/*.svg $(DESTDIR)$(LIBDIR)/icons/
	install -m 644 packaging/line-wine.desktop $(DESTDIR)$(APPDIR)/line-wine.desktop
	gzip -9n -c packaging/$(PKG).1 > $(DESTDIR)$(MANDIR)/$(PKG).1.gz
	chmod 644 $(DESTDIR)$(MANDIR)/$(PKG).1.gz
	ln -sfn $(PKG).1.gz $(DESTDIR)$(MANDIR)/line-wine.1.gz
	install -m 644 README.md README.zh-TW.md README.ja.md $(DESTDIR)$(DOCDIR)/

uninstall:
	rm -f $(DESTDIR)$(BINDIR)/$(PKG) $(DESTDIR)$(BINDIR)/line-wine $(DESTDIR)$(APPDIR)/line-wine.desktop \
	    $(DESTDIR)$(MANDIR)/$(PKG).1.gz $(DESTDIR)$(MANDIR)/line-wine.1.gz
	rm -rf $(DESTDIR)$(LIBDIR) $(DESTDIR)$(DOCDIR)

dist:
	rm -rf build/dist && mkdir -p build/dist/$(PKG)-$(VERSION) dist
	cp -a $(DIST_FILES) build/dist/$(PKG)-$(VERSION)/
	tar --owner=0 --group=0 --numeric-owner --sort=name -C build/dist \
	    -czf dist/$(PKG)-$(VERSION).tar.gz $(PKG)-$(VERSION)
	@echo "→ dist/$(PKG)-$(VERSION).tar.gz"
	@sha256sum dist/$(PKG)-$(VERSION).tar.gz

deb:
	rm -rf $(DEB_ROOT) && mkdir -p $(DEB_ROOT)/DEBIAN dist
	$(MAKE) install DESTDIR=$(CURDIR)/$(DEB_ROOT) PREFIX=/usr
	install -d $(DEB_ROOT)/usr/share/doc/$(PKG)
	install -m 644 packaging/deb/copyright $(DEB_ROOT)/usr/share/doc/$(PKG)/copyright
	gzip -9n -c packaging/deb/changelog > $(DEB_ROOT)/usr/share/doc/$(PKG)/changelog.gz
	chmod 644 $(DEB_ROOT)/usr/share/doc/$(PKG)/changelog.gz
	sed -e 's|@VERSION@|$(VERSION)|g' \
	    -e "s|@SIZE@|$$(du -sk $(DEB_ROOT)/usr | cut -f1)|g" packaging/deb/control > $(DEB_ROOT)/DEBIAN/control
	install -m 755 packaging/deb/postrm $(DEB_ROOT)/DEBIAN/postrm
	find $(DEB_ROOT) -type d -exec chmod 755 {} +
	cd $(DEB_ROOT) && find usr -type f -print0 | sort -z | xargs -0 md5sum > DEBIAN/md5sums
	dpkg-deb --root-owner-group --build $(DEB_ROOT) $(DEB)
	@echo "→ $(DEB)"

rpm-spec:
	@mkdir -p dist
	sed -e 's|@VERSION@|$(VERSION)|g' packaging/rpm/$(PKG).spec.in > dist/$(PKG).spec
	@echo "→ dist/$(PKG).spec（rpmbuild -ba；原始碼用 make dist 產生的 tar.gz，放進 ~/rpmbuild/SOURCES）"

arch-pkgbuild:
	@mkdir -p dist
	sed -e 's|@VERSION@|$(VERSION)|g' packaging/arch/PKGBUILD.in > dist/PKGBUILD
	cp packaging/arch/$(PKG).install dist/$(PKG).install
	@echo "→ dist/PKGBUILD（先 make dist，把 tar.gz 放在 PKGBUILD 同一個資料夾，再執行 makepkg）"

check:
	@if command -v shellcheck >/dev/null 2>&1; then \
	    shellcheck -S warning install.sh line.sh sign-dlls.sh uninstall.sh backup.sh build-wine-portal.sh explorer-shim.sh open-shim.sh doctor.sh packaging/deb/postrm psapi/build.sh tests/*.sh $(PKG) \
	    && echo "shellcheck OK"; \
	else echo "沒有 shellcheck，略過"; fi
	python3 -m py_compile hide-shadow.py tray.py font-placeholder.py docs/activity.py && echo "python OK"; rm -rf __pycache__ docs/__pycache__
	desktop-file-validate packaging/line-wine.desktop && echo "desktop OK"

clean:
	rm -rf build dist
