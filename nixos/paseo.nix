# Paseo (https://paseo.sh): daemon that runs the jailed pi and serves its
# sessions to the web/desktop/mobile clients. Web UI: http://localhost:6767
#
# The daemon itself is NOT jailed: anyone who can log in to it gets terminals
# and file access as linus. The pi jail shares the host network, so it can
# reach the port too; the password is what keeps jailed agents out.
{
  inputs,
  lib,
  config,
  pkgs,
  ...
}: let
  # Paseo launches pi in $HOME to list models, and when resuming a session
  # whose folder is gone. The jail binds the cwd read-write, which would expose
  # all of $HOME, so use an empty directory instead.
  paseo-pi = pkgs.writeShellApplication {
    name = "paseo-pi";
    text = ''
      dir="''${PWD%/}" # empty for /
      case "$HOME/" in
        "$dir"/*)
          mkdir -p "$HOME/.cache/paseo-pi/empty"
          cd "$HOME/.cache/paseo-pi/empty"
          ;;
      esac
      # The jailed pi from home-manager (home/linus.nix), via the service PATH.
      exec pi "$@"
    '';
  };
in {
  imports = [inputs.paseo.nixosModules.paseo];

  # Max. 72 bytes. Generate with e.g. `openssl rand -hex 24`.
  sops.secrets.paseo-password = {};
  sops.templates."paseo-env" = {
    content = ''
      PASEO_PASSWORD=${config.sops.placeholder.paseo-password}
    '';
    restartUnits = ["paseo.service"];
  };
  systemd.services.paseo.serviceConfig.EnvironmentFile = config.sops.templates."paseo-env".path;

  services.paseo = {
    enable = true;
    # Run as linus for the pi login, sessions and projects. State: ~/.paseo
    user = "linus";
    group = "users";

    # Local only for now, and no connection through Paseo's hosted relay.
    listenAddress = "127.0.0.1";
    relay.enable = false;

    # Overwrites ~/.paseo/config.json on every start, so settings changed in
    # the UI don't survive a restart.
    settings = {
      version = 1;
      features.webUi.enabled = true;
      # These tools run in the daemon (e.g. create_terminal), so they would let
      # a jailed agent run commands on the host.
      daemon.tools.enabled = false;
      agents.providers =
        # The other built-in agents would run without a jail.
        lib.genAttrs ["claude" "codex" "copilot" "opencode" "omp"] (_: {enabled = false;})
        // {pi.command = [(lib.getExe paseo-pi)];};
    };
  };
}
