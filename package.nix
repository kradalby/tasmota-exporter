# callPackage-style, so `.override { buildGoModule = …; }` swaps the Go.
{ lib, buildGoModule }:
buildGoModule {
  pname = "tasmota-exporter";
  version = "0-unstable-2026-12-01";
  src = lib.fileset.toSource {
    root = ./.;
    fileset = lib.fileset.unions [
      ./go.mod
      ./go.sum
      (lib.fileset.fileFilter (f: f.hasExt "go") ./cmd)
    ];
  };
  vendorHash = "sha256-Wx3ZE8E2SsAtIQxTRFnfDJ4NFmEaBAEfgLfl6biUuJA=";
  subPackages = [ "cmd/tasmota-exporter" ];
  meta = {
    description = "Prometheus exporter for Tasmota devices";
    mainProgram = "tasmota-exporter";
  };
}
