---
name: virtual-display
description: Run a GUI program such as Godot on a private virtual display and take screenshots of it. Use when a window is needed but WAYLAND_DISPLAY is empty (e.g. in Paseo sessions), or to check visually what a program renders.
---

# Virtual display

`virtual-display` runs a program on a hidden 1920x1080 display with GPU rendering
(`-r 1280x720` etc. for other sizes). The user can't see it; look at the
screenshots yourself with the read tool. There is no sound.

```bash
# Run for 15 seconds, save a screenshot, stop the program
virtual-display -s /tmp/shot.png -t 15 \
  godot-mono --display-driver wayland --path path/to/project
```

- For Godot, always pass `--display-driver wayland`.
- `no screenshot` means the program exited early or the size was invalid; see the
  output.
- Without `-s` the program runs until it exits, so wrap it in `timeout`.
- For imports, scripts and tests, `godot-mono --headless` is enough and faster.
- To show the user a window on their desktop, pi must be started from a
  terminal there, not from Paseo.
