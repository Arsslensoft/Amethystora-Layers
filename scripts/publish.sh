#!/usr/bin/bash
# publish.sh OUT: pushes every layer build.sh listed (${LAYERS_BUILT}) to GHCR, signs each by digest with this
# repository's cosign key and checks the signature against cosign.pub. The signature carries the annotation
# org.amethystora.layer=NAME:TAG, which binds a signed digest to the layer it was made for. OUT gets a file for each,
# NAME@TAG with the digest in it, which publish-set.sh puts together.
#
# Reads GITHUB_TOKEN (packages write) and COSIGN_PRIVATE_KEY from the environment. Each layer is pushed once: none is
# rechunked, which is what makes a first push change the digest (containers/podman#27796).
set -euo pipefail
cd "$(dirname "$0")/.."

out="${1:?a folder for the digests}"
LAYERS_BUILT="${LAYERS_BUILT:-/tmp/amethystora-layers-built}"
REGISTRY=ghcr.io/arsslensoft
mkdir -p "${out}"
[[ -n "${COSIGN_PRIVATE_KEY:-}" ]] || { echo "::error::SIGNING_SECRET secret missing: no layer is published unsigned" >&2; exit 1; }
[[ -s "${LAYERS_BUILT}" ]] || { echo "publish: nothing was built" >&2; exit 1; }

# The images are root's, and so is the login that pushes them; cosign's is the runner's own
auth="$(mktemp -d)"
trap 'sudo rm -rf "${auth}"' EXIT
printenv GITHUB_TOKEN | sudo podman login --authfile "${auth}/config.json" ghcr.io -u "${GITHUB_ACTOR}" --password-stdin
printenv GITHUB_TOKEN | cosign login ghcr.io -u "${GITHUB_ACTOR}" --password-stdin
# The list on descriptor 3, out of the way of what the commands read. The key has no password, which is said to cosign:
# it would ask for one, or read it from standard input
while read -r -u 3 name tag; do
    dest="${REGISTRY}/${name}:${tag}"
    for attempt in 1 2 3; do
        sudo podman push --authfile "${auth}/config.json" --digestfile "${auth}/digest" "localhost/${name}:${tag}" "${dest}" && break
        [[ ${attempt} == 3 ]] && exit 1
        sleep 15
    done
    digest="$(sudo cat "${auth}/digest")"
    [[ "${digest}" =~ ^sha256:[0-9a-f]{64}$ ]]
    COSIGN_PASSWORD="" cosign sign -y --key env://COSIGN_PRIVATE_KEY -a "org.amethystora.layer=${name}:${tag}" "${REGISTRY}/${name}@${digest}"
    cosign verify --key cosign.pub -a "org.amethystora.layer=${name}:${tag}" "${dest}" >/dev/null
    echo "${digest}" >"${out}/${name}@${tag}"
    echo "::notice::pushed and signed ${dest} (${digest})"
done 3<"${LAYERS_BUILT}"
