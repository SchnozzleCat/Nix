{
  inputs,
  outputs,
  lib,
  config,
  pkgs,
  master,
  ...
}: let
  app-browser = "${pkgs.brave}/bin/brave";
  # Combined .NET SDKs. The real runtime tree (host/fxr, shared, packs, ...)
  # lives at "${dotnet}/share/dotnet" (see nixpkgs' combine-packages.nix).
  # DOTNET_ROOT must point there because framework-dependent apphost binaries
  # are exec'd *around* dotnet (e.g. `aspire run` spawns the AppHost directly,
  # so the bin/dotnet wrapper's env never reaches it).
  dotnet = with pkgs.dotnetCorePackages;
    combinePackages [
      sdk_8_0
      sdk_9_0
      sdk_10_0
      sdk_11_0
    ];
  # Declarative agent skills, linked at ~/.agents/skills. Also passed to
  # makeJailedPi (agentSkills) so the jailed default pi ro-binds the same
  # bundle into its sandbox -- the jail's runtime closure never includes
  # ~/.agents on its own, so without this pi's skill discovery finds
  # nothing inside the sandbox.
  agent-skills = pkgs.symlinkJoin {
    name = "agent-skills";
    paths = [./config/skills] ++ import ./config/remote-agent-skills.nix {inherit pkgs;};
  };
in {
  imports = [
    ./home.nix
    ./terminal.nix
  ];

  wayland.windowManager.hyprland = {
    enable = true;
    configType = "lua";
    settings = {};
    extraConfig = import ./config/hyprland.lua.nix {inherit config pkgs;};
  };

  nixpkgs.config.android_sdk.accept_license = true;

  services.blueman-applet.enable = true;

  gtk = {
    enable = true;
    gtk2.extraConfig = ''
      gtk-error-bell = 0
      gtk-enable-event-sounds=0
      gtk-enable-input-feedback-sounds=0
    '';
    gtk3.extraConfig = {
      gtk-error-bell = 0;
      gtk-enable-event-sounds = 0;
      gtk-enable-input-feedback-sounds = 0;
    };
    gtk4.extraConfig = {
      gtk-error-bell = 0;
      gtk-enable-event-sounds = 0;
      gtk-enable-input-feedback-sounds = 0;
    };
    # theme = {
    #   package = pkgs.layan-gtk-theme;
    #   name = "Layan-Dark";
    # };
    cursorTheme = {
      package = pkgs.bibata-cursors;
      name = "Bibata-Modern-Classic";
      size = 1;
    };
  };

  nixpkgs.config.permittedInsecurePackages = [
  ];

  xdg.desktopEntries.oryx = {
    name = "Oryx";
    exec = "${app-browser} --app=https://configure.zsa.io/voyager/layouts/default/latest/0/";
  };

  xdg.desktopEntries.m8webview = {
    name = "M8 Web View";
    exec = "${app-browser} --app=https://derkyjadex.github.io/M8WebDisplay/";
  };

  # Token is resolved from pass at launch so it never lands in the store.
  xdg.desktopEntries.aspire-dashboard = {
    name = "Aspire Dashboard";
    exec = toString (pkgs.writeShellScript "aspire-dashboard" ''
      token="$(${pkgs.pass}/bin/pass show aspiredashboardtoken | head -n1)"
      exec ${app-browser} --app="https://localhost:17078/login?t=$token"
    '');
  };

  home.file.".agents/skills" = {
    source = agent-skills;
    recursive = true;
  };

  programs.looking-glass-client.enable = true;

  home.file.".pi/permission.settings.json".text = ''
    {
      "defaultMode": "ask",
      "allow": ["read", "bash(git *)"],
      "deny": ["bash(rm -rf *)"],
      "ask": ["write", "edit"],
      "keybindings": {
        "autoAcceptEdits": "ctrl+shift+a"
      }
    }
  '';

  # pi instance reporter: every running pi process writes its state
  # (working / done / waiting for input) to ~/.cache/pi-instances/<pid>.json,
  # which the Noctalia "linus/pi-instances" plugin (home/linus-desktop.nix)
  # reads for the bar widget light + details panel. Installed into pi's
  # global auto-discovery location, so TUI, RPC and jailed (bwrap binds
  # ~/.pi read-write) pi processes all load it. ~ (bwrap --clearenv) means
  # XDG_CACHE_HOME is unset inside the jail, so both jailed and unjailed
  # instances resolve the same ~/.cache/pi-instances directory. Overrides:
  # PI_INSTANCES_STATE_DIR (see the extension source).
  #
  # `.text` (a real file), NOT `.source` (a symlink): the default `pi` is the
  # bwrap jail (pkgs.makeJailedPi), which bind-mounts only the store paths in
  # its own runtime closure. A home-manager `.source` symlink points into
  # /nix/store/...-home-manager-files, which is NOT in that closure, so inside
  # the jail the symlink dangles and pi's extension discovery silently skips
  # it (statSync fails -> continue). Same reason `.pi/permission.settings.json`
  # above uses `.text`. ~/.pi is bind-mounted read-write, so a real file here
  # is visible (and hot-reloadable via /reload) in jailed and unjailed pi.
  home.file.".pi/agent/extensions/instance-report.ts".text =
    builtins.readFile ./config/pi/agent/extensions/instance-report.ts;

  # MCP servers for pi.
  #
  # Material Maker: MaterialMCP (stdio) talks to the bridge inside the running
  # Material Maker window; see the material_maker_2 bind in the jail below.
  #
  # Blockbench (pi's native MCP support reads the global
  # <agent-dir>/mcp.json). The jasonjgardner/blockbench-mcp-plugin runs the
  # MCP server (streamable HTTP) inside the Blockbench desktop app, so
  # there is nothing to package: just point at it. Load the plugin in
  # Blockbench via File > Plugins > Load Plugin from URL:
  #   https://jasonjgardner.github.io/blockbench-mcp-plugin/mcp.js
  # (port/endpoint: Settings > General > MCP Server Port / Endpoint;
  # defaults :3000/bb-mcp). The jail shares the host network, so localhost
  # is reachable.
  #
  # Written as a REAL file by an activation step, NOT via home.file (even
  # `.text` creates a symlink into home-manager-files, which isn't in the
  # jail's closure and dangles inside the bwrap sandbox).
  home.activation.piMcpConfig = lib.hm.dag.entryAfter ["writeBoundary"] ''
    run mkdir -p "$HOME/.pi/agent"
    run rm -f "$HOME/.pi/agent/mcp.json"
    run install -m 644 ${pkgs.writeText "pi-mcp.json" (builtins.toJSON {
      mcpServers = {
        blockbench.url = "http://localhost:3000/bb-mcp";
        material-maker.command = "MaterialMCP";
      };
    })} "$HOME/.pi/agent/mcp.json"
  '';

  home = {
    username = "linus";
    homeDirectory = "/home/linus";
    sessionVariables = {
      EDITOR = "nvim";
      TZDIR = "/etc/zoneinfo";
      # Lets framework-dependent apphost binaries (aspire AppHost, dotnet
      # test host, ...) find the runtimes in the combined SDK tree.
      DOTNET_ROOT = "${dotnet}/share/dotnet";
    };
    packages = with pkgs; [
      # Jailed pi coding agent (bwrap sandbox, see lib/jailed-pi.nix).
      # The default `pi` invocation runs the jail's default package set.
      # `extensionPackages` loads the pi extensions via `pi -e` so they're
      # available in every session without editing settings.json. The
      # specs (and their pinned revs/hashes) live in
      # home/config/pi-extensions.nix -- the neovim extraPlugins pattern;
      # pkgs.buildPiExtension (lib/pi-extension.nix) builds them.
      # Currently: agentic-af (context, fetch, web-search, rules,
      # with the pi.nvim-only `permission` and redundant `mcp` extensions pruned) and
      # earendil-works/pi-claude-code (Claude Code subscription provider;
      # spawns the real `claude` CLI, provided below as nixpkgs
      # `claude-code` -- an autoPatchelfed official bun binary; login
      # state persists via the ~/.claude rw-bind in lib/jailed-pi.nix).
      (pkgs.makeJailedPi {
        agentSkills = agent-skills;
        # Containers (Testcontainers) via the unprivileged agent-podman user.
        hostPodmanSocket = "isolated";
        # Separate fine-grained PAT for the agent's `gh`; the host's own `gh`
        # (home/terminal.nix) keeps using the `github` pass entry.
        githubTokenPass = "github-agent";
        # Same identity as programs.git below; signing goes through a
        # sign-only gpg-agent proxy (see gitJailOptions in lib/jailed-pi.nix).
        gitIdentity = {
          inherit (config.programs.git.settings.user) name email;
          signingKey = config.programs.git.signing.key;
          signByDefault = config.programs.git.signing.signByDefault;
        };
        extensionPackages = map (
          p:
            if p ? pkg
            then p.pkg
            else pkgs.buildPiExtension p
        ) (import ./config/pi-extensions.nix {inherit pkgs inputs;});
        # Aspire CLI (inputs.aspire-cli, see flake.nix): self-contained
        # binary auto-patched against icu/openssl/zlib/stdenv.cc.lib --
        # runtime libs the jail's commonPkgs already expose, so pi can
        # `aspire run/publish/etc.` inside the sandbox.
        extraPkgs =
          [
            inputs.aspire-cli.packages.${pkgs.stdenv.hostPlatform.system}.default
            # lumiere CLI for the /lumiere extension (home/config/pi-extensions.nix)
            # and its `lumiere thread reply` / lumiere_reply tool.
            pkgs.lumiere
            # MCP server for Material Maker (piMcpConfig above)
            pkgs.material-mcp
            # GUI programs + screenshots without the real desktop
            pkgs.virtual-display
            # The configured nixvim (plugins, keymaps, LSPs) so pi's
            # external-editor key (Ctrl+G) opens the prompt in it.
            config.programs.nixvim.build.package
          ]
          # The custom godot fork itself: the exact editor derivation the
          # home module installs on the host (identical rev + Tracy flags to
          # the NuGet packages wired via nugetPackages below), put on the
          # jail's PATH so pi can run the engine inside the sandbox
          # (`godot --headless` project import/validation, --export-release
          # against the NuGet-restored SDK, custom build scripts). pulls the
          # editor's runtime closure into every pi session -- see the
          # closure-cost notes in lib/jailed-pi.nix.
          ++ lib.optionals config.programs.godot4-mono-schnozzlecat.enable [
            config.programs.godot4-mono-schnozzlecat.editorPackage
          ];
        # Editor data + export templates live on the HOST home
        # (~/.local/share/godot/{editor/*,export_templates/*}, populated by
        # the home module), which the jail's ephemeral $HOME does not
        # expose. Bind the fork's data directory in read-write (the
        # in-jail editor writes its own state into it) -- --bind-try
        # tolerates it not existing yet (pre-activation, or module
        # disabled). Parent dirs are created at runtime like
        # agentSkillsJailOptions does for ~/.agents: bwrap processes mounts
        # in argument order, and the runtime args run after the static
        # ones (see lib/jailed-pi.nix).
        extraCombinators =
          # pi's external editor falls back to $VISUAL/$EDITOR.
          (with (inputs.jail-nix.lib.init pkgs).combinators; [
            (set-env "EDITOR" "nvim")
            (set-env "VISUAL" "nvim")
            # Lumiere review threads live in ~/.local/state/lumiere. The
            # host-side viewer writes them; the jailed pi answers via
            # `lumiere thread reply`, so bind just that dir read-write
            # (created on the host first so the bind always lands).
            (add-runtime ''
              mkdir -p "$HOME/.local/state/lumiere"
              RUNTIME_ARGS+=(
                --dir "$HOME/.local"
                --dir "$HOME/.local/state"
                --bind "$HOME/.local/state/lumiere" "$HOME/.local/state/lumiere"
              )
            '')
            # MaterialMCP reads the bridge's port and token from
            # mcp_bridge.json in Material Maker's user folder. Bind the
            # directory, as the file is recreated on every start.
            (add-runtime ''
              mkdir -p "$HOME/.local/share/material_maker_2"
              RUNTIME_ARGS+=(
                --dir "$HOME/.local"
                --dir "$HOME/.local/share"
                --ro-bind "$HOME/.local/share/material_maker_2" "$HOME/.local/share/material_maker_2"
              )
            '')
          ])
          ++ lib.optionals config.programs.godot4-mono-schnozzlecat.enable
          (with (inputs.jail-nix.lib.init pkgs).combinators; [
            (compose [
              (add-runtime ''
                RUNTIME_ARGS+=(
                  --dir "$HOME/.local"
                  --dir "$HOME/.local/share"
                  --bind-try "$HOME/.local/share/godot" "$HOME/.local/share/godot"
                  --bind-try "$HOME/.config/godot" "$HOME/.config/godot"
                  # (~/.cache/godot needs no bind: the jails' ~/.cache is bound
                  # read-write by commonJailOptions.)
                )
              '')
            ])
          ]);
        # Expose the custom godot fork's versioned Godot.NET.Sdk/GodotSharp
        # NuGet packages to the jail's dotnet toolchain (offline restore
        # source + fallback folder configured by lib/jailed-pi.nix), so pi
        # can restore/build C# Godot projects inside the jail. Source of
        # truth: modules/home-manager/godot4-mono-schnozzlecat.nix.
        nugetPackages =
          lib.optionals
          config.programs.godot4-mono-schnozzlecat.enable
          config.programs.godot4-mono-schnozzlecat.nugetPackages
          # The 2dog feed (tool, engine, natives, fork Godot.NET.Sdk) for
          # `dnx 2dog ...` / building 2dog hosts inside the jail.
          ++ lib.optionals
          (config.programs.godot4-mono-schnozzlecat.enable
            && config.programs.godot4-mono-schnozzlecat.twodog.enable)
          [config.programs.godot4-mono-schnozzlecat.twodog.package];
      })

      # OS
      wl-clipboard
      pyprland
      blueman

      # Web
      qbittorrent
      yt-dlp
      # jetbrains-toolbox
      jellyfin-desktop

      rimsort
      pre-commit

      # Dev
      steamcmd
      tracy
      aseprite
      dotnet
      spacetimedb
      blockbench
      spine # Spine 2D launcher, pkgs/spine

      jetbrains.datagrip
      inputs.hyprland-qtutils.packages."${pkgs.stdenv.hostPlatform.system}".default

      inputs.zen-browser.packages."${pkgs.stdenv.hostPlatform.system}".default
      inputs.inkitty.packages."${pkgs.stdenv.hostPlatform.system}".default

      # Utilities
      libnotify
      solaar
      wtype
      # Secrets
      sops
      age-plugin-yubikey
      ssh-to-age
      bruno
      thunar
      sone
      material-maker
      material-mcp
      kubectl
      fswatch
      lmstudio

      # Games
      steam-run
      protonup-qt
      libreoffice
      inetutils

      # Misc
      lazyworktree
      obsidian
      note # terminal notes TUI, pkgs/note
      crosspipe
      easyeffects
      vesktop
      proton-vpn
      nvtopPackages.full
      csharpier
      tuicr

      # Shell Scripts
      (writeShellApplication {
        name = "record-screen";
        text = import ./scripts/record-screen.nix {inherit pkgs;};
      })
      (writeShellApplication {
        name = "pipe-notify";
        text = ''
          NID=''$(${pkgs.libnotify}/bin/notify-send -p "...")
          MESSAGE=""
          while IFS= read -r -n 1 char || [[ -n "$char" ]]; do
            if [[ -z "$char" ]]; then
              MESSAGE="$MESSAGE\n"
            else
              MESSAGE="$MESSAGE$char"
            fi
            ${pkgs.libnotify}/bin/notify-send -r "$NID" "Shell" "$MESSAGE"
          done
        '';
      })
      (writeShellScriptBin "kk" ''
        nix run ~/Repositories/KomradKat -- "$@"
      '')
      (writeShellApplication {
        name = "twitch-chat-sound";
        runtimeInputs = [python3 pulseaudio libnotify];
        text = ''
          export TWITCH_SOUND="''${TWITCH_SOUND:-${pkgs.sound-theme-freedesktop}/share/sounds/freedesktop/stereo/message.oga}"
          export TWITCH_PLAYER="''${TWITCH_PLAYER:-paplay}"
          exec python3 ${./scripts/twitch-chat-sound.py} "$@"
        '';
      })
      (writeShellApplication {
        name = "soundscaper";
        text = ''
          echo "$1" | ${pkgs.socat}/bin/socat - UNIX-CONNECT:/tmp/CoreFxPipe_SoundScaper
        '';
      })
      (writeShellApplication {
        name = "dvt";
        text = ''
          nix flake init -t "github:SchnozzleCat/dev-templates#$1"
          direnv allow
        '';
      })
      (writeShellApplication {
        name = "tc-latency";
        text = ''
          sudo tc qdisc add dev lo root handle 1: prio
          sudo tc qdisc add dev lo parent 1:1 handle 10: netem delay "$1"
          sudo tc filter add dev lo protocol ip parent 1:0 prio 1 u32 match ip dst 127.0.0.1/32 flowid 1:1
          sudo tc filter add dev lo protocol ip parent 1:0 prio 1 u32 match ip src 127.0.0.1/32 flowid 1:1
        '';
      })
      (writeShellApplication {
        name = "tc-lan-latency";
        text = ''
          delay="''${1:-100ms}"
          host="''${2:-192.168.200.9}"
          dev="$(ip route get "$host" | awk '{for (i = 1; i <= NF; i++) if ($i == "dev") {print $(i+1); exit}}')"
          if [ -z "$dev" ]; then
            echo "no route to $host" >&2
            exit 1
          fi
          echo "delaying $delay to/from $host via $dev"
          sudo tc qdisc add dev "$dev" root handle 1: prio
          sudo tc qdisc add dev "$dev" parent 1:1 handle 10: netem delay "$delay"
          sudo tc filter add dev "$dev" protocol ip parent 1:0 prio 1 u32 match ip dst "$host"/32 flowid 1:1
          sudo tc filter add dev "$dev" protocol ip parent 1:0 prio 1 u32 match ip src "$host"/32 flowid 1:1
        '';
      })
      (writeShellApplication {
        name = "tc-lan-reset";
        text = ''
          host="''${1:-192.168.200.9}"
          dev="$(ip route get "$host" | awk '{for (i = 1; i <= NF; i++) if ($i == "dev") {print $(i+1); exit}}')"
          sudo tc qdisc del dev "$dev" root
        '';
      })
      (writeShellApplication {
        name = "tc-reset";
        text = ''
          sudo tc qdisc del dev lo root
        '';
      })
      (writeShellApplication {
        name = "where";
        text = ''
          readlink -e "$(which "$1")"
        '';
      })
      (writeShellApplication {
        name = "virtual-audio";
        runtimeInputs = [pulseaudio];
        text = ''
          name="''${1:-Virtual}"
          pactl load-module module-null-sink \
            sink_name="$name" \
            sink_properties=device.description="$name"
        '';
      })
      (writeShellApplication {
        name = "stream-start";
        runtimeInputs = [pulseaudio];
        text = ''
          pids=()

          cleanup() {
            echo "[stream-start] shutting down..."
            for pid in "''${pids[@]}"; do
              kill "$pid" 2>/dev/null || true
            done
            if [[ -n "''${music_module:-}" ]]; then
              pactl unload-module "$music_module" 2>/dev/null || true
            fi
          }
          trap cleanup EXIT INT TERM

          echo "[stream-start] creating 'music' virtual audio cable"
          music_module=$(virtual-audio music)

          echo "[stream-start] listening to #schnozzlecat chat"
          twitch-chat-sound schnozzlecat &
          pids+=("$!")

          echo "[stream-start] running (Ctrl-C to stop)"
          wait
        '';
      })
    ];
  };

  programs.godot4-mono-schnozzlecat = {
    enable = true;
    version = "4.7";
    rev = "cccf1e596139054a0d097aa02dc56380315a9d6e";
    hash = "";
    # withTracy = true;
    # withTracyTrackMemory = true;
    # withTracyExportCapi = true;
    # 2dog (Godot as a .NET library) built against the fork; `2dog-fork`
    # runs its CLI (dnx), see pkgs/2dog-schnozzlecat.
    # twodog.enable = true;
  };

  programs.imv = {
    enable = true;
    settings.options.background = "ffffff";
  };

  programs.mpv = {
    enable = true;
    config = {
      audio-device = "pulse";
    };
  };

  # Register .bbmodel so it gets its own MIME type (otherwise it is detected
  # as plain JSON/text and opened by the editor).
  xdg.dataFile."mime/packages/blockbench.xml".text = ''
    <?xml version="1.0" encoding="UTF-8"?>
    <mime-info xmlns="http://www.freedesktop.org/standards/shared-mime-info">
      <mime-type type="application/x-blockbench-model">
        <comment>Blockbench model</comment>
        <sub-class-of type="application/json"/>
        <glob pattern="*.bbmodel"/>
      </mime-type>
    </mime-info>
  '';

  xdg.mimeApps = {
    enable = true;
    associations.added = {
      "application/x-blockbench-model" = ["blockbench.desktop"];
      "inode/directory" = ["yazi.desktop"];
      "application/pdf" = ["org.pwmt.zathura.desktop"];
      "image/*" = ["imv.desktop"];
      "image/png" = ["imv.desktop"];
      "image/jpg" = ["imv.desktop"];
      "image/svg+xml" = ["imv.desktop"];
    };
    defaultApplications = {
      "application/x-blockbench-model" = ["blockbench.desktop"];
      "inode/directory" = ["yazi.desktop"];
      "application/pdf" = ["org.pwmt.zathura.desktop"];
      "image/*" = ["imv.desktop"];
      "image/png" = ["imv.desktop"];
      "image/jpg" = ["imv.desktop"];
      "image/svg+xml" = ["imv.desktop"];
      "text/html" = ["zen.desktop"];
      "x-scheme-handler/http" = ["zen.desktop"];
      "x-scheme-handler/https" = ["zen.desktop"];
    };
  };

  programs.direnv = {
    enable = true;
    nix-direnv.enable = true;
  };

  programs.git = {
    enable = true;
    lfs.enable = true;
    settings = {
      user = {
        name = "SchnozzleCat";
        email = "linus@schnozzlecat.xyz";
      };
    };
    signing = {
      key = "537B FDDE 066D 4D00 E6B1  5D90 21FB 9DA7 99F8 7226";
      signByDefault = true;
    };
  };

  programs.mangohud = {
    enable = true;
    settings = {
      vulkan_driver = true;
      gpu_temp = true;
      gpu_mem_temp = true;
      vram = true;
      cpu_temp = true;
      cpu_power = true;
      cpu_mhz = true;
      ram = true;
      io_read = true;
      io_write = true;
      gamemode = true;
    };
  };

  services.network-manager-applet.enable = true;

  home.file.".config/pypr/config.toml".text = ''
    [pyprland]
    plugins = ["scratchpads", "expose", "magnify"]

    [scratchpads.term]
    command = "alacritty --class terminal-float -e zellij-scratch scratchterm"
    animation = "fromBottom"
    margin = 50

    [scratchpads.inbox]
    command = "alacritty --class zellij-inbox -e zellij attach -c sessions options --default-layout inbox"
    class = "zellij-inbox"
    animation = ""
    size = "70% 70%"
    position = "15% 15%"
  '';

  home.file.".config/hypr/hyprlock.conf".text = import ./config/hyprlock.nix;

  programs.gpg = {
    enable = true;
    publicKeys = [
      {
        trust = 5;
        source = ./pub.asc;
      }
    ];
  };

  programs.alacritty = {
    enable = true;
    settings = {
      general.import = ["~/.config/alacritty/themes/noctalia.toml"];
      font.size = 10;
      window.opacity = 0.9;
    };
  };

  programs.fuzzel = {
    enable = true;
    settings = {
      main = {
        dpi-aware = "no";
        width = 35;
        font = "JetBrainsMono Nerd Font:size=16";
        icon-theme = "Tela-circle-dark";
        line-height = 25;
        fields = "name,generic,comment,categories,filename,keywords";
        terminal = "alacritty -e";
        prompt = "       ";
        layer = "overlay";
      };
      colors = {
        background = "161a1eff";
        text = "E7EAEEff";
        match = "89BEFFff";
        selection = "3f4552ff";
        selection-match = "89BEFFff";
        selection-text = "E7EAEEff";
        border = "739fd4ff";
      };
      border = {
        radius = 5;
        width = 2;
      };
      dmenu = {
        exit-immediately-if-empty = "yes";
      };
    };
  };

  programs.zathura = {
    enable = true;
    options = {
      recolor = 1;
      recolor-lightcolor = "#1E1D2D";
      recolor-darkcolor = "#838796";
      default-bg = "#838796";
      selection-clipboard = "clipboard";
    };
    mappings = {
      "<C-z>" = "recolor";
    };
  };
}
