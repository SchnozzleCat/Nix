# Runs a GUI program on a private virtual display, optionally taking a
# screenshot of it. For agents that can't (Paseo) or shouldn't use the real
# desktop; only needs a GPU render node (/dev/dri/renderD*).
{
  writeShellApplication,
  coreutils,
  bash,
  cage,
  grim,
  wlr-randr,
  mesa,
}:
writeShellApplication {
  name = "virtual-display";
  runtimeInputs = [coreutils bash cage grim wlr-randr];
  text = ''
    usage() {
      echo "usage: virtual-display [-r WxH] [-s FILE.png] [-t SECONDS] COMMAND [ARGS...]"
      echo "  -r  resolution (default: 1920x1080)"
      echo "  -s  save a screenshot after SECONDS, then stop COMMAND"
      echo "  -t  how long to wait before the screenshot (default: 10)"
    }

    shot="" delay=10 size=1920x1080
    while getopts "r:s:t:h" opt; do
      case "$opt" in
        r) size="$OPTARG" ;;
        s) shot="$(realpath -m "$OPTARG")" ;;
        t) delay="$OPTARG" ;;
        h) usage; exit 0 ;;
        *) usage >&2; exit 2 ;;
      esac
    done
    shift $((OPTIND - 1))
    [ $# -gt 0 ] || { usage >&2; exit 2; }

    # Own runtime dir, so that nothing here can reach a real compositor.
    XDG_RUNTIME_DIR="$(mktemp -d /tmp/virtual-display.XXXXXX)"
    export XDG_RUNTIME_DIR
    trap 'rm -rf "$XDG_RUNTIME_DIR"' EXIT
    unset WAYLAND_DISPLAY DISPLAY

    export WLR_BACKENDS=headless WLR_LIBINPUT_NO_DEVICES=1 WLR_RENDERER=gles2
    # The jails have no /run/opengl-driver.
    export GBM_BACKENDS_PATH=${mesa}/lib/gbm
    export LIBGL_DRIVERS_PATH=${mesa}/lib/dri
    export __EGL_VENDOR_LIBRARY_FILENAMES=${mesa}/share/glvnd/egl_vendor.d/50_mesa.json
    export VK_DRIVER_FILES=${mesa}/share/vulkan/icd.d

    # cage has no option for the size, so set it from the inside, before the
    # program starts. HEADLESS-1 is the name wlroots gives the virtual output.
    # shellcheck disable=SC2016  # expanded by the inner shell
    resize='wlr-randr --output HEADLESS-1 --custom-mode "$1" || exit 1; shift;'

    # -d: no client-side title bars; Godot leaves a black strip for one.
    if [ -z "$shot" ]; then
      cage -d -- bash -c "$resize"' exec "$@"' _ "$size" "$@"
    else
      rm -f "$shot"
      # shellcheck disable=SC2016  # expanded by the inner shell
      cage -d -- bash -c "$resize"'
        shot="$1" delay="$2"; shift 2
        "$@" &
        pid=$!
        sleep "$delay"
        if kill -0 "$pid" 2>/dev/null; then
          grim "$shot"
          kill "$pid"
        fi
      ' _ "$size" "$shot" "$delay" "$@" || true
      if [ ! -s "$shot" ]; then
        echo "virtual-display: no screenshot; invalid size, or the program exited within $delay s" >&2
        exit 1
      fi
      echo "virtual-display: saved $shot" >&2
    fi
  '';
}
