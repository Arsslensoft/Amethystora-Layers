#!/usr/bin/bash
# check-layers.sh TAG KERNEL: what Amethystora's build counts on in a flavor's two layers, looked at in the layers
# themselves. Amethystora's own tests, which run on every pull request that pins new layers, check the rest.
set -euo pipefail

TAG="${1:?tag}" KERNEL="${2:?kernel release}"
PODMAN="${PODMAN:-podman}"
SHARED="$(cd "$(dirname "$0")/../build_files/shared" && pwd)"
for layer in packages packages-dx; do
    "${PODMAN}" run --rm --network=none --entrypoint /usr/bin/bash "localhost/amethystora-layer-${layer}:${TAG}" -c '
        set -euo pipefail
        fail() { echo "::error::$1: $2" >&2; exit 1; }
        # One kernel, the one planned, with its modules and evdi signed
        [[ "$(rpm -q --queryformat "%{VERSION}-%{RELEASE}.%{ARCH}\n" kernel-core)" == "$2" ]] || fail "$1" "the kernel is not $2"
        [[ "$(ls /usr/lib/modules)" == "$2" ]] || fail "$1" "/usr/lib/modules holds more than $2"
        evdi="/usr/lib/modules/$2/extra/evdi/evdi.ko.xz"
        [[ "$(modinfo -F vermagic "${evdi}")" == "$2 "* ]] || fail "$1" "evdi is not built for $2"
        [[ -n "$(modinfo -F sig_key "${evdi}")" ]] || fail "$1" "evdi is not signed"
        # What the image'"'"'s build reads, and takes out again
        [[ -s /usr/lib/amethystora-build/tools.list ]] || fail "$1" "no list of the build tools"
        [[ "$(cat /usr/lib/amethystora-build/debranded)" =~ ^[0-9a-f]{64}$ ]] || fail "$1" "no debranding stamp"
        [[ -s /usr/lib/amethystora-build/revision ]] || fail "$1" "no revision"
        # The sources that travel in the image, xpadneo'"'"'s made again here among them. No kernel sources beside them, but
        # in the developer layer: bcc recommends kernel-devel, which its tools compile against
        case "$1:$(ls /usr/src | xargs)" in
        "$1:amethystora" | "packages-dx:amethystora kernels") ;;
        *) fail "$1" "/usr/src holds something else than the source packages: $(ls /usr/src | xargs)" ;;
        esac
        for srpm in xpadneo-kmod xpadneo-kmod-common; do
            compgen -G "/usr/src/amethystora/${srpm}-[0-9]*.src.rpm" >/dev/null || fail "$1" "no source package of ${srpm}"
        done
        # The accounts whose numbers may never move (kernel.Containerfile)
        [[ "$(id -u amethystora-vault):$(id -u amethystora-vault-net)" == 956:957 ]] || fail "$1" "the Vault'"'"'s users have other numbers"
        [[ -z "$(ls -A /run/secrets 2>/dev/null)" ]] || fail "$1" "a secret is in the layer"
        [[ "$1" != packages-dx ]] || rpm -q codium >/dev/null || fail "$1" "VSCodium is not installed"
    ' check "${layer}" "${KERNEL}"
    echo "check-layers: ${layer}:${TAG} ok"
done
# pin_repo_key refuses a repository file that checks no signatures, names a second key or defines a repository of no key
"${PODMAN}" run --rm --network=none --security-opt label=disable --volume "${SHARED}:/shared:ro" --entrypoint /usr/bin/bash \
    "localhost/amethystora-layer-packages:${TAG}" /shared/test-repo-pin.sh
