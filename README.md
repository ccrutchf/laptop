# laptop

Multi-host Nix configuration for three personal machines, in one **flake** tracking
**`nixos-unstable`**, with [home-manager](https://github.com/nix-community/home-manager)
for the user environment and [dependency-manager](https://github.com/ccrutchf/dependency-manager)
(`depend`) for packages with no good Nix path:

- **`chris-msi`** — NixOS (MSI Creator 15 A11UE). Declarative disk via
  [disko](https://github.com/nix-community/disko); **impermanent** btrfs root (reset to
  empty every boot) with durable `/persist`, `/home`, `/nix`, `/var/log`, `/var/lib/docker`;
  hibernation; Secure Boot.
- **`chris-lenovo`** — NixOS (Lenovo ThinkPad X1 Carbon Gen 9, i7-1185G7, Intel
  Iris Xe, no dGPU). Same impermanent btrfs-on-LUKS layout as `chris-msi`, but
  NixOS-only (the whole 512GB NVMe is wiped) with hibernation and Secure Boot off.
- **`chris-macbook`** — macOS (Apple Silicon) via
  [nix-darwin](https://github.com/nix-darwin/nix-darwin), Nix installed with the
  [Determinate Systems](https://github.com/DeterminateSystems/nix-installer) installer.

Personal machines; not part of the KastnerRG/krg-infra fleet.

## Layout

| Path | Purpose |
| --- | --- |
| `flake.nix` | Entry point: `mkNixosHost` → `nixosConfigurations.{chris-msi,chris-lenovo}` + `darwinConfigurations.chris-macbook` + inputs. |
| `hosts/chris-msi/`, `hosts/chris-lenovo/` | NixOS host modules (`default.nix`), `disko-config.nix`, `hardware-configuration.nix` — hardware and per-machine quirks only. |
| `hosts/chris-macbook/` | nix-darwin host module (`default.nix`). |
| `modules/nixos/` | Shared layers `common`/`desktop`/`overlays` (imported by every NixOS host) + opt-in features `impermanence`, `hibernation`, `secure-boot`, `backups`. |
| `home/common.nix` | Cross-platform home-manager (shell stack, git, core CLIs) — both hosts. |
| `home/linux.nix` / `home/darwin.nix` | Per-host home (imports `common.nix`); each runs `depend` on switch. Linux half configures the GNOME desktop (dconf, extensions, GTK, darkman). |
| `packages.yaml` | Non-Nix packages, per-platform blocks, reconciled by `depend`. |
| `.sops.yaml`, `secrets/` | sops-nix encrypted secrets (post-quantum age key, synced via Nextcloud). |
| `REBUILD.md` | Index → `REBUILD-MSI.md` (NixOS), `REBUILD-FLEX.md` (Lenovo on ChromeOS Flex) and `REBUILD-MAC.md` (macOS) runbooks. |
| `CLAUDE.md` | Architecture details and gotchas. |

## Everyday use

```sh
# NixOS
sudo nixos-rebuild switch --flake .#chris-msi
sudo nixos-rebuild switch --flake .#chris-lenovo
# macOS
darwin-rebuild switch --flake .#chris-macbook

nix flake update                                   # bump pinned inputs, then switch
```

Switching also runs `depend install --prune` against `packages.yaml` on both hosts,
converging the non-Nix layer (flatpak/vscode/pipx on Linux, Homebrew on macOS) to the
manifest. Preview without applying:

```sh
depend plan --config packages.yaml          # add --prune to also preview removals
```

Full reinstalls ([`REBUILD.md`](REBUILD.md) indexes both): [`REBUILD-MSI.md`](REBUILD-MSI.md)
(NixOS, destructive disk wipe) and [`REBUILD-MAC.md`](REBUILD-MAC.md) (macOS bootstrap).

## Adding packages

- **System tools / drivers (NixOS)** → `environment.systemPackages` in `hosts/chris-msi/default.nix`.
- **Cross-platform user CLIs** → `home.packages` in `home/common.nix` (both machines).
- **Host-specific GUI apps** → `home.packages` in `home/linux.nix` or `home/darwin.nix`.
- **Non-Nix** → `packages.yaml`: Flatpaks / VSCode+browser extensions / pipx (`platform: linux`);
  Homebrew `brew`/`cask`/`mas` (`platform: osx`).
- **Language toolchains** → per-project flake devshells via direnv, not the system profile.

See [`CLAUDE.md`](CLAUDE.md) for architecture and gotchas (notably: a new `depend` provider
binary must also be added to the activation `PATH` in the relevant `home/*.nix`).
