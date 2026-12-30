# Names of the secrets for the jailed pi: every top-level `pi-*` key in
# secrets.yaml (sops leaves the names readable). They end up in
# /run/secrets/pi-<name>, where `pass <name>` in the jail finds them. To add
# one, `sops secrets.yaml` and rebuild; every jailed agent can read it.
let
  lines = builtins.filter builtins.isString (builtins.split "\n" (builtins.readFile ../secrets.yaml));
  keys = map (line: builtins.head (builtins.split ":" line)) lines;
in
  builtins.filter (key: builtins.substring 0 3 key == "pi-") keys
