# Audio Switcher

<img src="assets/icons/icon_round.png" alt="Audio Switcher icon" width="96">

Audio Switcher is a small Windows utility for switching audio outputs in one click. I built it as a quality-of-life improvement: a quick way to switch between my headset and my PC speakers.

Choose two playback profiles, each with its own general and communications outputs, or leave communications unchanged. Microphones are never changed.

Audio Switcher runs once and exits. There is no background app, startup entry, service, telemetry, or runtime download.

## Get started

You need **Windows 10/11, Windows PowerShell 5.1, .NET Framework** and two active playback outputs. You can set up and run the app in your own folder without administrator rights, Visual Studio or extra modules.

1. Extract the repository ZIP or clone it into a folder you can write to. Paths with spaces are supported.
2. Connect both outputs and open **Setup.cmd**. Choose general outputs A and B, then communications for each. Enter `0` for **Keep unchanged**, Enter to accept a suggestion, or `q` to cancel. For A50 X, put the base in PC mode.
3. Setup builds `AudioSwitcher.exe` if needed, saves your profiles and creates the **Audio Switcher** desktop shortcut without changing your current output. Click the shortcut or executable to switch.

Suggested profiles for an Astro A50 X setup (my current headset):

| Profile | General playback | Communications playback |
| --- | --- | --- |
| A: headset | A50 X Game | A50 X Voice |
| B: speakers | Your speakers | The same speakers |

Choose any two active playback outputs, regardless of brand or model. Device names keep their Windows language; setup recognizes both `Speakers` and `Altavoces`. Normal switching uses saved endpoint IDs, not list positions.

### Installation files

Keep these files together in the application folder.

| Files | Purpose |
| --- | --- |
| `AudioSwitcher.exe`, `AudioSwitcher.ps1`, `CoreAudio.cs` | **Required for daily use.** Setup creates the EXE locally. |
| `Setup.cmd` | Choose or change profiles. Reuses an existing EXE. |
| `Launcher.cs`, `assets/icons/icon_round.ico` | Required to build or rebuild the EXE. Preserve the icon path. |
| `ListDevices.cmd`, `TestSwitch.cmd` | Optional diagnostic helpers. |

You can remove the remaining downloaded files from your installation copy. Keep `.git/` for Git updates and any ICO used by a customized shortcut. The default icon is embedded in the EXE.

**To install in Program Files**, run setup in a writable folder first. Copy the three daily-use files and `Setup.cmd` to the destination and point your shortcut at the installed EXE. Installing or updating files there may require administrator rights. Switching and reconfiguring profiles work with read-only access to the app folder.

### Settings and migration

All copies run by the same Windows user share `%LOCALAPPDATA%\Audio Switcher\audio-config.json`. Backups stay in the same folder. Each Windows account has its own profiles.

**Upgrading?** Leave the old `audio-config.json` beside the EXE and launch the updated copy with your preferred profiles first. On the first switch with a valid target, the app imports those settings automatically if your user file is missing. The original stays intact. Once the user file exists, all updated copies use it.

## How it behaves

Each click reads the actual Windows **Console** default: **A → B; anything else → A**, including another output or no default. General playback sets the Console and Multimedia roles; communications uses its separate choice or preserves its previous default.

Audio Switcher tries to recover **changed device IDs** only if the target fails validation. Windows must no longer list the old ID. The saved name must match exactly one registered output, and that output must be active. Recovery never merges configured devices or reassigns disconnected or disabled outputs. The app rechecks the target and backs up the old settings when saving new IDs.

Required outputs are checked before switching. A missing output causes no changes; a failure during switching triggers a best-effort restoration and reports any incomplete recovery. These Windows calls are not an atomic transaction. Overlapping runs are ignored. Successful switches are silent; errors appear in a dialog.

Volume, EQ, formats, names, drivers, microphones, and app settings stay untouched. The tool does not depend on G HUB, battery level, or base detection, control the base mixer, or redirect a console's HDMI audio to PC speakers.

**Apps must follow Windows defaults** to follow these profiles. An app fixed to a specific device keeps using it; its “default” may mean general playback or communications, and it must support changing outputs during playback.

## Build and update

To rebuild the launcher and update the shortcut **without changing settings or audio**, run this in Windows PowerShell from a writable project folder.

```powershell
powershell.exe -NoLogo -NoProfile -STA -ExecutionPolicy Bypass -File ".\AudioSwitcher.ps1" -Build
```

For updates, close the app and back up your installation before replacing the changed files. Script-only updates need no rebuild. Rebuild if the launcher or embedded icon changes. If you move the app, update shortcuts and recreate Start or taskbar pins. Your user settings stay in place.

Run `Setup.cmd` again to change choices or resolve devices that cannot be recovered automatically. It suggests existing choices and backs up settings before replacing them. A failed compilation keeps the working executable.

The locally built executable is unsigned. Managed security policies can restrict it; the commands do not change global policy or override organization protections.

<details>
<summary>Updating an earlier local installation</summary>

Existing profile settings remain compatible. Older configurations without separate communications choices need setup once. The known `Alternar audio.lnk` is migrated only if it belongs to this installation; unrelated shortcuts are preserved.

After verifying the new shortcut, you may remove obsolete `AlternarAudio.exe`, `AlternarAudio.ps1`, `Lanzador.cs`, `Configurar.cmd`, `Listar.cmd`, `Probar.cmd`, `LEEME.txt`, and `pruebas/`. Keep your configuration and backups. Automation should use `AudioSwitcher.ps1`; the old parameter names `-Configurar`, `-Listar`, `-Silencioso`, and `-DesdeLanzador` remain aliases.

</details>

## Icons

`assets/icons/icon_round.ico` is embedded in the executable and used by the shortcut. The unchanged multiresolution alternatives, `icon_transparent.ico` and `icon_gamer.ico`, are in the same folder.

Choose an alternative through **shortcut Properties → Shortcut → Change Icon**. Rebuilding preserves your selection; the executable retains the round icon. If Explorer shows a cached icon, refresh it and recreate the affected pin. Check the executable directly too. No system cache cleanup runs automatically.

## Troubleshooting and tests

- **ListDevices.cmd** lists active playback outputs and all three defaults without changing them.
- **TestSwitch.cmd** deliberately **switches audio once**, printing the result in a visible console.

If Windows blocks migration or saving recovered IDs, the switch still uses the validated profiles for that run. `TestSwitch.cmd` reports the save failure. Check that you can write to `%LOCALAPPDATA%\Audio Switcher` and that the JSON file is unlocked.

For missing outputs, check connections, enablement, and any device mode such as PC mode on the A50 X. If automatic ID recovery cannot find a unique match, rerun setup. Native Windows errors may use your system language. Do not include personal device IDs or `audio-config.json` in public issue reports; configuration, backups, binaries, shortcuts, and logs are excluded from Git.

<details>
<summary>Automatic and manual checks</summary>

Run these from Windows PowerShell in the project folder. They also run in GitHub Actions and never switch real audio or modify your desktop:

```powershell
powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File ".\tests\Test-Logic.ps1"
powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File ".\tests\Test-Recovery.ps1"
powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File ".\tests\Test-CoreAudio.ps1"
powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File ".\tests\Test-Build.ps1"
powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File ".\tests\Test-Shortcut.ps1"
```

Coverage includes profile selection, per-user settings migration, device ID recovery, backups, simulated switching failures and rollback, launcher builds and reuse, embedded icon resources and shortcut migration.

Separately, when changing real audio is convenient:

1. Note playback defaults with `ListDevices.cmd` and microphone settings in Windows. Check the executable and shortcut icons in Explorer.
2. Click twice to check A → B → A, Game/Voice separation, unchanged microphones, no console flash or success dialog, and no lingering processes after completion/error dismissal.
3. Check a third output → A, **Keep unchanged**, and an unavailable required output failing before any change.

Automated tests cannot establish hardware compatibility or visual behavior on your machine.

</details>

<details>
<summary>Implementation</summary>

`AudioSwitcher.ps1` handles setup, selection, build, and shortcuts; `CoreAudio.cs` handles playback-only interop; `Launcher.cs` launches the short-lived PowerShell child.

The .NET Framework compiler builds a GUI executable with a Win32 icon resource. The launcher uses `UseShellExecute = false`, `CreateNoWindow = true`, and a quoted `-File` path, draining both output streams concurrently. Both processes exit after completion or error dismissal.

Core Audio enumerates playback endpoints and reads defaults. Setting them uses the undocumented `IPolicyConfig::SetDefaultEndpoint`; future Windows compatibility is not guaranteed. Capture endpoints and the registry are not modified directly.

</details>

## Uninstall

Remove your shortcut, pins and installation files. Only delete the settings and backups in `%LOCALAPPDATA%\Audio Switcher` if you no longer need them for any copy. Windows keeps the last selected audio defaults.

*This is an unofficial project, unaffiliated with Logitech or Astro.*
