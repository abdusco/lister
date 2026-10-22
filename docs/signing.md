# Code signing and privacy permissions

## Why the app asks again after every build

macOS remembers privacy grants (Files and Folders, Full Disk Access, Automation,
and so on) against an app's **code-signing requirement**, not just its bundle
ID. An ad-hoc signature (`codesign -s -`) is tied to a hash of the binary, so
every rebuild has a different requirement. macOS treats it as a different app
and asks again.

Lister now uses bundle ID `dev.abdus.app.lister` and `build.sh` signs with a
stable identity named **Lister Development** when one exists. Signing the same
binary contents with the same certificate and identifier gives macOS the same
requirement, so a grant survives rebuilds. While no identity exists the build
still falls back to ad-hoc signing, prints a warning, and permissions will keep
resetting.

Changing the bundle ID, signing certificate, or the app's on-disk path creates a
new identity as far as macOS is concerned; grant access once after the switch.
Keep running the same `build/Lister.app` (or copy it to one fixed location such
as `/Applications/Lister.app`) rather than moving it between folders.

## Option A: a free local identity (recommended for this app)

This is enough for a locally built application. It is not suitable for giving
the app to other people.

Run:

```sh
./scripts/create-signing-identity.py
```

The script creates a 10-year self-signed **Code Signing** certificate named
`Lister Development`, imports it and its private key into the login keychain,
and tries to mark it trusted for code signing. It generates the key in a
temporary directory protected for the duration of the command; the `.p12`
intermediate uses a random one-time password and is deleted afterwards.

macOS may show an authorization prompt while trust settings are changed.
Approve it if you want the certificate listed by
`security find-identity -v -p codesigning`. If that prompt is canceled, the
identity is still imported and `build.sh` signs with it by certificate hash;
it simply will not appear in the “valid identities” list. Re-running the
script reports that the certificate already exists.

Use `--force` to replace it, `--name` to use another name, or
`--keychain` to target a different keychain.

Then rebuild:

```sh
./build.sh
```

It should print one of:

```text
signed with Lister Development
signed with Lister Development (certificate <hash>)
```

In both cases the designated requirement is stable across builds.

The certificate and its private key live in
`~/Library/Keychains/login.keychain-db`, protected by your login password.

### Doing it by hand

1. Open **Keychain Access** and select the **login** keychain.
2. Choose **Keychain Access ▸ Certificate Assistant ▸ Create a Certificate…**
3. Enter name `Lister Development`, identity type **Self Signed Root**, and
   certificate type **Code Signing**.
4. Create it. If it is marked as not trusted and you want it trusted, open the
   certificate, expand **Trust**, set **Code Signing** to **Always Trust**, and
   authenticate.
5. Check with `security find-identity -v -p codesigning`, or rebuild anyway;
   `build.sh` falls back to the certificate hash.

## Option B: an Apple Development or Developer ID certificate

Use this if you already have an Apple Developer account, need a certificate
that other Macs trust, or plan to distribute the app.

1. Sign in at <https://developer.apple.com/account> and open
   **Certificates, Identifiers & Profiles ▸ Certificates**.
2. Choose **Apple Development** for local development, or **Developer ID
   Application** for distribution outside the App Store.
3. In Keychain Access choose **Certificate Assistant ▸ Request a Certificate
   From a Certificate Authority…**, enter your email, select **Saved to disk**,
   and upload the generated `.certSigningRequest`.
4. Download the resulting `.cer`, double-click it, and add it to the **login**
   keychain.
5. Check the exact name, then pass it to the build:

   ```sh
   security find-identity -v -p codesigning
   LISTER_SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" ./build.sh
   ```

`LISTER_SIGN_IDENTITY` overrides the default name. If it is set but does not
match a valid identity, `build.sh` stops rather than silently falling back to
an unstable signature.

## Backing up the key

The `.cer` file is public and is not enough to sign again. The **private key**
is what matters, and it exists only in your keychain.

1. In Keychain Access, select **My Certificates**, find the signing certificate,
   and choose **File ▸ Export Items…**.
2. Export a `.p12` and set a strong, unique password. The password protects the
   private key; without it the backup is useless.
3. Store the `.p12` and its password separately in a password manager or on
   encrypted offline media. Do not put either one in this repository, a build
   artifact, or an unencrypted cloud folder.
4. To restore on another Mac, import the `.p12` into the login keychain and
   enter its password.

For a Developer ID certificate, keep the private key on the build machine and
in the same encrypted backup. If it is lost you must revoke the certificate and
create another. If it is exposed, revoke it immediately in the Apple Developer
portal.

## Granting access after the first stable build

After the bundle ID/signature change, launch the signed build and grant access
once when macOS asks:

- **System Settings ▸ Privacy & Security ▸ Files and Folders** for Desktop,
  Documents, Downloads, or removable volumes.
- **Full Disk Access** only if you intentionally browse protected locations.
- **Automation** only if a future feature sends Apple events.

Old grants under the former `dev.local.lister` ID are unrelated. You can remove
stale test grants with:

```sh
tccutil reset All dev.local.lister
```

If a permission gets stuck after switching identities:

```sh
tccutil reset All dev.abdus.app.lister
```

Then relaunch and grant it again. This resets only Lister's recorded grants;
it does not change the certificate.

## Verifying the signature

```sh
codesign --verify --deep --strict build/Lister.app
codesign -dv --verbose=4 build/Lister.app
```

The output should show:

- `Identifier=dev.abdus.app.lister`
- `Authority=Lister Development` (or your Apple certificate)
- the same `TeamIdentifier`/certificate across rebuilds

Lister is not sandboxed and does not enable the hardened runtime, so no extra
entitlements are required for its current features.
