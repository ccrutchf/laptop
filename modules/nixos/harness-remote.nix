# Harness Remote gateway: the Harness Remote Android/desktop app can follow and
# drive this machine's coding-agent sessions (Claude Code, OpenCode 2).
#
# THE GATEWAY IS PLAIN HTTP WITH A PASSWORD, and whoever holds the password can run
# commands as chris through the agents. So it is reachable only on the home LAN:
# it binds every interface, but the port is opened by the same gateway-MAC gate
# that guards sshd (my.ssh.homeLanTcpPorts, see ssh.nix) and is closed everywhere
# else. Never add the port to networking.firewall.allowedTCPPorts.
#
# Shape:
# - A systemd USER service for chris (it needs his agents' logins and sessions),
#   started at login. Stopping or restarting it interrupts any turn in progress;
#   the sessions themselves belong to the agents and survive.
# - The password is generated on first start into ~/.harness-remote/credentials.env
#   (mode 600, in /home so it persists, never in git) and reused, so a paired phone
#   stays paired across restarts. Delete the file and restart to rotate it.
# - `harness-remote-pair` prints a five-minute pairing QR for the Android app.
# - The Claude ACP adapter comes from nixpkgs on the service PATH, so the gateway
#   does not fetch its own pinned copy with npx. OpenCode 2 speaks ACP natively.
{ config, lib, pkgs, ... }:
with lib;
let
  cfg = config.my.harnessRemote;
  package = pkgs.callPackage ../../pkgs/harness-remote { };
  credentials = "$HOME/.harness-remote/credentials.env";

  start = pkgs.writeShellScript "harness-remote-start" ''
    set -eu
    umask 077
    mkdir -p "$HOME/.harness-remote"
    if [ ! -s "${credentials}" ]; then
      {
        echo "HARNESS_REMOTE_USERNAME=harness"
        echo "HARNESS_REMOTE_PASSWORD=$(${pkgs.openssl}/bin/openssl rand -base64 24 | tr '+/' '-_')"
      } > "${credentials}.new"
      mv "${credentials}.new" "${credentials}"
    fi
    set -a
    . "${credentials}"
    set +a
    exec ${package}/bin/harness-remote-daemon \
      --host 0.0.0.0 --port ${toString cfg.port} \
      ${concatMapStringsSep " " (root: "--root ${escapeShellArg root}") cfg.roots}
  '';

  # A fresh one-time pairing code from the running gateway, as a QR. The password
  # goes to curl on stdin so it never shows up in the process list.
  pair = pkgs.writeShellScriptBin "harness-remote-pair" ''
    set -eu
    PATH=${makeBinPath [ pkgs.curl pkgs.jq pkgs.qrencode pkgs.coreutils ]}
    [ -s "${credentials}" ] || {
      echo "harness-remote-pair: no credentials yet; is the gateway running? (systemctl --user status harness-remote)" >&2
      exit 1
    }
    . "${credentials}"
    grant=$(printf 'user = "%s:%s"\n' "$HARNESS_REMOTE_USERNAME" "$HARNESS_REMOTE_PASSWORD" |
      curl -fsS -K - -X POST http://127.0.0.1:${toString cfg.port}/v1/pairing/grant) || {
      echo "harness-remote-pair: the gateway did not answer on port ${toString cfg.port}" >&2
      exit 1
    }
    uri=$(printf '%s' "$grant" | jq -r '.links[0].uri // empty')
    [ -n "$uri" ] || { echo "harness-remote-pair: no network address a phone could reach" >&2; exit 1; }
    qrencode -t ANSIUTF8 "$uri"
    echo "Scan in Harness Remote: Machines > Scan machine QR code. Valid for 5 minutes, one use."
    echo "This only works at home: the port is closed on every other network."
    echo "Manual entry instead: $(printf '%s' "$grant" | jq -r '.links[0].endpoint'), user $HARNESS_REMOTE_USERNAME, password in ${credentials}"
  '';
in {
  options.my.harnessRemote = {
    enable = mkEnableOption "the Harness Remote gateway, reachable only on the home LAN";

    port = mkOption {
      type = types.port;
      default = 4097;
      description = "Port the gateway listens on. Opened only on the home LAN (my.ssh.homeLanTcpPorts).";
    };

    roots = mkOption {
      type = types.listOf types.str;
      default = [ "/home/chris/Repos" ];
      description = ''
        Directories the gateway offers when a client picks a project. Not a sandbox:
        the agents still run with chris's full permissions.
      '';
    };
  };

  config = mkIf cfg.enable {
    assertions = [{
      assertion = config.my.ssh.enable;
      message = "my.harnessRemote needs my.ssh.enable: it relies on the home-LAN firewall gate in ssh.nix.";
    }];

    my.ssh.homeLanTcpPorts = [ cfg.port ];

    environment.systemPackages = [ pair ];

    systemd.user.services.harness-remote = {
      description = "Harness Remote gateway (coding-agent sessions, home LAN only)";
      wantedBy = [ "default.target" ];
      unitConfig.ConditionUser = "chris";
      # The agents (claude from home-manager, opencode from the system profile) plus
      # what the gateway itself spawns. Tools the agents run come from the same profiles.
      path = [
        pkgs.nodejs
        pkgs.claude-agent-acp
        "/etc/profiles/per-user/chris"
        "/run/current-system/sw"
      ];
      serviceConfig = {
        ExecStart = start;
        Restart = "on-failure";
        RestartSec = 10;
      };
    };
  };
}
