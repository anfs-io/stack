# Dockge

Web UI for creating, editing and running compose stacks. Image, ports, data and
env names: `pcm show dockge`.

## Run

```sh
pcm up dockge
pcm down dockge
```

Web UI: <http://localhost:5001> — create the admin account on first visit.

Requires the podman API socket. On Linux the podman package enables it
(`systemctl --user enable --now podman.socket`); on macOS the podman machine VM
runs it. `pcm validate installed dockge` reports it if it's missing.

## Stacks

Dockge keeps its stacks in `$PCM_VOLUMES_HOME/dockge/stacks/<stack>/compose.yaml`.
To bring an existing compose project under Dockge, move it there and use
**Scan Stacks Folder** in the UI.

These stacks are not pcm services: `pcm validate container` doesn't check them and they
don't get `x-pcm` dependencies, binding or the shared network. pcm services
started with `pcm up` still show up in Dockge as running containers — manage
those with pcm.

### Why the stacks path is mounted at the same path

Dockge runs `docker compose` inside its container, talking to podman through the
socket. Compose turns relative paths in a stack (e.g. `./data`) into absolute
paths based on where it sees the stack, and podman resolves those on the host.
If the stacks directory were mounted at a different path inside the container,
stack data would be written to the wrong place on the host. compose.yml mounts
`${PCM_VOLUMES_HOME}/dockge/stacks` at that same path and sets
`DOCKGE_STACKS_DIR` to match.

## Security

Dockge can start any container and mount anything your user can access through
the podman socket. With rootless podman that is limited to your user, not root.
The UI binds to 127.0.0.1 by default; set `DOCKGE_BIND` in `~/.config/pcm/containers/dockge/local.env` to expose it.

## Configuration

Defaults live in [`.env.schema`](./.env.schema). To override them, put the lines in `~/.config/pcm/containers/dockge/local.env`; no `.env` is shipped.
