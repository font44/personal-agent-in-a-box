set -euo pipefail
runtime=${RUNTIME:-docker}
image=${1:-personal-agent-in-a-box:latest}
volume=$($runtime volume create)
name=agent-test-${volume:0:12}
cleanup() {
  $runtime logs "$name" 2>/dev/null || true
  $runtime rm -f "$name" >/dev/null 2>&1 || true
  $runtime volume rm "$volume" >/dev/null
}
trap cleanup EXIT
run() {
  $runtime run --network none -v "$volume:/env" "$@"
}
start() {
  run -d -e OPENCODE_SERVER_PASSWORD=test -e EXA_API_KEY=probe-key --name "$name" "$image"
}
inside() {
  $runtime exec -i "$name" "$@"
}
api() {
  inside curl --max-time 10 -fsS -u opencode:test -H 'Content-Type: application/json' "http://127.0.0.1:4096/api/$1" "${@:2}"
}
ready() {
  inside curl --retry 15 --retry-connrefused --retry-delay 1 -fsS -u opencode:test http://127.0.0.1:4096/ -o /dev/null
}
reject() {
  if output=$(run --rm "$@" "$image" 2>&1); then exit 1; fi
  echo "$output"
}
startup=$($runtime image inspect "$image" --format '{{index .Config.Cmd 0}}')
$runtime run --network none --rm -i "$image" node --input-type=module - "$startup" < tests/server.mjs
reject | grep OPENCODE_SERVER_PASSWORD
reject -e OPENCODE_SERVER_PASSWORD='  ' | grep OPENCODE_SERVER_PASSWORD
reject -e OPENCODE_SERVER_PASSWORD=test | grep /env/wiki
run -i --rm "$image" bash -e <<'SETUP'
test "$(id -u)" = 1000
for bin in git gh fj bw himalaya skills chrome-devtools-mcp opencode2 uv node; do command -v "$bin"; done
chrome-devtools-mcp --version
fj version
mkdir -p .config/himalaya
printf '%s\n' '[accounts.test]' 'default=true' 'email="test@example.org"' '[accounts.test.imap]' 'server="imap.example.org:993"' '[accounts.test.smtp]' 'server="smtp.example.org:465"' > .config/himalaya/config.toml
himalaya account list | grep 'imap, smtp'
git init -q wiki
cd wiki
mkdir -p source/probe
printf '%s\n' '---' 'name: probe' 'description: Test wiki skill' '---' 'Probe.' > source/probe/SKILL.md
npx --offline skills add ./source --skill probe -a universal -p -y --copy --quiet --no-telemetry
sha256sum skills-lock.json > ../lock.sha256
rm -r .agents
echo changed >> source/probe/SKILL.md
SETUP
reject -e OPENCODE_SERVER_PASSWORD=test | grep 'frozen-lockfile'
run --rm "$image" bash -ec 'cd wiki && sed -i "/^changed$/d" source/probe/SKILL.md'
start
ready
inside bash -ec 'cd wiki && sha256sum -c ../lock.sha256 && test -f .agents/skills/probe/SKILL.md'
test "$(inside curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:4096/api/session)" = 401
api config | jq -e 'any(.[]; .info.mcp.servers.chrome.command[-1] == "http://127.0.0.1:9222" and .info.mcp.servers.exa.url == "https://mcp.exa.ai/mcp")'
session=$(api session -d '{}' | jq -er '.data | select(.location.directory == "/env/wiki") | .id')
inside bash -e <<'PAIR'
url=$(opencode2 pair | grep -Eo 'http://127.0.0.1:4096/auth/connect/[^[:space:]]+')
curl -fsS -H 'Accept: application/json' "$url" | jq -er .token > /env/test-token
test "$(curl -s -H 'Accept: application/json' -o /dev/null -w '%{http_code}' "$url")" = 401
PAIR
job=$(api experimental/automation -d "{\"sessionID\":\"$session\",\"name\":\"weekly\",\"trigger\":{\"type\":\"cron\",\"cron\":\"0 9 * * 1\"},\"action\":{\"type\":\"prompt\",\"prompt\":\"Test only\"}}" | jq -er '.data.id')
inside bash -ec 'kill -KILL "$(jq -r .pid /env/.local/state/opencode/service.json)"' || true
timeout 15 "$runtime" wait "$name" >/dev/null
$runtime rm "$name"
start
ready
inside bash -ec 'curl -fsS -u "opencode:$(< /env/test-token)" http://127.0.0.1:4096/api/session' |
  jq -e --arg id "$session" 'any(.data[]; .id == $id and .location.directory == "/env/wiki")'
inside test ! -e /env/wiki/.config/opencode
test "$(inside stat -c %a /env/.config/opencode/service.json)" = 600
api experimental/automation | jq -e --arg id "$job" 'any(.data[]; .id == $id and .status == "active")'
api experimental/automation/"$job" -X DELETE
inside himalaya account list | grep 'imap, smtp'
