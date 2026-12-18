{ config, pkgs, lib, ... }:

# Deletes cargo build output under ~/projects, one profile directory at a time,
# when free disk space runs low, skipping any that cargo is compiling into.
# Thresholds live in cargo-autoclean.sh; `cargo-autoclean --dry-run ~/projects`
# shows what it would do.
let
  cargo-autoclean = pkgs.writeShellApplication {
    name = "cargo-autoclean";
    runtimeInputs = with pkgs; [ coreutils findutils gawk gnugrep flock ];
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
      # Builds can eat ~40 GiB in 15 minutes, so check often; a run with
      # enough free space exits after one df.
      StartInterval = 5 * 60;
      RunAtLoad = true;
      ProcessType = "Background";
      LowPriorityIO = true;
      StandardOutPath = logFile;
      StandardErrorPath = logFile;
    };
  };
}
