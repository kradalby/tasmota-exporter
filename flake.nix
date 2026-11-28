{
  description = "tasmota-exporter";

  # Inputs are tack pins (.tack/pins.toml); `tack update` moves them.
  outputs =
    { self, ... }@args:
    let
      inputs = (import ./.tack) { overrides = args.tackOverrides or { }; };
      inherit (inputs) nixpkgs flake-utils flake-checks;
      tasmota-exporterVersion = if (self ? shortRev) then self.shortRev else "dev";
      vendorHash = "sha256-Wx3ZE8E2SsAtIQxTRFnfDJ4NFmEaBAEfgLfl6biUuJA=";

      # The `go` pin (go.dev's newest release) built with nixpkgs' recipe for
      # its major, so the patches fit; stable's go_latest lags a major.
      goToolchain = pkgs: rec {
        go =
          let
            major = builtins.replaceStrings [ "." ] [ "_" ] (
              pkgs.lib.versions.majorMinor inputs._meta.go.version
            );
          in
          (pkgs."go_${major}" or pkgs.go_latest).overrideAttrs {
            inherit (inputs._meta.go) version;
            src = inputs.go;
          };
        buildGoModule = pkgs.callPackage "${pkgs.path}/pkgs/build-support/go/module.nix" { inherit go; };
      };

      # Dev tools must match the compiler they work on. Only the Go args each
      # package takes are swapped; a builder pinned to an older major stays.
      devTools =
        final: prev:
        let
          tc = goToolchain final;
          major = builtins.replaceStrings [ "." ] [ "" ] (prev.lib.versions.majorMinor tc.go.version);
          withGo =
            pkg:
            pkg.override (
              args:
              builtins.intersectAttrs args {
                inherit (tc) go buildGoModule;
                buildGoLatestModule = tc.buildGoModule;
                "buildGo${major}Module" = tc.buildGoModule;
              }
            );
        in
        prev.lib.genAttrs [ "gopls" "gotools" "gofumpt" "golangci-lint" ] (n: withGo prev.${n});
    in
    {
      overlays.default = final: _: {
        tasmota-exporter = (goToolchain final).buildGoModule {
          pname = "tasmota-exporter";
          version = tasmota-exporterVersion;
          src = final.nix-gitignore.gitignoreSource [ ] ./.;

          subPackages = [ "cmd/tasmota-exporter" ];

          inherit vendorHash;
        };
      };
    }
    # eachDefaultSystem still lists x86_64-darwin, which nixpkgs 26.11 dropped:
    # evaluating any output for it throws.
    // flake-utils.lib.eachSystem [ "x86_64-linux" "aarch64-linux" "aarch64-darwin" ] (
      system:
      let
        pkgs = import nixpkgs {
          overlays = [
            self.overlays.default
            devTools
          ];
          inherit system;
        };
        inherit (goToolchain pkgs) go;
        fc = flake-checks.lib;
        common = {
          inherit pkgs;
          root = ./.;
          pname = "tasmota-exporter";
          version = tasmota-exporterVersion;
          inherit vendorHash;
          goPkg = go;
        };
      in
      {
        # `nix develop`
        devShells.default = pkgs.mkShell {
          buildInputs = with pkgs; [
            git
            go
            gopls
            gofumpt
            golangci-lint
            prek
            entr
          ];
        };

        formatter = fc.formatter common;

        # `nix flake check`
        checks = {
          build = fc.goBuild common;
          gotest = fc.goTest common;
          golangci-lint = fc.goLint common;
          formatting = fc.goFormat common;
        };

        # `nix build`
        packages = with pkgs; {
          inherit tasmota-exporter;
          default = tasmota-exporter;
        };

        # `nix run`
        apps =
          let
            # mkApp drops meta, and `nix flake check` warns on apps without it.
            app = flake-utils.lib.mkApp { drv = pkgs.tasmota-exporter; } // {
              meta.description = "Run the Tasmota Prometheus exporter";
            };
          in
          {
            tasmota-exporter = app;
            default = app;
          };
      }
    )
    // {
      nixosModules.default =
        {
          pkgs,
          lib,
          config,
          ...
        }:
        let
          cfg = config.services.tasmota-exporter;
        in
        {
          options = with lib; {
            services.tasmota-exporter = {
              enable = mkEnableOption "Enable tasmota-exporter";

              package = mkOption {
                type = types.package;
                description = ''
                  tasmota-exporter package to use
                '';
                default = pkgs.tasmota-exporter;
              };

              listenAddr = mkOption {
                type = types.str;
                default = ":9090";
              };
            };
          };
          config = lib.mkIf cfg.enable {
            systemd.services.tasmota-exporter = {
              enable = true;
              script = ''
                export TASMOTA_EXPORTER_LISTEN_ADDR=${cfg.listenAddr}
                ${cfg.package}/bin/tasmota-exporter
              '';
              wantedBy = [ "multi-user.target" ];
              after = [ "network-online.target" ];
              wants = [ "network-online.target" ];
              serviceConfig = {
                DynamicUser = true;
                Restart = "always";
                RestartSec = "15";
              };
              path = [ cfg.package ];
            };
          };
        };
    };
}
