{
  lib,
  buildGoModule,
  fetchFromGitHub,
}:
# Terminal note-taking app (Bubble Tea TUI). Not in nixpkgs, and upstream has
# no flake.
buildGoModule (finalAttrs: {
  pname = "note";
  version = "0.3.0";

  src = fetchFromGitHub {
    owner = "armandsauzay";
    repo = "note";
    tag = "v${finalAttrs.version}";
    hash = "sha256-pVSQI2bKgzgNZ0ahsTUEjjDSivSPMci/WSx8qPCb0/o=";
  };

  vendorHash = "sha256-iXNOlqkMdmpAmyC2R+6Rj5IBo++Bj2p6rPxyyiRN8j8=";

  ldflags = [
    "-s"
    "-w"
    "-X main.version=${finalAttrs.version}"
  ];

  meta = {
    description = "Terminal-based markdown note-taking application";
    homepage = "https://github.com/armandsauzay/note";
    license = lib.licenses.mit;
    mainProgram = "note";
  };
})
