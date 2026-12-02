{ config, pkgs, lib, ... }:

let
  # The linker and botan-sys need Botan's lib and pkg-config paths in every
  # build context, not just fish shells. botan@2 is a leftover keg (Homebrew
  # deleted the formula) kept on the path until its users move to Botan 3.
  botanLibDirs = [
    "/opt/homebrew/opt/botan/lib"
    "/opt/homebrew/opt/botan@2/lib"
  ];
  botanEnv = {
    LIBRARY_PATH = lib.concatStringsSep ":" botanLibDirs;
    PKG_CONFIG_PATH = lib.concatMapStringsSep ":" (d: "${d}/pkgconfig") botanLibDirs;
  };
in
{
  environment.systemPackages = with pkgs; [
    coreutils
    curl
    fish
    vim
  ];

  homebrew.brews = [
    "autoconf"
    "botan"
    "gettext"
    "gmp"
    "jpeg-turbo"
    "libnghttp2"
    "libyaml"
    "openssl@3"
    "pkgconf"
    "readline"
    "zstd"
  ];

  environment.variables = botanEnv;

  # Reaches GUI/IDE launched builds, which never source the shell rc.
  launchd.user.envVariables = botanEnv;
}
