{
  description = "tasmota-exporter";

  # Inputs are tack pins (.tack/pins.toml); `tack update` moves them.
  # Placeholders so plain flakes can `follows` them (manic-systems/tack#260).
  inputs = {
    empty = {
      url = "file+https://raw.githubusercontent.com/NixOS/nixpkgs/619c39f6eac5d1ed6b8f073a9414baf7034b2356/nixos/tests/empty-file";
      flake = false;
    };
    nixpkgs.follows = "empty";
    go.follows = "empty";
    flake-utils.follows = "empty";
  };

  outputs =
    { self, ... }@args:
    let
      inputs = (import ./.tack) {
        overrides = args.tackOverrides or { };
        flakeInputs = args;
      };
      inherit (inputs) nixpkgs flake-utils kranix;
      kn = kranix.lib;
      callApp = pkgs: kn.callGoApp pkgs inputs.go ./package.nix { };
      common = pkgs: {
        inherit pkgs;
        root = ./.;
        pname = "tasmota-exporter";
        vendorHash = "sha256-Wx3ZE8E2SsAtIQxTRFnfDJ4NFmEaBAEfgLfl6biUuJA=";
        goSource = inputs.go;
        package = callApp pkgs;
      };
    in
    {
      overlays.default = final: _: {
        tasmota-exporter = callApp final;
      };
    }
    # eachDefaultSystem still lists x86_64-darwin, which nixpkgs 26.11 dropped:
    # evaluating any output for it throws.
    // flake-utils.lib.eachSystem [ "x86_64-linux" "aarch64-linux" "aarch64-darwin" ] (
      system:
      let
        pkgs = nixpkgs.legacyPackages.${system};
        c = common pkgs;
        tasmota-exporter = c.package;
      in
      {
        # `nix develop`
        devShells.default = pkgs.mkShell {
          buildInputs =
            (with kn.goDevTools c; [
              go
              gopls
              gofumpt
              golangci-lint
            ])
            ++ (with pkgs; [
              git
              prek
              entr
            ]);
        };

        formatter = kn.formatter c;

        # `nix flake check`
        checks = {
          build = tasmota-exporter;
          golangci-lint = kn.goLint c;
          formatting = kn.goFormat c;
        };

        # `nix build`
        packages = {
          inherit tasmota-exporter;
          default = tasmota-exporter;
        };

        # `nix run`
        apps =
          let
            # mkApp drops meta, and `nix flake check` warns on apps without it.
            app = flake-utils.lib.mkApp { drv = tasmota-exporter; } // {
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
                default = callApp pkgs;
                defaultText = literalExpression "tasmota-exporter built with this flake's Go";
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
