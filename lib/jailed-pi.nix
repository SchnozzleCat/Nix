# makeJailedPi: a bwrap-sandboxed `pi` coding agent.
#
# Single source of truth, re-exported two ways by the root flake:
#
#   - pkgs.makeJailedPi { ... }        (via overlays.additions; use this
#     wherever a host/home-manager `pkgs` is already in scope, e.g.
#     home/linus.nix)
#   - outputs.lib.makeJailedPi pkgs { ... }   (for anything outside an
#     overlay-applied package set: devshells, or an external flake/direnv
#     .envrc, e.g.
#
#         inputs.schnozzlecat = { url = "github:SchnozzleCat/Nix"; };
#         outputs = { self, nixpkgs, schnozzlecat, ... }: let
#           pkgs = nixpkgs.legacyPackages.${system};
#         in {
#           devShells.${system}.default = pkgs.mkShell {
#             packages = [
#               # default invocation: `pi` with the default package set
#               (schnozzlecat.lib.makeJailedPi pkgs {})
#               # or with project-specific extras
#               (schnozzlecat.lib.makeJailedPi pkgs {extraPkgs = [pkgs.rustc];})
#             ];
#           };
#         }
#
#     )
#
# The default invocation (`pi`) runs the default package set defined below;
# extend it per-consumer via extraPkgs / extraCombinators / extensionPackages /
# nugetPackages / agentSkills.
#
# NOTE: pass the package set you want INSIDE the jail. The host's
# overlay-applied pkgs is the usual (and most consistent) choice.
{
  pkgs,
  lib,
  jail-nix,
}: let
  jail = jail-nix.lib.init pkgs;

  # `pkgs.pi-coding-agent`. With this flake's overlays.modifications
  # applied it is built from upstream's own flake (inputs.pi, bump with
  # `nix flake update pi`); with plain nixpkgs it's the nixpkgs package.
  pi-pkg = pkgs.pi-coding-agent;

  # Claude Code support, baked into EVERY jail (host and devshells alike):
  # the `claude` CLI on PATH plus the pi-claude-code extension that spawns
  # it and provides the Claude models. `claude-code` is unfree; consumers
  # using plain `nixpkgs.legacyPackages` would fail to evaluate, so unless
  # their pkgs already allows unfree, re-import nixpkgs allowing ONLY it.
  claude-code =
    if pkgs.config.allowUnfree or false
    then pkgs.claude-code
    else
      (import pkgs.path {
        system = pkgs.stdenv.hostPlatform.system;
        config.allowUnfreePredicate = p: lib.getName p == "claude-code";
      }).claude-code;

  # Built via pkgs.callPackage so it works for external consumers too
  # (they only pass pkgs/lib/jail-nix).
  claudeCodeExtension = (pkgs.callPackage ./pi-extension.nix {}).buildPiExtension {
    name = "earendil-works/pi-claude-code";
    version = "53f46bb5f05ac97c01f077b5bc7b6bb765ce415f"; # main, 2026-12-22
    # Drop PR #23 (CLAUDE_CODE_ENTRYPOINT=pi-agent): see the patch header.
    patches = [../home/config/patches/pi-claude-code-drop-entrypoint.patch];
    hash = "sha256-a7D5xoe3qR78z4gm9hH2hTcVgMLyNrABTYtef21W4+k=";
  };

  # Common packages available to the jailed pi agent.
  #
  # Lifted from the existing pi-sandbox container image
  # (pkgs/pi-sandbox-image.nix) but stripped of anything too specific:
  #   - the other agents (claude-code)
  #   - host secret plumbing (pass, gnupg, gh/linear wrappers)
  #   - host daemon forwarding (docker; opt in via hostPodmanSocket)
  #   - the container prompt (starship)
  #   - language SDKs only some projects need (R, dotnet, jdk, maven)
  #   - GUI libs (xorg.*) and the Godot-from-source build toolchain
  #     (scons, pkg-config, perl, wayland-scanner, the engine's system
  #     libs, godotJailOptions env injection...) -- pi used to be able to
  #     compile the godot editor from source inside the sandbox, but the
  #     closure cost on every non-godot project wasn't worth it. Drop
  #     those deps per-project instead: a project devshell defines the
  #     same merged buildEnv (dev outputs of the needed system libs,
  #     mirroring pkgs/godot4-mono-schnozzlecat/common.nix) and passes it
  #     via extraPkgs plus PKG_CONFIG_PATH / NIX_LDFLAGS set-env
  #     combinators in extraCombinators (see the deleted godotBuildTools/
  #     godotBuildLibs/godotBuildEnv/godotJailOptions in git history for
  #     the exact recipe, including the -lharfbuzz-raster NIX_LDFLAGS
  #     that Godot 4.7's system harfbuzz linkage needs).
  # What's left is the general-purpose dev toolbelt pi tends to reach for.
  commonPkgs = with pkgs; [
    bashInteractive
    coreutils
    findutils
    gnugrep
    gawk
    procps
    which
    file

    # networking / data
    curl
    wget
    jq
    cacert
    iana-etc

    # vcs & task runners
    git
    git-lfs
    jujutsu
    just

    # search
    ripgrep
    fd

    # archives
    gzip
    bzip2
    xz
    zstd
    unzip
    gnutar

    # diff / patch
    diffutils
    patch

    # runtime libs a fair number of tools dlopen
    stdenv.cc.cc.lib
    icu
    openssl.out

    python3
    nodejs
    gnused

    # claude CLI for the pi-claude-code extension (see claude-code above)
    claude-code

    (pkgs.runCommand "psql" {} ''
      mkdir -p $out/bin
      ln -s ${pkgs.postgresql_18}/bin/psql $out/bin/psql
    '')

    wl-clipboard
    pre-commit
    gh

    # .NET SDKs 11/10/9/8 combined (see dotnet-combined / combinedSdk below)
    combinedSdk

    # Display/GPU runtime libs so GUI apps (e.g. Godot) can open a window
    # on the host's Wayland compositor; see the wayland/GPU block in
    # commonJailOptions.
    wayland
    libxkbcommon
    libGL
    vulkan-loader
    mesa
  ];

  # Combined .NET SDKs (10/9/8). The real runtime tree (host/fxr, shared,
  # packs, ...) lives at "${dotnet-combined}/share/dotnet" (see nixpkgs'
  # combine-packages.nix). combinedSdk is just a named env around it for
  # PATH exposure; because buildEnv only links /bin by default, anything
  # needing the runtime tree directly must reference dotnet-combined.
  # Framework-dependent apphost binaries are exec'd *around* dotnet (e.g.
  # `aspire run` spawns the AppHost directly, so the bin/dotnet wrapper's
  # env never reaches it) -- they need DOTNET_ROOT injected explicitly;
  # see the set-env combinator in commonJailOptions below.
  dotnet-combined = with pkgs.dotnetCorePackages;
    combinePackages [
      sdk_11_0
      sdk_10_0
      sdk_9_0
      sdk_8_0
    ];

  combinedSdk = pkgs.buildEnv {
    name = "combinedSdk";
    paths = [dotnet-combined];
  };

  # Resolve a secret from the host's `pass` store at the moment the
  # jailed-pi wrapper script runs -- i.e. on the host, *before* bwrap
  # starts -- and inject it into the jail via `--setenv`.
  #
  # This mirrors the old pi-sandbox-image `wrap` pattern: pi sees the
  # resolved value but `pass`/`gnupg` themselves never enter the jail, so
  # the agent can't decrypt anything else. `pass` is invoked by absolute
  # nix-store path (so the wrapper doesn't depend on the host's $PATH) and
  # inherits $GNUPGHOME / $PASSWORD_STORE_DIR (or their defaults) from the
  # invoking shell, exactly like an interactive `pass` call. `|| true`
  # keeps the wrapper alive under `set -e` when a key is absent.
  #
  # /run/secrets/pi-<pass entry> (sops, see nixos/configuration.nix) is used
  # instead of `pass` where it exists: no YubiKey touch per launch, and it
  # works in Paseo (nixos/paseo.nix), which can't access the store.
  pass-env = name: passPath:
    jail.combinators.compose [
      (jail.combinators.add-runtime ''
        # shellcheck disable=SC2034  # consumed below via unsafe-add-raw-args --setenv
        if [ -r /run/secrets/pi-${passPath} ]; then
          ${name}="$(</run/secrets/pi-${passPath})"
        else
          # shellcheck disable=SC2034
          ${name}="$( ${pkgs.pass}/bin/pass ${passPath} 2>/dev/null )" || true
        fi
      '')
      # `${name}` interpolates at build time to the variable name, and
      # `''$` is the Nix indented-string escape for a literal `$` (a bare
      # `$$` would NOT escape -- it renders literally as `$${name}`, and
      # bash then expands `$$` to its PID, corrupting the key). So bwrap
      # receives e.g.
      #   --setenv OPENCODE_API_KEY "$OPENCODE_API_KEY"
      # which bash expands against the var set by add-runtime above.
      (jail.combinators.unsafe-add-raw-args ''--setenv ${name} "''$${name}"'')
    ];

  # `pass` inside the jail, for .envrc files: reads /run/secrets/pi-<entry>
  # (`/` in the entry becomes `-`), see lib/pi-secrets.nix. The real store
  # stays out of reach.
  jailPass = pkgs.writeShellApplication {
    name = "pass";
    text = ''
      entry=""
      for arg in "$@"; do
        case "$arg" in
          show | -*) ;;
          *) entry="$arg" ;;
        esac
      done
      key="pi-''${entry//\//-}"
      if [ -z "$entry" ] || [ ! -r "/run/secrets/$key" ]; then
        echo "pass: '$entry' is not available in the pi jail (add $key to secrets.yaml)" >&2
        exit 1
      fi
      printf '%s\n' "$(<"/run/secrets/$key")"
    '';
  };

  # direnv for the jail. No `direnv allow` needed: .envrc can't do anything
  # in there that the agent couldn't. There is no nix, so devshells are
  # skipped and only the rest of the .envrc applies.
  jailDirenvConfig = pkgs.linkFarm "jail-direnv-config" {
    "direnv.toml" = pkgs.writeText "direnv.toml" ''
      [whitelist]
      prefix = ["/"]
    '';
    "direnvrc" = pkgs.writeText "direnvrc" ''
      use_flake() { log_status "no nix in the pi jail, skipping: use flake $*"; }
      use_nix() { log_status "no nix in the pi jail, skipping: use nix $*"; }
    '';
  };

  # What `git lfs install` would write. The jail can't see the host's git
  # config, and without these filters git commits LFS-tracked files as plain
  # blobs.
  gitSystemConfig = pkgs.writeText "jail-gitconfig-system" (lib.generators.toGitINI {
    filter.lfs = {
      clean = "git-lfs clean -- %f";
      smudge = "git-lfs smudge -- %f";
      process = "git-lfs filter-process";
      required = true;
    };
  });

  # Common sandbox options shared by every jailed pi invocation.
  #
  # jail.nix's `base` permission runs `bwrap --clearenv` and forwards only
  # LANG/HOME/TERM/PATH, so anything pi's model config references via
  # `$VAR` (API keys, proxy, CA bundle) must be re-injected here or the
  # first model request hangs until it times out.
  commonJailOptions = with jail.combinators; [
    network
    time-zone
    no-new-session
    mount-cwd

    (set-env "GIT_CONFIG_SYSTEM" "${gitSystemConfig}")

    # Git worktrees (and launching from a repo subdirectory): the cwd's
    # `.git` is then just a pointer file to <main>/.git/worktrees/<name>,
    # and git needs the shared common dir (<main>/.git: objects, refs,
    # config) too, which lives outside the cwd mount. Resolve it on the
    # host before bwrap starts and bind it read-write at the same path
    # (bwrap creates the missing parent dirs). Only the .git dir is
    # exposed, not the main checkout's working tree. No-op outside a repo
    # or when the common dir is already under $PWD.
    # NOTE: as with a normal in-cwd repo, the agent can write .git/hooks
    # and .git/config, which host-side git will later honor.
    (add-runtime ''
      if GIT_COMMON_DIR="$(${pkgs.git}/bin/git rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" \
        && [ -d "$GIT_COMMON_DIR" ]; then
        case "$GIT_COMMON_DIR/" in
          "$PWD"/*) ;;
          *) RUNTIME_ARGS+=(--bind "$GIT_COMMON_DIR" "$GIT_COMMON_DIR") ;;
        esac
      fi
    '')

    # Paseo (nixos/paseo.nix) passes pi an extension, and sometimes a session
    # copy, as files in the host's /tmp, which the jail's own /tmp hides. Bind
    # just the ones named in the arguments; pi appends to the session copy.
    (add-runtime ''
      for arg in "$@"; do
        [ -f "$arg" ] || continue
        case "$arg" in
          /tmp/paseo-pi-session-*/*) RUNTIME_ARGS+=(--bind "$arg" "$arg") ;;
          /tmp/paseo-pi-*/*) RUNTIME_ARGS+=(--ro-bind "$arg" "$arg") ;;
        esac
      done
    '')

    # Credentials resolved on the host at invocation time (sops or pass).
    # OpenCode is unused for now. To bring it back, uncomment this and add
    # pi-opencode-api-key to secrets.yaml.
    # (pass-env "OPENCODE_API_KEY" "opencode-api-key")
    (pass-env "BRAVE_SEARCH_API_KEY" "brave-search-api-key")

    # Keys for `pass` in the jail (jailPass).
    (add-runtime ''
      for key in ${lib.escapeShellArgs (import ./pi-secrets.nix)}; do
        if [ -r "/run/secrets/$key" ]; then
          RUNTIME_ARGS+=(--ro-bind "$(readlink -f "/run/secrets/$key")" "/run/secrets/$key")
        fi
      done
    '')

    # Forward optional proxy vars if the host exports them (no-op if unset).
    (try-fwd-env "HTTPS_PROXY")
    (try-fwd-env "HTTP_PROXY")
    (try-fwd-env "NO_PROXY")

    # TLS: the `network` combinator bind-mounts /etc/ssl into the jail, so
    # /etc/ssl/certs/ca-bundle.crt exists inside -- but nixpkgs' Node is
    # NOT patched to know that path, and its compiled-in Mozilla CAs can't
    # verify the model endpoints (verified empirically against
    # api.anthropic.com: built-in CAs fail with
    # UNABLE_TO_GET_ISSUER_CERT_LOCALLY). OpenSSL honors SSL_CERT_FILE even
    # in Node's default built-in-CA mode, so this alone is sufficient;
    # `--use-openssl-ca` is deliberately omitted (redundant with
    # SSL_CERT_FILE, and harmful without it).
    (set-env "SSL_CERT_FILE" "/etc/ssl/certs/ca-bundle.crt")

    # .NET: framework-dependent apphost binaries (e.g. the AppHost that
    # `aspire run` execs directly) search DOTNET_ROOT for host/fxr and the
    # shared runtimes. The bin/dotnet wrapper only sets up env for its own
    # process, so inject the real runtime tree here.
    (set-env "DOTNET_ROOT" "${dotnet-combined}/share/dotnet")

    # Let pi remember settings, sessions, installed extensions/skills, and
    # npm/git caches between runs.
    (readwrite (noescape "~/.pi"))
    # The jails have a cache of their own (~/.cache/pi-jail on the host): the
    # host runs code from its cache (pre-commit hooks, fish completions, ...),
    # so sharing it would be a way out. Only the instance reports read by the
    # Noctalia widget go to the host's (instance-report.ts).
    (add-runtime ''mkdir -p "$HOME/.cache/pi-jail" "$HOME/.cache/pi-instances"'')
    (rw-bind (noescape "~/.cache/pi-jail") (noescape "~/.cache"))
    (readwrite (noescape "~/.cache/pi-instances"))

    # Claude Code state (login credentials, settings, project list). The
    # pi-claude-code extension spawns the real `claude` CLI, which
    # authenticates out of this directory; without a rw-bind every jail
    # run would be logged out. The .claude.json onboarding/MCP-state file
    # also lives directly under $HOME; try-rw-bind tolerates it not
    # existing yet.
    (readwrite (noescape "~/.claude"))
    (try-rw-bind (noescape "~/.claude.json") (noescape "~/.claude.json"))

    # Wayland + GPU passthrough (e.g. to run Godot). The socket path is
    # only known at invocation time, so resolve it on the host before bwrap
    # starts (RUNTIME_ARGS, like the nuget/skills binds below). Skipped if
    # the host has no Wayland session. NOTE: this lets the sandbox talk to
    # your compositor (screenshots/input injection depending on protocols).
    (add-runtime ''
      if [ -n "''${WAYLAND_DISPLAY:-}" ] && [ -n "''${XDG_RUNTIME_DIR:-}" ] \
        && [ -S "$XDG_RUNTIME_DIR/$WAYLAND_DISPLAY" ]; then
        RUNTIME_ARGS+=(
          --dir "$XDG_RUNTIME_DIR"
          --ro-bind "$XDG_RUNTIME_DIR/$WAYLAND_DISPLAY" "$XDG_RUNTIME_DIR/$WAYLAND_DISPLAY"
          --setenv XDG_RUNTIME_DIR "$XDG_RUNTIME_DIR"
          --setenv WAYLAND_DISPLAY "$WAYLAND_DISPLAY"
        )
      fi
      RUNTIME_ARGS+=(
        --dev-bind-try /dev/dri /dev/dri
        --ro-bind-try /sys/dev /sys/dev
        --ro-bind-try /sys/devices /sys/devices
      )
    '')

    # csharprepl-connector: host CSharpRepl sessions publish their Unix
    # sockets at $XDG_RUNTIME_DIR/csharprepl-connector/connector-<pid>.sock.
    # The jail has its own (tmpfs) runtime dir, so bind the host directory
    # in read-write. Bind the *directory* (created on the host first if
    # missing) rather than individual sockets, so REPLs started after the
    # jail launches are visible too.
    (add-runtime ''
      if [ -n "''${XDG_RUNTIME_DIR:-}" ] && [ -d "$XDG_RUNTIME_DIR" ]; then
        mkdir -p "$XDG_RUNTIME_DIR/csharprepl-connector"
        chmod 700 "$XDG_RUNTIME_DIR/csharprepl-connector"
        RUNTIME_ARGS+=(
          --dir "$XDG_RUNTIME_DIR"
          --bind "$XDG_RUNTIME_DIR/csharprepl-connector" "$XDG_RUNTIME_DIR/csharprepl-connector"
          --setenv XDG_RUNTIME_DIR "$XDG_RUNTIME_DIR"
        )
      fi
    '')
    (set-env "LD_LIBRARY_PATH" (pkgs.lib.makeLibraryPath (with pkgs; [wayland libxkbcommon libGL vulkan-loader mesa])))
    (set-env "LIBGL_DRIVERS_PATH" "${pkgs.mesa}/lib/dri")
    (set-env "__EGL_VENDOR_LIBRARY_FILENAMES" "${pkgs.mesa}/share/glvnd/egl_vendor.d/50_mesa.json")
  ];
  # The sandbox builder.
  #
  # `extraCombinators` lets a consuming devshell inject project-specific
  # jail combinators (extra readwrite mounts, env, capabilities, etc.)
  # without redefining the common baseline.
  # `extensionPackages` adds pi extension *packages* (store paths that
  # are directories with a `package.json` `pi` manifest, plus the
  # `node_modules` they need) to every jailed pi invocation. Each is
  # passed to pi via `pi -e <store path>`, so pi loads it through its
  # package rules and registers the bundled tools/commands without us
  # having to touch the user's mutable `~/.pi/agent/settings.json`.
  #
  # Mechanism: we swap pi-pkg for a tiny `writeShellApplication` wrapper
  # whose `text` interpolates the real pi binary path and each extension
  # package's store path. jail.nix's `bind-nix-store-runtime-closure`
  # scans that text for store paths and bind-mounts the whole runtime
  # closure (pi + every extension package + their node_modules) into the
  # sandbox, so the wrapper can `exec` pi and `-e` the packages from
  # inside the jail without anything extra on `$PATH`.
  #
  # `nugetPackages` exposes NuGet artifacts (packages exposing a
  # `share/nuget` layout, e.g. the custom godot-mono fork) to the dotnet
  # toolchain inside the jail: the custom Godot.NET.Sdk / GodotSharp
  # nupkgs become restorable, so pi can build C# Godot projects that
  # target the fork's versioned SDK. See `nugetBundle` below.
in
  {
    name ? "pi",
    extraPkgs ? [],
    extraCombinators ? [],
    extensionPackages ? [],
    nugetPackages ? [],
    # A directory of agent skills (typically the home-manager `agent-skills`
    # symlinkJoin bound at ~/.agents/skills on the host). The jail's runtime
    # closure never includes ~/.agents, so pi's global skill discovery finds
    # NOTHING inside the sandbox unless the bundle is bound in explicitly.
    # bind-pkg ro-binds the bundle at ~/.agents/skills AND adds it to
    # additionalRuntimeClosures, so the closure binding brings along the
    # store paths the bundle's internal symlinks point at (symlinkJoin links
    # each skill tree individually). Read-only by design: skills inside the
    # jail are host-managed; mutable ad-hoc skills still work via the
    # read-write ~/.pi bind (~/.pi/agent/skills).
    agentSkills ? null,
    # Git identity for commits made inside the jail:
    #   { name, email, signingKey ? null, signByDefault ? signingKey != null }
    # Written to the jail's ~/.config/git/config (the jail $HOME is an
    # ephemeral tmpfs, so the host's git config is never visible). With a
    # signingKey, the jail gets a SIGN-ONLY view of the host gpg-agent; see
    # gitJailOptions below.
    gitIdentity ? null,
    # `pass` entry holding the GitHub token for `gh` inside the jail (as
    # GH_TOKEN), e.g. "github-agent". null = gh is unauthenticated. The agent
    # can read the token, so what it can access is decided entirely by the
    # token's own scopes: use a dedicated fine-grained PAT, never the host's
    # `github` entry.
    githubTokenPass ? null,
    # Give the jail a host podman socket (plus the podman/docker CLIs):
    #   false      - no socket
    #   "isolated" - rootless podman running as the dedicated `agent-podman`
    #                user (see nixos/configuration.nix). Containers can't read
    #                your $HOME or reach the rootful socket; they do share the
    #                host kernel. Bind-mounting project files won't work.
    #   true       - DANGEROUS: the *rootful* socket. A privileged container
    #                can mount the host's /, i.e. the agent gets root on the
    #                host and the sandbox is void.
    hostPodmanSocket ? false,
  }: let
    podmanJailOptions =
      if hostPodmanSocket == false
      then []
      else
        (with jail.combinators; [(add-pkg-deps [pkgs.podman pkgs.docker-client])])
        ++ (
          if hostPodmanSocket == "isolated"
          then
            # Bind the directory, not the socket, so a restarted socket unit
            # stays reachable. Testcontainers' Ryuk container mounts the
            # socket by HOST path, defaulting to /var/run/docker.sock (the
            # rootful one, which agent-podman can't open), hence the override.
            with jail.combinators; [
              (add-runtime ''
                AGENT_PODMAN_SOCK=/run/agent-podman/podman.sock
                if [ -S "$AGENT_PODMAN_SOCK" ] && [ -w "$AGENT_PODMAN_SOCK" ]; then
                  RUNTIME_ARGS+=(
                    --ro-bind /run/agent-podman /run/agent-podman
                    --setenv DOCKER_HOST "unix://$AGENT_PODMAN_SOCK"
                    --setenv CONTAINER_HOST "unix://$AGENT_PODMAN_SOCK"
                    --setenv TESTCONTAINERS_DOCKER_SOCKET_OVERRIDE "$AGENT_PODMAN_SOCK"
                  )
                else
                  echo "${name}: can't access $AGENT_PODMAN_SOCK; containers won't work in the jail (rebuilt NixOS and rebooted?)" >&2
                fi
              '')
            ]
          else if hostPodmanSocket == true
          then
            # The real socket, not the /run/docker.sock symlink (it would
            # dangle in the jail). try-rw-bind tolerates it being absent.
            with jail.combinators; [
              (try-rw-bind "/run/podman/podman.sock" "/run/podman/podman.sock")
              (set-env "DOCKER_HOST" "unix:///run/podman/podman.sock")
              (set-env "CONTAINER_HOST" "unix:///run/podman/podman.sock")
            ]
          else throw "makeJailedPi: hostPodmanSocket must be false, true or \"isolated\""
        );
    githubJailOptions = lib.optionals (githubTokenPass != null) [
      (pass-env "GH_TOKEN" githubTokenPass)
      (jail.combinators.add-runtime ''
        if [ -z "$GH_TOKEN" ]; then
          echo "${name}: no GitHub token in /run/secrets/pi-${githubTokenPass} or pass entry '${githubTokenPass}'; gh will be unauthenticated in the jail" >&2
        fi
      '')
    ];
    extArgs =
      pkgs.lib.concatMapStringsSep " "
      (p: "-e ${p}")
      allExtensions;
    allExtensions = [claudeCodeExtension] ++ extensionPackages;
    program =
      if allExtensions == []
      then pi-pkg
      else
        pkgs.writeShellApplication {
          inherit name;
          # Keep pi itself in the wrapper's closure even if a future
          # change stops interpolating the path into `text`.
          runtimeInputs = [pi-pkg];
          # Load the project's .envrc first. stdin is pi's (RPC mode), hence
          # /dev/null; a broken .envrc must not keep pi from starting.
          text = ''
            if [ -f .envrc ]; then
              export DIRENV_CONFIG=${jailDirenvConfig}
              if direnv_env="$(timeout 30 ${pkgs.lib.getExe pkgs.direnv} export bash </dev/null)"; then
                eval "$direnv_env"
              else
                echo "${name}: loading .envrc failed, continuing without it" >&2
              fi
              unset direnv_env
            fi
            exec ${pkgs.lib.getExe pi-pkg} ${extArgs} "$@"
          '';
        };

    # Bundle containing ONLY the NuGet artifacts of the packages passed via
    # `nugetPackages` (e.g. the custom godot-mono fork). Layout (bound
    # read-only at `/nuget` inside the jail):
    #
    #   /nuget/packages/     extracted package trees (NUGET_FALLBACK_PACKAGES)
    #   /nuget/source/       flat folder of .nupkg files (NuGet package source)
    #   /nuget/NuGet.Config  user-level config pointing at /nuget/source
    #
    # The contents are dereference-copied on purpose: the godot nuget trees
    # are stitched together with store-path symlinks and the editor's
    # runtime closure is huge. Copying makes the bundle self-contained, so
    # the jail can ro-bind this ONE small store path instead of pulling the
    # whole godot editor closure into the sandbox.
    nugetBundle =
      pkgs.runCommand "${name}-nuget"
      # `name` is the wrapper's name ("pi"); the combinators below
      # interpolate this store path into the wrapper text.
      {}
      ''
        set -eu
        mkdir -p "$out"/nuget/source "$out"/nuget/packages
        for pkg in ${lib.concatStringsSep " " (map (p: "${p}") nugetPackages)}; do
          # `cp -rL` dereferences: the godot nuget trees are stitched
          # together with store symlinks, and the bundle must stay
          # self-contained (see above).
          if [ -d "$pkg"/share/nuget/packages ]; then
            cp -rL "$pkg"/share/nuget/packages/. "$out"/nuget/packages/
          fi
          # Flatten every .nupkg the package ships: `share/nuget/source`
          # (the godot build moves GodotSharp/Tools/nupkgs there) plus
          # any libexec subdir shipping its own set (e.g. the locally
          # versioned Godot.NET.Sdk nupkgs pushed via --push-nupkgs-local).
          # The 2dog fork build ships a flat feed in share/2dog-feed.
          for dir in "$pkg"/share/nuget/source "$pkg"/share/2dog-feed "$pkg"/libexec; do
            [ -d "$dir" ] || continue
            find "$dir" -type f -name '*.nupkg' \
              -exec cp {} "$out"/nuget/source/ \;
          done
        done
        # With the 2dog fork feed in the bundle, add package source mapping:
        # its 2dog/Godot packages must never be taken from nuget.org's
        # same-named public packages (https://2dog.dev/godot-forks.html).
        # Without it, keep the plain config (stock Godot projects can still
        # restore their Godot.NET.Sdk from nuget.org).
        mapping=""
        if compgen -G "$out/nuget/source/2dog.*.nupkg" >/dev/null; then
          mapping='
          <packageSourceMapping>
            <packageSource key="jail-godot-nuget">
              <package pattern="2dog" />
              <package pattern="2dog.*" />
              <package pattern="Godot.*" />
              <package pattern="GodotSharp*" />
            </packageSource>
            <packageSource key="nuget.org">
              <package pattern="*" />
            </packageSource>
          </packageSourceMapping>'
        fi
        cat >"$out"/nuget/NuGet.Config <<EOF
        <?xml version="1.0" encoding="utf-8"?>
        <configuration>
          <packageSources>
            <add key="nuget.org" value="https://api.nuget.org/v3/index.json" />
            <add key="jail-godot-nuget" value="/nuget/source" />
          </packageSources>$mapping
        </configuration>
        EOF
      '';

    # Wire the nuget bundle into the jail's dotnet toolchain.
    # `set-env` can only inject build-time literals, so the two runtime
    # pieces (per-user NUGET_PACKAGES under the rw-mounted ~/.cache, and
    # the NuGet.Config inside the ephemeral jail $HOME) run on the host
    # right before bwrap starts and append themselves via RUNTIME_ARGS,
    # mirroring the pass-env trick below.
    nugetJailOptions =
      lib.optionals (nugetPackages != [])
      (with jail.combinators; [
        # The bundle contains ONLY nuget artifacts, so a plain ro-bind
        # (no runtime-closure binding) is enough; nothing inside it needs
        # other store paths because everything was dereference-copied.
        (ro-bind "${nugetBundle}/nuget" "/nuget")

        # Offline restore source for the custom (versioned) SDK packages.
        (set-env "NUGET_FALLBACK_PACKAGES" "/nuget/packages/")

        # User-level NuGet.Config inside the ephemeral jail home. bwrap's
        # `--dir` creates the leading dirs in the (tmpfs) home before the
        # ro-bind mounts the config file into place.
        (compose [
          (add-runtime ''
            RUNTIME_ARGS+=(
              --dir "$HOME/.nuget"
              --dir "$HOME/.nuget/NuGet"
              --ro-bind ${nugetBundle}/nuget/NuGet.Config "$HOME/.nuget/NuGet/NuGet.Config"
            )
          '')
        ])

        # Persist the dotnet global packages folder in ~/.cache (bound
        # read-write by commonJailOptions) so restore results survive
        # across jail sessions.
        (compose [
          (add-runtime ''
            NUGET_PACKAGES="$HOME"/.cache/nuget/packages
          '')
          (unsafe-add-raw-args ''--setenv NUGET_PACKAGES "''$NUGET_PACKAGES"'')
        ])
      ]);
    # Agent skills bundle jail options. The bundle (a symlinkJoin) binds at
    # ~/.agents/skills. bwrap processes mounts in argument order and needs a
    # bind target's parent to exist inside the sandbox, so --dir creates
    # ~/.agents (and the skills mountpoint) in the ephemeral jail home BEFORE
    # the --ro-bind runs -- which is why both live in RUNTIME_ARGS: static
    # bwrap args (state.cmd) are emitted before "''${RUNTIME_ARGS[@]}" in the
    # wrapper (see jail.nix's final text template), exactly like
    # nugetJailOptions does for ~/.nuget. The bundle's internal symlinks
    # point at other store paths, so its runtime closure is bound too, via
    # add-pkg-deps -> additionalRuntimeClosures (this also prepends the
    # bundle's non-existent /bin to $PATH, which is harmless).
    agentSkillsJailOptions =
      lib.optionals (agentSkills != null)
      (with jail.combinators; [
        (add-runtime ''
          RUNTIME_ARGS+=(
            --dir "$HOME/.agents"
            --dir "$HOME/.agents/skills"
            --ro-bind ${agentSkills} "$HOME/.agents/skills"
          )
        '')
        (add-pkg-deps [agentSkills])
      ]);

    # Git identity + sign-only gpg-agent access.
    #
    # Signing never exposes the host agent socket itself. Instead, on the
    # host (before bwrap starts) the wrapper:
    #   1. builds a throwaway GNUPGHOME holding only the signing key's
    #      PUBLIC key (exported from the host keyring at invocation time,
    #      so key rotation needs no rebuild) and a gpg.conf with
    #      no-autostart (the jail must never spawn its own agent);
    #   2. starts lib/gpg-sign-proxy.py, an Assuan filter in front of the
    #      host agent's extra socket (restricted mode; falls back to the
    #      main socket if the extra one isn't there). It only forwards the
    #      commands needed for PKSIGN, and only for the key's currently
    #      valid [S]-capable (sub)keygrips -- PKDECRYPT, SCD passthrough,
    #      secret key export, passphrase/cache access, the [A] (ssh) key,
    #      key listing, pinentry redirection, ... are all refused;
    #   3. binds that GNUPGHOME at ~/.gnupg and the proxy socket at the
    #      default agent socket path (/run/user/$UID/gnupg/S.gpg-agent;
    #      gpg uses that socketdir because the jail homedir is the default
    #      ~/.gnupg).
    # Both are torn down by add-cleanup when the jail exits (the proxy
    # also has PDEATHSIG as a backstop).
    signingKeyId =
      if gitIdentity != null && (gitIdentity.signingKey or null) != null
      then lib.replaceStrings [" "] [""] gitIdentity.signingKey
      else null;
    gitConfig = pkgs.writeText "${name}-gitconfig" (lib.generators.toGitINI ({
        user =
          {inherit (gitIdentity) name email;}
          // lib.optionalAttrs (signingKeyId != null) {signingKey = signingKeyId;};
      }
      // lib.optionalAttrs (signingKeyId != null) {
        gpg.program = "${pkgs.gnupg}/bin/gpg";
        commit.gpgSign = gitIdentity.signByDefault or true;
        tag.gpgSign = gitIdentity.signByDefault or true;
      }));
    gpgHost = "${pkgs.gnupg}/bin";
    # In Paseo sessions, sign with its SSH key instead.
    paseoSigning = pkgs.callPackage ./paseo-signing.nix {};
    gitConfigPaseo =
      pkgs.writeText "${name}-gitconfig-paseo" (lib.generators.toGitINI (paseoSigning.gitConfig
          // {user = {inherit (gitIdentity) name email;};}));
    gitJailOptions =
      lib.optionals (gitIdentity != null)
      (with jail.combinators; [
        (add-runtime ''
          GIT_JAIL_CONFIG=${gitConfig}
          if [ -n "''${${paseoSigning.envVar}:-}" ]; then
            GIT_JAIL_CONFIG=${gitConfigPaseo}
            RUNTIME_ARGS+=(--ro-bind-try ${paseoSigning.dir} ${paseoSigning.dir})
          fi
          RUNTIME_ARGS+=(
            --dir "$HOME/.config"
            --dir "$HOME/.config/git"
            --ro-bind "$GIT_JAIL_CONFIG" "$HOME/.config/git/config"
          )
        '')
        (add-pkg-deps [paseoSigning.signProgram paseoSigning.keyCommand])
        # jj (in commonPkgs) reads its identity from its own config/env.
        (set-env "JJ_USER" gitIdentity.name)
        (set-env "JJ_EMAIL" gitIdentity.email)
      ])
      ++ lib.optionals (signingKeyId != null)
      (with jail.combinators; [
        (add-pkg-deps [pkgs.gnupg])
        (add-cleanup ''
          if [ -n "''${GPG_PROXY_PID:-}" ]; then kill "$GPG_PROXY_PID" 2>/dev/null || true; fi
          if [ -n "''${GPG_PROXY_DIR:-}" ]; then rm -rf "$GPG_PROXY_DIR"; fi
        '')
        (add-runtime ''
          if [ -z "''${${paseoSigning.envVar}:-}" ]; then
          GPG_PROXY_PID=""
          GPG_PROXY_DIR="$(mktemp -d "''${XDG_RUNTIME_DIR:-/tmp}/${name}-gpg.XXXXXX")"
          mkdir -m 700 "$GPG_PROXY_DIR/gnupg"
          mapfile -t GPG_SIGN_GRIPS < <(
            ${gpgHost}/gpg --batch --with-colons --with-keygrip -k ${signingKeyId} 2>/dev/null \
              | ${pkgs.gawk}/bin/awk -F: '/^(pub|sub):/ { ok = ($2 !~ /[erdin]/ && $12 ~ /s/) } /^grp:/ && ok { print $10; ok = 0 }'
          ) || true
          GPG_UPSTREAM="$(${gpgHost}/gpgconf --list-dirs agent-extra-socket)"
          [ -S "$GPG_UPSTREAM" ] || GPG_UPSTREAM="$(${gpgHost}/gpgconf --list-dirs agent-socket)"
          if [ "''${#GPG_SIGN_GRIPS[@]}" -gt 0 ] && [ -S "$GPG_UPSTREAM" ] \
            && ${gpgHost}/gpg --batch --export ${signingKeyId} 2>/dev/null \
              | ${gpgHost}/gpg --batch --quiet --no-autostart --homedir "$GPG_PROXY_DIR/gnupg" --import 2>/dev/null; then
            printf 'no-autostart\ntrust-model always\n' >"$GPG_PROXY_DIR/gnupg/gpg.conf"
            GPG_PROXY_ARGS=()
            for g in "''${GPG_SIGN_GRIPS[@]}"; do GPG_PROXY_ARGS+=(--allow-grip "$g"); done
            ${pkgs.python3}/bin/python3 -I ${./gpg-sign-proxy.py} \
              "$GPG_PROXY_DIR/gnupg/S.gpg-agent" "$GPG_UPSTREAM" "''${GPG_PROXY_ARGS[@]}" </dev/null >/dev/null 2>&1 &
            GPG_PROXY_PID=$!
            for _ in $(seq 50); do [ -S "$GPG_PROXY_DIR/gnupg/S.gpg-agent" ] && break; sleep 0.05; done
            GPG_JAIL_SOCKDIR="/run/user/$(id -u)/gnupg"
            RUNTIME_ARGS+=(
              --perms 0700 --dir "$GPG_JAIL_SOCKDIR"
              --bind "$GPG_PROXY_DIR/gnupg/S.gpg-agent" "$GPG_JAIL_SOCKDIR/S.gpg-agent"
              # (also at ~/.gnupg/S.gpg-agent via this bind, in case gpg
              # falls back to the homedir socket)
              --bind "$GPG_PROXY_DIR/gnupg" "$HOME/.gnupg"
            )
          else
            echo "${name}: gpg signing key ${signingKeyId} or agent not available; commit signing will fail in the jail" >&2
          fi
          fi
        '')
      ]);
  in
    jail name program (with jail.combinators; (
      commonJailOptions
      ++ gitJailOptions
      ++ githubJailOptions
      ++ nugetJailOptions
      ++ podmanJailOptions
      ++ extraCombinators
      ++ [
        (add-pkg-deps commonPkgs)
        (add-pkg-deps [jailPass])
        (add-pkg-deps extraPkgs)
      ]
      ++ agentSkillsJailOptions
    ))
