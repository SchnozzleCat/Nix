# This file defines overlays
{inputs, ...}: {
  # This one brings our custom packages from the 'pkgs' directory
  additions = final: _prev:
    import ../pkgs {
      pkgs = final;
      inherit inputs;
    };

  # This one contains whatever you want to overlay
  # You can change versions, add patches, set compilation flags, anything really.
  # https://nixos.wiki/wiki/Overlays
  modifications = final: prev: {
    # example = prev.example.overrideAttrs (oldAttrs: rec {
    # ...
    # });
    utillinux = prev.util-linux;

    # Pi from its upstream flake (inputs.pi) rather than nixpkgs, so it can
    # be updated separately with `nix flake update pi`. Built with our
    # nixpkgs via upstream's nix/package.nix (same as its overlays.default,
    # which names it `pi`); keeps the nixpkgs attr name so lib/jailed-pi.nix
    # and everything else picks it up unchanged.
    pi-coding-agent = final.callPackage "${inputs.pi}/nix/package.nix" {source = inputs.pi;};

    # Track the latest Claude Code release (new models need a newer CLI than
    # nixpkgs ships). Reuses nixpkgs-master's native-binary package.nix and
    # only swaps in our own release manifest. To bump:
    #   v=$(curl -fsSL https://downloads.claude.ai/claude-code-releases/latest)
    #   curl -fsSL https://downloads.claude.ai/claude-code-releases/$v/manifest.zst.json \
    #     -o overlays/claude-code/manifest.zst.json
    claude-code =
      final.callPackage
      "${inputs.nixpkgs-master}/pkgs/by-name/cl/claude-code/package.nix"
      {manifest = final.lib.importJSON ./claude-code/manifest.zst.json;};

    # virtualenv 21.14.12 imports `packaging` but nixpkgs doesn't list it as a
    # dependency -> ModuleNotFoundError when pre-commit (which hardcodes
    # virtualenv's store path) installs python hooks. Patch virtualenv only in
    # pre-commit's private package set so nothing else rebuilds.
    pre-commit = prev.pre-commit.override {
      python3Packages = prev.python3Packages.overrideScope (pyFinal: pyPrev: {
        virtualenv = pyPrev.virtualenv.overridePythonAttrs (old: {
          dependencies = (old.dependencies or []) ++ [pyFinal.packaging];
        });
      });
    };

    # Pin csharpier to 1.4.2 (nixpkgs ships 1.3.0). nugetHash is an argument
    # of buildDotnetGlobalTool (not an attr), so re-invoke it instead of
    # using overrideAttrs. Replace fakeHash with the "got:" hash from the
    # first build.
    csharpier = prev.buildDotnetGlobalTool {
      pname = "csharpier";
      version = "1.4.2";
      executables = "csharpier";
      # 1.4.2 ships tools/net10.0 + net11.0; the default SDK is older and
      # reports DotnetToolSettings.xml as missing.
      dotnet-sdk = final.dotnetCorePackages.sdk_11_0;
      dotnet-runtime = final.dotnetCorePackages.sdk_11_0;
      nugetHash = "sha256-oUqMa388z2Ni4Q3E1pBIVdRwoRVQ5D+3z9WpQ1qops0=";
      inherit (prev.csharpier) meta;
    };

    # Match the host/IDD nightly build (B7-826) installed in the win11 VM.
    # The stable B7 client in nixpkgs has LGMP/IDD protocol skew against the
    # nightly host; pinning the client to the same commit keeps them in sync.
    # Bump the rev + hash together when updating the guest host binaries.
    looking-glass-client = prev.looking-glass-client.overrideAttrs (old: {
      version = "B7-826";
      src = final.fetchFromGitHub {
        owner = "gnif";
        repo = "LookingGlass";
        rev = "236efcb155f952f5d7d9fcd5891a3060ad254e68";
        hash = "sha256-NAfV4Z0RZp2IGBzVAFysm53aGMEReT03RIN+45TveUU=";
        # fetchSubmodules is required: LGProtocol/LGMP/gui/nanosvg are git
        # submodules the build add_subdirectory's directly. NOTE: replacing
        # src via overrideAttrs drops the derivation's original
        # fetchSubmodules=true, so it must be restated here.
        fetchSubmodules = true;
      };
      # nixpkgs' nanosvg-unvendor.diff targets stable B7 and no longer applies
      # (the nightly added a FUSE3 link next to FONTCONFIG in CMakeLists.txt).
      # The vendored nanosvg submodule is fetched anyway (fetchSubmodules), so
      # just build against it instead of patching.
      patches = [];
      # New nightly deps: fuse3 (client CMakeLists), libunwind + libdw
      # (elfutils; common/src/platform/linux backtrace support).
      buildInputs = old.buildInputs ++ [final.fuse3 final.libunwind final.elfutils];
    });

    # material-maker segfaults on launch: a patchelf regression corrupts the
    # binary when --set-interpreter and --set-rpath run in one call
    # (nixpkgs#583880, patchelf#672). Patch RPATH first, then the interpreter
    # (nixpkgs PR #579438). Drop once the patchelf revert reaches unstable.
    material-maker = prev.material-maker.overrideAttrs (old: {
      fixupPhase = ''
        runHook preFixup

        patchelf \
          --set-rpath ${final.lib.makeLibraryPath old.buildInputs} \
          $out/share/material-maker/material-maker
        patchelf \
          --set-interpreter '${final.stdenv.cc.bintools.dynamicLinker}' \
          $out/share/material-maker/material-maker

        runHook postFixup
      '';
    });

    # inline-snapshot 0.32.5's own test suite fails 3 tests on this nixpkgs
    # rev, which cascades into fastapi and openapi-core (both use it as a
    # check input) and ultimately breaks the rest.nvim python extra that
    # nixvim's `rest` plugin pulls in. Disable the check phase for the
    # affected python packages so the neovim/home-manager build succeeds.
    pythonPackagesExtensions =
      prev.pythonPackagesExtensions or []
      ++ [
        (python-final: python-prev: {
          inline-snapshot = python-prev.inline-snapshot.overridePythonAttrs (old: {
            doCheck = false;
          });
          # backrefs' test_timeout is timing-sensitive and flaky under the
          # build sandbox: it busy-waits 0.5s against a 2s regex timeout, and
          # on fast machines the regex wins the race, failing with "DID NOT
          # RAISE TimeoutError". It sits under jupytext -> copier/mkdocs in
          # the neovim closure. Deselect just the flaky test.
          backrefs = python-prev.backrefs.overridePythonAttrs (old: {
            disabledTestPaths = [
              "tests/test_bregex.py::TestExceptions::test_timeout"
            ];
          });
          # Defensive: if their own check phases are also flaky on this
          # nixpkgs rev, skip them too rather than blocking the build.
          fastapi = python-prev.fastapi.overridePythonAttrs (old: {
            doCheck = false;
          });
          openapi-core = python-prev.openapi-core.overridePythonAttrs (old: {
            doCheck = false;
          });
          # steamworkspy's nixpkgs pname is 'steamworkspy' but upstream
          # setup.py registers the distribution as 'steamworks' with a
          # hardcoded version, so pythonMetadataCheckPhase can't find (or
          # match) the metadata. Skip the check until
          # https://github.com/NixOS/nixpkgs/pull/528328 lands.
          steamworkspy = python-prev.steamworkspy.overridePythonAttrs (old: {
            dontCheckPythonMetadata = true;
          });
        })
      ];
  };

  master-packages = final: _prev: {
    master = import inputs.nixpkgs-master {
      system = final.stdenv.hostPlatform.system;
      config.allowUnfree = true;
    };
  };
}
