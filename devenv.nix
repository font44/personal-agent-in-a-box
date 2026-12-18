{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  agents = inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system};
  start = pkgs.writeShellScript "start-agent" ''
    set -eu
    umask 077
    rm -f /tmp/agent-bw-session /env/.local/state/opencode/service.json
    if [[ ! ''${OPENCODE_SERVER_PASSWORD:-} =~ [^[:space:]] ]]; then
      echo "Set OPENCODE_SERVER_PASSWORD on the container" >&2
      exit 1
    fi
    if [[ $(git -C /env/wiki rev-parse --show-toplevel 2>/dev/null) != /env/wiki ]]; then
      echo "Clone the wiki into /env/wiki before starting the server" >&2
      exit 1
    fi
    if test -f /env/wiki/skills-lock.json; then
      (cd /env/wiki && npx --offline skills install --frozen-lockfile -a universal --no-telemetry)
    fi
    opencode2 service set password -- "$OPENCODE_SERVER_PASSWORD"
    opencode2 service set env HOME /env
    export XDG_CONFIG_HOME=/env/.config XDG_CACHE_HOME=/env/.cache
    export XDG_DATA_HOME=/env/.local/share XDG_STATE_HOME=/env/.local/state
    export HOME=/env/wiki
    exec opencode2 serve --service --hostname 0.0.0.0 --port 4096
  '';
  chromePackage =
    (builtins.fromJSON (builtins.readFile ./chrome/package-lock.json))
    .packages."node_modules/chrome-devtools-mcp";
  chrome = pkgs.stdenvNoCC.mkDerivation {
    pname = "chrome-devtools-mcp";
    inherit (chromePackage) version;
    src = pkgs.fetchurl {
      url = chromePackage.resolved;
      hash = chromePackage.integrity;
    };
    nativeBuildInputs = [ pkgs.makeWrapper ];
    installPhase = ''
      mkdir -p $out/lib
      cp -R . $out/lib/
      makeWrapper ${pkgs.nodejs}/bin/node $out/bin/chrome-devtools-mcp \
        --add-flags "$out/lib/${chromePackage.bin.chrome-devtools-mcp}"
    '';
  };
  bw = pkgs.writeShellScriptBin "bw" ''
    set -eu
    session=/tmp/agent-bw-session
    case "''${1:-}" in
      unlock-agent)
        umask 077
        token="$(${pkgs.bitwarden-cli}/bin/bw unlock --raw)"
        test -n "$token"
        printf %s "$token" > "$session"
        exit 0
        ;;
      lock|logout)
        rm -f "$session"
        ;;
      *)
        if test -s "$session"; then
          export BW_SESSION="$(<"$session")"
        fi
        ;;
    esac
    exec ${pkgs.bitwarden-cli}/bin/bw "$@"
  '';
  runtime = with pkgs; [
    agents.opencode2
    agents.skills
    bashInteractive
    bw
    cacert
    chrome
    coreutils
    curl
    fd
    file
    findutils
    forgejo-cli
    gawk
    gh
    gitMinimal
    gnugrep
    gnused
    gzip
    himalaya
    jq
    less
    nano
    nodejs
    openssh
    poppler-utils
    ripgrep
    tzdata
    unzip
    uv
    yq-go
  ];
in
{
  packages = lib.optionals (!config.container.isBuilding) (runtime ++ [ pkgs.actionlint ]);
  env = lib.optionalAttrs config.container.isBuilding {
    CHROME_URL = "http://127.0.0.1:9222";
    TZ = "UTC";
    TZDIR = "${pkgs.tzdata}/share/zoneinfo";
    NPM_CONFIG_PREFIX = "${agents.skills}";
    PATH = "${lib.makeBinPath runtime}:/bin:/usr/bin";
    EXA_MCP_URL = "https://mcp.exa.ai/mcp";
    SHELL = "${pkgs.bashInteractive}/bin/bash";
    SSL_CERT_FILE = "${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt";
  };
  containers.agent = {
    name = "personal-agent-in-a-box";
    copyToRoot = pkgs.runCommand "agent-home" { } "mkdir -p $out";
    entrypoint = [
      "${pkgs.tini}/bin/tini"
      "--"
    ];
    layers = [
      {
        copyToRoot = [
          (pkgs.runCommand "agent-config" { } ''
            mkdir -p $out
            cp -r ${./runtime} $out/etc
          '')
        ];
      }
    ];
    startupCommand = [ "${start}" ];
    maxLayers = 48;
  };
  enterTest = ''
    set -e
    actionlint
    bash -n tests/container.sh
    node --check tests/server.mjs
    jq -e . runtime/opencode/opencode.json >/dev/null
  '';
}
