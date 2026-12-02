{ config, userConfig, ... }:

let
  # Out-of-store so Claude Code (e.g. `/config`) can still write to these files.
  link = path: config.lib.file.mkOutOfStoreSymlink "${userConfig.dotfilesPath}/config/claude/${path}";
in
{
  home.file = {
    ".claude/keybindings.json".source = link "keybindings.json";
    ".claude/settings.json".source = link "settings.json";
    ".claude/CLAUDE.md".source = link "CLAUDE.md";
  };
}
