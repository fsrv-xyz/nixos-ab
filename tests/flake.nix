{
  inputs = {
    nixpkgs-2605.url = "github:NixOS/nixpkgs/nixos-26.05";
    nixpkgs-2611.url = "github:NixOS/nixpkgs/nixos-26.11";
    nixos-ab.url = "path:..";
  };

  outputs =
    inputs@{ nixos-ab, ... }:
    let
      releases = builtins.filter (input: builtins.match "nixpkgs-.*" input != null) (
        builtins.attrNames inputs
      );
      oldest = inputs.${builtins.head releases};
      inherit (oldest) lib;
      checksFor =
        nixpkgs:
        let
          pkgs = nixpkgs.legacyPackages.x86_64-linux;
          image =
            module:
            (nixos-ab.lib.mkImages nixpkgs {
              ab = {
                imports = [ module ];
                nixpkgs.hostPlatform = "x86_64-linux";
              };
            }).nixosConfigurations.ab;
          tools = pkgs.callPackage "${nixos-ab}/tools/package.nix" { };
          rejects =
            version:
            builtins.any (a: !a.assertion) (image { system.image.version = version; }).config.assertions;
        in
        {
          ab = pkgs.testers.runNixOSTest {
            imports = [ ./ab.nix ];
            defaults.imports = [ nixos-ab.nixosModules.default ];
          };
          switch = pkgs.testers.runNixOSTest {
            imports = [ ./switch.nix ];
            defaults.imports = [ nixos-ab.nixosModules.default ];
          };
          state-plain = pkgs.testers.runNixOSTest {
            imports = [ ./state-plain.nix ];
            defaults.imports = [ nixos-ab.nixosModules.default ];
          };
          install-host = pkgs.testers.runNixOSTest {
            imports = [ ./install-host.nix ];
            nodes.client.environment.systemPackages = [ tools ];
            nodes.device.imports = [ nixos-ab.nixosModules.default ];
            nodes.updated.imports = [ nixos-ab.nixosModules.default ];
            nodes.switched.imports = [ nixos-ab.nixosModules.default ];
            nodes.cut.imports = [ nixos-ab.nixosModules.default ];
            nodes.unhealthy.imports = [ nixos-ab.nixosModules.default ];
          };
          new-host = pkgs.callPackage ./new-host.nix { new-host = tools; };
          hosts =
            let
              images = nixos-ab.lib.mkImages nixpkgs (
                nixos-ab.lib.hosts ./hosts [ { nixpkgs.hostPlatform = "x86_64-linux"; } ]
              );
            in
            assert
              builtins.attrNames images.nixosConfigurations == [ "a" ]
              && images.nixosConfigurations.a.config.system.image.id == "a";
            pkgs.emptyFile;
          image-version =
            assert rejects "1" && !rejects null;
            pkgs.emptyFile;
          # nixpkgs warns when system.stateVersion stays at its option default
          state-version =
            assert
              (image { }).options.system.stateVersion.highestPrio < (nixpkgs.lib.mkOptionDefault { }).priority;
            pkgs.emptyFile;
        };
      upgrades = lib.zipListsWith (
        older: newer:
        lib.nameValuePair "upgrade${lib.removePrefix "nixpkgs" older}${lib.removePrefix "nixpkgs" newer}" (
          inputs.${older}.legacyPackages.x86_64-linux.testers.runNixOSTest {
            imports = [
              (import ./upgrade.nix {
                inherit nixos-ab;
                newer = inputs.${newer}.legacyPackages.x86_64-linux;
              })
            ];
            defaults.imports = [ nixos-ab.nixosModules.default ];
          }
        )
      ) releases (lib.tail releases);
    in
    {
      # the tools CI lints with
      legacyPackages.x86_64-linux = oldest.legacyPackages.x86_64-linux;
      checks.x86_64-linux =
        lib.mergeAttrsList (
          map (
            input:
            lib.mapAttrs' (check: lib.nameValuePair "${check}${lib.removePrefix "nixpkgs" input}") (
              checksFor inputs.${input}
            )
          ) releases
        )
        // lib.listToAttrs upgrades;
    };
}
