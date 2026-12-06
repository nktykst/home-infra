{
  description = "home (Ubuntu) の Nix 基盤: harmonia キャッシュ、GC。研究用サーバーとは独立";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.05";

  outputs =
    { self, nixpkgs }:
    let
      system = "x86_64-linux";
      pkgs = nixpkgs.legacyPackages.${system};
      nixBin = "/nix/var/nix/profiles/default/bin";

      harmoniaToml = (pkgs.formats.toml { }).generate "harmonia.toml" {
        bind = "127.0.0.1:5080"; # systemd socket が受ける。tailnet へは tailscale serve で公開
        workers = 4;
        max_connection_rate = 256;
        priority = 45; # cache.nixos.org (40) を先に引き、無いものを home から
      };

      # nixpkgs の services.harmonia モジュールを Ubuntu 用の素の unit に写したもの
      units = pkgs.runCommand "life-infra-units" { } ''
        mkdir -p $out
        cat > $out/harmonia.socket <<UNIT
        [Unit]
        Description=harmonia binary cache socket (life-infra)
        [Socket]
        ListenStream=127.0.0.1:5080
        [Install]
        WantedBy=sockets.target
        UNIT

        cat > $out/harmonia.service <<UNIT
        [Unit]
        Description=harmonia binary cache (life-infra)
        Requires=harmonia.socket
        After=harmonia.socket nix-daemon.service
        [Service]
        Environment=CONFIG_FILE=${harmoniaToml}
        Environment=SIGN_KEY_PATHS=%d/homecache-1
        Environment=HOME=/run/harmonia
        Environment=PATH=${nixBin}
        ExecStart=${pkgs.harmonia}/bin/harmonia-cache
        LoadCredential=homecache-1:/var/lib/life-infra/nix/homecache-1.sec
        DynamicUser=true
        Type=notify
        WatchdogSec=15
        Restart=on-failure
        RuntimeDirectory=harmonia
        UMask=0066
        PrivateNetwork=true
        RestrictAddressFamilies=AF_UNIX
        IPAddressDeny=any
        PrivateTmp=true
        PrivateDevices=true
        NoNewPrivileges=true
        ProtectSystem=strict
        ProtectHome=true
        CapabilityBoundingSet=
        SystemCallArchitectures=native
        LimitNOFILE=65536
        UNIT

        cat > $out/nix-gc-life-infra.service <<UNIT
        [Unit]
        Description=Nix GC (30 日より古い世代を削除)
        [Service]
        Type=oneshot
        ExecStart=${nixBin}/nix-collect-garbage --delete-older-than 30d
        UNIT

        cat > $out/nix-gc-life-infra.timer <<UNIT
        [Unit]
        Description=週 1 回の Nix GC (日曜 12:00。夜間は電源オフなので日中)
        [Timer]
        OnCalendar=Sun 12:00
        Persistent=true
        [Install]
        WantedBy=timers.target
        UNIT
      '';
    in
    {
      packages.${system} = {
        inherit units;
        harmonia = pkgs.harmonia;
        default = units;
      };
      formatter.${system} = pkgs.nixfmt;
    };
}
