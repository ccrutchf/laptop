# sshd for remote access — reachable only while this machine is on the home LAN.
#
# "At home" has to be an identity, and a subnet is not one: 192.168.1.0/24 is the
# most common LAN range there is, so a plain source-CIDR rule would silently open
# port 22 on hotel and coffee-shop networks that hand out the same addresses. The
# identity used here is the DEFAULT GATEWAY'S MAC — the home router answers ARP
# with a specific address, and an impostor network cannot produce it without
# being on the same wire. It covers the dock and the Wi-Fi in one test, unlike
# the AP's BSSID, which says nothing about the wired path (they are separate
# devices here: gateway 24:5a:4c:12:f9:25 vs AP 94:2a:6f:d8:19:82).
#
# Mechanism: a `ssh-home` chain hangs off nixos-fw and is EMPTY by default, so
# the daemon is unreachable. A NetworkManager dispatcher script re-evaluates on
# every connection event and fills the chain in only for the interfaces whose
# default gateway matches. Fails closed — an unknown network, a failed lookup or
# a dispatcher that never fires all leave the chain empty.
#
# This is not the same reachability a VPN gives: it is home-LAN only, by design.
# `my.ssh.vpnInterfaces` is the hook for adding a tunnel later (see the WireGuard
# notes in git history) — it is empty for now.
{ config, lib, pkgs, ... }:
with lib;
let
  cfg = config.my.ssh;

  # Shared by the dispatcher and the firewall's own start, so a `nixos-rebuild
  # switch` (which restarts firewall.service and flushes the chain) re-opens the
  # port immediately instead of waiting for the next NetworkManager event.
  gate = pkgs.writeShellScript "ssh-home-gate" ''
    set -u
    PATH=${makeBinPath [ pkgs.iproute2 pkgs.iptables pkgs.iputils pkgs.gawk pkgs.coreutils ]}

    # NetworkManager passes <interface> <action>; the firewall calls us bare.
    action="''${2:-refresh}"
    case "$action" in
      up|down|dhcp4-change|dhcp6-change|connectivity-change|refresh) ;;
      *) exit 0 ;;
    esac

    iptables -N ssh-home 2>/dev/null || true
    iptables -F ssh-home

    # Every default route, as "<gateway> <device>".
    ip -4 route show default |
      awk '{ g=""; d=""; for (i=1;i<=NF;i++) { if ($i=="via") g=$(i+1); if ($i=="dev") d=$(i+1) }
             if (g!="" && d!="") print g, d }' |
    while read -r gw dev; do
      # A freshly-brought-up link often has no ARP entry yet; nudge it.
      ping -c1 -w2 -I "$dev" "$gw" >/dev/null 2>&1 || true
      mac=$(ip neigh show "$gw" dev "$dev" |
              awk '{ for (i=1;i<=NF;i++) if ($i=="lladdr") print $(i+1) }' | head -1 | tr 'A-Z' 'a-z')
      [ -n "$mac" ] || continue

      for known in ${escapeShellArgs (map toLower cfg.homeGatewayMacs)}; do
        if [ "$mac" = "$known" ]; then
          for port in ${concatMapStringsSep " " toString ([ cfg.port ] ++ cfg.homeLanTcpPorts)}; do
            iptables -A ssh-home -i "$dev" -p tcp --dport "$port" -j nixos-fw-accept
          done
          break
        fi
      done
    done
  '';
in {
  options.my.ssh = {
    enable = mkEnableOption "keys-only sshd, reachable only on the home LAN";

    port = mkOption {
      type = types.port;
      default = 22;
      description = "Port sshd listens on. Never opened globally — see homeGatewayMacs.";
    };

    homeGatewayMacs = mkOption {
      type = types.listOf types.str;
      default = [ ];
      example = [ "24:5a:4c:12:f9:25" ];
      description = ''
        MAC addresses of trusted default gateways. Port ${"\${port}"} is opened only
        on an interface whose default gateway answers with one of these, so
        moving to any other network closes it again. Case-insensitive. Re-derive
        with `ip neigh show "$(ip -4 route show default | awk '{print $3; exit}')"`
        after replacing the router.
      '';
    };

    homeLanTcpPorts = mkOption {
      type = types.listOf types.port;
      default = [ ];
      description = ''
        Other TCP ports opened by the same gate as sshd: only on an interface whose
        default gateway is in homeGatewayMacs, closed everywhere else. For services
        that must never be reachable off the home LAN (see harness-remote.nix).
        Not opened on vpnInterfaces.
      '';
    };

    vpnInterfaces = mkOption {
      type = types.listOf types.str;
      default = [ ];
      example = [ "myswamp" ];
      description = ''
        Interfaces on which the port is opened unconditionally — intended for a
        VPN link, whose interface only exists once the tunnel authenticates.
        Empty by default: home-LAN access only.
      '';
    };
  };

  config = mkIf cfg.enable {
    services.openssh = {
      enable = true;
      ports = [ cfg.port ];

      # The firewall is gated per-network below; letting the module punch a
      # global hole would defeat the entire point.
      openFirewall = false;

      settings = {
        PasswordAuthentication = false;      # users.mutableUsers = false; the hash is in /persist
        KbdInteractiveAuthentication = false;
        PermitRootLogin = "no";              # root's hashedPassword is "!" and it has no keys
        AllowUsers = [ "chris" ];
        X11Forwarding = false;

        # Post-quantum hybrids only: drops the module default's classical
        # fallbacks (curve25519, DH group exchange). Clients need OpenSSH >= 9.0.
        KexAlgorithms = [
          "mlkem768x25519-sha256"
          "sntrup761x25519-sha512"
          "sntrup761x25519-sha512@openssh.com"
        ];
      };
    };

    # Host keys: the module's defaults (rsa4096, ed25519, mldsa44-ed25519 and
    # ecdsa-p384 under /etc/ssh) are exactly the paths modules/nixos/impermanence.nix already persists, so
    # the host identity survives the root wipe. impermanence links those paths as
    # SYMLINKS into /persist, which matters: sshd-keygen only `rm -f`s a key path
    # that is not a symlink, so generation writes through to /persist instead of
    # failing on the ephemeral root. Don't convert those entries to bind mounts.

    # ML-DSA-44 + Ed25519 hybrid (post-quantum) first. The plain Ed25519 key stays
    # until every client that logs in here has the hybrid key and OpenSSH >= 10.6;
    # then delete that line.
    users.users.chris.openssh.authorizedKeys.keys = [
      "ssh-mldsa44-ed25519 AAAAE3NzaC1tbGRzYTQ0LWVkMjU1MTkAAAVAHgAhA6lBHvTf/wPSgtO8A/qANK1aA/496LHRWGt7AjTXFynE6egFDLvR18ba9QTbiyh6JHuvCdUXttRJc/i2bbeHOILfzVvsD+WElM31gTCjIpRrxl37Qxri/Q/dv5OE97+mrjcp+zFVVGpA1PsUPLntikppvNHRgBnwLO+Xxa5sfXGjCjtWsUNQl51CVnobcjqbmMxpxG7f27FLGnihqQIW1cNcQK9dswIo+DxsRkYUIT5AKjrv3K5iZ+lH8tqTt6Up+3ZaRkX7FQ5cpmJZ3ICKw3ch4AGu4NdLIYIeoeho/VnbKuTvzm027Wnqpu4Sn3T37DrhWb1n5WnReU25RWoccqWF6XW+fpfb0PWzgjmpWtE4g11lJFfGgFt6pWsACBR2qzZ5BlCDZAEbM7hasw1Er0TZ/CQWRqeFA+XsKxmhc3+aaWFSiFGJuN3qNWS0wGlHuNx/g8ed5fp9nxzEVS9mTt5mi5WoBC52Wcdh3sMGGEsd6Hsyr/nor90QM7W/CZKUOvlySKoygK2K4nTWBR3E+jVI8PoUm02PvrXxZyZdJyw6cl0GZY9ZkYf8OE4wK2+/WoJncYitvxWi7UnwZKXua+6lPdtpIgg+ZhE1PKmMUqbG/PEboXGZliaKtI++hpci7QqqhAdJ1o1U/VT9V03e58XTy4RgyfKUPcMgjZs+LKGGkaylG+wc7EH6A3D+4xpumGe2lpAqsqaxpHwz0cZveI/19J82OFh8OnGMDMZHiJXxu6lrOY7rkTxCjfFy4vyMOHXp9wfIlYtjX7cttnSSQ+Cm1an/1NdfS5P47ic9ToILzbzXwhus7BgrN+fCUcZz5e0DahxihXjBdWTWE+HLZdjdBL1eJKrKfoLlWrPMZlfaVYiLOcCLd0KqmtYw9s2g1uMR0ZmqEy9mLg8cH3/AHwKamTCRb39f/9soU4I8nTKO8KuxfJ5FWKkjYBDhurcMKfUqL/XX7c/NSDjpT2gyidxOTaqidw8ItvXyKWuFMdGtdxLSYp3U1YP7Mza1FPyjrLrYo96sxOikvjbil8M504WqQE1i60JEh3QO5s7NbdhzRenrMPSWKAYMo+aMvjVY4ucEdEl0Pl/zBRLghaSc5XUCVbPzUMMlkS1ZO2kxv8lkLJEka6dRPC54yR2cInfIs9P7VFuKx6j6WAHTWlVwYt7sz2opmt7AlXNxduuQrmORcFqAYtwrLASsPNuIWUpuF8P5jbE7FyfN44oOkahkx6eelxeLgo0QZx+gIz9/gzmRMR5RD1iUgILw0cLZPbMIr27xjfezd+PVDATXw+qEnvZiLGtIdrQPbyOxe/9rNrPNGKzVFnWCJ3NDzHxdTa0pl8Ug78Dj2NAk/hAaTRmwZqMqOLEB0woYHLPRUVuqqDNisc+D7ay1Z+sXAObtyt8lteV+88oVQXnBGJLfoRXYU/OXFdlievYisDGW7JOoj7WVnMqsEaaXBWkUNZ5rBjy5TQwo5eSSWkkQVzi4F1SkWoMYnt+uLj4Uq+1qx25ZHYIeJU6dAIHSiUDkLKIcb6NgvxhR1+TJVrE0eDIsM/w6IJX4+FEWv11itqP2M+VFDME3gh8DPg18IeCBMw/pPK4Gxougyw+8dRorp7EaOEX/kTbCXhAdh29GUYYfhMAvkmBGSp3YyjjU6K2ijzZ/ikRJYLZ627Dg1STLclx7Dtrdxw/BWLeKXE27CYyHkKUH9BB9aGyWTAcSSJ/2V63mVAl+pC+XlmvsLVCI+zMzp8WoAzpCJwccaf1+bJ6fDSBel99XaKQwLcG8G6lNOWQc chris@chris-msi"
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIF2Z7LbaDPTNkdnuvFivXTUx8X9gU0ZyWrrYBH7KSmG3 chris@chris-laptop"
    ];

    networking.firewall.interfaces =
      genAttrs cfg.vpnInterfaces (_: { allowedTCPPorts = [ cfg.port ]; });

    # nixos-fw is flushed and rebuilt on every firewall start, so the jump has to
    # be re-added here; `|| true` because a failure in extraCommands aborts the
    # whole firewall start, and a closed SSH port must never cost us the firewall.
    networking.firewall.extraCommands = ''
      iptables -N ssh-home 2>/dev/null || true
      iptables -F ssh-home
      iptables -A nixos-fw -j ssh-home
      ${gate} || true
    '';

    networking.firewall.extraStopCommands = ''
      iptables -D nixos-fw -j ssh-home 2>/dev/null || true
      iptables -F ssh-home 2>/dev/null || true
      iptables -X ssh-home 2>/dev/null || true
    '';

    networking.networkmanager.dispatcherScripts = [
      { source = gate; type = "basic"; }
    ];

    # The dispatcher only fires on NetworkManager events, so a chain flushed at
    # an unlucky moment (a link bouncing mid-switch, say) would stay wrong until
    # the next one. Re-run the same gate on a timer so the rules self-heal; it
    # is idempotent, and it fails closed if the network is not home.
    systemd.services.ssh-home-gate = {
      description = "Reconcile the home-LAN SSH firewall rules";
      after = [ "firewall.service" "network.target" ];
      wantedBy = [ "multi-user.target" ];
      serviceConfig = {
        Type = "oneshot";
        ExecStart = "${gate}";
      };
    };

    systemd.timers.ssh-home-gate = {
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnBootSec = "1min";
        OnUnitActiveSec = "2min";
        AccuracySec = "30s";   # let systemd batch this with other wakeups
      };
    };
  };
}
