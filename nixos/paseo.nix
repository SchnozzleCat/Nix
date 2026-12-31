# Paseo (https://paseo.sh): daemon that runs the jailed pi and serves its
# sessions to the web/desktop/mobile clients. Web UI: http://localhost:6767
#
# Two layers of sandboxing:
#   - each pi runs in its own jail (lib/jailed-pi.nix), as in a terminal
#   - the daemon, its terminals and everything it spawns run in the outer
#     sandbox below. Needed because the daemon runs git and paseo.json scripts
#     in projects that jailed agents can edit (e.g. core.sshCommand in
#     .git/config), which would otherwise be a way out of the pi jail.
#
# The sandbox shares the host network, so the password still matters: it keeps
# jailed agents from logging in to the daemon.
{
  inputs,
  lib,
  config,
  pkgs,
  ...
}: let
  # Folders Paseo can see and edit.
  projectDirs = [
    "/home/linus/Repositories"
    "/home/linus/Worktrees"
  ];

  # (linus can't list /run/secrets, so the sandbox needs the names.)
  piSecrets = import ../lib/pi-secrets.nix;

  signing = pkgs.callPackage ../lib/paseo-signing.nix {};

  # Same identity as programs.git in home/linus.nix.
  gitConfig = pkgs.writeText "paseo-gitconfig" (lib.generators.toGitINI (signing.gitConfig
    // {
      user = {
        name = "SchnozzleCat";
        email = "linus@schnozzlecat.xyz";
      };
      filter.lfs = {
        clean = "${pkgs.git-lfs}/bin/git-lfs clean -- %f";
        smudge = "${pkgs.git-lfs}/bin/git-lfs smudge -- %f";
        process = "${pkgs.git-lfs}/bin/git-lfs filter-process";
        required = true;
      };
    }));

  # Paseo launches pi in $HOME to list models, and when resuming a session
  # whose folder is gone. The jail binds the cwd read-write, so use an empty
  # directory instead. (Not in ~/.cache, which the jail replaces.)
  paseo-pi = pkgs.writeShellApplication {
    name = "paseo-pi";
    text = ''
      dir="''${PWD%/}" # empty for /
      case "$HOME/" in
        "$dir"/*)
          mkdir -p /tmp/paseo-empty
          cd /tmp/paseo-empty
          ;;
      esac
      # The jailed pi from home-manager (home/linus.nix), via the service PATH.
      exec pi "$@"
    '';
  };

  # Allow-list sandbox: anything not bound here doesn't exist inside. Notably
  # absent: ~/.ssh, ~/.password-store, ~/.config, ~/.nixos, other /run/secrets,
  # /run/wrappers (sudo), the nix daemon, D-Bus, Wayland and the gpg-agent.
  # The separate PID namespace matters too: /proc/<pid>/root of any other
  # process of linus would lead straight back to the host's files.
  paseo-sandbox = pkgs.writeShellApplication {
    name = "paseo-sandbox";
    runtimeInputs = [pkgs.coreutils pkgs.findutils];
    text = ''
      run="$RUNTIME_DIRECTORY" # /run/paseo, private to linus
      args=()

      mkdir -p "$HOME/.pi" "$HOME/.claude" "$HOME/.cache/pi-jail" "$HOME/.cache/pi-instances"

      # The home-manager profile (pi etc.), resolved now: restart the service
      # to pick up a new home-manager generation.
      for profile in "$HOME/.nix-profile" "$HOME/.local/state/nix/profile"; do
        if [ -e "$profile" ]; then
          args+=(--ro-bind "$(readlink -f "$profile")" "$HOME/.nix-profile")
          break
        fi
      done

      for dir in ${lib.escapeShellArgs projectDirs}; do
        args+=(--bind "$dir" "$dir")
      done

      # /etc, with symlinks into the store replaced by plain files where the pi
      # jail looks. It would otherwise ask the nix database for their closure,
      # which doesn't exist in here, and end up without DNS and TLS. The rest
      # links to the real /etc so that e.g. resolv.conf updates come through.
      for path in /etc/*; do
        case "$path" in
          /etc/hosts | /etc/nsswitch.conf)
            args+=(--ro-bind "$(readlink -f "$path")" "$path")
            ;;
          /etc/ssl)
            while IFS= read -r -d "" file; do
              args+=(--ro-bind "$(readlink -f "$file")" "$file")
            done < <(find -L /etc/ssl -type f -print0)
            ;;
          *) args+=(--symlink "/run/host-etc/''${path#/etc/}" "$path") ;;
        esac
      done

      # Only pi's own keys, not the other secrets. Copied, not bound: every
      # rebuild replaces the files in /run/secrets, and the pi jail can't bind
      # a deleted file again.
      for secret in ${lib.escapeShellArgs (map (name: config.sops.secrets.${name}.path) piSecrets)}; do
        if [ -r "$secret" ]; then
          exec {fd}<"$secret"
          args+=(--perms 0400 --file "$fd" "$secret")
        fi
      done

      # GPU rendering (e.g. Godot via pkgs/virtual-display). Only the render
      # nodes: card* could control the displays.
      for node in /dev/dri/renderD*; do
        [ -e "$node" ] && args+=(--dev-bind "$node" "$node")
      done

      # XDG_RUNTIME_DIR: the daemon puts the socket for the `paseo` CLI there.
      # Bound at the same path so the CLI also works from the host.
      exec ${lib.getExe pkgs.bubblewrap} \
        --unshare-user --unshare-pid --unshare-ipc --unshare-cgroup \
        --proc /proc \
        --dev /dev \
        --tmpfs /tmp \
        --ro-bind /nix/store /nix/store \
        --ro-bind /etc /run/host-etc \
        --ro-bind ${pkgs.bash}/bin/sh /bin/sh \
        --ro-bind ${pkgs.coreutils}/bin/env /usr/bin/env \
        --ro-bind "$(readlink -f /run/current-system)" /run/current-system \
        --ro-bind-try /sys/dev /sys/dev \
        --ro-bind-try /sys/devices /sys/devices \
        --ro-bind-try /run/systemd/resolve /run/systemd/resolve \
        --ro-bind-try /run/agent-podman /run/agent-podman \
        --ro-bind-try ${signing.dir} ${signing.dir} \
        --setenv ${signing.envVar} 1 \
        --bind "$run" "$run" \
        --setenv XDG_RUNTIME_DIR "$run" \
        --tmpfs "$HOME" \
        --bind "$HOME/.paseo" "$HOME/.paseo" \
        --bind "$HOME/.pi" "$HOME/.pi" \
        --bind "$HOME/.claude" "$HOME/.claude" \
        --bind-try "$HOME/.claude.json" "$HOME/.claude.json" \
        --bind "$HOME/.cache/pi-jail" "$HOME/.cache/pi-jail" \
        --bind "$HOME/.cache/pi-instances" "$HOME/.cache/pi-instances" \
        --bind-try "$HOME/.local/share/godot" "$HOME/.local/share/godot" \
        --bind-try "$HOME/.config/godot" "$HOME/.config/godot" \
        --ro-bind ${gitConfig} "$HOME/.config/git/config" \
        "''${args[@]}" \
        --chdir "$HOME" \
        -- "$@"
    '';
  };
in {
  imports = [inputs.paseo.nixosModules.paseo];

  # Max. 72 bytes. Generate with e.g. `openssl rand -hex 24`.
  sops.secrets =
    {
      paseo-password = {};
      # Private half of the signing key, see lib/paseo-signing.nix.
      paseo-signing-key = {
        owner = "linus";
        restartUnits = ["paseo-signing.service"];
      };
    }
    # Copied into the sandbox at start, so restart to pick up new ones.
    // lib.genAttrs piSecrets (_: {restartUnits = ["paseo.service"];});
  sops.templates."paseo-env" = {
    content = ''
      PASEO_PASSWORD=${config.sops.placeholder.paseo-password}
    '';
    restartUnits = ["paseo.service"];
  };

  # ssh-agent only talks to its own user, hence linus.
  systemd.services.paseo-signing = {
    description = "SSH agent holding the commit signing key for Paseo";
    wantedBy = ["multi-user.target"];
    environment.SSH_AUTH_SOCK = signing.socket;
    serviceConfig = {
      User = "linus";
      Group = "users";
      RuntimeDirectory = baseNameOf signing.dir;
      RuntimeDirectoryMode = "0700";
      # Paseo's sandbox has the directory bound, so keep it across restarts.
      RuntimeDirectoryPreserve = true;
      ExecStartPre = "${pkgs.coreutils}/bin/rm -f ${signing.socket}";
      # -P: clients may not make the agent load PKCS#11 libraries.
      ExecStart = "${pkgs.openssh}/bin/ssh-agent -D -P none -a ${signing.socket}";
      ExecStartPost = pkgs.writeShellScript "paseo-signing-add-key" ''
        for _ in $(${pkgs.coreutils}/bin/seq 50); do
          [ -S ${signing.socket} ] && break
          ${pkgs.coreutils}/bin/sleep 0.1
        done
        exec ${pkgs.openssh}/bin/ssh-add -q ${config.sops.secrets.paseo-signing-key.path}
      '';
      Restart = "on-failure";
      NoNewPrivileges = true;
      PrivateNetwork = true;
      ProtectHome = true;
      ProtectSystem = "strict";
    };
  };

  systemd.services.paseo = {
    wants = ["paseo-signing.service"];
    after = ["paseo-signing.service"];
  };
  systemd.services.paseo.serviceConfig = {
    EnvironmentFile = config.sops.templates."paseo-env".path;
    ExecStart = lib.mkForce "${lib.getExe paseo-sandbox} ${config.services.paseo.package}/bin/paseo-server --no-relay";
    RuntimeDirectory = "paseo";
    RuntimeDirectoryMode = "0700";
    NoNewPrivileges = true;
  };

  # Reachable from the home network. That includes WireGuard clients: the Pi
  # masquerades them (wg0 in hosts/rpi5/server.nix), so they arrive from its
  # address.
  networking.firewall.extraCommands = ''
    iptables -A nixos-fw -p tcp -s 192.168.200.0/24 --dport 6767 -j nixos-fw-accept
  '';

  services.paseo = {
    enable = true;
    # Run as linus for the pi login, sessions and projects. State: ~/.paseo
    user = "linus";
    group = "users";

    # Local, plus the LAN address for other devices (firewall rule above).
    # The first address has to exist at startup, the others are retried.
    environment.PASEO_LISTEN = "127.0.0.1:6767,192.168.200.20:6767";
    # No connection through Paseo's hosted relay (--no-relay in ExecStart above).
    relay.enable = false;

    # Overwrites ~/.paseo/config.json on every start, so settings changed in
    # the UI don't survive a restart.
    settings = {
      version = 1;
      features.webUi.enabled = true;
      # These tools run in the daemon (e.g. create_terminal), so they would let
      # a jailed agent run commands outside its own jail.
      daemon.tools.enabled = false;
      worktrees.root = "/home/linus/Worktrees";
      agents.providers =
        # The other built-in agents would run without the pi jail.
        lib.genAttrs ["claude" "codex" "copilot" "opencode" "omp"] (_: {enabled = false;})
        // {pi.command = [(lib.getExe paseo-pi)];};
    };
  };
}
