# macOS distribution and Gatekeeper

Pin Glide for macOS ships as a GitHub Immutable Release with two assets:

- `Pin-Glide-arm64.dmg` — Developer ID signed, notarized, and stapled (`signed`).
- `Pin-Glide-arm64-unsigned.dmg` — ad-hoc signed (`Signature=adhoc`), not notarized (`unsigned`).
- `SHA256SUMS.txt` — two-space `<sha256>  <dmg-filename>` line verifiable with `shasum -a 256 -c SHA256SUMS.txt` or `sha256sum -c SHA256SUMS.txt`.

Only one DMG is attached to a release. See [packaging/macos/README.md](../packaging/macos/README.md) for the builder, verifier, secret policy, and release automation.

## Installing a Developer ID (`signed`) build

1. Download `Pin-Glide-arm64.dmg` and `SHA256SUMS.txt` from the GitHub Release.
2. Verify the checksum:

   ```sh
   shasum -a 256 -c SHA256SUMS.txt
   ```

3. Open the DMG, drag **Pin Glide.app** (`鹊信`) to **Applications**, and launch it. Signed, notarized, and stapled builds launch without a Gatekeeper prompt.

## Installing an unsigned build on macOS 15 and macOS 26

Unsigned builds are ad-hoc signed only, so Gatekeeper blocks the first launch on macOS 15 and macOS 26.

1. Download `Pin-Glide-arm64-unsigned.dmg` and `SHA256SUMS.txt` and verify `shasum -a 256 -c SHA256SUMS.txt`.
2. Open the DMG and drag **Pin Glide.app** (`鹊信`) to **Applications**. Always launch the copy in **/Applications**: running the app directly from the mounted disk image triggers App Translocation, which breaks Keychain access and login-item behavior.
3. In Finder or Launchpad, open **Pin Glide**. macOS shows a Gatekeeper warning because the app is not from an identified developer.
4. Open **System Settings › Privacy & Security**, scroll to the **Security** section, and click **Open Anyway** next to the Pin Glide message.
5. Confirm **Open** in the dialog. Pin Glide launches and opens normally from then on.

If macOS does not show the **Open Anyway** button, launch the app once from `/Applications` to trigger the warning, then return to **System Settings › Privacy & Security**.

## Keychain and Login Item behavior across upgrades

- **Developer ID (`signed`)**: The app has a stable code-signing identity and designated requirement. Upgrading by replacing `Pin Glide.app` in `/Applications` keeps access to the Login Keychain KEK (`com.buddylabs.pinglide.kek`) and the saved `SMAppService` Login Item without new Keychain prompts.
- **Ad-hoc (`unsigned`)**: macOS identifies an ad-hoc binary by its build hash, which changes on every release. After replacing `Pin Glide.app` with a new unsigned build, the first launch usually prompts for Login Keychain access to `com.buddylabs.pinglide.kek`; click **Always Allow** (entering the login password) so pairings and persisted settings continue to work. If the old entry is stale, remove it with `security delete-generic-password -s com.buddylabs.pinglide.kek`, then pair again because the existing KEK-encrypted secrets cannot be recovered without the old Keychain grant.
- The macOS Login Item may also need to be re-enabled after an unsigned upgrade under **System Settings › General › Login Items & Extensions** if `SMAppService` reports approval required.

## Five-item interactive acceptance checklist

Run these checks on the exact DMG artifact before treating a release as acceptable:

1. **Install and launch**: Drag **Pin Glide.app** to **Applications**; on a signed build it launches without prompts, and on an unsigned build **System Settings › Privacy & Security › Open Anyway** launches it on macOS 15 and macOS 26. The app starts in the Menu Bar with no Dock icon.
2. **Pair and receive**: Complete pairing with a Sender and receive an SMS **Original**; a floating popup appears at the top-right without stealing focus, and **Copy code** copies the OTP and dismisses the popup.
3. **OTP and AI Extraction**: Configure AI Extraction (or use the built-in path) and verify the OTP capsule expands in place without moving the card; verify the global **Copy code** shortcut copies the latest OTP after granting no Accessibility or Input Monitoring permissions.
4. **Persistence across relaunch**: Open Main and Settings (`⌘,`), change the language and popup duration, quit and relaunch, and confirm the settings and existing Pairing survive; confirm `Launch at login` matches **System Settings › General › Login Items & Extensions**.
5. **Clean quit and reset**: Quit from the Menu Bar (`⌘Q`) and confirm the process exits without touching the OS clipboard; then perform the reset below and confirm the next launch returns to the first-run Welcome screen.

## Full local reset

Quit Pin Glide, drag **Pin Glide.app** from `/Applications` to the Trash, then run in Terminal:

```sh
rm -rf "/Applications/Pin Glide.app"
rm -rf "$HOME/Library/Application Support/Pin Glide"
rm -rf "$HOME/Library/Application Support/Pin Glide Dev"
rm -rf "$HOME/Library/Caches/com.buddylabs.pinglide"
rm -rf "$HOME/Library/Caches/com.buddylabs.pinglide.dev"
rm -f "$HOME/Library/Preferences/com.buddylabs.pinglide.plist"
rm -f "$HOME/Library/Preferences/com.buddylabs.pinglide.dev.plist"
rm -rf "$HOME/Library/Saved Application State/com.buddylabs.pinglide.savedState"
security delete-generic-password -s "com.buddylabs.pinglide.kek" >/dev/null 2>&1 || true
security delete-generic-password -s "com.buddylabs.pinglide.dev.kek" >/dev/null 2>&1 || true
```

If **Pin Glide** still appears under **System Settings › General › Login Items & Extensions**, remove it there as well. This removes local state, cached Keychain KEKs, and preferences; it does not delete any GitHub Release.
