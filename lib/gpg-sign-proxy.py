"""Sign-only gpg-agent proxy for the pi jail (see lib/jailed-pi.nix).

Listens on a Unix socket that is bind-mounted into the jail as the jail's
`S.gpg-agent`, and relays Assuan traffic to the host's gpg-agent -- but
only the handful of commands gpg needs to make a signature:

  * PKDECRYPT, SCD (raw smartcard passthrough, which would allow card-side
    decryption/auth), EXPORT_KEY, GET_PASSPHRASE, PRESET_PASSPHRASE, GENKEY,
    PASSWD, ... everything not explicitly allow-listed is refused with
    GPG_ERR_FORBIDDEN.
  * SIGKEY/SETKEY only accepts the keygrips passed via --allow-grip (the
    [S]-capable subkeys), so the jail can't PKSIGN with e.g. the [A] subkey
    (that would let it answer SSH auth challenges).
  * OPTION lines that would point pinentry at a jail-controlled tty/display
    (ttyname=, display=, putenv=, ...) are swallowed with a fake OK, so the
    agent keeps prompting on the host session it was started for.

Upstream should be the agent's *extra* socket (restricted mode) for defense
in depth, but the allow-list here is the actual security boundary.

Usage: gpg-sign-proxy LISTEN_PATH UPSTREAM_PATH --allow-grip HEX [...]
"""

import ctypes
import os
import signal
import socket
import sys
import threading

# GPG_ERR_FORBIDDEN (251) from GPG_ERR_SOURCE_GPGAGENT (4).
ERR_FORBIDDEN = b"ERR 67109115 Forbidden <GPG Agent>\n"

ALLOWED_GETINFO = {
    b"version", b"pid", b"restricted", b"s2k_count", b"s2k_count_cal",
    b"s2k_time", b"jent_active", b"cmd_has_option", b"std_env_names",
}
# OPTIONs forwarded as-is; any other OPTION gets a local fake OK.
ALLOWED_OPTION_PREFIXES = (
    b"allow-pinentry-notify", b"agent-awareness=", b"lc-ctype=",
    b"lc-messages=",
)


def readline(f):
    line = f.readline(4096)
    if not line:
        raise EOFError
    if not line.endswith(b"\n"):
        line += b"\n"
    return line


def check(line, grips):
    """Return 'fwd', 'ok' (answer OK locally) or 'deny'."""
    stripped = line.strip()
    cmd, _, rest = stripped.partition(b" ")
    cmd = cmd.upper()
    rest = rest.strip()
    if cmd in (b"NOP", b"RESET", b"BYE", b"SETKEYDESC", b"SETHASH", b"PKSIGN"):
        return "fwd"
    if cmd in (b"SIGKEY", b"SETKEY"):
        return "fwd" if rest.upper() in grips else "deny"
    if cmd == b"HAVEKEY" and b"--list" in rest:
        # gpg's fast-path secret key listing: answer locally with only the
        # allowed grips instead of revealing the agent's key inventory.
        return "list"
    if cmd in (b"HAVEKEY", b"KEYINFO"):
        # Existence/stub checks for specific grips only; no listing.
        return "deny" if b"--list" in rest else "fwd"
    if cmd == b"GETINFO":
        sub = rest.split(b" ", 1)[0]
        return "fwd" if sub in ALLOWED_GETINFO else "deny"
    if cmd == b"OPTION":
        return "fwd" if rest.startswith(ALLOWED_OPTION_PREFIXES) else "ok"
    return "deny"


def handle(client, upstream_path, grips):
    up = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    try:
        up.connect(upstream_path)
    except OSError:
        client.sendall(b"ERR 67141713 No agent running <GPG Agent>\n")
        client.close()
        return
    cf = client.makefile("rb")
    uf = up.makefile("rb")
    try:
        # Greeting.
        client.sendall(readline(uf))
        while True:
            line = readline(cf)
            if line.startswith(b"#") or not line.strip():
                continue
            verdict = check(line, grips)
            if verdict == "deny":
                client.sendall(ERR_FORBIDDEN)
                continue
            if verdict == "ok":
                client.sendall(b"OK\n")
                continue
            if verdict == "list":
                raw = b"".join(bytes.fromhex(g.decode()) for g in sorted(grips))
                esc = b"".join(
                    b"%%%02X" % b if b in b"%\r\n" else bytes([b]) for b in raw
                )
                client.sendall(b"D " + esc + b"\nOK\n")
                continue
            up.sendall(line)
            # Relay the response; INQUIREs are answered by the client with
            # D/END/CAN lines only.
            while True:
                resp = readline(uf)
                client.sendall(resp)
                if resp.startswith((b"OK", b"ERR")):
                    break
                if resp.startswith(b"INQUIRE"):
                    while True:
                        data = readline(cf)
                        if not data.startswith((b"D ", b"END", b"CAN")):
                            # Protocol violation: drop the connection.
                            raise EOFError
                        up.sendall(data)
                        if data.startswith((b"END", b"CAN")):
                            break
            if line.strip().upper() == b"BYE":
                break
    except (EOFError, OSError):
        pass
    finally:
        for s in (client, up):
            try:
                s.close()
            except OSError:
                pass


def main():
    args = sys.argv[1:]
    listen_path, upstream_path = args[0], args[1]
    grips = set()
    i = 2
    while i < len(args):
        if args[i] == "--allow-grip":
            grips.add(args[i + 1].upper().encode())
            i += 2
        else:
            sys.exit(f"gpg-sign-proxy: unknown argument {args[i]}")
    if not grips:
        sys.exit("gpg-sign-proxy: no --allow-grip given")

    # Die with the jail wrapper (which execs into bwrap, keeping its pid).
    parent = os.getppid()
    try:
        ctypes.CDLL(None, use_errno=True).prctl(1, signal.SIGTERM)  # PR_SET_PDEATHSIG
    except Exception:
        pass
    if os.getppid() != parent:
        sys.exit(0)

    def cleanup(*_):
        try:
            os.unlink(listen_path)
            os.rmdir(os.path.dirname(listen_path))
        except OSError:
            pass
        os._exit(0)

    signal.signal(signal.SIGTERM, cleanup)
    signal.signal(signal.SIGHUP, cleanup)
    signal.signal(signal.SIGINT, signal.SIG_IGN)  # ^C belongs to pi

    srv = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    old = os.umask(0o177)
    srv.bind(listen_path)
    os.umask(old)
    srv.listen(16)
    while True:
        c, _ = srv.accept()
        threading.Thread(
            target=handle, args=(c, upstream_path, grips), daemon=True
        ).start()


if __name__ == "__main__":
    main()
