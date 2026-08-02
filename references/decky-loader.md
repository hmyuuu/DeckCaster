# Decky Loader command workflow

## Contents

1. Support and trust boundary
2. Command map
3. Discovery and preflight
4. Acquire and relay pinned assets
5. Back up and install
6. Verify the Quick Access integration
7. Diagnose a missing Decky tab
8. Roll back or uninstall
9. Tested SteamOS 3.9 example

## 1. Support and trust boundary

Decky Loader is third-party homebrew, not part of SteamOS. Upstream intends it for the Steam Deck installation of SteamOS; other handheld hardware remains best-effort even when it reports `VARIANT_ID=steamdeck`. Require the user's acceptance before installation on a third-party handheld.

Use the stable release for ordinary installations. Consider a prerelease only after the stable build fails on the current Steam client and the prerelease notes address the observed failure. Treat every Decky plugin as separate third-party code and use the built-in plugin store rather than an untrusted URL.

Never pass a live network response directly to a root shell in an automated workflow. Resolve the release, inspect the installer or service template, pin the tag, record GitHub's asset digest when available, and stage the files before mutation.

## 2. Command map

Run the helper on the SteamOS host:

```text
scripts/deckcaster-decky.sh status
scripts/deckcaster-decky.sh preflight
scripts/deckcaster-decky.sh backup ... --execute
scripts/deckcaster-decky.sh install-staged ... --execute
scripts/deckcaster-decky.sh rollback-loader ... --execute
scripts/deckcaster-decky.sh logs --lines 120
```

`status`, `preflight`, and `logs` are read-only. The other commands require root plus `--execute`.

## 3. Discovery and preflight

Start over SSH without sudo:

```bash
scripts/deckcaster-decky.sh status
scripts/deckcaster-decky.sh preflight
```

Record SteamOS build, architecture, free space, read-only state, loader version and hash, service state, service unit path, `/home/<user>/homebrew` ownership, and whether ports `8080` or `1337` are occupied. Those ports are expected when a healthy Decky service owns them; they are conflicts when another process owns them before a fresh install.

If the service is already active, inspect logs before reinstalling. An old service can run while its frontend no longer attaches to a newer Steam UI.

## 4. Acquire and relay pinned assets

Prefer the upstream stable installer for an ordinary interactive installation. When the Deck's GitHub path is slow or unreliable, use a trusted workstation as a relay:

1. Query the official `SteamDeckHomebrew/decky-loader` release API and select the intended stable tag.
2. Record the `PluginLoader` asset's byte size, URL, and published digest.
3. Download `PluginLoader` from that exact release tag.
4. Download `dist/plugin_loader-release.service` from the same source tag, not the moving `main` branch.
5. Hash both files locally and inspect the service template.
6. Copy them to a private staging directory such as `/home/<user>/.cache/deckcaster/` with `scp`.
7. Hash them again on the target and compare before sudo.

Do not publish temporary assets or host-specific paths in the skill repository.

## 5. Back up and install

Create a timestamped checkpoint before updating an existing loader:

```bash
sudo scripts/deckcaster-decky.sh backup \
  --output /home/<user>/decky-backups/<timestamp>-<old-version> \
  --expected-user <user> \
  --execute
```

The checkpoint must contain the complete `homebrew` tree, previous loader binary/version, service unit, and manifest. Keep it until the new frontend and plugins have survived a reboot.

Copy the checkpoint off-device when plugin configuration or local-only data would be costly to reconstruct. Review it first: plugin settings can contain subscription URLs, tokens, or other credentials. Never commit a checkpoint or its raw manifest to the public skill repository.

Install only staged, verified assets:

```bash
sudo scripts/deckcaster-decky.sh install-staged \
  --version <vX.Y.Z> \
  --loader <staged-PluginLoader> \
  --service-template <staged-service-template> \
  --loader-sha256 <published-or-verified-sha256> \
  --service-sha256 <verified-sha256> \
  --backup <checkpoint> \
  --expected-user <user> \
  --execute
```

For a genuinely fresh host, replace `--backup <checkpoint>` with `--allow-fresh-install`. Never use that flag when any prior loader or service unit exists.

## 6. Verify the Quick Access integration

Require all of the following:

- `.loader.version` contains the intended tag;
- the installed loader hash matches the staged asset;
- `plugin_loader.service` is both `active` and `enabled`;
- ports `127.0.0.1:1337` and `127.0.0.1:8080` are listening after Steam is ready;
- logs contain `Starting Decky version`, `Loading Decky frontend!`, and a connection to the Steam `QuickAccess` tab;
- expected plugins load without an unhandled startup error;
- the user sees the Decky plug tab in Gaming Mode.

Do not declare success from `systemctl active` alone.

## 7. Diagnose a missing Decky tab

1. Run `status` and `logs` before reinstalling.
2. Distinguish a stopped backend from a frontend-injection mismatch.
3. Confirm `.cef-enable-remote-debugging` exists in the active Steam installation.
4. Confirm Decky logs connect to `QuickAccess` after `steamwebhelper` restarts.
5. Reapply the current stable release after a SteamOS update.
6. Use the current prerelease only when stable remains invisible and its release notes directly address the current Steam API or client build.
7. Reboot or restart Gaming Mode only after the service and logs are healthy.

Plugin-specific failures do not automatically justify replacing Decky. Disable or update the failing plugin first, and preserve its data because uninstalling a plugin may leave external files behind.

## 8. Roll back or uninstall

Restore the previous loader and unit from the verified checkpoint:

```bash
sudo scripts/deckcaster-decky.sh rollback-loader \
  --backup <checkpoint> \
  --expected-user <user> \
  --execute
```

This restores loader metadata and the service while leaving current plugin data in place. For a complete uninstall, use the official version-matched Decky uninstaller after backing up plugin-created data. Do not improvise recursive deletion of `/home/<user>/homebrew`.

## 9. Tested SteamOS 3.9 example

A third-party handheld running SteamOS 3.9 had Decky `v3.2.1` active and enabled, but the plug tab was absent. The official stable installer downloaded the newer loader but stalled fetching its service file; the service was consequently inactive and disabled.

The recovery path was:

1. preserve the full old `homebrew` tree and service unit;
2. cancel the stalled installer;
3. download the stable loader and same-tag service template on macOS;
4. compare the loader to GitHub's published digest and recheck all hashes after `scp`;
5. install the staged files, enable the service, and preserve all existing plugins;
6. verify the new version, digest, ports, plugin starts, repeated `Loading Decky frontend!`, and connection to `QuickAccess`.

Do not reuse the example's version, digest, paths, or timing without resolving the current release and live host state.
