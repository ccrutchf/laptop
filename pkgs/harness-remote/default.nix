# Harness Remote gateway (https://github.com/giuliastro/harness-remote): lets the
# Harness Remote phone/desktop clients follow and drive this machine's native
# coding-agent sessions (Claude Code, OpenCode). Only the gateway is packaged:
# plain Node sources with one dependency, so nothing is built. Run by
# modules/nixos/harness-remote.nix.
#
# To update: bump `version`, then
#   nix flake prefetch github:giuliastro/harness-remote/v<version>
# qrcode-terminal is pinned by upstream's package.json and has no dependencies.
{ lib, stdenvNoCC, fetchFromGitHub, fetchurl, makeWrapper, nodejs }:

let
  qrcodeTerminal = fetchurl {
    url = "https://registry.npmjs.org/qrcode-terminal/-/qrcode-terminal-0.12.0.tgz";
    hash = "sha256-OmJgxODYC9Uno/kw6Q6iNIwDZGYh8lqgvZYO4gWgpwY=";
  };
in
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "harness-remote";
  version = "3.11.0";

  src = fetchFromGitHub {
    owner = "giuliastro";
    repo = "harness-remote";
    rev = "v${finalAttrs.version}";
    hash = "sha256-N6JxgXqzSTrbBTmuaqZL/R1vw7R5wax0ZNQd06vPWgU=";
  };

  nativeBuildInputs = [ makeWrapper ];
  dontBuild = true;

  installPhase = ''
    runHook preInstall

    lib=$out/lib/harness-remote
    mkdir -p $lib/bridge $lib/node_modules/qrcode-terminal $out/bin
    cp package.json LICENSE $lib/
    cp -r bridge/package.json bridge/src $lib/bridge/
    tar -xzf ${qrcodeTerminal} --strip-components=1 -C $lib/node_modules/qrcode-terminal

    # The launcher (random password each start, QR on the terminal) and the daemon
    # it starts (credentials from HARNESS_REMOTE_USERNAME/PASSWORD).
    makeWrapper ${lib.getExe nodejs} $out/bin/harness-remote \
      --add-flags $lib/bridge/src/launcher.js
    makeWrapper ${lib.getExe nodejs} $out/bin/harness-remote-daemon \
      --add-flags $lib/bridge/src/daemon-cli.js

    runHook postInstall
  '';

  meta = {
    description = "Gateway for remote control of native coding-agent sessions";
    homepage = "https://github.com/giuliastro/harness-remote";
    license = lib.licenses.asl20;
    mainProgram = "harness-remote-daemon";
    platforms = lib.platforms.unix;
  };
})
