---
name: proxmox-lxc-app
description: Scaffold and deploy a small single-view Node web app to a dedicated Proxmox LXC. Use when the user wants to build a basic self-hosted app (a web UI plus a background worker/scheduler) and run it in its own Debian LXC container on their Proxmox host. Locked to the Node ESM + zero-dependency + systemd LXC stack.
---

# Proxmox single-view app

Build a small self-hosted app — one web view to manage config, a background
worker doing the actual job — and deploy it into its own Debian 12 LXC on
Proxmox. This skill is **tight**: it assumes the exact stack below. Don't
substitute frameworks unless the user explicitly asks.

## The stack (do not deviate)

- **Node.js ESM**, `"type": "module"`, `engines.node >= 20.6`.
- **Single process**: the web UI server and the background worker (e.g.
  `node-cron`) run in one `node src/index.js`.
- **Zero runtime dependencies** for the HTTP layer — use the built-in `node:http`
  server (see `templates/server.js`). The only dependency you may add is the
  scheduler (`node-cron`) when the app needs one. If a task genuinely needs more,
  flag it to the user before adding it.
- **Config in git-ignored `config.json`** at the project root, edited through the
  web UI — never hand-edited, never committed.
- **Deploy target**: one unprivileged Debian 12 LXC, app run by a dedicated
  system user under systemd, installed from a git clone.

## Security invariants (enforce every time — non-negotiable)

1. **Secrets live in the UI / `config.json`, not `.env` and not git.** API keys,
   webhook URLs, tokens — the user types them into the web form. `config.json`
   and `.env` are always in `.gitignore`.
2. **Bind localhost by default.** `HOST` defaults to `127.0.0.1`. The server only
   listens on the LAN (`0.0.0.0`) when explicitly set.
3. **LAN bind requires auth.** If `HOST` is non-loopback, HTTP basic auth must be
   on (`AUTH_PASS` set). Compare credentials with `crypto.timingSafeEqual`. Warn
   loudly at startup if bound to a LAN address with no password.
4. **Auth credentials live only in `/etc/<app>.env` (mode 600)**, passed to
   systemd via `EnvironmentFile`. Never in `config.json`, never in git. The deploy
   script auto-generates `AUTH_PASS` with `openssl rand -base64 12` if unset.
5. **The LXC is unprivileged** and the app runs as a non-login system user, never
   root.
6. **Never push to git for the user.** Commit only when asked; let the user push.

## Gotchas already handled (don't reintroduce)

- **`HOSTNAME` is a bash builtin.** In the deploy script the container-name
  variable is `CT_HOSTNAME`, never `HOSTNAME` — bash auto-populates `HOSTNAME`
  with the *host's* name, so a `${HOSTNAME:-default}` default never fires.
- **Wait for the container's IP** after `pct create --start 1`; DHCP isn't instant.
  Poll `hostname -I` with a timeout.
- **The LXC name in Proxmox is its hostname** (`--hostname`); LXCs have no
  separate `--name` like VMs.
- **`pct create --unprivileged 1 --onboot 1`** so it survives host reboots.

## How to scaffold a new app

1. Ask the user for: app name (kebab-case), what the background worker does, what
   secrets the web form collects, and the listen port (default 4545).
2. Copy `templates/` into the new project, renaming placeholders:
   - `__APP_NAME__` → the kebab-case app name (used for dir, systemd unit,
     env file, system user).
   - `__APP_PORT__` → the chosen port.
   - `__REPO_URL__` → the GitHub repo (ask; the deploy script clones it).
3. Build the domain-specific pieces: the worker module, the `config.js` shape, and
   the form fields in `public/index.html`. Keep `server.js` and the deploy script
   structurally as-is — only adjust the API routes the UI needs.
4. Write a `README.md` covering: localhost-by-default, secrets-in-UI, and the
   `create-lxc.sh` one-liner.

## How to deploy

`templates/create-lxc.sh` runs on the Proxmox host as root. It picks the next
free VMID, downloads the Debian 12 template if missing, creates the unprivileged
LXC, waits for an IP, stages the env / systemd-unit / provision files, then
provisions (NodeSource install, git clone, `npm install --omit=dev`, dedicated
system user, enable systemd service). Override any setting inline:

```bash
CT_HOSTNAME=trains STORAGE=local-zfs AUTH_PASS='my-pass' ./create-lxc.sh
```

It prints the URL and generated login at the end. Tell the user to save those.

## Templates

- `templates/create-lxc.sh` — the Proxmox deploy script (generalized).
- `templates/server.js` — zero-dep HTTP server with optional basic auth.
- `templates/index.js` — entry point (worker + server, plus `--once` CLI mode).
- `templates/package.json` — ESM, Node engine pin, start scripts.
- `templates/public/index.html` — minimal vanilla settings + table UI.
- `templates/gitignore` — rename to `.gitignore` (secrets + node_modules).
