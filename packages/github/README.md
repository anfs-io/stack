# github

vrm's artifacts adapter for GitHub. When a part of a release publishes what its tag builds
(`publishes:` in the release's definition), vrm's freeze waits for those artifacts through the
command `VRM_ARTIFACTS` names (core/vrm: `vrm help artifacts`). This package is that command for
a repo whose tag makes a GitHub release with a `SHA256SUMS` asset (anfs-io/runtime's workflow
does).

It asks GitHub's public releases API (`/repos/<owner>/<name>/releases/tags/<tag>`) until the
release has its sums asset, then prints the sums (`<sha256>  <file>` a line) for vrm to set in
the next part's pins. It needs no sign-in: a public repo's releases are readable without one, and
gh is never used.

## Install

```bash
ppm install stack/github
vrm config set VRM_ARTIFACTS="$HOME/.local/lib/vrm.d/github/artifacts"
```

## Settings

The environment's (vrm passes its own through):

| Setting | Default | What it does |
| --- | --- | --- |
| `VRM_GITHUB_SUMS` | `SHA256SUMS` | the sums asset's name |
| `VRM_GITHUB_POLL` | `60` | seconds between asks: unsigned, the API allows 60 an hour |
| `GITHUB_API_URL` | `https://api.github.com` | the API (GitHub Enterprise's; a `file://` tree in the tests) |

How long it waits in all is vrm's `VRM_ARTIFACTS_TIMEOUT` (it gets `VRM_TIMEOUT`).

Exit codes: 0 the sums printed; 1 not published in time, or the asset holds no sums; 64 usage.
