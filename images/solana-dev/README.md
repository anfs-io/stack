# solana-dev

`debian-13` with **stack/solana**: Agave (the `solana` CLI), `cargo-build-sbf` and Anchor (through
avm's `anchor` proxy), at the versions the package pins (its `package.yml`, `meta.solana`), with
Rust and Node, which it depends on. On linux-arm64 Agave has no release and is built from source:
a build takes about two hours, so the toolchain is built once, here, and a machine on it is up in
seconds.

| File | What it is |
| --- | --- |
| `image.yml` | `from: debian-13` (its user `pmm`, ssh key and guest agent); `build: {cpus: 8, memory: 12288, disk: 80G}`: the Agave build wants them; `machine: {size: large}` |
| `provision/50-solana.anfs` | `sources: pushed`, `packages: [stack/solana]`: the toolkit from core and stack, then the package |
| `test.sh` | debian-13's checks, then each tool's version against the pins, as the user in a login shell; the image's sources are core and stack only |

The image carries **core and stack**, no user source: the organization whose machine runs on it
brings its own (anfs-j9p7: a machine from a source installs that source).

    pmm image validate solana-dev
    pmm image build --test solana-dev       # about two hours on arm64, once per host

## What a machine gets

An organization's source ships the machine (`lgat/machines/solana/machine.yml`):

```yaml
image: solana-dev
disk: 80G
volumes: ["./work:/workspace"]
```

`pmm up lgat/solana` makes `lgat-solana`: `solana`, `cargo-build-sbf` and `anchor` on its user's
login PATH, `anchor build` with no `[toolchain] solana_version` (Agave is Anchor's recommended
Solana for the pinned Anchor). A project that pins another Agave builds it in the machine
(`SOLANA_AGAVE_VERSION=<v> ppm install -r stack/solana`).

## Rebuilding

The build key is the step file, not stack/solana's version: a new pin is
`pmm image build -f solana-dev` (anfs-pib0: the key should follow the packages), and a machine
moves onto it with `pmm reset <machine>`.
