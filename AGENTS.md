# Repository development

- Keep changes small. Use the native skills CLI, OpenCode service mode under tini and devenv for the image.
- `runtime/` contains the OpenCode config and assistant prompt. This file is for contributors only.
- Keep one persistent home (`/env`) and one wiki (`/env/wiki`). Restore skills from the wiki's skills-lock.json without upgrading them.
- Use OpenCode's native automations and the external Chromium pod. No automatic wiki sync.
- Test with disposable data. Leave sibling repos, live credentials and deployment configuration alone.
- Run `devenv test`. For runtime changes, rebuild and run `tests/container.sh` as described in the README.
- Keep lockfile updates separate from image builds. Never commit or push unless asked.
