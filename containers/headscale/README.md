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

## On a cloud host (EC2 or another)

The same container: set `HEADSCALE_SERVER_URL` to the public https URL, `HEADSCALE_LISTEN=0.0.0.0`,
and TLS in front. Users, keys and nodes stay; clients re-run `tailscale up --login-server <new url>`.
What the host's network must give it:

- **A stable DNS name**, more than a static IP: clients keep the login server's URL, and TLS needs a
  name. Still give the host a fixed public address (an Elastic IP on EC2): the embedded DERP
  announces its public IP, and the DNS record should never move.
- **TLS on 443.** Headscale's own Let's Encrypt (then port 80 open for the HTTP-01 check), or a
  reverse proxy. A proxy must pass HTTP upgrades (WebSocket): the clients' control protocol
  (ts2021) runs over an upgraded connection.
- **DERP**, if `HEADSCALE_DERP_ENABLED`: over https on 443, plus **3478/udp** for STUN, so the host
  needs a public IP the UDP reaches (an ALB carries no UDP: put the address on the host, or use an
  NLB). Off, clients use the DERP map in `config.yaml` (Tailscale's public relays).
- **Firewall / security group:** in 443/tcp, 80/tcp (only for Let's Encrypt), 3478/udp (only with
  DERP). Keep metrics (9090) and gRPC (50443) closed.
- **Small is enough:** traffic between nodes is direct; the server coordinates and relays only
  when a direct path fails.
- **A way in that is not the tailnet:** SSH or SSM. Managing the host only over the tailnet it
  serves locks you out when it is down.
- **MagicDNS:** `HEADSCALE_BASE_DOMAIN` must not contain the server's own domain
  (`hs.anfs.io` with `ts.anfs.io` works; `anfs.io` with `hs.anfs.io` does not).
- **When it is down,** existing connections keep working; new logins, new nodes and policy changes
  wait for it.

## Things to know

- Data is `~/.local/share/pcm/volumes/headscale/data` (database, noise key, DERP key): back up all
  three. The noise key is the server's identity: losing it makes every client log in again.
- Plain http is fine on loopback; a client on another machine needs a URL it can reach.
