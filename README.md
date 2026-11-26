# macosdragfix

Move a window by dragging the empty part of its title bar on macOS Golden Gate. This is a personal fork of [magnum/macosdragfix](https://github.com/magnum/macosdragfix). Users have reported the drag failure on the public 27.2.1 release (26B131), including in [Warp](https://github.com/warpdotdev/warp/issues/16508#issuecomment-7056125895) and [Claude Desktop](https://github.com/anthropics/claude-code/issues/102613). A narrow draggable strip at the top of a Chrome or Slack window is consistent with those reports.

**The workaround turns off when the macOS build changes.** Try dragging normally after each update. If the problem persists, one command enables the fix for that build.

## Install on Apple Silicon

Download the archive and checksum file from [Releases](https://github.com/parasj/macosdragfix/releases/latest). In their download directory run:

```sh
shasum -a 256 -c SHA256SUMS
tar -xzf macosdragfix-macos-arm64.tar.gz
cd macosdragfix-macos-arm64
./dragfixctl install
```

The installer runs as your user. It copies the binary and controller to `~/Library/Application Support/macosdragfix/`, records the current macOS build, and loads a per-user login agent. In **System Settings → Privacy & Security → Accessibility**, grant access to the installed `macosdragfix` executable, then run the enable command below. In the file picker use **⌘⇧G** to enter the install directory. The release uses an ad-hoc signature. If Gatekeeper or your organization's policy requires an identified developer, build locally from the reviewed source or use your organization's signing process. A binary upgrade may require removing the previous Accessibility entry and adding the replacement.

```sh
ctl="$HOME/Library/Application Support/macosdragfix/dragfixctl"
"$ctl" status
"$ctl" enable
```

## After a macOS update

The first launch on a different Apple build exits before requesting Accessibility or creating an event tap. This includes point updates and beta builds. The login agent runs once at login and allows a clean exit. A running process also checks approval every 30 seconds. The binary, config, and prior approval stay on disk so you can test the new OS with the workaround off.

- If window dragging works, leave the tool dormant, or run `"$ctl" uninstall`.
- If dragging still fails, run `"$ctl" enable`. This records the current build and starts the agent. Reinstalling the same release also enables it.
- To stop it yourself, run `"$ctl" disable`. `"$ctl" status` shows the current build, approved build, Accessibility status and launchd state.
- To remove it, run `"$ctl" uninstall`. Your rules and `~/Library/Logs/macosdragfix.log` are preserved. You can remove the Accessibility entry in System Settings.

The test for an OS update is an exact build comparison. Only you can judge whether the native drag issue has been fixed on your hardware.

## Drag behavior and configuration

A session event tap watches left-button presses, drags, and releases. A worker checks the hit element and its ancestors using public Accessibility APIs. A confirmed empty title-band drag moves the window through `AXPosition`. Positions and the four-point movement threshold use logical screen points, including on scaled displays.

Clicks, double-clicks, reported controls, resize margins and full-screen windows stay with the application. Chrome's tab-strip check measures controls at the time of the press. A slow or incomplete check yields to the app, as does a gesture that crosses the movement threshold before classification finishes. On a slow app, briefly holding the press before dragging can help. Electron apps can expose incomplete control information. Add an exclusion for any custom control that the app fails to identify. After a Slack or Chrome drag, the mover checks briefly for a return to the starting position. It can reapply the drop once when it has observed a successful move. A different position, changed size, or new press cancels the correction. The tool has no independent window snapping.

To investigate one spot, run `"$ctl" probe` and hover over it within three seconds. The installed executable uses its existing Accessibility grant to run the same hit test as a press. It reports eligibility, the reason when a spot is excluded, and the elapsed time. The probe works while the workaround is disabled and leaves window positions and build approval untouched. It samples the title band only. The live drag also depends on the modifier keys and how soon you move the pointer.

On first approved launch, the tool creates `~/.macosdragfix.yml`. Keep the bundled example or edit the file. App names or bundle IDs select rules. The file supports the original limited YAML syntax, including `xoffset`, `yoffset`, `band`, and named `exclude` rectangles. Changes apply on the next press. For example:

```yaml
"1Password":
  bundle: com.1password.1password
  exclude:
    - name: search
      x: 248
      y: 0
      right: 8
      height: 48
```

`x` and `y` are relative to the window's top-left. Provide `width` and `height`, or leave an inset from the opposite edge with `right` and `bottom`.

To leave an app entirely under native window handling, add a rule like this:

```yaml
"Finder":
  bundle: com.apple.finder
  enabled: false
```

Existing rules default to enabled.

| Option | Default | Meaning |
| --- | --- | --- |
| `-x`, `--xoffset` | 10 | Side margins reserved for resizing |
| `-y`, `--yoffset` | 8 | Top margin reserved for resizing |
| `-b`, `--band` | 34 | Lower boundary of the draggable band |
| `-m`, `--mod` | none | Required keys, such as `ctrl+cmd`. Control-click stays available for contextual menus unless Control is explicitly requested. |

CLI options override `MACOSDRAGFIX_XOFFSET`, `MACOSDRAGFIX_YOFFSET`, `MACOSDRAGFIX_BAND`, and `MACOSDRAGFIX_MOD`. Use per-app rules to tune the login service. `macosdragfix --dump-config` lists the effective exclusions.

## Build and test

On an Apple Silicon Mac with Xcode or Command Line Tools providing Swift 6:

```sh
make package
./build/macosdragfix --status
```

This produces the same archive layout as CI. Run `./dragfixctl install` from the checkout to install your build. For foreground debugging, stop the login agent with `dragfixctl disable`, run `./build/macosdragfix --enable`, then `./build/macosdragfix`. Press Control-C to stop it. Grant Accessibility to the executable you actually run.

`make test` runs gesture, stale-work, Chrome hit-testing, configuration, OS approval and installer regressions without installing a service or requesting Accessibility. GitHub Actions builds pull requests and pushes to main. A pushed `vX.Y.Z` tag matching the executable's version runs the same tests, checks the unpacked archive, then publishes it with SHA-256 checksums.

For a physical acceptance test, drag Chrome and Slack by an empty title-bar area on both displays. Check tab reordering, toolbar buttons, text selection, double-click zoom, corner resize and a quick release followed by a different window drag. Verify the window ends at the pointer and stays there. Confirm that `dragfixctl disable` restores native handling.
