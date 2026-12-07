# an image updates to one of a newer release, and from there to one of its own release
{ nixos-ab, newer }:
{ pkgs, ... }:
let
  provisionedDisk = import ./provisioned-disk.nix { inherit pkgs; };
  build = n: {
    imports = [ ./image.nix ];
    environment.etc."ab-build".text = toString n;
  };
  v2 =
    (newer.testers.runNixOSTest {
      name = "upgrade-v2";
      defaults.imports = [ nixos-ab.nixosModules.default ];
      nodes.v2 = build 2;
      testScript = "";
    }).nodes.v2;
  # 9p hands symlinks to the guest unresolved, so the share needs real files
  artifacts =
    nodes:
    pkgs.runCommand "upgrade-artifacts" { } ''
      mkdir $out
      cp -rL ${v2.system.build.release}/update $out/v2
      cp -rL ${nodes.v3.system.build.release}/update $out/v3
    '';
in
{
  name = "upgrade";
  globalTimeout = 900;

  nodes.v1 =
    { nodes, ... }:
    {
      imports = [ (build 1) ];
      virtualisation.qemu.options = [
        "-virtfs local,path=${artifacts nodes},mount_tag=artifacts,security_model=none,readonly=on"
      ];
    };
  nodes.v3 = build 3;

  testScript =
    { nodes, ... }:
    ''
      import json
      import os
      import subprocess
      import tempfile

      ${provisionedDisk nodes.v1}

      def update(version, release):
          v1.succeed("mount --mkdir -t 9p -o trans=virtio,ro artifacts /mnt")
          assert f"as ab_{version}" in v1.succeed(f"ab-update /mnt/v{version}")
          v1.reboot()
          v1.wait_for_unit("multi-user.target")
          booted = v1.succeed("cat /etc/ab-build")
          assert booted == str(version), f"booted build {booted}"
          assert v1.succeed(". /etc/os-release; echo $VERSION_ID").strip() == release
          v1.wait_for_unit("systemd-bless-boot.service")

      v1.start(allow_reboot=True)
      v1.wait_for_unit("multi-user.target")

      with subtest("update to an image of the newer release"):
          update(2, "${v2.system.nixos.release}")

      # systemd-boot must order by the image number, not by the newer release's VERSION
      with subtest("update back to an image of the older release"):
          update(3, "${nodes.v3.system.nixos.release}")
    '';
}
