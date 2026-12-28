# Versioning

z2000 uses Semantic Versioning for the application, CLI, and future public
library API. It began conservatively at **0.1.0** and the active development
line is **0.2.0**. The project reaching its
internal ISO engineering scorecard does not by itself make the external API,
CLI, supported-profile envelope, or compatibility policy stable enough for
1.0.0.

Application versions are independent of:

- the private educational `.z2000` payload version;
- JPEG2000 marker values, profiles, capabilities, or Part numbers;
- TIFF, DNG, JP2, and other input-format version fields.

## Version Forms

The root `VERSION` file contains the manually selected base release line, now
`0.2.0`.

A normal build reports:

```text
0.2.0-dev.BUILD+gCOMMIT
```

A release-mode build (`-Drelease=true`) reports:

```text
0.2.0+build.BUILD.gCOMMIT
```

A release candidate adds an explicit prerelease label:

```sh
zig build -Drelease=true -Dprerelease=rc.1 -Doptimize=ReleaseFast
```

and reports:

```text
0.2.0-rc.1+build.BUILD.gCOMMIT
```

`-Dprerelease` is accepted only with `-Drelease=true`. The complete generated
string must remain valid SemVer.

Where:

- `BUILD` is `git rev-list --count HEAD`, the number of commits reachable from
  the built revision;
- `COMMIT` is `git rev-parse --short=8 HEAD`;
- `.dirty` is appended to the build metadata when tracked files differ from
  `HEAD`.

For example:

```text
z2000 0.2.0-dev.410+g01234567.dirty
z2000 0.2.0+build.410.g01234567
```

The numeric build identifier participates in development-version ordering.
The Git revision disambiguates builds and makes bug reports traceable. Commit
counts are stable only while published history is not rewritten; official
builds therefore come from `main` or a signed release tag with full Git
history.

## Builds Without Git

An exported source tree without `.git` builds as:

```text
0.2.0-dev.0+gunknown
```

Package and CI systems should inject known provenance explicitly:

```sh
zig build \
  -Dbuild-number=410 \
  -Dgit-sha=01234567 \
  -Dgit-dirty=false
```

These overrides also make builds deterministic in shallow clones. Official CI
should prefer a full clone so the default commit count remains meaningful.

## Increment Policy Before 1.0

- Increment `PATCH` for compatible bug fixes, security fixes, and performance
  work that does not intentionally broaden or break the public surface.
- Increment `MINOR` for meaningful new codec profiles, formats, CLI/API
  capability, or intentional pre-1.0 compatibility changes.
- Keep release tags in the form `vMAJOR.MINOR.PATCH`; the current release
  is `v0.2.0`, and `VERSION` names the 0.3.0 line.
- Keep prerelease tags in the form `vMAJOR.MINOR.PATCH-rc.N`. The
  `v0.2.0` candidates ran from `v0.2.0-rc.1` to `v0.2.0-rc.7`; `v0.2.0` was
  released on 2026-12-07 from the code of rc.7 on the `release/0.2`
  branch, with HTJ2K codestreams refused as unsupported instead of invalid.
  rc.7 had replaced rc.6, which rejected resolution-reduced decodes on more
  than one thread (rc.6 carried rc.5's formats with faster encode and decode
  and a threaded 9/7 fix; rc.5 carried rc.4's with faster decode; rc.4
  replaced rc.3, which ended quality layers at undecodable pass lengths;
  rc.3 replaced rc.2, which rejected Part 1 profile streams). The 0.3.0
  line, which adds HTJ2K, is developed on `main`; its candidates are
  `v0.3.0-rc.1`, `v0.3.0-rc.2` (rc.1's formats with cheaper region,
  tile, and reduced decodes, decoder and writer fixes, and API changes
  for library callers), and `v0.3.0-rc.3` (rc.2 with the same cheaper
  requests in the planar and native decodes and an opened codestream
  for them).
- Do not reset or hand-edit `BUILD`; it is derived from repository history.

The `VERSION` file names the next release line during development. After a
release, advance it to the next planned pre-1.0 line in a normal commit.

## Release Procedure

1. Work from a clean, full-history checkout of `main`.
2. Set `VERSION` to the intended base release and commit that change.
3. Run the full test and interoperability gates.
4. Build and test the release locally. Run native Debug and ReleaseFast gates,
   relevant interoperability scripts, and the portable RISC-V suite under a
   local QEMU/VM/container. Obtain native macOS evidence from a trusted Mac when
   the release includes a macOS archive.
5. Package Windows x86-64, Linux x86-64 musl, Linux RISC-V 64 musl, and macOS
   arm64 as applicable. Every archive must contain the identical application
   under both `z2000` and `z2k` names and report the intended version without a
   `.dirty` suffix. Generate and review `SHA256SUMS` locally.
6. Create and push the matching annotated tag, for example `v0.2.0-rc.1`.
7. Create a draft from the already-tested assets with `gh release create TAG
   ASSETS --verify-tag --draft --prerelease --notes-file FILE`. Review the
   uploaded checksums and archives before publishing the draft. Final releases
   omit `--prerelease`. Uploading local assets does not require a hosted build
   workflow.

`tools/release_local.ps1` runs steps 3 to 7 on Windows with Zig 0.17, Git,
Docker Desktop, and the GitHub CLI; `v0.2.0-rc.2` was assembled this way by
hand, and `v0.2.0-rc.3` to `v0.2.0-rc.7` by the script itself. From a clean, pushed checkout whose `VERSION` and committed
`docs/releases/TAG.md` match the tag, it runs the native Debug and
ReleaseFast tests and the Part 1 corpus, with `--require-optional` when
`Z2000_PART4_ROOT` points at the T.803 checkout (it warns otherwise); runs the ReleaseFast suite for
x86_64-linux-musl and, under the Docker VM's binfmt QEMU, riscv64-linux-musl
in a Linux container (`zig build test-bin` installs the suite without
running it; `-RiscvQemuUser` installs `qemu-riscv64` in the container and
runs the RISC-V binaries through it, for a Docker VM without the handler); builds the Windows, Linux x86-64, and RISC-V binaries with the
release flags and checks both CLI names' versions; requires every platform
to convert one fixture to identical bytes; takes the macOS archive from a
hosted `Release` run (`-MacosRunId`) or a file (`-MacosArchive`) and checks
its binaries, embedded version, and notes; packages every archive like the
workflow; and writes and checks `SHA256SUMS` under `zig-out\release\TAG`.
`-CreateDraft` then tags HEAD, pushes the tag, and creates the draft
release; publishing it stays a manual step. `-SkipGates` and
`-SkipRiscvTests` shorten trial runs, and `-AllowUnpushed` allows a trial
run from a local commit but cannot be combined with `-CreateDraft`.

```powershell
.\tools\release_local.ps1 -Tag v0.2.0-rc.7 -MacosRunId <run id> -CreateDraft
```

The `Release` GitHub Actions workflow remains an optional reproducibility
fallback, not the default publication path. Its RISC-V job failed with
SIGSEGV under the hosted runner's `qemu-riscv64` for `v0.2.0-rc.2` while the
same suite passes locally, so it currently cannot assemble a release; its
native macOS job still provides the macOS archive. When hosted minutes are
unavailable, as for `v0.2.0-rc.3` to `v0.2.0-rc.7`, the release ships without a macOS archive
(`-SkipMacos`) rather than with an untested cross-built one. A separate `macOS Release Artifact`
workflow builds only the native macOS arm64 archive when no trusted local Mac
is available. Ordinary commits and tag pushes do not publish a release. The
portable RISC-V build does not require RVV; its ReleaseFast functional suite
must complete locally before packaging. Release publication requires an
existing tag that resolves to the exact tested checkout. GitHub CLI can attach
local archives directly to the release.

## Gate For 1.0.0

Version 1.0.0 should wait until the supported JP2/J2K profile envelope, CLI
flags, public Zig API, error behavior, malformed-input policy, and backwards
compatibility expectations are documented and have remained stable across at
least two pre-1.0 minor releases. Formal external conformance evidence should
also be clearly separated from the project's internal coverage scorecard.
