# headscale

A self-hosted Tailscale control server ([Headscale](https://headscale.net)), the second control
server tsm can point a tailnet at (anfs-xa748). SQLite in pcm's volume; no shared postgres or
valkey needed. Image, ports, data and env names: `pcm show headscale`.

Pinned to `v0.29.8` (the latest stable on GitHub, 2026-11-26; 0.30 is alpha only).

## Run

```sh
pcm up headscale
curl -s http://127.0.0.1:8085/health       # {"status":"pass"}
pcm down headscale
```

## Settings

Set in `~/.config/pcm/containers/headscale/local.env`:

| Variable | Default | Sets |
|---|---|---|
| `HEADSCALE_SERVER_URL` | `http://127.0.0.1:8085` | `server_url`, what clients log in to |
| `HEADSCALE_LISTEN`, `HEADSCALE_PORT` | `127.0.0.1`, `8085` | host address and port published |
| `HEADSCALE_BASE_DOMAIN` | `tailnet.example` | MagicDNS base domain |
| `HEADSCALE_DERP_ENABLED` | `false` | the embedded DERP relay (https `server_url`, UDP `HEADSCALE_STUN_PORT`) |

`config.yaml` holds the fixed rest (prefixes, SQLite, DERP map, DNS). The four settings above
reach headscale as `HEADSCALE_*` environment variables, which it reads over the file: the image
has no shell to render a template with.

## Use it

```sh
pcm exec headscale -- headscale users create alice
pcm exec headscale -- headscale users list
pcm exec headscale -- headscale preauthkeys create --user 1 --expiration 24h
```

(The `--` keeps pcm from taking `--user` as its own. `--user` takes the id `users list` shows. Add `--reusable` for a key several machines share.)
Join a client, on that machine:

```sh
tailscale up --login-server http://127.0.0.1:8085 --authkey <the key>
```

then `pcm exec headscale -- headscale nodes list`. Treat the key as a secret.

## On a cloud host

The same definition: set `HEADSCALE_SERVER_URL` to the public https URL, put TLS in front (the
proxy, or a cert from your domain), set `HEADSCALE_LISTEN=0.0.0.0`, and optionally turn
`HEADSCALE_DERP_ENABLED` on. Users, keys and nodes stay as they are; clients re-run
`tailscale up --login-server <new url>`.

## Things to know

- Data is `~/.local/share/pcm/volumes/headscale/data` (database, noise key, DERP key): keep it,
  the noise key is the server's identity.
- Plain http is fine on loopback; a client on another machine needs a URL it can reach.
