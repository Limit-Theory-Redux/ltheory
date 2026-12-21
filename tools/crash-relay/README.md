# Crash relay

A small service that turns Meridian crash reports into GitHub issues.

When the game dies it writes `crash/crash-*.txt`. On the next launch the
engine (`engine/lib/phx/src/crash_upload.rs`) sends those reports here, unless
the player turned off **Settings > Interface > Send Crash Reports**. The relay
then:

- strips home directories and user names from the report;
- groups it with earlier reports of the same crash, by a signature made of the
  error text (numbers and addresses masked) and the game's own top stack frames.
  Paths count with `/` on every OS, so a crash on Windows and on Linux is one
  crash; for an engine panic, the error text is its message and the file it
  panicked in, not the line number;
- opens an issue in the private crash repository for a new signature, comments
  on the open issue for a known one, and reopens a closed issue (with a
  `regression` label) when its crash comes back;
- keeps a raw copy of every report under `/data/reports/<signature>/`.

The issue title ends in `[<signature>]`, so an agent that has the crash
repository can find every report of a crash and the issue that tracks it.

## The API

| Route | |
| --- | --- |
| `GET /healthz` | `ok` |
| `POST /v1/crash` | JSON `{"install": "<32 hex>", "report": "<text>"}` with `Authorization: Bearer <UPLOAD_KEY>` |

`/v1/crash` answers 202 when the report is filed, 401 for a wrong key, 400
for a malformed body, 413 for one over 256 KB, 429 past the hourly limit (per
install and per address) and 502 when GitHub fails. The game moves a report to
`crash/sent/` on 2xx and to `crash/rejected/` on 400, 401 or 413, and keeps
it for the next launch otherwise.

## Setting it up

### 1. The crash repository

Create the **private** repository `modulated/meridian-crashes`.
Give it a `crash` label and a `regression` label (the relay asks for them on
each issue, and GitHub creates them if they are missing, but with no colour).

### 2. The GitHub token

Make a fine-grained personal access token (GitHub > Settings > Developer
settings > Fine-grained tokens):

- Repository access: only the crash repository.
- Permissions: **Issues: Read and write**. Nothing else.

### 3. The upload key

```sh
openssl rand -hex 32
```

This key can only send reports. It is built into the released game, so treat
it as public: it is there to keep out drive-by traffic, not determined abuse.
The rate limit is the real guard. To change it, set the new value on the VPS
and in the repository secret; builds made before then stop being able to send.

### 4. The VPS

The image is published to `ghcr.io/modulated/meridian-crash-relay` by
`.github/workflows/crash-relay.yaml` on each push to main that touches this
directory (or by running the workflow by hand). If the package is private, log
in once with a classic token that has `read:packages`:

```sh
echo <token> | docker login ghcr.io -u <github-user> --password-stdin
```

Then, in a directory holding `compose.yaml` and `.env.example`:

```sh
docker network create crash-relay-network   # once; the tunnel joins it too
cp .env.example .env    # fill in UPLOAD_KEY, GITHUB_TOKEN, CRASH_REPO
docker compose pull
docker compose up -d
curl http://127.0.0.1:8787/healthz   # ok
```

The relay keeps its state (signature to issue) and the raw reports in the
`crash-relay-data` volume (container `crash-relay`, network
`crash-relay-network`). To update: `docker compose pull && docker compose up -d`.

### 5. Exposing it

Expose the relay at a public HTTPS hostname (such as `crash.example.com`)
with a tunnel set up outside this repository. Its port is published on the
host's `127.0.0.1:8787` only, for checks.

A cloudflared container on the same machine joins the external
`crash-relay-network` and points the hostname at `http://crash-relay:8787`.
In its own compose file:

```yaml
services:
  cloudflared:
    # ...
    networks:
      - crash-relay-network

networks:
  crash-relay-network:
    external: true
```

A cloudflared installed on the host itself points at `http://127.0.0.1:8787`
instead.

The game is not a browser and cannot pass a challenge, so make sure nothing
challenges it: on Cloudflare, if Bot Fight Mode or a WAF rule is on for the
zone, add a skip rule for the path `/v1/crash` on that hostname, and do not
put Cloudflare Access in front of it.

The relay only trusts the `cf-connecting-ip` header when the TCP peer matches
`TRUSTED_PROXIES` (comma-separated IPs or CIDRs); otherwise it uses the peer's
socket address. Set `TRUSTED_PROXIES` to the `cloudflared` address or the
`crash-relay-network` Docker subnet (or `127.0.0.1,::1` when `cloudflared` runs
on the host) so clients are rate-limited individually instead of sharing the
tunnel's address.

### 6. The game repository's secrets

In `modulated/limit_theory_redux` > Settings > Secrets and variables >
Actions, add:

| Secret | Value |
| --- | --- |
| `CRASH_UPLOAD_URL` | `https://crash.example.com` (no path) |
| `CRASH_UPLOAD_KEY` | the upload key from step 3 |

The release workflow passes them to the build as `MERIDIAN_CRASH_URL` and
`MERIDIAN_CRASH_KEY`, which the engine bakes in. A build without them (a local
build, a fork) sends nothing. To test a local build against the relay, set
the same two variables when running the game.

### 7. Agents

Add the crash repository to the agent sessions that should fix crashes. An
issue holds the build, the repro command when there is one, and the full
report; later reports of the same crash are comments on it.

## Configuration

| Variable | Default | |
| --- | --- | --- |
| `UPLOAD_KEY` | (required) | The key the game sends |
| `GITHUB_TOKEN` | (required) | Issues read/write on the crash repository |
| `CRASH_REPO` | (required) | `owner/name` of the crash repository |
| `BIND` | `0.0.0.0:8787` | Listen address inside the container |
| `DATA_DIR` | `/data` | State and raw reports |
| `RATE_PER_HOUR` | `30` | Reports per install, and per address, an hour |
| `GLOBAL_PER_HOUR` | `300` | Reports from everyone together an hour |
| `NEW_CRASHES_PER_HOUR` | `20` | New crashes (new issues) an hour; more are answered 429 and the game sends them again next launch |
| `TRUSTED_PROXIES` | (empty) | Comma-separated proxy IPs or CIDRs allowed to set `cf-connecting-ip` (e.g. `127.0.0.1,::1` or the Docker bridge subnet for `cloudflared`) |

## How it guards itself

Cloudflare's bot and WAF checks are skipped for `/v1/crash` (the game cannot
pass a challenge), so the relay does its own guarding:

- The key is checked before the body is read; a wrong key gets a bare `401`.
  An address that sends 10 wrong keys in an hour gets `429` for the rest of it.
- Reports are limited per install, per address and overall, and new crashes
  (new issues) per hour. A report must carry the game's `Build:` line.
- At most 32 requests are handled at once, each for at most 60 s; bodies past
  256 KB are refused.
- Text from a report placed outside its code block in an issue (title, build,
  repro) is one line with no backticks and no `@` mentions.
- Only the first 50 reports of each crash are kept on disk.
- The container runs as a non-root user on a read-only filesystem with no
  Linux capabilities and bounded memory, processes and logs (`compose.yaml`).
- `UPLOAD_KEY` must be at least 32 characters or the relay will not start.

## Development

```sh
cargo test
cargo clippy --all-targets -- -D warnings
UPLOAD_KEY=dev GITHUB_TOKEN=... CRASH_REPO=you/scratch DATA_DIR=./data cargo run
```

It has its own Cargo workspace, apart from the engine's.
