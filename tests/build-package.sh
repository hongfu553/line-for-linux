#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 hongfu553
# 在容器裡（root）用該發行版的工具建置套件：build-package.sh deb|rpm|arch 輸出資料夾
# 原始碼唯讀掛在 /src。
set -euo pipefail
kind=$1 out=$2
work=$(mktemp -d); cp -a /src/. "$work/"; cd "$work"; rm -rf dist build
case "$kind" in
    deb) make deb; cp dist/*.deb "$out/" ;;
    rpm)
        make dist rpm-spec
        rpmbuild -bb --define "_topdir $work/rpmbuild" --define "_sourcedir $work/dist" dist/line-for-linux.spec
        cp rpmbuild/RPMS/noarch/*.rpm "$out/" ;;
    arch)
        make dist arch-pkgbuild
        id builder >/dev/null 2>&1 || useradd -m builder
        chown -R builder "$work"; chmod 755 "$work"
        su builder -c "cd $work/dist && makepkg --nodeps --noconfirm"
        cp dist/*.pkg.tar.zst "$out/" ;;
esac
