# The packages layer, on the kernel layer: the packages (04-packages.sh, 05-override-install.sh),
# the image's build tools, the source packages and debranding's full pass
# (layers/packages.sh). One per flavor, for its base image and under its dx one
ARG KERNEL_IMAGE=""

FROM scratch AS ctx
COPY /layers/packages.sh /layers/packages.sh
COPY /build_files/base/04-packages.sh /build_files/base/04-packages.sh
COPY /build_files/base/05-override-install.sh /build_files/base/05-override-install.sh
COPY /build_files/base/04-build-portal.sh /build_files/base/04-build-portal.sh
COPY /build_files/shared/portal /build_files/shared/portal
COPY /build_files/shared/build-missing-command-index.sh /build_files/shared/build-missing-command-index.sh
COPY /build_files/shared/copr-helpers.sh /build_files/shared/copr-helpers.sh
COPY /build_files/shared/debrand.py /build_files/shared/debrand.py
COPY /build_files/shared/source-manifest.sh /build_files/shared/source-manifest.sh
COPY /build_files/shared/utils/ghcurl /build_files/shared/utils/ghcurl

# GNOME's portal with a patch that tells two screens with one serial number apart: built from Fedora's source package in
# Fedora's own image, pinned by digest, with no key and nothing of the image
FROM registry.fedoraproject.org/fedora:45@sha256:fd31d2f9dfd835cf7398af9cb6cbbbffbd33ffac2d5204042ea14157455b63a2 AS portal
RUN --mount=type=bind,from=ctx,source=/,target=/ctx \
    /usr/bin/bash /ctx/build_files/base/04-build-portal.sh fetch
RUN --network=none \
    --mount=type=bind,from=ctx,source=/,target=/ctx \
    /usr/bin/bash /ctx/build_files/base/04-build-portal.sh build

FROM ${KERNEL_IMAGE}

ARG FEDORA_MAJOR_VERSION="44"
ARG IMAGE_NAME="amethystora"
ARG LAYERS_REVISION=""
ARG UBLUE_IMAGE_TAG="stable"

RUN --mount=type=cache,dst=/var/cache/libdnf5 \
    --mount=type=cache,dst=/var/cache/rpm-ostree \
    --mount=type=bind,from=ctx,source=/,target=/ctx \
    --mount=type=bind,from=portal,source=/out,target=/portal \
    /ctx/layers/packages.sh
