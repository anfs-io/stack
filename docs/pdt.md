# pdt — Product Development Toolkit

The `pdt` category of [stack](../README.md), an anfs default source:

- packages (ppm) that declare `categories: [pdt]`: infrastructure and product tooling —
  opentofu, ansible, solana, rust, pcs (the netboot control scripts) and more.
  `ppm list --categories=pdt` shows them all.
- containers (pcm): `dnsmasq` and `netboot`, the PXE services pcs drives, in stack's `containers/`.

pcm, podman, varlock and node, which used to live here, are part of anfs now.

```bash
ppm list --categories=pdt
ppm install @pdt          # every pdt package
ppm install <package>
pcm install dnsmasq
```

Machines and the images they run from (building, testing, running them) are `pmm`, part of anfs:
`machines/` in any source, and the images in `images/` (a kind of its own since core/pmm 0.15.0).
