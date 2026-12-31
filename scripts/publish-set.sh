#!/usr/bin/bash
# publish-set.sh PLAN DIGESTS: signs every layer publish.sh pushed, then publishes the set (set.sh) as
# ghcr.io/arsslensoft/amethystora-layers, an image with nothing in it but /layers.json and the same JSON in its
# org.amethystora.layers label, so that whoever pins it reads every layer's digest without pulling anything. The digest
# of the set is the one thing Amethystora pins: it fixes them all, and they are always of one build.
#
# The tag people follow (the Fedora release, or beta-45) moves last, once every layer and the set itself are pushed,
# signed and checked: until then it stays on the last whole set.
#
# The one place that signs, in a job that builds no layer and runs nothing of one. A layer is signed by digest with this
# repository's cosign key, for the name and tag the plan gives it, never for a name a build's file says. The signature
# carries the annotation org.amethystora.layer=NAME:TAG, which binds a signed digest to the layer it was made for.
#
# Reads GITHUB_TOKEN (packages write) and COSIGN_PRIVATE_KEY from the environment.
set -euo pipefail
cd "$(dirname "$0")/.."

plan="${1:?a plan}"
set_json="$(scripts/set.sh "${plan}" "${2:?the folder of digests}")"
stream="$(jq -er .stream <<<"${set_json}")"
version="$(jq -er .version <<<"${set_json}")"
follow="$(jq -er .fedora <<<"${set_json}")"
[[ "${stream}" == stable ]] || follow="${stream}-${follow}"
[[ -n "${COSIGN_PRIVATE_KEY:-}" ]] || { echo "::error::SIGNING_SECRET secret missing: no layer is published unsigned" >&2; exit 1; }
NAME=amethystora-layers
image="ghcr.io/arsslensoft/${NAME}"

work="$(mktemp -d)"
trap 'rm -rf "${work}"' EXIT
export REGISTRY_AUTH_FILE="${work}/auth.json"
printenv GITHUB_TOKEN | podman login ghcr.io -u "${GITHUB_ACTOR}" --password-stdin
printenv GITHUB_TOKEN | cosign login ghcr.io -u "${GITHUB_ACTOR}" --password-stdin

# Each layer the set names, before the set is made. Its tag must hold the digest that was signed. The list on descriptor
# 3, out of the way of what the commands read. The key has no password, which has to be said: cosign takes /dev/null for a
# terminal and would ask for it there
layers="$(jq -r '.version as $v | .layers | to_entries[] | .key as $l |
    if (.value | type) == "string" then "amethystora-layer-\($l) \($v) \(.value)"
    else .value | to_entries[] | "amethystora-layer-\($l) \(.key)-\($v) \(.value)" end' <<<"${set_json}")"
[[ -n "${layers}" ]]
while read -r -u 3 name tag digest; do
    layer="ghcr.io/arsslensoft/${name}"
    [[ "$(skopeo inspect --retry-times 3 --no-tags "docker://${layer}:${tag}" | jq -r .Digest)" == "${digest}" ]] ||
        { echo "publish-set: ${name}:${tag} is not the layer that was pushed" >&2; exit 1; }
    COSIGN_PASSWORD="" cosign sign -y --key env://COSIGN_PRIVATE_KEY -a "org.amethystora.layer=${name}:${tag}" "${layer}@${digest}"
    cosign verify --key cosign.pub -a "org.amethystora.layer=${name}:${tag}" "${layer}@${digest}" >/dev/null
    echo "::notice::signed ${layer}:${tag} (${digest})"
done 3<<<"${layers}"

printf '%s\n' "${set_json}" >"${work}/layers.json"
printf 'FROM scratch\nCOPY layers.json /layers.json\n' >"${work}/Containerfile"
podman build --file "${work}/Containerfile" --tag "localhost/${NAME}:${version}" \
    --label "org.amethystora.layers=${set_json}" \
    --label "org.amethystora.layer=${NAME}:${follow}" \
    --label "org.opencontainers.image.title=${NAME}" \
    --label "org.opencontainers.image.description=The digests of one build of Amethystora's layers, not an image to run" \
    --label "org.opencontainers.image.source=https://github.com/Arsslensoft/Amethystora-Layers" \
    --label "org.opencontainers.image.revision=$(jq -er .revision <<<"${set_json}")" \
    --label "org.opencontainers.image.version=${version}" \
    --label "org.opencontainers.image.licenses=Apache-2.0" "${work}"
podman push --digestfile "${work}/digest" "localhost/${NAME}:${version}" "${image}:${version}"
digest="$(cat "${work}/digest")"
[[ "${digest}" =~ ^sha256:[0-9a-f]{64}$ ]]
# Signed for the tag people follow: that is what they ask cosign for
COSIGN_PASSWORD="" cosign sign -y --key env://COSIGN_PRIVATE_KEY -a "org.amethystora.layer=${NAME}:${follow}" "${image}@${digest}"
cosign verify --key cosign.pub -a "org.amethystora.layer=${NAME}:${follow}" "${image}@${digest}" >/dev/null
# What a reader gets is what was built
[[ "$(skopeo inspect --retry-times 3 --no-tags "docker://${image}@${digest}" | jq -cS '.Labels["org.amethystora.layers"] | fromjson')" == "${set_json}" ]]
skopeo copy --retry-times 3 --preserve-digests "docker://${image}@${digest}" "docker://${image}:${follow}"
[[ "$(skopeo inspect --retry-times 3 --no-tags "docker://${image}:${follow}" | jq -r .Digest)" == "${digest}" ]]
echo "::notice::${image}:${follow} is ${digest}"
{
    echo "## Layers ${version}"
    echo
    echo "\`${image}:${follow}@${digest}\`"
    echo
    echo '```json'
    jq . <<<"${set_json}"
    echo '```'
} >>"${GITHUB_STEP_SUMMARY:-/dev/stdout}"
