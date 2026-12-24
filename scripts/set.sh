#!/usr/bin/bash
# set.sh PLAN DIGESTS: the set, as JSON on standard output: the plan the layers were built from, and the digest of
# each layer, from the files publish.sh wrote in DIGESTS. A layer that is missing or whose digest is no digest stops it,
# so that a set is always whole.
set -euo pipefail

plan="$(cat "${1:?a plan}")"
digests="${2:?the folder of digests}"
version="$(jq -er .version <<<"${plan}")"
digest() {
    local value
    value="$(cat "${digests}/$1@$2")"
    [[ "${value}" =~ ^sha256:[0-9a-f]{64}$ ]] || { echo "set: $1:$2 has no digest" >&2; return 1; }
    echo "${value}"
}
layers='{}'
for flavor in main nvidia-open nvidia-lts; do
    for layer in packages packages-dx; do
        value="$(digest "amethystora-layer-${layer}" "${flavor}-${version}")"
        layers="$(jq -c --arg l "${layer}" --arg f "${flavor}" --arg d "${value}" '.[$l][$f] = $d' <<<"${layers}")"
    done
done
value="$(digest amethystora-layer-assets "${version}")"
layers="$(jq -c --arg d "${value}" '.assets = $d' <<<"${layers}")"
jq -cS --argjson layers "${layers}" 'del(.akmods) + {layers: $layers}' <<<"${plan}"
