# MapleBar — automatic signed updates

MapleBar reuses **Sparkle 2** already present in CodexBar. Updates are **not** taken from the upstream CodexBar feed. They require a separate Apple Developer ID, an independent Ed25519 Sparkle key, and a public **binary-only** download repository; the source code may remain private.

## One-time setup (required before the first release)

1. Create a **public** GitHub repository named `romanfabiian234-oss/maplebar-updates` with default branch `main`. Copy `docs/maplebar-appcast-bootstrap.xml` into its root as `appcast.xml`. This repository is **not created automatically**, and should contain only signed release archives and the public appcast; no source, credentials or personal data.
2. Obtain an Apple **Developer ID Application** signing certificate and Apple notarization credentials for the app's own team. Register/configure the new bundle ID under that team (default `com.romanfabiian.maplebar`). Do not use the upstream application's certificate, identity, bundle ID or provisioning profile.
3. Generate a new, dedicated Sparkle Ed25519 key with Sparkle's `bin/generate_keys`. Export its **private** key with `-x` to a local file. Keep that file secure, copy its base64 contents to the GitHub Actions secret below, and put only the matching **public** key into the repository variable below. Never commit the private key or share it in chat. Losing the key requires a deliberately planned key rotation.
4. In the **private source repository**, Settings → Secrets and variables → Actions, configure:

   | Repository variable | Meaning |
   | --- | --- |
   | `MAPLEBAR_APP_IDENTITY` | Full `Developer ID Application: ... (TEAMID)` certificate name |
   | `MAPLEBAR_TEAM_ID` | Apple Developer team ID; must match the certificate |
   | `MAPLEBAR_BUNDLE_ID` | Bundle ID (optional if using `com.romanfabiian.maplebar`) |
   | `MAPLEBAR_SPARKLE_PUBLIC_KEY` | New public Ed25519 key, base64 |

   | Repository secret | Meaning |
   | --- | --- |
   | `MAPLEBAR_SIGNING_P12`, `MAPLEBAR_SIGNING_P12_PASSWORD` | Base64 PKCS#12 signing identity and password |
   | `MAPLEBAR_ASC_PRIVATE_KEY_P8`, `MAPLEBAR_ASC_KEY_ID`, `MAPLEBAR_ASC_ISSUER_ID` | Apple notarization API credentials |
   | `MAPLEBAR_SPARKLE_PRIVATE_KEY` | New private Sparkle signing key (exported base64) |
   | `MAPLEBAR_RELEASE_TOKEN` | Fine-grained GitHub token with **Contents: Read and write** access limited to `maplebar-bar-updates`; no source-repo write access needed |

Do not enable public release credentials on untrusted branches. The workflow refuses upstream bundle IDs, upstream Sparkle keys, non-HTTPS feeds, invalid signatures, unknown signing identities, incomplete notarization, and absent CI evidence. It does not upload unpublished artifacts when a check fails.

## Automatic release behavior

- When a new **`maplebar-vX.Y.Z`** tag is pushed in the private repository, `.github/workflows/maplebar-updates.yml` checks that the tag matches `version.env`, targets the **current** `main` commit, and that this exact commit has successful **push CI**. Increment `BUILD_NUMBER` above the last published appcast build on each version. A prerelease may use `maplebar-vX.Y.Z-beta.N` and the opt-in beta Sparkle channel.
- CI builds both Apple Silicon and Intel binaries, identity-signs, notarizes and verifies the app, packages the outer bundle as **MapleBar.app**, and Sparkle-signs its ZIP. The signed archive and its matching feed entry are published only to the separate public updates repository. The action cannot publish from a manually dispatched run; manual runs verify the release only.
- Existing signed **MapleBar** installations read that feed through Sparkle. By default, automatic checks and download/install are enabled in Info.plist, but the user's saved update preferences are respected. Sparkle chooses when to check, stage, install and restart; publication is **not instant installation**.
- Ordinary commits and pull requests **do not automatically release or replace an installed application**. A release needs a version tag and passing checks. The upstream CodexBar release workflow is unchanged.

## Testing and recovery

Use `python3 -m unittest discover -s .github/scripts -p 'test_maplebar_updates.py' -v` for feed/identity tests. Before publishing, run the workflow manually against an existing `maplebar-v...` tag; manual dispatch verifies signing and retains the resulting artifact, but does not update any public feed. Verify the first download on an actual Mac, then publish a second, higher-build release and confirm Sparkle applies it with the app idle and after restart.

The publisher refuses lower build numbers, different archives under the same release tag, changed source revisions, and concurrent feed overwrites. If publication stops after the ZIP is uploaded, rerun the same verified release; it checks the existing asset bytes and can advance a missing feed entry. If an installed version is faulty, publish a **new higher build** with the previously verified code rather than rewriting or downgrading an existing signed release.

**Current limits:** This channel requires a publicly accessible update repository and signing credentials that are not present here. The code alone does not activate updates. Manual macOS installation, UI, full end-to-end Sparkle updating, and measured CPU/RAM are not yet verified.
