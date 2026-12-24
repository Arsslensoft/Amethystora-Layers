#!/usr/bin/bash
# plan.sh [STREAM]: what one build of the layers is made from, as JSON on standard output. Every tag is resolved to a
# digest here, once, and checked against Universal Blue's key, so that all the jobs of a run build on the very same
# base image, kernel and modules, and no tag can move between the check and the build.
#
# STREAM is stable (which Amethystora's stable and latest images are both made on: the two never differed) or beta,
# which takes Fedora's updates-testing too.
set -euo pipefail
cd "$(dirname "$0")/.."

stream="${1:-stable}"
[[ "${stream}" == stable || "${stream}" == beta ]] || { echo "plan: the stream is stable or beta, not ${stream}" >&2; exit 1; }

value() { sed -nE "s/^$1: \"([^\"]*)\"\$/\1/p" versions.yml; }
fedora="$(value fedora)"
kernel="$(value kernel)"
[[ "${fedora}" =~ ^[0-9]{2}$ ]] || { echo "plan: versions.yml names no Fedora release" >&2; exit 1; }
[[ -z "${kernel}" || "${kernel}" =~ ^[0-9]+\.[0-9]+\.[0-9]+-[0-9]+\.fc${fedora}\.x86_64$ ]] ||
    { echo "plan: versions.yml: ${kernel} is not a kernel of Fedora ${fedora}" >&2; exit 1; }

inspect() { skopeo inspect --retry-times 3 --no-tags "docker://ghcr.io/ublue-os/$1"; }
digest_of() {
    local digest
    digest="$(jq -r .Digest)"
    [[ "${digest}" =~ ^sha256:[0-9a-f]{64}$ ]] || { echo "plan: the registry gave no digest" >&2; return 1; }
    echo "${digest}"
}

base="$(inspect "silverblue-main:${fedora}")"
base_digest="$(digest_of <<<"${base}")"
scripts/verify.sh "silverblue-main@${base_digest}"
base_created="$(date -d "$(jq -r .Created <<<"${base}")" +%s)"

if [[ -z "${kernel}" ]]; then
    kernel="$(inspect "akmods:main-${fedora}" | jq -r '.Labels["ostree.linux"]')"
    [[ "${kernel}" =~ ^[0-9]+\.[0-9]+\.[0-9]+-[0-9]+\.fc${fedora}\.x86_64$ ]] ||
        { echo "plan: Universal Blue's modules name no kernel of Fedora ${fedora}: ${kernel}" >&2; exit 1; }
fi
akmods='{}'
for name in akmods akmods-nvidia-open akmods-nvidia-lts; do
    digest="$(inspect "${name}:main-${fedora}-${kernel}" | digest_of)"
    scripts/verify.sh "${name}@${digest}"
    akmods="$(jq -c --arg name "${name}" --arg digest "${digest}" '.[$name] = $digest' <<<"${akmods}")"
done

created="$(date -u +%s)"
revision="$(git rev-parse HEAD 2>/dev/null || echo unknown)"
# One tag per run: 45-20261224-<run>, or 45-20261224-local
version="${fedora}-$(date -u -d "@${created}" +%Y%m%d)-${GITHUB_RUN_ID:-local}${GITHUB_RUN_ATTEMPT:+.${GITHUB_RUN_ATTEMPT}}"
[[ "${stream}" == stable ]] || version="${stream}-${version}"
jq -cn --arg stream "${stream}" --arg fedora "${fedora}" --arg kernel "${kernel}" --arg version "${version}" \
    --arg revision "${revision}" --argjson created "${created}" --arg base "${base_digest}" \
    --argjson base_created "${base_created}" --argjson akmods "${akmods}" \
    '{schema: 1, stream: $stream, version: $version, revision: $revision, created: $created, fedora: $fedora,
      kernel: $kernel, base: {digest: $base, created: $base_created}, akmods: $akmods}'
