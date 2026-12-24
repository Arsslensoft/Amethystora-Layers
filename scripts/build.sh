#!/usr/bin/bash
# build.sh PLAN WHAT...: builds layers from a plan (plan.sh), as root, into this machine's own images. WHAT is `assets`
# or a flavor (main, nvidia-open, nvidia-lts), whose kernel, packages and packages-dx layers are built one on the other.
# Each layer built is a line of ${LAYERS_BUILT}, "NAME TAG", for publish.sh.
#
# The kernel module signing key is the file AKMODS_PRIVKEY_FILE names, so that it is never on a command line. Without
# it (a pull request, a local build) evdi and the clock program are signed with a throwaway key made here, so that the
# signing is still tested, and no machine trusts the result: publish.yml refuses to publish without the release key.
set -euo pipefail
cd "$(dirname "$0")/.."

plan="$(cat "${1:?a plan}")"
shift
(($#)) || { echo "build: what? assets, main, nvidia-open or nvidia-lts" >&2; exit 1; }
PODMAN="${PODMAN:-podman}"
LAYERS_BUILT="${LAYERS_BUILT:-/tmp/amethystora-layers-built}"
field() { jq -er "$1" <<<"${plan}"; }
fedora="$(field .fedora)"
kernel="$(field .kernel)"
stream="$(field .stream)"
version="$(field .version)"
revision="$(field .revision)"
base="$(field .base.digest)"

# build NAME TAG CONTAINERFILE [podman build options...]: with no layer cache, which would hand back yesterday's packages
build() {
    local name="$1" tag="$2" file="$3" start="${SECONDS}"
    shift 3
    echo "::group::${name}:${tag}"
    "${PODMAN}" build --layers=false --file "layers/${file}.Containerfile" --tag "localhost/${name}:${tag}" \
        --build-arg "BASE_IMAGE=ghcr.io/ublue-os/silverblue-main" --build-arg "BASE_IMAGE_SHA=${base}" \
        --build-arg "FEDORA_MAJOR_VERSION=${fedora}" --build-arg "UBLUE_IMAGE_TAG=${stream}" \
        --label "org.opencontainers.image.title=${name}" \
        --label "org.opencontainers.image.description=A build layer of Amethystora, not an image to run" \
        --label "org.opencontainers.image.source=https://github.com/Arsslensoft/Amethystora-Layers" \
        --label "org.opencontainers.image.url=https://github.com/Arsslensoft/Amethystora-Layers" \
        --label "org.opencontainers.image.revision=${revision}" \
        --label "org.opencontainers.image.version=${version}" \
        --label "org.opencontainers.image.licenses=Apache-2.0" \
        --label "org.amethystora.layer=${name}:${tag}" \
        "$@" .
    echo "::endgroup::"
    echo "::notice::${name}:${tag} built in $((SECONDS - start)) s"
}

module_keys="$(mktemp -d)"
trap 'rm -rf "${module_keys}"' EXIT
module_key() {
    if [[ -s "${AKMODS_PRIVKEY_FILE:-}" ]]; then
        KEY=(--secret "id=AKMODS_PRIVKEY,src=${AKMODS_PRIVKEY_FILE}")
        return
    fi
    echo "No kernel module signing key: evdi is signed with a throwaway key and will not load with Secure Boot"
    openssl req -new -x509 -newkey rsa:2048 -nodes -sha256 -days 1 -subj "/CN=Amethystora throwaway module key/" \
        -keyout "${module_keys}/key" -outform DER -out "${module_keys}/cert.der" 2>/dev/null
    KEY=(--secret "id=AKMODS_PRIVKEY,src=${module_keys}/key" --secret "id=AKMODS_CERT,src=${module_keys}/cert.der")
}

flavor() {
    local flavor="$1" tag="$1-${version}" image=amethystora nvidia=""
    if [[ "${flavor}" != main ]]; then
        # What 03-install-kernel-akmods.sh and 00-dx.sh read the flavor from
        image="amethystora-${flavor}"
        nvidia="$(field ".akmods[\"akmods-${flavor}\"]")"
    fi
    module_key
    build amethystora-layer-kernel "${tag}" kernel "${KEY[@]}" --build-arg "KERNEL=${kernel}" \
        --build-arg "IMAGE_NAME=${image}" --build-arg "BASE_IMAGE_NAME=silverblue" \
        --build-arg "AKMODS_DIGEST=$(field .akmods.akmods)" --build-arg "AKMODS_NVIDIA_DIGEST=${nvidia}"
    build amethystora-layer-packages "${tag}" packages --build-arg "IMAGE_NAME=${image}" \
        --build-arg "KERNEL_IMAGE=localhost/amethystora-layer-kernel:${tag}" --build-arg "LAYERS_REVISION=${revision}" \
        --label "ostree.linux=${kernel}"
    build amethystora-layer-packages-dx "${tag}" packages-dx --build-arg "IMAGE_NAME=${image}" \
        --build-arg "PACKAGES_IMAGE=localhost/amethystora-layer-packages:${tag}" --label "ostree.linux=${kernel}"
    scripts/check-layers.sh "${tag}" "${kernel}"
    # The kernel layer is only what the other two are made on: it is not published
    printf '%s\n' "amethystora-layer-packages ${tag}" "amethystora-layer-packages-dx ${tag}" >>"${LAYERS_BUILT}"
}

for what in "$@"; do
    case "${what}" in
    assets)
        build amethystora-layer-assets "${version}" assets
        echo "amethystora-layer-assets ${version}" >>"${LAYERS_BUILT}"
        ;;
    main | nvidia-open | nvidia-lts)
        flavor "${what}"
        ;;
    *)
        echo "build: ${what} is none of assets, main, nvidia-open and nvidia-lts" >&2
        exit 1
        ;;
    esac
done
