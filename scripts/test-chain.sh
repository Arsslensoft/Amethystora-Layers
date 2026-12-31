#!/usr/bin/bash
# shellcheck disable=SC2016 # the ${...} in the patterns below is the text of the scripts it reads, not ours
# The publishing chain's static invariants, from the checkout, for the Checks workflow's Lint job: the module signing
# key reaches only the signing step, a layer's signature names the layer, a run that publishes nothing holds a read-only
# token, and what is pinned is data. Moved here with the layers from Amethystora's test-ci-chain.sh.
set -euo pipefail
cd "$(dirname "$0")/.."

fail() {
    echo "test-chain: $*" >&2
    exit 1
}

kernel=layers/kernel.Containerfile
# The key is mounted in one RUN, which has no network, runs only the signing step, and is in a stage of Fedora's own
# image pinned by digest that takes nothing from the kernel stage but evdi's module as a file: nothing of the third-party
# filesystem may execute while the key is mounted
[[ "$(grep -c 'AKMODS_PRIVKEY' "${kernel}")" == 1 ]] || fail "${kernel} must mention AKMODS_PRIVKEY exactly once"
run="$(awk '/^RUN /{blk=""; inrun=1} inrun{blk=blk $0 "\n"; if ($0 !~ /\\$/) {inrun=0; if (blk ~ /AKMODS_PRIVKEY/) printf "%s", blk}}' "${kernel}")"
grep -q -- '--network=none' <<<"${run}" || fail "the RUN that mounts AKMODS_PRIVKEY must have --network=none"
grep -q '03-sign-evdi.sh sign ' <<<"${run}" || fail "the RUN that mounts AKMODS_PRIVKEY must run only the signing step of 03-sign-evdi.sh"
! grep -q 'from=kernel' <<<"${run}" || fail "the RUN that mounts AKMODS_PRIVKEY must not mount the kernel stage"
stage="$(awk '/^FROM /{from=$0} /AKMODS_PRIVKEY/{print from}' "${kernel}")"
grep -qE '^FROM registry\.fedoraproject\.org/fedora:[0-9]+@sha256:[0-9a-f]{64} AS signer$' <<<"${stage}" ||
    fail "the stage that mounts AKMODS_PRIVKEY must be Fedora's own image pinned by digest, as the sealed signer is"
[[ "$(grep -c -- '--from=kernel' "${kernel}")" == 1 ]] || fail "the signer stage may take one thing from the kernel stage"
grep -q 'COPY --from=kernel .*/evdi.ko.xz ' "${kernel}" || fail "the one thing the signer stage takes from the kernel stage is evdi's module"
! grep -nE 'AKMODS_PRIVKEY|private_key|/run/secrets' build_files/base/03-install-kernel-akmods.sh ||
    fail "03-install-kernel-akmods.sh runs third-party code with the network on and must not see the key"
# The clock program is built from a commit and a release checked by sum, in a stage of Fedora's own image without the key, and
# compiled with no network
stage="$(grep -E ' AS clock-sync$' "${kernel}")"
grep -qE '^FROM registry\.fedoraproject\.org/fedora:[0-9]+@sha256:[0-9a-f]{64} AS clock-sync$' <<<"${stage}" ||
    fail "the stage that builds the clock program must be Fedora's own image pinned by digest"
grep -qF 'COPY --from=clock-sync /out/usr/lib/amethystora/clock-sync/tscsync.efi /in/tscsync.efi' "${kernel}" ||
    fail "the signer stage may take only the clock program from the stage that builds it"
grep -q -- '--network=none' <<<"$(grep -B2 -F '03-build-clock-sync.sh build' "${kernel}")" ||
    fail "the clock program must be compiled with no network"
[[ "$(grep -c 'sha256sum -c -' build_files/base/03-build-clock-sync.sh)" == 2 ]] ||
    fail "03-build-clock-sync.sh must check the sum of both things it downloads"
unpack="$(awk '/^unpack\)/{u=1; next} /^sign\)/{u=0} u' build_files/base/03-sign-evdi.sh)"
grep -qF 'TscSyncResult' <<<"${unpack}" || fail "the unpack step of 03-sign-evdi.sh must check that it is the clock program"
grep -q '03-sign-evdi.sh' "${kernel}" || fail "${kernel} does not copy 03-sign-evdi.sh"
# What the key signs is evdi's module for the image's kernel, which the unpack step (no key) checks before the signing step
unpack="$(awk '/^unpack\)/{u=1; next} /^sign\)/{u=0} u' build_files/base/03-sign-evdi.sh)"
grep -qF 'modinfo -F name' <<<"${unpack}" || fail "the unpack step of 03-sign-evdi.sh must check the module's name"
grep -qF 'modinfo -F vermagic' <<<"${unpack}" || fail "the unpack step of 03-sign-evdi.sh must check the module's version magic"

# No other layer sees the key
! grep -ln 'AKMODS_PRIVKEY' layers/packages* layers/assets.Containerfile || fail "only the kernel layer's signer may mount the key"

# A layer's signature carries its name and tag, and is verified with them
publish=scripts/publish-set.sh
for named in 'org.amethystora.layer=${name}:${tag}' 'org.amethystora.layer=${NAME}:${follow}'; do
    grep -qF 'cosign sign -y --key env://COSIGN_PRIVATE_KEY -a "'"${named}"'"' "${publish}" || fail "${publish} does not sign for ${named}"
    grep -qF 'cosign verify --key cosign.pub -a "'"${named}"'"' "${publish}" || fail "${publish} does not verify ${named}"
done
# The signing key is only where nothing was built: the job that builds the layers runs third-party packages' scripts and
# actions, which could read whatever its machine holds
! grep -nE 'cosign|COSIGN|SIGNING' scripts/publish.sh scripts/build.sh | grep -vE '^[^:]+:[0-9]+: *#' || fail "what runs beside the layers' build may not sign"
job() { awk -v job="  $1:" '$0 == job {on = 1; next} on && /^  [a-z]/ {exit} on' .github/workflows/build-layers.yml | grep -vE '^ *#'; }
! job layers | grep -nE 'SIGNING_SECRET|COSIGN' || fail "build-layers.yml: the layers' job may not hold the signing key"
grep -q 'secrets.SIGNING_SECRET' <<<"$(job set)" || fail "build-layers.yml: the set's job must sign"
! job set | grep -nE 'scripts/build\.sh|AKMODS' || fail "build-layers.yml: the job with the signing key may build no layer"
[[ "$(grep -c 'secrets\.SIGNING_SECRET' .github/workflows/build-layers.yml)" == 1 ]] || fail "build-layers.yml: one step alone reads the signing key"
# cosign asks a terminal for the key's password unless it is told there is none, and takes /dev/null for a terminal
! grep -HnE '(^|[^"] )cosign sign(-blob)? ' scripts/publish-set.sh | grep -vE '^[^:]+:[0-9]+: *#' || fail "every cosign sign says COSIGN_PASSWORD, or the publish stops there"
# The tag people follow moves after the set is signed and verified, never before
signed="$(grep -n '^cosign verify ' scripts/publish-set.sh | cut -d: -f1)"
moved="$(grep -n '^skopeo copy ' scripts/publish-set.sh | cut -d: -f1)"
[[ "${signed}" =~ ^[0-9]+$ && "${moved}" =~ ^[0-9]+$ && "${signed}" -lt "${moved}" ]] ||
    fail "publish-set.sh must verify the set before it moves the tag"

# A run that publishes nothing: no write token anywhere in what it can reach, and no secret. The reusable workflow asks
# for none (a called workflow may only lower its caller's), and only publish.yml grants it, from main
build=.github/workflows/build-layers.yml
! grep -nE '^\s*[a-z-]+: write' "${build}" .github/workflows/layers.yml || fail "only publish.yml may grant a write permission"
! grep -n 'secrets' .github/workflows/layers.yml || fail "layers.yml may pass no secret on"
! grep -rn 'secrets: inherit' .github/workflows || fail "a workflow passes on the secrets it names, not every one"
# The jobs that publish take their caller's token, which a permissions line of the workflow's or of their own would take
# away; every other job names a token that only reads
! grep -n '^permissions:' "${build}" || fail "${build}: its publishing jobs need their caller's permissions"
token() { awk -v job="  $1:" '$0 == job {on = 1; next} on && /^  [a-z]/ {exit} on && /^    permissions:/ {print; getline; print}' "${build}"; }
for name in layers set; do
    [[ -z "$(token "${name}")" ]] || fail "${build}: ${name} publishes with its caller's permissions, and names none"
done
for name in plan; do
    [[ "$(token "${name}")" == $'    permissions:\n      contents: read' ]] || fail "${build}: ${name} may only read"
done
[[ "$(sed -n '/^jobs:/,$p' "${build}" | grep -cE '^  [a-z-]+:$')" == 3 ]] || fail "${build}: say here whether a new job publishes"
grep -qx '      packages: write' .github/workflows/publish.yml || fail "publish.yml must grant the permission to publish"
grep -q "^    if: github.ref == 'refs/heads/main'$" .github/workflows/publish.yml || fail "publish.yml must run on main alone"
[[ "$(grep -c "inputs.publish && github.ref == 'refs/heads/main'" "${build}")" == 4 ]] ||
    fail "${build}: the environment, PUBLISH, the module key and the set must each ask for publish and main"
# The build step, which runs third-party packages' scripts, holds no token
step="$(awk '/^      - name: Build$/{p=1; next} /^      - /{p=0} p' "${build}")"
grep -q 'scripts/build.sh' <<<"${step}" || fail "${build} has no step named Build"
! grep -nE 'GITHUB_TOKEN|SIGNING_SECRET' <<<"${step}" || fail "${build}: the build step may hold neither the token nor the signing key"

# versions.yml is data and nothing else
! grep -nvE '^(#.*)?$|^fedora: "[0-9]{2}"$|^kernel: "([0-9]+\.[0-9]+\.[0-9]+-[0-9]+\.fc[0-9]{2}\.x86_64)?"$' versions.yml ||
    fail "versions.yml may hold only the Fedora release and the kernel"
# The files a layer is made from are the same list where a pull request looks and where main publishes
for path in build_files keys layers scripts system_files; do
    grep -q "\"${path}/\*\*\"" .github/workflows/publish.yml || fail "publish.yml does not publish a change to ${path}/"
    grep -qE "grep -E '\^\(.*\b${path}\b.*\)/" .github/workflows/layers.yml || fail "layers.yml does not build a change to ${path}/"
done

# A set is whole or it is not made
work="$(mktemp -d)"
trap 'rm -rf "${work}"' EXIT
digest="sha256:$(printf 'a%.0s' {1..64})"
echo '{"schema":1,"stream":"stable","version":"45-20261224-1","revision":"r","created":2,"fedora":"45","kernel":"k","base":{"digest":"d","created":1},"akmods":{}}' >"${work}/plan"
mkdir "${work}/digests"
for flavor in main nvidia-open nvidia-lts; do
    for layer in packages packages-dx; do
        echo "${digest}" >"${work}/digests/amethystora-layer-${layer}@${flavor}-45-20261224-1"
    done
done
! scripts/set.sh "${work}/plan" "${work}/digests" >/dev/null 2>&1 || fail "a set without its assets was made"
echo "not a digest" >"${work}/digests/amethystora-layer-assets@45-20261224-1"
! scripts/set.sh "${work}/plan" "${work}/digests" >/dev/null 2>&1 || fail "a set with a digest that is none was made"
echo "${digest}" >"${work}/digests/amethystora-layer-assets@45-20261224-1"
scripts/set.sh "${work}/plan" "${work}/digests" |
    jq -e --arg d "${digest}" '.layers == {assets: $d, packages: {main: $d, "nvidia-open": $d, "nvidia-lts": $d},
        "packages-dx": {main: $d, "nvidia-open": $d, "nvidia-lts": $d}} and .kernel == "k" and (has("akmods") | not)' >/dev/null ||
    fail "the set does not name every layer"

echo "test-chain: ok"
