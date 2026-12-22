# Declarative pi extensions for the jailed pi agent (extensionPackages of
# pkgs.makeJailedPi). Mirrors the neovim external-plugin pattern
# (home/neovim/extraPlugins.nix + buildPlugin in home/neovim/neovim.nix):
# each entry is either
#
#   { pkg = <pi package derivation>; }         -- already-built package
#                                                 directory
#   { name = "owner/repo"; version = <rev>;    -- fetched from GitHub and
#       hash = "..."; npmDepsHash = "..."; }      built by
#                                                 pkgs.buildPiExtension
#                                                 (lib/pi-extension.nix),
#                                                 which handles the
#                                                 owner/repo split,
#                                                 fetching, npm layer
#                                                 and node_modules.
#
# The caller (home/linus.nix) maps this list over the pkg/build split, so
# adding an upstream extension is just the name + pinned rev + hashes.
# `buildPiExtension` also accepts `patches` (source patches, e.g. the
# agentic-af lockfile fix) and `pruned` (paths dropped from the installed
# package dir, e.g. extensions only meant for pi.nvim).
#
# Hash recipe when pinning/bumping a repo: run
#   nix --extra-experimental-features 'nix-command flakes' \
#     flake prefetch github:<owner>/<repo>/<rev>
# to get `hash`, then set `npmDepsHash` to pkgs.lib.fakeHash and paste the
# "got: sha256-..." into the spec from the failed build.
{
  pkgs,
  inputs,
}: [
  # Lumiere's /lumiere command + lumiere_reply tool, taken from the same
  # pinned flake input as the lumiere binary (inputs.lumiere, see flake.nix)
  # so extension and CLI versions always match. Upstream's manifest points
  # at ./dist/index.js (a tsc output not in git); pi loads TS via jiti, so
  # repoint it at ./index.ts instead of building. No runtime npm deps (only
  # pi-provided peers), so no node_modules needed. Tests/scripts dropped.
  {
    pkg =
      pkgs.runCommand "pi-lumiere" {nativeBuildInputs = [pkgs.jq];} ''
        mkdir -p "$out"
        cp ${inputs.lumiere}/pi-extension/{index,mux,review-display}.ts \
          ${inputs.lumiere}/pi-extension/{README.md,LICENSE} "$out/"
        jq '.pi.extensions = ["./index.ts"] | del(.scripts, .devDependencies)' \
          ${inputs.lumiere}/pi-extension/package.json > "$out/package.json"
      '';
  }
  {
    name = "alex35mil/agentic-af";
    version = "2b100534808ee99c0085214b1583db7877ef73bf"; # main, 2026-11-05
    hash = "sha256-hoydlP1Zc3FRMHO9ZTansFeUO7/aDo6tVRsn+ktE6Fw=";
    npmDepsHash = "sha256-Vj91V5flg+xB2NY96cJzCjlVq9g2O3o1dfBYO9oeJ18=";
    # Drop for the jailed pi TUI build:
    #   extensions/permissions -- pi.nvim-driven edit-review flow (and its
    #     allow/deny/ask rules would otherwise stall tool calls in the TUI;
    #     was extensions/permission [singular] at the old 5505c49 pin).
    #   workflows -- the Epic/Task/Gig suite; requires a GitHub/Linear
    #     tracker and PR forge credentials, i.e. exactly the host gh/secret
    #     plumbing the jail's commonPkgs deliberately excludes (see
    #     lib/jailed-pi.nix). The package.json manifest globs
    #     (./workflows/extensions, ./workflows/skills) simply load nothing
    #     with the directory gone. Revisit if you ever wire tracker creds
    #     into the jail.
    #   extensions/mcp -- redundant: pi 1.3+ ships native MCP support, and
    #     this only wraps it with tool metadata/decorators. Dropping it
    #     leaves pi's built-in /mcp (reads <agent-dir>/mcp.json) in charge.
    pruned = ["extensions/permissions" "extensions/mcp" "workflows"];
  }
  # NOTE: earendil-works/pi-claude-code (+ the `claude` CLI) is no longer
  # listed here: lib/jailed-pi.nix bakes both into every jail.
]
