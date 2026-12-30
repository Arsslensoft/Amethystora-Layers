#!/usr/bin/bash
# Fedora's xdg-desktop-portal-gnome with one patch (build_files/shared/portal/same-serial.patch). An app that shares a screen
# may ask twice: Chromium's kind shows the one that was chosen, then asks for the same again when Share is pressed. GNOME finds
# it by the screen's maker, model and serial number, and many makers give every screen of a model one number: the first of two
# was shared whichever was chosen. The patch adds the connector to the name of such screens, and leaves every other's alone.
# It is for GNOME to take: once it no longer applies, Fedora's own package is what the image has, and a warning says so.
# Runs in the `portal` stage of layers/packages.Containerfile: Fedora's own image, pinned by digest, without any key.
#   fetch   Fedora's source package and what it is built with, with the network on
#   build   with no network: /out/*.rpm and its source package, or nothing

echo "::group:: ===$(basename "$0")==="

set -eoux pipefail

NAME=xdg-desktop-portal-gnome
SRC=/src
PATCH=/ctx/build_files/shared/portal/same-serial.patch

mkdir -p /out
case "${1:?step}" in
fetch)
    mkdir -p "${SRC}"
    dnf -y install --setopt=install_weak_deps=False rpm-build gcc
    dnf -y download --source --destdir="${SRC}" "${NAME}"
    # Signed by Fedora, as every package dnf installs is
    [[ "$(rpmkeys --checksig "${SRC}/${NAME}"-*.src.rpm)" == *'digests signatures OK' ]]
    dnf -y builddep "${SRC}/${NAME}"-*.src.rpm
    ;;
build)
    define=(--define "_topdir ${SRC}/rpm" --define "dist $(rpm -E '%{dist}').ame1" --define "vendor Amethystora")
    rpm "${define[@]}" -i "${SRC}/${NAME}"-*.src.rpm
    spec="${SRC}/rpm/SPECS/${NAME}.spec"
    cp "${PATCH}" "${SRC}/rpm/SOURCES/"
    sed -i '0,/^Source0*:.*/s||&\nPatch9000: same-serial.patch|' "${spec}"
    grep -qx 'Patch9000: same-serial.patch' "${spec}"
    if ! rpmbuild "${define[@]}" -bp "${spec}"; then
        echo "::warning title=Portal::same-serial.patch no longer applies to $(basename "${SRC}/${NAME}"-*.src.rpm): Fedora's own package stays. See whether GNOME tells two screens with one serial number apart now, and drop the patch or bring it up to date"
        echo "::endgroup::"
        exit 0
    fi
    rpmbuild "${define[@]}" -ba --noclean "${spec}"
    # The patched code itself, asked for each of two such screens
    file() { find "${SRC}/rpm/BUILD" -name "$1" -print -quit; }
    tracker="$(file displaystatetracker.c)" dbus="$(file shell-dbus.c)"
    readarray -t flags < <(pkg-config --cflags --libs gtk4 gio-unix-2.0 | tr ' ' '\n' | grep .)
    gcc -w -DTRACKER="\"${tracker}\"" -I"${tracker%/*}" -I"${dbus%/*}" -I"$(dirname "$(file config.h)")" \
        /ctx/build_files/shared/portal/test-same-serial.c "${dbus}" -o /tmp/test-same-serial "${flags[@]}" -lm
    /tmp/test-same-serial
    find "${SRC}/rpm/RPMS" -name "${NAME}-[0-9]*.rpm" -exec cp -t /out {} +
    cp "${SRC}/rpm/SRPMS/"*.src.rpm /out/
    ls -l /out
    ;;
*)
    echo "unknown step $1" >&2
    exit 1
    ;;
esac

echo "::endgroup::"
