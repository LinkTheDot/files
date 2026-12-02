{
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    nixos-wsl = {
      url = "github:nix-community/NixOS-WSL";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    nix-darwin = {
      url = "github:LnL7/nix-darwin";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    nur = {
      url = "github:nix-community/NUR";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs = { self, nixpkgs, nixos-wsl, home-manager, nix-darwin, nur, ... }@inputs:
    let
      supportedSystems = [ "x86_64-linux" "aarch64-darwin" ];

      forAllSystems = nixpkgs.lib.genAttrs supportedSystems;

      # Swap nixpkgs' npm-built `claude-code` for the upstream prebuilt binary.
      # The npm-based derivation regularly breaks because Anthropic removes
      # old versions from the npm registry before nixpkgs' pin catches up.
      claudeCodeBinOverlay = (final: prev:
        let
          version = "2.1.319";
          platformAttrs = {
            "x86_64-linux" = {
              key = "linux-x64";
              hash = "sha256-2rr+yCyhMZ+kPYvjahD8YbHRGCHLmK1d8ErZXhmbju0=";
            };
            "aarch64-darwin" = {
              key = "darwin-arm64";
              hash = "sha256-H1NYfpLe6OCJ+jSRiKTNpk+jSs5uewyi7ieN2qPMLr0=";
            };
          };
          system = prev.stdenv.hostPlatform.system;
          attrs = platformAttrs.${system} or null;
        in
        prev.lib.optionalAttrs (attrs != null) {
          claude-code = prev.claude-code-bin.overrideAttrs (old: {
            inherit version;
            src = prev.fetchurl {
              url = "https://storage.googleapis.com/claude-code-dist-86c565f3-f756-42ad-8dfa-d59b1c096819/claude-code-releases/${version}/${attrs.key}/claude";
              inherit (attrs) hash;
            };
          });
        });

      # Pin Terraform ahead of nixpkgs. Reuses nixpkgs' build recipe (patches,
      # completions) and only swaps the version, source and Go vendor hashes.
      # Terraform 1.17 requires a newer Go than nixpkgs ships, so a newer Go is
      # scoped to this one build rather than replacing the system-wide `go`.
      terraformOverlay = (final: prev:
        let
          go = prev.go_1_26.overrideAttrs (old: rec {
            version = "1.26.10";
            src = prev.fetchurl {
              url = "https://go.dev/dl/go${version}.src.tar.gz";
              hash = "sha256-/WPog7ovK/ypPBZGsx6+9j4rHk0rMXyXidl2po2B828=";
            };
          });
          terraformPkgs = prev.callPackage (prev.path + "/pkgs/applications/networking/cluster/terraform") {
            buildGoModule = prev.buildGoModule.override { inherit go; };
          };
        in {
          terraform = terraformPkgs.terraform_1.overrideAttrs (old: rec {
            version = "1.17.2";
            src = prev.fetchFromGitHub {
              owner = "hashicorp";
              repo = "terraform";
              rev = "v${version}";
              hash = "sha256-3BAhqhFJISNV4d6tFDim2lx2um/wpfOhCd8+nVtyOsk=";
            };
            vendorHash = "sha256-7rWT9JG/X/IAqxqDGzMXNhACZEROY+DX7NZu6d/xeCQ=";
          });
        });

      nixpkgsFor = forAllSystems (system: import nixpkgs {
        inherit system;
        config.allowUnfree = true;
        overlays = [
          nur.overlays.default
          claudeCodeBinOverlay
          terraformOverlay
        ];
      });

      userInfo = {
        username = "looank";
        fullName = "looank";
        userEmail = "linkthedot@users.noreply.github.com";
        gpgKey = "";
      };

      mkSystemConfig = name: { hostName = name; computerName = name; };

      # Helper: build userConfig from system type
      mkUserConfig = { system }:
        let
          homeBase =
            if builtins.elem system [ "aarch64-darwin" "x86_64-darwin" ]
            then "/Users" else "/home";
        in
        userInfo // {
          homeDirectory = "${homeBase}/${userInfo.username}";
          dotfilesPath = "${homeBase}/${userInfo.username}/.dotfiles";
        };

      mkHome = { name, system }:
        let
          isDarwin = builtins.elem system [ "aarch64-darwin" "x86_64-darwin" ];
          osSpecificModules =
            if isDarwin then [
              ./modules/home/darwin.nix
            ] else [
              ./modules/home/linux.nix
            ];
        in
        home-manager.lib.homeManagerConfiguration {
          pkgs = nixpkgsFor.${system};
          modules = osSpecificModules ++ [
            ./modules/home/default.nix
            ./modules/machines/${name}/home.nix
          ];
          extraSpecialArgs = {
            inherit inputs;
            userConfig = mkUserConfig { inherit system; };
            systemConfig = mkSystemConfig name;
            sourceRoot = self;
          };
        };

      mkDarwinSystem = name:
        nix-darwin.lib.darwinSystem {
          system = "aarch64-darwin";
          modules = [
            ./modules/system/darwin/default.nix
            ./modules/machines/${name}/system.nix
          ];
          specialArgs = {
            inherit inputs;
            userConfig = mkUserConfig { system = "aarch64-darwin"; };
            systemConfig = mkSystemConfig name;
            sourceRoot = self;
          };
        };
    in
    {
      homeConfigurations = {
        "workmac" = mkHome { name = "macbook"; system = "aarch64-darwin"; };
        "looank" = mkHome { name = "loonkuter"; system = "x86_64-linux"; };
      };

      darwinConfigurations = {
        "workmac" = mkDarwinSystem "macbook";
      };

      nixosConfigurations = {
        "loonkuter" = nixpkgs.lib.nixosSystem {
          system = "x86_64-linux";
          modules = [
            nixos-wsl.nixosModules.default
            # ./modules/system/nixos/default.nix <- Clean this and switch to this default
            ./modules/machines/loonkuter/system.nix
            {
              nixpkgs.config.allowUnfree = true;
              nixpkgs.overlays = [ nur.overlays.default claudeCodeBinOverlay terraformOverlay ];
            }
          ];
          specialArgs = {
            inherit inputs;
            userConfig = mkUserConfig { system = "x86_64-linux"; };
            systemConfig = mkSystemConfig "loonkuter";
            sourceRoot = self;
          };
        };
      };
    };
}
