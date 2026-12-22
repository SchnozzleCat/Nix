{
  inputs,
  outputs,
  lib,
  config,
  pkgs,
  nix-colors,
  ...
}: let
  colors = config.colorScheme.palette;
  wrap = import ./utility/wrap.nix {inherit pkgs;};
in {
  imports = [
    ./neovim/neovim.nix
  ];

  nixpkgs.overlays = [
    inputs.neovim-nightly-overlay.overlays.default
  ];

  home.file.".config/jj/config.toml".source = ./config/jj.toml;

  programs.lazygit = {
    enable = true;
    settings = {
      gui = {
        nerdFontsVersion = "3";
        theme = {
          activeBorderColor = [
            "#FFA064"
            "bold"
          ];
          inactiveBorderColor = [
            "#739fd4"
          ];
          searchingActiveBorderColor = [
            "#FFA064"
            "bold"
          ];
          optionsTextColor = [
            "#5CCEFF"
          ];
          selectedLineBgColor = [
            "#33394a"
          ];
          cherryPickedCommitFgColor = [
            "#5CCEFF"
          ];
          cherryPickedCommitBgColor = [
            "#FFB3EC"
          ];
          markedBaseCommitFgColor = [
            "#5CCEFF"
          ];
          markedBaseCommitBgColor = [
            "#FFE77A"
          ];
          unstagedChangesColor = [
            "#F73F64"
          ];
          defaultFgColor = [
            "#E7EAEE"
          ];
        };
      };
      git = {
        overrideGpg = true;
      };
    };
  };

  programs.command-not-found.enable = false;

  programs.nix-index = {
    enable = true;
    enableFishIntegration = true;
  };

  home.packages = with pkgs; [
    lazysql
    jujutsu
    jjui
    lazydocker
    ctop
    nix-tree

    # Terminal
    pass
    fastfetch
    p7zip
    eza
    fd
    television

    # Start (or attach to) a throwaway zellij session that is deleted when its
    # window closes. Closing always detaches the client (on_force_close
    # "detach"), so permanent sessions switched to from here survive; only the
    # scratch session itself is removed. Rename it to keep it.
    (pkgs.writeShellScriptBin "zellij-scratch" ''
      name=''${1:-scratch-$(date +%H%M%S)-$$}
      cleanup() {
        ${pkgs.util-linux}/bin/setsid -f ${config.programs.zellij.package}/bin/zellij delete-session --force "$name" >/dev/null 2>&1
      }
      trap cleanup EXIT HUP TERM
      ${config.programs.zellij.package}/bin/zellij attach -c "$name"
    '')
    bat
    dust
    nix-output-monitor
    dive
    #quarto
    inputs.googleworkspace-cli.packages.${pkgs.stdenv.hostPlatform.system}.default
    # Aspire CLI (https://aspire.dev/get-started/install-cli/)
    inputs.aspire-cli.packages.${pkgs.stdenv.hostPlatform.system}.default
    # Lumiere diff viewer (pkgs/default.nix, from inputs.lumiere)
    pkgs.lumiere
    # (wrap {
    #   pkg = pkgs.linear-cli;
    #   bin = "linear";
    #   env = {
    #     LINEAR_API_KEY = "$(${pass}/bin/pass pina/linear-api-key)";
    #   };
    # })

    (wrap {
      pkg = pkgs.gh;
      bin = "gh";
      env = {
        GH_TOKEN = "$(${pkgs.pass}/bin/pass github 2>/dev/null)";
      };
    })

    ripgrep
    fzf
    wtype

    zip
    unzip

    wget

    cabextract
  ];

  programs.yazi = {
    enable = true;
    shellWrapperName = "yy";
    enableFishIntegration = true;
    initLua = ./config/yazi.lua;
    plugins = {
      inherit (pkgs.yaziPlugins) smart-enter;
      inherit (pkgs.yaziPlugins) smart-filter;
      inherit (pkgs.yaziPlugins) smart-paste;
      inherit (pkgs.yaziPlugins) starship;
      inherit (pkgs.yaziPlugins) diff;
      inherit (pkgs.yaziPlugins) compress;
      inherit (pkgs.yaziPlugins) chmod;
      inherit (pkgs.yaziPlugins) bookmarks;
      inherit (pkgs.yaziPlugins) full-border;
      inherit (pkgs.yaziPlugins) git;
      inherit (pkgs.yaziPlugins) lazygit;
      inherit (pkgs.yaziPlugins) jjui;
      inherit (pkgs.yaziPlugins) lsar;
      inherit (pkgs.yaziPlugins) rich-preview;
    };
    keymap = {
      mgr.prepend_keymap = [
        {
          on = ["l"];
          run = "plugin smart-enter";
        }
        {
          on = ["L"];
          run = "plugin smart-enter detatch";
        }
        {
          on = ["<C-y>"];
          run = "shell -- ${pkgs.dragon-drop}/bin/xdragon -a -x -T %s";
        }
        {
          on = ["c" "y"];
          run = "shell -- ${pkgs.dragon-drop}/bin/xdragon -a -x -T %s";
        }
        {
          on = ["<C-g>"];
          run = "shell 'lazygit' --confirm --block";
        }
        {
          on = ["T"];
          run = "tasks:show";
        }
        {
          on = ["F"];
          run = "plugin --sync max-preview";
        }

        {
          on = ["C"];
          run = "plugin chmod";
        }
        {
          on = ["W"];
          run = "plugin diff";
        }
        {
          on = ["c" "a"];
          run = "plugin compress";
        }
        {
          on = ["g" "n"];
          run = "cd ~/.nixos";
        }
        {
          on = ["g" "w"];
          run = "cd ~/Worktrees";
        }
        {
          on = ["g" "r"];
          run = "cd ~/Repositories";
        }
        {
          on = ["g" "l"];
          run = "cd ~/.local/share";
        }
        {
          on = ["g" "s"];
          run = "cd ~/.local/share/Steam/steamapps/common";
        }
      ];
    };
  };

  programs.btop = {
    enable = true;
    themes = {
      teide-dark = ''
        # Theme: teide_dark
        # By: Folke Lemaitre & Sergio Hernandez

        theme[main_bg]="#1D2228"
        theme[main_fg]="#E7EAEE"

        # Title color for boxes
        theme[title]="#E7EAEE"

        # Highlight color for keyboard shortcuts
        theme[hi_fg]="#FFA064"

        # Selected item in processes box
        theme[selected_bg]="#2C313A"
        theme[selected_fg]="#0AE7FF"

        # Misc colors for processes box including mini cpu graphs, details memory graph and details status text
        theme[proc_misc]="#0AE7FF"

        # Cpu box outline color
        theme[cpu_box]="#739fd4"

        # Memory/disks box outline color
        theme[mem_box]="#739fd4"

        # Net up/down box outline color
        theme[net_box]="#739fd4"

        # Processes box outline color
        theme[proc_box]="#739fd4"

        # Box divider line and small boxes line color
        theme[div_line]="#739fd4"

        # Temperature graph colors
        theme[temp_start]="#38FFA5"
        theme[temp_mid]="#FFE77A"
        theme[temp_end]="#F97791"

        # CPU graph colors
        theme[cpu_start]="#38FFA5"
        theme[cpu_mid]="#FFE77A"
        theme[cpu_end]="#F97791"

        # Mem/Disk free meter
        theme[free_start]="#38FFA5"
        theme[free_mid]="#FFE77A"
        theme[free_end]="#F97791"

        # Mem/Disk cached meter
        theme[cached_start]="#38FFA5"
        theme[cached_mid]="#FFE77A"
        theme[cached_end]="#F97791"

        # Mem/Disk available meter
        theme[available_start]="#38FFA5"
        theme[available_mid]="#FFE77A"
        theme[available_end]="#F97791"

        # Mem/Disk used meter
        theme[used_start]="#38FFA5"
        theme[used_mid]="#FFE77A"
        theme[used_end]="#F97791"

        # Download graph colors
        theme[download_start]="#38FFA5"
        theme[download_mid]="#FFE77A"
        theme[download_end]="#F97791"

        # Upload graph colors
        theme[upload_start]="#38FFA5"
        theme[upload_mid]="#FFE77A"
        theme[upload_end]="#F97791"
      '';
    };
  };

  programs.starship = {
    enable = true;
    enableFishIntegration = true;
  };

  programs.zellij = {
    enable = true;
  };
  home.file.".config/zellij/config.kdl".text = import ./config/zellij.nix {inherit pkgs inputs;};
  # Named "main" (not "default") so it can't collide with zellij's built-in
  # "default" layout, which the session manager may pick for new sessions.
  home.file.".config/zellij/layouts/main.kdl".text = import ./config/zellij-default.nix {
    inherit pkgs inputs;
  };
  home.file.".config/zellij/layouts/inbox.kdl".text = import ./config/zellij-inbox.nix {
    inherit pkgs inputs;
  };

  programs.zoxide = {
    enable = true;
  };

  programs.fish = {
    enable = true;
    interactiveShellInit = ''
      set -g fish_greeting
      bind -s \ce "neovim"
      bind -s \cg "lazygit"
      function trepos
        tv git-repos ~/Repositories --source-command "fd -g .git -HL -t d -d 10 --prune $HOME/Repositories --exec dirname '{}'"
      end
      bind -s \ct "trepos; commandline -f repaint"
      function lwt
        set -l tmp (mktemp -t lazyworktree.selection.XXXXXX)
        or return 1
        lazyworktree --output-selection="$tmp" $argv
        set -l rc $status
        if test $rc -eq 0; and test -s "$tmp"
          set -l dir (cat "$tmp")
          if test -n "$dir"; and test -d "$dir"
            cd -- $dir
          end
        end
        rm -f "$tmp"
        return $rc
      end
      bind -s \cw "lwt; commandline -f repaint"
      function yy
        set tmp (mktemp -t "yazi-cwd.XXXXXX")
        yazi $argv --cwd-file="$tmp"
        if set cwd (cat -- "$tmp"); and [ -n "$cwd" ]; and [ "$cwd" != "$PWD" ]
          cd -- "$cwd"
        end
        rm -f -- "$tmp"
      end

      # gwt create <name>:  create a git worktree ~/Worktrees/<repo>-<name> and
      #   cd into it. If it already exists, just cd to it. Reuses the branch
      #   named <name> when it exists, otherwise creates it.
      # gwt remove <name>:  delete the worktree (folder + git's linked admin
      #   state) so git isn't left with a stale/prunable worktree entry.
      function gwt
        if test (count $argv) -lt 2
          echo "usage: gwt create <name>"; echo "       gwt remove <name>"
          return 1
        end
        set -l cmd $argv[1]
        set -l name $argv[2]
        set -l repo (basename $PWD)
        set -l dir ~/Worktrees/$repo-$name
        switch $cmd
          case create
            mkdir -p ~/Worktrees
            if test -d $dir
              cd -- $dir
              return 0
            end
            if git show-ref --verify --quiet refs/heads/$name
              git worktree add $dir $name
            else
              git worktree add -b $name $dir
            end
            and cd -- $dir
          case remove
            if test -d $dir
              # If you're inside the worktree, jump to the main repo first,
              # since git refuses to remove the worktree you're standing in.
              if test $PWD = $dir; or string match -q -- "$dir/*" $PWD
                cd -- (dirname (git -C $dir rev-parse --path-format=absolute --git-common-dir))
              end
              if git worktree remove $dir
                echo "removed worktree: $dir"
              else
                echo "git worktree remove failed (uncommitted changes? locked?) -- note uncommitted work is lost; use 'git worktree remove --force $dir' to delete anyway" >&2
                return 1
              end
            else if test -e $dir
              echo "$dir exists but is not a directory" >&2
              return 1
            else
              echo "no worktree at $dir"
            end
            # Clean git's admin data if the folder was already rm -rf'd so
            # 'git worktree list'/'git branch' don't report a stale entry.
            git worktree prune
          case '*'
            echo "gwt: unknown subcommand: $cmd"
            echo "usage: gwt create <name>"; echo "       gwt remove <name>"
            return 1
        end
      end
      clear

      # Teide Color Palette
      set -l foreground E7EAEE
      set -l selection 33394a
      set -l comment 586172
      set -l red F97791
      set -l orange FFA064
      set -l yellow FFE77A
      set -l green 38FFA5
      set -l purple F7D96C
      set -l cyan 0AE7FF
      set -l pink FFB3EC

      # Syntax Highlighting Colors
      set -g fish_color_normal $foreground
      set -g fish_color_command $cyan
      set -g fish_color_keyword $pink
      set -g fish_color_quote $yellow
      set -g fish_color_redirection $foreground
      set -g fish_color_end $orange
      set -g fish_color_option $pink
      set -g fish_color_error $red
      set -g fish_color_param $purple
      set -g fish_color_comment $comment
      set -g fish_color_selection --background=$selection
      set -g fish_color_search_match --background=$selection
      set -g fish_color_operator $green
      set -g fish_color_escape $pink
      set -g fish_color_autosuggestion $comment

      # Completion Pager Colors
      set -g fish_pager_color_progress $comment
      set -g fish_pager_color_prefix $cyan
      set -g fish_pager_color_completion $foreground
      set -g fish_pager_color_description $comment
      set -g fish_pager_color_selected_background --background=$selection
    '';
    shellAliases = {
      pi-hdd = ''sshfs -o sftp_server="/run/wrappers/bin/sudo $(ssh linus@192.168.200.66 -p 6969 'nix eval nixpkgs#openssh --raw')/libexec/sftp-server" -p 6969 linus@192.168.200.66:/mnt/hdd ~/Mounts/hdd'';
      desktop-home = ''sshfs -o sftp_server="$(ssh linus@192.168.200.20 -p 6969 'nix eval nixpkgs#openssh --raw')/libexec/sftp-server" -p 6969 linus@192.168.200.20:/home/linus ~/Mounts/desktop'';
      pi-ssd = ''sshfs -o sftp_server="/run/wrappers/bin/sudo $(ssh linus@192.168.200.66 -p 6969 'nix eval nixpkgs#openssh --raw')/libexec/sftp-server" -p 6969 linus@192.168.200.66:/mnt/ssd ~/Mounts/ssd'';
      pi-raid = ''sshfs -o sftp_server="/run/wrappers/bin/sudo $(ssh linus@192.168.200.66 -p 6969 'nix eval nixpkgs#openssh --raw')/libexec/sftp-server" -p 6969 linus@192.168.200.66:/mnt/raid ~/Mounts/raid'';
      pi-build = ''NIX_SSHOPTS="-p 6969" nixos-rebuild boot --target-host linus@192.168.200.66 --flake ~/.nixos#rpi5 --sudo'';
      # Remote laptop deploy, desktop as build host. The laptop uses the
      # integrated home-manager NixOS module, so this is the full deploy:
      # Remote laptop deploy (home-manager only -- NixOS rebuilds happen
      # locally on the laptop with os-rebuild). home-manager is standalone,
      # so: build the laptop's HM activationPackage locally (reuses the
      # already-compiled godot/templates from this machine's store), push
      # the closure with nix copy (no root needed: linus is a trusted-user
      # on the laptop), then run activate as the user over ssh.
      # HOME_MANAGER_BACKUP_EXT makes the activation move any pre-existing
      # conflicting file to <name>.hm-backup instead of erroring out (the
      # equivalent of 'home-manager switch -b backup'). Same flake lockfile
      # on both machines is mandatory (store paths must match).
      transfer-laptop = ''nix build ~/.nixos#homeConfigurations."linus@schnozzlecat-laptop".activationPackage -o /tmp/laptop-hm; and NIX_SSHOPTS="-p 6969" nix copy --to ssh://linus@192.168.200.14 /tmp/laptop-hm; and ssh -p 6969 linus@192.168.200.14 "HOME_MANAGER_BACKUP_EXT=hm-backup $(readlink -f /tmp/laptop-hm)/activate"'';
      pi-laptop = ''sshfs -o sftp_server="/run/wrappers/bin/sudo $(ssh linus@192.168.200.60 -p 6969 'nix eval nixpkgs#openssh --raw')/libexec/sftp-server" -p 6969 linus@192.168.200.60:/home/linus ~/Mounts/laptop'';
      neovim = ''nvim'';
    };
    shellAbbrs = {
      os-rebuild = "sudo nixos-rebuild switch --flake ~/.nixos/ &| ${pkgs.nix-output-monitor}/bin/nom";
      home-rebuild = "home-manager switch --flake ~/.nixos/ &| ${pkgs.nix-output-monitor}/bin/nom";
      ls = "eza -la";
      cat = "bat";
      pi-ssh = "ssh linus@192.168.200.66 -p 6969";
      rm = "rm -I";
      mv = "mv -i";
      untar = "tar -xvf";
      zz = "zellij";
      cd = "z";
    };
  };
}
