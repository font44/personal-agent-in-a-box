# Personal agent in a box

OpenCode 2 for one Git wiki. Mount one named volume at `/env` (UID 1000) for the wiki, skills, sessions and credentials. Keep the UI and browser debugging port private.

## One-time setup

```sh
image=ghcr.io/OWNER/personal-agent-in-a-box:latest
podman run --rm -it -v personal-agent:/env "$image" bash
```

Inside the setup shell, authenticate the tools you use and clone your wiki:

```sh
gh auth login
gh auth setup-git
fj auth add-token --host YOUR_FORGEJO_HOST
himalaya configure
bw login
git clone YOUR_WIKI_URL /env/wiki
exit
```

Use `git config --global` for Git identity. Git sync is manual. For Android access, enable [OpenTunnel](#android-pairing) in this setup shell before exiting.

## Skills

Run these in `/env/wiki` with the bundled CLI:

```sh
npx skills add OWNER/REPO --skill NAME -a universal -p -y
npx skills update -p
npx skills remove NAME -p -y
```

Use an SSH Git URL for private repositories. Track `skills-lock.json` in the wiki. Startup runs `npx skills install --frozen-lockfile` if the lockfile exists. Restoring missing skills may require network access and repository credentials. If the source no longer matches the lockfile, startup fails rather than upgrading.

## Run

Startup fails without a Git wiki at `/env/wiki` or a nonblank `OPENCODE_SERVER_PASSWORD`. Pass it, `EXA_API_KEY` and your provider key from the host environment:

```sh
podman run -d --name personal-agent --restart unless-stopped \
  -v personal-agent:/env --tmpfs /tmp:mode=1777 \
  -e OPENCODE_SERVER_PASSWORD -e EXA_API_KEY -e OPENAI_API_KEY \
  -p 127.0.0.1:4096:4096 "$image"
```

- Sign in at [localhost:4096](http://127.0.0.1:4096) as `opencode` and select your model.
- Set `TZ` for local schedules (default `UTC`). Run Chromium in the same pod; `CHROME_URL` defaults to `http://127.0.0.1:9222`. Publish ports on the pod instead of the container.
- [OpenCode config](runtime/opencode/opencode.json) lives in `/etc/opencode`. Override [assistant instructions](runtime/opencode/assistant.md) in `/env/wiki/AGENTS.md`.
- `podman exec -it personal-agent bw unlock-agent` grants access to the whole vault until `bw lock` or container restart.
- Run one container per volume. OpenCode stores its service password and session data there. Changing the password invalidates paired devices.
- Use the container runtime for restarts, not `opencode2 service restart`. For Quadlet, use systemd's `Restart=always` instead of a Podman restart policy.

## Android pairing

For remote access, run `opencode2 service set remote true` in the **one-time setup shell** before starting the container. This opts into OpenTunnel and exposes the password-protected server through its public relay. Skip the port mapping if you only use the tunnel.

With the container running, scan the one-time QR code in the OpenCode app:

```sh
podman exec -it personal-agent opencode2 pair --remote
```

To change remote access later, stop the container, use the setup shell with the same volume to set `remote` to `true` or `false`, then start the container. Changing the setting stops the service.

## Build and test

```sh
devenv test
devenv container copy agent --registry docker-archive:/tmp/agent.tar:
podman load -i /tmp/agent.tar
RUNTIME=podman bash tests/container.sh docker.io/library/personal-agent-in-a-box:latest
```

For Docker, use `devenv container copy agent` then `bash tests/container.sh`.

## GitHub

PRs build and test. Pushes to `main` publish `latest`; `v*` tags publish their version. Both publish `sha-<commit>` to GHCR.

Tuesday midnight Pacific: Actions opens a PR for changed `devenv.lock` inputs. Renovate checks Chrome MCP and GitHub Actions on Tuesdays.

1. Enable squash and auto-merge. Protect `main`: require the `image` check and up-to-date branches, without bot bypass.
2. Set `DEPENDENCY_TOKEN` to a repo-scoped PAT with Contents and Pull requests read/write so update PRs trigger CI.
3. Install Renovate with permission to update workflows.
