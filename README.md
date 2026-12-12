# clam

Run coding agents inside one project folder on macOS, walled in by Apple's own sandbox (Seatbelt). Nothing third-party to install.

Inside a clam, programs can:

- write to the project, to extra folders you list, and to a private home
- run the tools you list
- reach only the hosts you allow, through a proxy

Everything else is denied: the rest of your home, Keychain, `~/.ssh`, other projects, `/tmp`, direct network, `.git/hooks` and `.git/config`, opening apps.

**Needs:** an Apple silicon Mac on macOS 26 or 27, and the Command Line Tools (`xcode-select --install`).

## Install

```bash
curl -fsSL https://getclam.sh/install.sh | sh
```

This puts the release in `~/.clam/versions/` and links `clam` into `~/.local/bin`. Later, `clam update` downloads the newest release, checks its signature, runs `clam check` and switches only if it passes, then deletes the version it replaced.

## Quick start

```bash
cd ~/code/project-a
clam              # first run: setup. Later runs: a shell inside the clam
clam -- claude    # run one command inside the clam
clam check        # test the walls; run after setup and after every macOS update
```

The first run asks which tools to allow (`node npm gh rg`, …) and which network profiles to turn on. Nothing is written until you press `c`. Later, `clam` finds the clam for the current folder or one above it. Nothing is stored in the project.

## Commands

Every command works on the folder you're in.

| Command | What it does |
| --- | --- |
| `clam` | Set this folder up, or enter its clam |
| `clam -- <command>` | Run one command inside the clam |
| `clam setup` | Ask the setup questions again; keeps `folders` |
| `clam edit` | Open this clam's `clam.json` in your editor |
| `clam env` | Edit the secrets passed into the clam (`NAME=value` per line) |
| `clam --audit-network` | A session that may reach any host on port 443, recording each one |
| `clam audit ls` / `save [name]` / `clear` | List, allow (or save as a profile), or forget recorded hosts |
| `clam show` | The final rules, allowed hosts, linked tools and PATH |
| `clam check` | Test the walls from inside the clam |
| `clam log` | Hosts this clam was allowed or denied |
| `clam profiles` | Every profile and what it adds |
| `clam ls` | Every folder with a clam on this Mac |
| `clam rm` | Remove this folder's clam: its settings and private home |
| `clam update [--check]` | Update clam |
| `clam version` | The installed version |

## Configuration

Each clam lives in `~/.clam/<name>/`, out of the clam's own reach:

```text
~/.clam/
  current -> versions/0.7.0
  profiles/*.json             your own profiles, shared by every clam
  project-a-3f2a1c/
    clam.json                 this clam's settings
    home/                     private home: logins, caches, installs
    env                       secrets
    bin/                      links to the tools you allowed
    audit.jsonl, proxy.log
```

`clam.json` (JSON with `//` comments and trailing commas allowed):

```jsonc
{
  "folder": "~/code/project-a",
  "profiles": ["claude", "github", "npm"],      // the base profile is always on
  "folders": {
    "write": ["~/code/shared-lib"],
    "read": ["~/docs/specs"],
  },
  "tools": {
    "node": "/opt/homebrew/bin/node",
    "gh": "/opt/homebrew/bin/gh",
  },
  "network": {
    "domains": ["api.openai.com"],              // on top of the profiles
    "ports": [5432, 3100],                      // local ports to connect to or listen on
  },
}
```

**Profiles** add permissions; they can't remove the base protections. Shipped: `claude`, `github`, `npm`, `pypi`, `homebrew`, `dev-server`. Put your own in `~/.clam/profiles/`. Every field a profile can use:

```jsonc
{
  "description": "Shown in setup and by clam profiles",
  "read": ["/opt/homebrew"],
  "write": ["~/shared-cache"],
  "path": ["/opt/homebrew/bin"],
  "domains": ["example.com", "*.example.com"],
  "ports": [5432],
  "services": ["com.apple.FSEvents"],
  "rules": ["(allow ipc-posix-shm)"],
}
```

## Agents

```bash
# Claude Code (claude profile). The Keychain is off limits, so use a token:
claude setup-token          # outside the clam; copy the token
clam env                    # add CLAUDE_CODE_OAUTH_TOKEN=<token>
clam -- claude

# GitHub (github profile, gh in tools)
clam env                    # add GH_TOKEN=<fine-grained token>
clam -- gh auth setup-git   # git over HTTPS now uses the token

# A tool whose hosts you don't know yet
clam --audit-network -- codex login
clam audit ls               # read the list before saving
clam audit save
```

- Don't run `/login` inside the clam. With no Keychain, Claude Code saves the login to `~/.claude/.credentials.json` in the private home, where any program in the clam can read it. If you already logged in, delete that file and use the token. The token is still readable through the environment, but it only works for Claude Code requests, has no refresh token and can be revoked by itself.
- Turn off the agent's own sandbox (e.g. Claude Code's `/sandbox`); macOS won't nest them.
- SSH remotes don't work; use HTTPS with a token.
- `git clone`, `git init`, `git config`, `git remote add` and `git push -u` write `.git/config`, so run them outside the clam.
- In a git worktree, the clam may move only the branch checked out at setup. Create branches and switch outside the clam, then run `clam setup` again. The main checkout, other branches and other worktrees stay read-only.
- The folder git runs hooks from is read-only inside the clam, `core.hooksPath` included (all of `.husky/` for Husky). A hook that runs project code, such as `lint-staged` or `npm test`, still runs what the agent wrote when you commit or push outside the clam.
- macOS tools (`zsh`, `curl`, `git`, `python3`, …) are always available. Installs made inside the clam go to its private home.

## How it works

`clam` is one Swift program that uses only macOS frameworks. `clam -- claude` roughly does:

1. Starts itself a second time as the proxy (`clam __proxy`), under its own Seatbelt rules, on a free localhost port. The proxy checks each host against the allowlist and logs to `proxy.log`.
2. Builds Seatbelt rules from `base.sb` (deny by default), the profiles, the tools' read paths, the folders and the ports. `clam show` prints them.
3. Runs the command under `sandbox-exec` with a clean environment: `HOME` and `TMPDIR` in the private home, `PATH` with the clam's `bin/`, `HTTPS_PROXY` pointing at the proxy, `NODE_USE_ENV_PROXY=1`, `CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1` (no telemetry), and the variables in `env`.
4. Stops the proxy when the command exits, and stops the command if the proxy dies.

Seatbelt can't filter by host name, so the sandbox only lets programs reach the proxy's port. A program that ignores the proxy gets no network. The proxy lets HTTPS through on port 443 only, and only when the name in the TLS hello is the host it checked; plain HTTP goes to port 80 only, with the checked host as its `Host` header. If any sandbox step fails, `clam` stops with an error; it never runs a command unsandboxed.

## Limits

A clam doesn't protect against:

- Secrets in `env` or the private home (agent logins, `.claude.json`, history): any program in the clam can read them and send them to an allowed host.
- Allowed hosts used as a way out. `github.com` or `registry.npmjs.org` accept any account, so treat every allowed host as a place your project could be sent. Give tokens the narrowest scope.
- Local ports: a service in `ports` runs outside the sandbox and can do whatever it can do (e.g. a Postgres superuser can run shell commands).
- Files the agent changed that you later run outside the clam: npm scripts, Makefiles, `.husky/`, `.claude/settings.json`, `.envrc`, `.vscode/tasks.json`.
- A fake repo planted outside `.git`. The agent can write a folder that git treats as a repo (`HEAD`, `objects/`, `refs/`, `config`). Running git in it outside the clam runs whatever its `config` names, such as a hook folder or `core.fsmonitor`. To make git refuse such folders, run `git config --global safe.bareRepository explicit`.
- Any HTTPS traffic during an audit session.
- A macOS sandbox bug, or Apple removing `sandbox-exec` (already deprecated). `clam` would then refuse to start.

## Troubleshooting

| Problem | Fix |
| --- | --- |
| A host is denied | `clam log`, then add it to `network.domains` or use `clam --audit-network` |
| `curl localhost:5432` fails | Add the port to `network.ports` |
| `Library not loaded` | Add the folder to a profile's `read`, or use the `homebrew` profile |
| A tool's path is gone after an upgrade | `clam setup` |
| git doesn't work | Set the clam up at the repo's root |
| Something breaks after a macOS update | `clam check` |

File and service denials, live:

```bash
log stream --style syslog --predicate 'process == "kernel" AND sender == "Sandbox" AND eventMessage CONTAINS "deny"'
```

## Development

```bash
git config core.hooksPath .githooks   # once, after cloning
scripts/check                         # lint, build with warnings as errors, test
```

## License

Copyright © 2026 Francisco González.

Clam’s code and documentation are licensed under the [Apache License, Version 2.0](LICENSE) (`Apache-2.0`).

The [Clam logo](website/mark.svg) and illustrations (`website/*.webp`) are excluded from this license. All rights to that artwork are reserved. Section 6 covers use of the Clam name. The Apple and GitHub marks belong to their respective owners.

The website fonts retain their SIL Open Font License 1.1 terms. See [Geist](website/fonts/geist-OFL.txt), [DM Sans](website/fonts/dm-sans-OFL.txt) and [Newsreader](website/fonts/newsreader-OFL.txt).
