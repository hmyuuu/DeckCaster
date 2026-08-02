# Steam libraries on Windows NTFS

## Contents

1. Support boundary
2. Safe mount pattern
3. Steam library layout
4. Windows-side `C:\SteamLibrary` default
5. Proton prefix strategy
6. Content file locked
7. Operational rules

## 1. Support boundary

Valve discourages NTFS Steam libraries under Proton. Shared libraries can fail because of ownership, executable permissions, case behavior, Windows-invalid names, symlinks, file locking, and hibernated NTFS state. Prefer separate Linux and Windows game installations when reliability matters.

Proceed only after the user accepts this tradeoff and both native boot paths are stable.

Before the first read-write mount, fully shut down Windows and run the identity-bound check with values from the accepted post-install inventory:

```bash
sudo scripts/deckcaster-ntfs-preflight.sh \
  --disk '<verified-whole-disk>' \
  --expected-disk-bytes '<exact-bytes>' \
  --expected-disk-guid '<gpt-disk-guid>' \
  --linux-data '<verified-linux-data-partition>' \
  --expected-linux-partuuid '<linux-partuuid>' \
  --windows-ntfs '<verified-windows-partition>' \
  --expected-ntfs-bytes '<exact-ntfs-bytes>' \
  --expected-ntfs-uuid '<ntfs-uuid>' \
  --expected-ntfs-partuuid '<ntfs-partuuid>' \
  --expected-ntfs-label '<ntfs-label>'
```

Do not mount read-write unless disk identity, both partition identities, physical ordering, and the unmounted NTFS probe all pass.

## 2. Safe mount pattern

Use an explicitly chosen mountpoint and a dedicated child such as `<mountpoint>/SteamLibrary`, not the Windows system-volume root. Derive the intended desktop user's numeric UID/GID with `id -u <user>` and `id -g <user>`; do not assume user `deck` or ID 1000.

Example fstab pattern; replace every placeholder from live inventory:

```text
UUID=<NTFS_UUID> <mountpoint> ntfs3 rw,nofail,x-systemd.automount,x-systemd.device-timeout=10s,x-systemd.mount-timeout=30s,uid=<uid>,gid=<gid>,umask=0077,windows_names,x-gvfs-show 0 0
```

The single-user `umask=0077` example avoids granting every local account access. If multiple users need the volume, design explicit groups or permissions instead of changing it to `umask=000`. Back up `/etc/fstab`, validate with `findmnt --verify`, reload systemd, mount, write-test as the intended desktop user, and reboot-test. Re-enable SteamOS read-only protection after editing. Prefer this scoped configuration over weakening global UDisks Polkit policy.

## 3. Steam library layout

Create:

```text
<mount>/SteamLibrary/
└── steamapps/
```

Stop Steam before editing `libraryfolders.vdf`. Back it up and restart Steam after registration. Verify acceptance in `logs/content_log.txt`, not only in the UI.

## 4. Windows-side `C:\SteamLibrary` default

Keep the Steam client installation and the game-content library separate. Leaving the client under its existing installation directory does not require games to remain under that directory. Use the canonical Windows path `C:\SteamLibrary`; `C://SteamLibrary` is a non-canonical spelling of the same intent. When Linux mounts that Windows volume, the same directory appears as `<mountpoint>/SteamLibrary`.

Prefer Steam's supported workflow first:

1. Start Steam on Windows and open **Settings > Storage**.
2. Use the add-library control to create or select `C:\SteamLibrary`.
3. Select `C:\SteamLibrary` as the default for future installations if the current client exposes that control.
4. Start a test installation and verify that its destination is `C:\SteamLibrary` before downloading game data.

If Steam refuses to add a second library on `C:` or insists on the client directory, use [LostDragonist/steam-library-setup-tool](https://github.com/LostDragonist/steam-library-setup-tool) only as a third-party registration workaround:

1. Download or build it only from the upstream repository; do not use an unrelated repackaged executable.
2. Exit Steam completely, including its notification-area process.
3. Locate the actual Steam installation and manually copy both `config\libraryfolders.vdf` and `steamapps\libraryfolders.vdf` to an external rollback location.
4. Run the tool and add exactly `C:\SteamLibrary`. Require `C:\SteamLibrary\steamapps` to exist afterward.
5. Cancel if the tool cannot create its own `.bak` files. Do not accept its option to continue without backups.
6. Restart Steam, open **Settings > Storage**, and verify that `C:\SteamLibrary` appears.
7. Use Steam's current default-library control, when available, to select `C:\SteamLibrary`; the tool registers a library but does not implement Steam's default-selection UI.
8. Start a test installation and confirm that Steam preselects `C:\SteamLibrary`. If it does not, select that library explicitly rather than assuming the configuration succeeded.

For rollback, exit Steam and either remove only the new library through **Settings > Storage** or restore both saved VDF files. Do not delete `C:\SteamLibrary` until Steam reports no installed games there and any saves or local-only data have been backed up.

## 5. Proton prefix strategy

Keep `compatdata` on a native Linux filesystem such as ext4 or Btrfs when possible. A broad link such as:

```text
<ntfs-library>/steamapps/compatdata -> <linux-steam-root>/steamapps/compatdata
```

works better for fresh installs directly into the NTFS library than for moving existing Proton games. It causes a self-copy collision during Steam's ordinary Move Folder workflow.

Shader caches may remain on the native Linux filesystem. Back up Cloud metadata and saves before changing prefix placement.

## 6. Content file locked

Run:

```bash
scripts/deckcaster-diagnose-steam-move.sh \
  --appid <APPID> \
  --target-library <mountpoint>/SteamLibrary
```

If `content_log.txt` reports:

```text
Can't overwrite existing file .../steamapps/compatdata/<APPID>/config_info
```

and destination `compatdata` resolves to the source Linux-filesystem directory, permissions are not the root cause. Retrying repeats the self-copy.

For an existing Proton game, use a transactional manual migration:

1. Stop Steam.
2. Copy only `steamapps/common/<game>` to a temporary target directory.
3. Checksum-verify source and target.
4. Preserve the source directory and manifest in a rollback folder.
5. Put the manifest under the target `steamapps` directory.
6. Move the app's mapping from the source to target block in `libraryfolders.vdf`.
7. Restart Steam and require its log to show the settled source/target manifest counts.
8. Launch, let Steam recreate the Linux-resident prefix and restore Cloud saves, and delete the rollback copy only after save validation.

Do not generalize an app-specific migration script without parameterizing app ID, install directory, manifest, source/target libraries, and rollback paths.

## 7. Operational rules

- Fully shut Windows down before returning to Linux.
- Never force-mount a hibernated NTFS volume read-write.
- Let Linux shutdown unmount the volume before booting Windows.
- Do not share Proton prefixes between Windows and Linux.
- Keep rollback copies until the game launches and saves are visible.
- Treat anti-cheat, launchers, and Linux-native depots as separate compatibility questions.
