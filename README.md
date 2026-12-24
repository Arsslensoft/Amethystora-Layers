<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset=".github/assets/amethystora-wordmark-dark.png">
    <img alt="Amethystora" src=".github/assets/amethystora-wordmark-light.png" width="360">
  </picture>
</p>

<h3 align="center">Layers: the prebuilt layers Amethystora's images are made on</h3>

<p align="center">
  <a href="https://github.com/Arsslensoft/Amethystora-Layers/actions/workflows/checks.yml"><img alt="Checks" src="https://github.com/Arsslensoft/Amethystora-Layers/actions/workflows/checks.yml/badge.svg?event=merge_group"></a>
  <a href="https://github.com/Arsslensoft/Amethystora-Layers/actions/workflows/publish.yml"><img alt="Publish Layers" src="https://github.com/Arsslensoft/Amethystora-Layers/actions/workflows/publish.yml/badge.svg?branch=main"></a>
  <a href="https://github.com/Arsslensoft/Amethystora-Layers/actions/workflows/codeql.yml"><img alt="CodeQL" src="https://github.com/Arsslensoft/Amethystora-Layers/actions/workflows/codeql.yml/badge.svg?branch=main"></a>
  <a href="https://scorecard.dev/viewer/?uri=github.com/Arsslensoft/Amethystora-Layers"><img alt="OpenSSF Scorecard" src="https://api.scorecard.dev/projects/github.com/Arsslensoft/Amethystora-Layers/badge"></a>
  <br>
  <a href="LICENSE"><img alt="Licence: Apache-2.0" src="https://img.shields.io/badge/licence-Apache--2.0-blue"></a>
  <a href="cosign.pub"><img alt="Signed with cosign" src="https://img.shields.io/badge/layers-signed%20with%20cosign-6f42c1"></a>
  <a href="CONTRIBUTING.md#signing-off-dco"><img alt="DCO: signed off" src="https://img.shields.io/badge/DCO-signed--off-3fb950"></a>
  <a href="https://www.conventionalcommits.org/en/v1.0.0/"><img alt="Conventional Commits" src="https://img.shields.io/badge/Conventional%20Commits-1.0.0-fe5196?logo=conventionalcommits&logoColor=white"></a>
  <a href="https://docs.renovatebot.com"><img alt="Renovate" src="https://img.shields.io/badge/renovate-enabled-1a1f6c?logo=renovatebot&logoColor=white"></a>
</p>

# Amethystora Layers

The system layers of [Amethystora](https://github.com/Arsslensoft/Amethystora): the kernel and its modules, the packages, the
developer packages and the pinned assets (fonts, themes, emoji lists, dictionary). They change far less often than the
desktop does, so they are built, signed and published from here, and Amethystora pins each one by digest instead of
building it again for every commit.

> [!NOTE]
> The move out of the Amethystora repository is under way. Until it is done, Amethystora still builds these itself.

## What is published

| Image on `ghcr.io/arsslensoft` | Made by | One per |
|---|---|---|
| `amethystora-layer-packages` | [`kernel.Containerfile`](layers/kernel.Containerfile), then [`packages.Containerfile`](layers/packages.Containerfile): Universal Blue's Silverblue, the kernel, its modules and the packages | flavor: `main`, `nvidia-open`, `nvidia-lts` |
| `amethystora-layer-packages-dx` | [`packages-dx.Containerfile`](layers/packages-dx.Containerfile), on the packages layer: the developer packages | flavor |
| `amethystora-layer-assets` | [`assets.Containerfile`](layers/assets.Containerfile): fonts, the GTK theme, emoji lists, the dictionary, and the scripts that install them | build |
| `amethystora-layers` | [`publish-set.sh`](scripts/publish-set.sh): **the set**, which names the digest of each layer above, all of one build | build |

None of them is an image to run. Amethystora pins the digest of the set and nothing else:

```bash
skopeo inspect docker://ghcr.io/arsslensoft/amethystora-layers:45 | jq '.Labels["org.amethystora.layers"] | fromjson'
```

## How it is built

[`plan.sh`](scripts/plan.sh) resolves the base image, the kernel and its modules to digests and checks each against
Universal Blue's key; [`build.sh`](scripts/build.sh) builds from that plan. [`versions.yml`](versions.yml) says which Fedora
release, and can hold the kernel back.

- **Pull requests and the merge queue** build every layer with a throwaway module key and publish nothing.
- **`main`** builds, signs and publishes them every day at 15:00 UTC, and whenever a file a layer is made from changes.
  The tag `45` moves to the new set last, once every layer is published and checked.
- **Amethystora** then proposes the new set in a pull request of its own, whose tests decide whether it is taken.

To build a layer on your own machine, as root, with [cosign](https://docs.sigstore.dev), skopeo, jq and podman:

```bash
scripts/plan.sh > /tmp/plan.json
sudo scripts/build.sh /tmp/plan.json main      # or assets, nvidia-open, nvidia-lts
```

## Signatures

What is published from here is signed with this repository's own [cosign](https://docs.sigstore.dev) key, whose public
half is [`cosign.pub`](cosign.pub). It is not the key Amethystora's images are signed with. Each signature names what it was
made for in the annotation `org.amethystora.layer`:

```bash
cosign verify --key cosign.pub -a org.amethystora.layer=amethystora-layers:45 ghcr.io/arsslensoft/amethystora-layers:45
```

## Contributing and security

See [CONTRIBUTING.md](CONTRIBUTING.md). Report a vulnerability privately, as [SECURITY.md](SECURITY.md) says.

## Licence

[Apache-2.0](LICENSE), with the credits in [NOTICE](NOTICE).
