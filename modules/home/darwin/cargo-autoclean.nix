{ config, pkgs, lib, ... }:

# Deletes idle cargo target directories under ~/projects when free disk space
# runs low, skipping any a build or running program is using. Thresholds live in
# cargo-autoclean.sh; `cargo-autoclean --dry-run ~/projects` shows what it would do.
let
  cargo-autoclean = pkgs.writeShellApplication {
    name = "cargo-autoclean";
    runtimeInputs = with pkgs; [ coreutils findutils gawk gnugrep git flock ];
    text = builtins.readFile ./cargo-autoclean.sh;
  };
  logFile = "${config.home.homeDirectory}/Library/Logs/cargo-autoclean.log";
in
{
  home.packages = [ cargo-autoclean ];

  launchd.agents.cargo-autoclean = {
    enable = true;
    config = {
      ProgramArguments = [
        (lib.getExe cargo-autoclean)
        "${config.home.homeDirectory}/projects"
      ];
      StartInterval = 15 * 60;
      RunAtLoad = true;
      ProcessType = "Background";
      LowPriorityIO = true;
      StandardOutPath = logFile;
      StandardErrorPath = logFile;
    };
  };
}
