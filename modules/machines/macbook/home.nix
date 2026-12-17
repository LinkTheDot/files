{ config, pkgs, lib, ... }:

{
  imports = [
    ../../home/meta/cli.nix
    ../../home/meta/gui-darwin.nix
    ../../home/darwin/cargo-autoclean.nix
  ];

  home.packages = with pkgs; [ mold sccache tokei tsx ];

  # Set in cargo's config rather than as RUSTC_WRAPPER, because fish isn't
  # managed by home-manager and editors don't inherit shell env vars.
  home.file.".cargo/config.toml".text = ''
    [build]
    rustc-wrapper = "${pkgs.sccache}/bin/sccache"
  '';

  # 50 GiB; the default 10 GiB can't hold the dev, ci and release builds together.
  home.file."Library/Application Support/Mozilla.sccache/config".text = ''
    [cache.disk]
    dir = "${config.home.homeDirectory}/Library/Caches/Mozilla.sccache"
    size = 53687091200
  '';

  programs.mysql = {
    enable = false;
    runAtLoad = true;
  };
  programs.redis = {
    enable = false;
    runAtLoad = true;
  };
  programs.rabbitmq = {
    enable = false;
    runAtLoad = true;
  };
  programs.postgres = {
    enable = true;
    runAtLoad = true;
    port = 5433;
  };
}
