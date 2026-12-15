# The release archive of clozy. It keeps the directory structure of the
# archive, because `clozy build --target` looks for the stubs of the other
# platforms in share/clozy. The binaries are static, so the fixup phase must
# not touch them.
{ stdenvNoCC, fetchurl }:
let
  version = "0.1.0-rc1";
  # The names of the platforms of the archive.
  platforms = {
    aarch64-darwin = "macos-arm64";
    aarch64-linux = "linux-aarch64";
    x86_64-linux = "linux-x86_64";
  };
  platform = platforms.${stdenvNoCC.hostPlatform.system};
in
stdenvNoCC.mkDerivation {
  pname = "clozy";
  inherit version;
  src = fetchurl {
    url = "https://github.com/schmir/clozy/releases/download/v${version}/clozy-${version}.tar.xz";
    sha256 = "e7b997a17ad809c632cc4948d24511298c566a383ca41a193b8af6bdad9ed595";
  };
  dontBuild = true;
  dontFixup = true;
  installPhase = ''
    runHook preInstall
    mkdir -p $out/bin
    cp -R share $out/share
    ln -s ../share/clozy/${platform}/clozy $out/bin/clozy
    runHook postInstall
  '';
  meta = {
    mainProgram = "clozy";
    platforms = builtins.attrNames platforms;
  };
}
