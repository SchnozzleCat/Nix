# Commit signing in Paseo sessions: an SSH key only used for signatures, held
# by an ssh-agent outside the sandbox (paseo-signing.service in
# nixos/paseo.nix). The YubiKey can't be unlocked remotely. Sessions can ask
# for signatures but not read the key.
{
  writeShellApplication,
  openssh,
}: rec {
  dir = "/run/paseo-signing";
  socket = "${dir}/agent.sock";

  # Set in the Paseo sandbox; makes the pi jail use this instead of gpg.
  envVar = "PI_JAIL_SSH_SIGNING";

  signProgram = writeShellApplication {
    name = "paseo-ssh-sign";
    text = ''SSH_AUTH_SOCK=${socket} exec ${openssh}/bin/ssh-keygen "$@"'';
  };
  keyCommand = writeShellApplication {
    name = "paseo-signing-key";
    text = "SSH_AUTH_SOCK=${socket} exec ${openssh}/bin/ssh-add -L";
  };

  gitConfig = {
    gpg.format = "ssh";
    gpg.ssh = {
      program = "${signProgram}/bin/paseo-ssh-sign";
      defaultKeyCommand = "${keyCommand}/bin/paseo-signing-key";
    };
    commit.gpgSign = true;
    tag.gpgSign = true;
  };
}
