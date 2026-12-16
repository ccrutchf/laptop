# tpgz: the Twilight Princess speedrun-practice ROM hack (github.com/zsrtp/tpgz),
# for playing in Dolphin (org.DolphinEmu.dolphin-emu, msi-flatpaks in packages.yaml).
#
# tpgz ships no ISO, only a patch per game version; you bring your own dump.
# `tpgz-patch <TP.iso> [out.iso]` identifies the dump by MD5 (the hashes from
# upstream's docs/CreatingAnIso.md), picks the matching patch and romhack build
# (the -gc build for GameCube, the plain one for Wii) and writes the patched ISO,
# by default beside the input as <name>.tpgz.iso. The patches are also in
# share/tpgz/ for running `romhack apply` by hand.
#
# Upstream's static musl binaries: romhack-compiler hasn't released since 2021 and
# its Rust deps predate today's toolchain. To bump tpgz, change `version` and the
# seven hashes (nix-prefetch-url each patch).
{ lib, stdenvNoCC, fetchurl, unzip, writeShellApplication, coreutils }:

let
  version = "1.1.0";
  romhackVersion = "v0.1.1-r2";

  romhackZip = flavor: hash: fetchurl {
    url = "https://github.com/zsrtp/romhack-compiler/releases/download/${romhackVersion}/romhack-${romhackVersion}-linux-x64-${flavor}.zip";
    inherit hash;
  };

  # name -> hash; the file is <version>-<name>.patch in the release.
  patches = {
    gcn-ntscu = "sha256-dNFks0ghkYnSZ0ZdLTJ+leqvkTiAoMNSRldsQLVc3SI=";
    gcn-ntscj = "sha256-DajC4s8lPg5kxOYYXR8E6xonJm2P/uQ0NpabJffk5+Q=";
    gcn-pal = "sha256-HXrzSXGMwubaLtOuPvfrTML2s8tJ2aI7Lr+orc/0z/o=";
    wii-ntscu-10 = "sha256-tzdcQ+bR5qzrIIxlUMl3KESH3Zk1c86EFOncdfGCsTM=";
    wii-ntscu-12 = "sha256-ncdPXCXjHAkbzlbKe8wcfHoPtYF2jZimAFYMTzcc+t4=";
    wii-ntscj = "sha256-5Q8NsRqTXpGCb8DzutJQw+L0q9LswLCSACLc2FD/Lvo=";
    wii-pal = "sha256-g756GfjLg/sZm4wjcys/OLo0HRNH8f5W/RgyjicyC+o=";
  };

  data = stdenvNoCC.mkDerivation {
    pname = "tpgz-data";
    inherit version;
    dontUnpack = true;
    nativeBuildInputs = [ unzip ];
    installPhase = ''
      mkdir -p $out/bin $out/share/tpgz
      unzip -j ${romhackZip "musl-gc" "sha256-YSF/BeWWxOswwQuWZoBD7u1r6qR+IxmjbmB1BJ4zAc0="} -d gc
      unzip -j ${romhackZip "musl" "sha256-NU+4Z4sBRKAkG0M9GYT+HUjsKVRP1keXk9CPhbJrGi4="} -d wii
      install -m755 gc/romhack $out/bin/romhack-gc
      install -m755 wii/romhack $out/bin/romhack
    '' + lib.concatStrings (lib.mapAttrsToList (name: hash: ''
      cp ${fetchurl {
        url = "https://github.com/zsrtp/tpgz/releases/download/${version}/${version}-${name}.patch";
        inherit hash;
      }} $out/share/tpgz/${name}.patch
    '') patches);
    meta.platforms = [ "x86_64-linux" ];
  };
in
writeShellApplication {
  name = "tpgz-patch";
  runtimeInputs = [ coreutils data ];
  derivationArgs.passthru = { inherit data; };
  text = ''
    if [ $# -lt 1 ] || [ $# -gt 2 ] || [ "$1" = -h ] || [ "$1" = --help ]; then
      echo "usage: tpgz-patch <Twilight Princess.iso> [out.iso]" >&2
      echo "Applies tpgz ${version}; the game version is detected from the ISO's MD5." >&2
      exit 2
    fi
    iso=$1
    out=''${2:-''${iso%.*}.tpgz.iso}
    [ -f "$iso" ] || { echo "tpgz-patch: no such file: $iso" >&2; exit 1; }
    [ -e "$out" ] && { echo "tpgz-patch: $out already exists" >&2; exit 1; }

    echo "Hashing $iso ..."
    md5=$(md5sum "$iso" | cut -d' ' -f1)
    case $md5 in
      41deff9b1fd2831f48fbfa2dd1054e4d) v=gcn-ntscu ;;
      b130d78bb78cd63b501ddff210fde498) v=gcn-ntscj ;;
      798abb94d649f7d117514578b2abfae1) v=gcn-pal ;;
      25003a3e3666edf79c99080be9083b34) v=wii-ntscu-10 ;;
      70946e09da8f0bb218bb3b3542953d63) v=wii-ntscu-12 ;;
      4979793d525198ef13e19ef369311743) v=wii-ntscj ;;
      c46c133885383f96e7515c5cefd152d2) v=wii-pal ;;
      *)
        echo "tpgz-patch: unrecognised ISO (md5 $md5)." >&2
        echo "tpgz needs a clean, unmodified dump of Twilight Princess (GameCube or Wii)." >&2
        exit 1 ;;
    esac
    case $v in gcn-*) romhack="romhack-gc" ;; *) romhack="romhack" ;; esac

    echo "Detected $v; writing $out ..."
    "$romhack" apply ${data}/share/tpgz/"$v".patch "$iso" "$out"
    echo "Done. Open $out in Dolphin. tpgz menu: L + R + D-pad Down (Wii: Z + C + Minus)."
  '';
}
