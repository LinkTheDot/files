{ config, pkgs, lib, ... }:

{
  nixpkgs.config.allowUnfree = true;

  imports = [
    ../common/bat.nix
    ../common/claude.nix
    ../common/difi.nix
    ../common/fish.nix
    ../common/git.nix
    ../common/jujutsu.nix
    ../common/lsd.nix
    ../common/mise.nix
    ../common/neovim.nix
    ../common/ruby.nix
    ../common/selene.nix
    ../common/shell-ai.nix
    ../common/starship.nix
    ../common/tmux.nix
    ../common/hn-tui.nix
  ];

  home.packages = with pkgs; [
    awscli2
    cargo-expand
    cargo-llvm-lines
    chafa
    chromedriver
    docker
    docker-buildx
    docker-compose
    doctl
    ffmpeg
    gh-dash
    htop
    imagemagick
    jq
    just
    k9s
    kubectl
    kubectx
    lazygit
    lazydocker
    nats-server
    natscli
    ngrok
    nix-diff
    nodejs
    openssl
    pgcli
    sea-orm-cli
    sops
    terraform
    tldr
    unar
    unrar
    unzip
    yq
    zip
    zsh
  ] ++ lib.optionals pkgs.stdenv.isDarwin [
    trash-cli
  ] ++ lib.optionals pkgs.stdenv.isLinux [
    clang-tools
    cmake
    elixir
    elixir-ls
    fastfetch
    gcc
    gnumake
    inotify-tools
    less
    lsof
    lua
    luarocks
    ncdu
    nettools
    nodejs
    procps
    psmisc
    strace
    sysstat
    tcpdump
    traceroute
    dnsutils
    usbutils
  ];
}
