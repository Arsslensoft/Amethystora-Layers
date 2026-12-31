#!/usr/bin/bash
# publish.sh OUT: pushes every layer build.sh listed (${LAYERS_BUILT}) to GHCR. OUT gets a file for each, NAME@TAG with
# the digest in it, from which publish-set.sh signs them and makes the set.
#
# It signs nothing, and its job holds no signing key: that machine has just run third-party packages' scripts and
# actions, and what runs there could read a key it holds. Until publish-set.sh, on a machine of its own, has signed a
# layer, no set names it and nothing pulls it.
#
# Reads GITHUB_TOKEN (packages write) from the environment. Each layer is pushed once: none is rechunked, which is what
# makes a first push change the digest (containers/podman#27796).
set -euo pipefail
cd "$(dirname "$0")/.."

out="${1:?a folder for the digests}"
LAYERS_BUILT="${LAYERS_BUILT:-/tmp/amethystora-layers-built}"
REGISTRY=ghcr.io/arsslensoft
mkdir -p "${out}"
[[ -s "${LAYERS_BUILT}" ]] || { echo "publish: nothing was built" >&2; exit 1; }

# The images are root's, and so is the login that pushes them
auth="$(mktemp -d)"
trap 'sudo rm -rf "${auth}"' EXIT
printenv GITHUB_TOKEN | sudo podman login --authfile "${auth}/config.json" ghcr.io -u "${GITHUB_ACTOR}" --password-stdin
# The list on descriptor 3, out of the way of what the commands read
while read -r -u 3 name tag; do
    dest="${REGISTRY}/${name}:${tag}"
    for attempt in 1 2 3; do
        sudo podman push --authfile "${auth}/config.json" --digestfile "${auth}/digest" "localhost/${name}:${tag}" "${dest}" && break
        [[ ${attempt} == 3 ]] && exit 1
        sleep 15
    done
    digest="$(sudo cat "${auth}/digest")"
    [[ "${digest}" =~ ^sha256:[0-9a-f]{64}$ ]]
    echo "${digest}" >"${out}/${name}@${tag}"
    echo "::notice::pushed ${dest} (${digest})"
done 3<"${LAYERS_BUILT}"
