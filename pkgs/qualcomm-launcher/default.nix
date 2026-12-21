# Qualcomm Launcher: Qualcomm's Electron GUI for downloading OS images and flashing
# them onto Qualcomm dev kits (Rubik Pi 3, the IQ EVKs) over EDL, with its own qdl.
#
# Upstream ships only a .deb (softwarecenter.qualcomm.com/catalog/item/Qualcomm_Launcher).
# This unpacks it into $out/opt and patchelfs the Electron binary and the serialport
# addon against nixpkgs. The bundled qdl 2.8 links libxml2.so.2/libzip.so.4, sonames
# nixpkgs has moved past, so it is swapped for nixpkgs' qdl: the same upstream
# linux-msm/qdl, which the app drives through command templates. The .deb's postinst does three things, none of
# which belongs here: the /usr/bin symlink (the wrapper replaces it), an AppArmor profile
# (NixOS doesn't run AppArmor), and udev rules for the boards (services.udev.extraRules
# in hosts/chris-msi/default.nix).
#
# At runtime it shells out by name to bsdtar/gunzip/xz/tar/curl/udevadm, so those are
# put on PATH; pkexec comes from the inherited PATH (/run/wrappers/bin), which the
# wrapper keeps by suffixing. To bump: change `version` and `hash`
# (nix store prefetch-file <url>).
{ lib, stdenv, fetchurl, dpkg, autoPatchelfHook, makeShellWrapper, wrapGAppsHook3
, alsa-lib, at-spi2-atk, at-spi2-core, cairo, cups, dbus, expat, glib, gtk3, libgbm
, libdrm, libxkbcommon, nspr, nss, pango, systemd
, libx11, libxcomposite, libxdamage, libxext, libxfixes, libxrandr, libxcb
, qdl, libGL, libnotify, libsecret
, libarchive, gzip, xz, gnutar, curl, coreutils
}:

stdenv.mkDerivation rec {
  pname = "qualcomm-launcher";
  version = "2.4.0";

  src = fetchurl {
    url = "https://softwarecenter.qualcomm.com/api/download/software/tools/Qualcomm_Launcher/Linux/Debian/${version}/qualcommlauncher${version}.Linux-x86.deb";
    hash = "sha256-/vK+0ToKmbv51vz6zB8ZmuX74K/DrHjWrZU4tPi8CgA=";
  };

  # A shell wrapper, not wrapGAppsHook3's default binary one: the Wayland flag below
  # needs shell expansion at launch.
  nativeBuildInputs = [ dpkg autoPatchelfHook makeShellWrapper wrapGAppsHook3 ];
  dontWrapGApps = true; # folded into the makeShellWrapper call below

  buildInputs = [
    alsa-lib at-spi2-atk at-spi2-core cairo cups dbus expat glib gtk3 libgbm libdrm
    libxkbcommon nspr nss pango systemd stdenv.cc.cc.lib
    libx11 libxcomposite libxdamage libxext libxfixes
    libxrandr libxcb
  ];

  unpackPhase = "dpkg-deb -x $src .";
  dontBuild = true;

  installPhase = ''
    runHook preInstall
    mkdir -p $out/opt $out/bin
    cp -r opt/qcom/qualcommlauncher $out/opt/
    # The musl build of the serialport addon is never loaded on glibc; drop it so
    # autoPatchelf doesn't look for a musl libc.
    rm $out/opt/qualcommlauncher/bin/prebuilds/linux-x64/*musl.node
    # Electron runs fine with the namespace sandbox; the setuid helper can't be setuid here.
    rm $out/opt/qualcommlauncher/bin/chrome-sandbox
    ln -sf ${qdl}/bin/qdl $out/opt/qualcommlauncher/bin/qdl/qdl_x64/qdl
    cp -r usr/share $out/share
    rm -r $out/share/menu
    substituteInPlace $out/share/applications/qualcommlauncher.desktop \
      --replace-fail "Exec=/opt/qcom/qualcommlauncher/bin/qualcommlauncher" "Exec=qualcommlauncher"
    runHook postInstall
  '';

  postFixup = ''
    makeShellWrapper $out/opt/qualcommlauncher/bin/qualcommlauncher $out/bin/qualcommlauncher \
      "''${gappsWrapperArgs[@]}" \
      --prefix LD_LIBRARY_PATH : ${lib.makeLibraryPath [ libGL libnotify libsecret ]} \
      --suffix PATH : ${lib.makeBinPath [ libarchive gzip xz gnutar curl systemd coreutils ]} \
      --add-flags "\''${NIXOS_OZONE_WL:+\''${WAYLAND_DISPLAY:+--ozone-platform-hint=auto}}"
  '';

  meta = {
    description = "Qualcomm's GUI for downloading and flashing OS images onto Qualcomm dev kits";
    homepage = "https://softwarecenter.qualcomm.com/catalog/item/Qualcomm_Launcher";
    license = lib.licenses.unfree;
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
    platforms = [ "x86_64-linux" ];
    mainProgram = "qualcommlauncher";
  };
}
