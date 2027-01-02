# Next Steps

This is the only active implementation queue. Strategic policy is in
[`roadmap.md`](roadmap.md); completed plans and campaign detail are in
[`archive/`](archive/README.md).

## Current State

- The bounded ISO scorecards remain 100/100 within the envelope documented in
  [`iso_coverage.md`](iso_coverage.md).
- The separate general-purpose G0-G7 program is estimated at about 65%
  complete (+/- 8 points), with the decode-first G0-G4 foundation at about
  75% (the 2026-10-23 phase table). The phase method and remaining-work table live in
  [`roadmap.md`](roadmap.md); these figures are not derived from the bounded
  100/100 scorecards.
- All 16 official T.803 profile-0 streams decode against their references
  (2026-10-22); Part 1 profile streams (Profile 0/1, cinema, broadcast, IMF)
  decode; a reconstructed sample outside its component's range is clamped
  on every decode, complete reversible ones included (2026-12-25).
- Sampled RPCL/no-MCT/reversible-5/3 strict decode supports native planes,
  PLT/PLT-less inline headers, PPT, PPM, SOP/EPH, matching shifted origins,
  single/multi-tile streams, canonical main/tile-header POC, and explicit
  reference-grid upsampling for bounded sRGB JP2-to-TIFF.
- PRs #150–#153 closed the sampled packed-header decode campaign. Repacked
  Kakadu fixtures prove inline/PPT/PPM structure and corruption handling;
  z2000 sampled output decoded by OpenJPEG and Grok supplies independent
  cross-codec evidence for the common sampled packet/T1 path. A native packed-
  header fixture from an independent producer remains useful matrix breadth,
  not a blocker for the next slice.
- PRs #154–#155 added sampled reversible encode for one single tile, RPCL,
  no-MCT, 5/3, inline headers with PLT, and one or more untargeted quality
  layers. Output is deterministic and plane-exact through z2000, OpenJPEG, and
  Grok on the tested 4:2:0 profile.
- The packet-layout follow-up completed sampled inline PLT/PLT-less, PPT with
  body-length PLT, PPM without redundant PLT, and all SOP/EPH combinations.
  One- through three-layer strict payloads are equivalent and live 4:2:0
  output is accepted by OpenJPEG, Grok, and Kakadu.
- Sampled multi-tile encode now covers one tile-part per tile with inline PLT,
  inline PLT-less, PPT with body-length PLT, or PPM without PLT. The full
  SOP/EPH matrix, packed-header corruption, one/three layers, and 1/8-thread
  determinism are pinned on odd component/tile boundaries. OpenJPEG, Grok, and
  Kakadu accept every live three-layer 4:2:0 layout; Kakadu reproduces the
  native planes exactly.
- `readStrictPacketCatalog` now joins the same checked tile-local sampled
  catalogs used by production decode. Normalized packet entries and bytes are
  identical across the multi-tile inline/PPT/PPM and SOP/EPH matrix.
- Sampled POC now composes LRCP, RLCP, RPCL, PCRL, and CPRL intervals over
  component-local precinct grids on single- and multi-tile output. Main- and
  tile-header markers, PPT, malformed/incomplete schedules, and deterministic
  threading are covered. Kakadu 8.4.1 reconstructs live output for every order
  exactly; OpenJPEG/Grok accept it but disagree on sampled POC raster output,
  so that combination remains an explicit reference-decoder caveat. Bounded
  sampled PPM+POC now has unambiguous packet identity for one-part-per-tile
  main- and first-tile-header schedules.
- Sampled strict decode and encode retain `XOsiz/YOsiz` independently from
  `XTOsiz/YTOsiz`. An odd clipped 3x3 4:2:0 grid is plane-exact and
  deterministic; an independent Kakadu 8.4.1 fixture decodes exactly through
  z2000, and Kakadu reproduces matching z2000 output exactly on all native
  planes.
- PRs #156–#157 capped the 5/3 DWT phase at eight workers and gave it a
  persistent pool. Lossless output stayed byte-identical while t16 encode
  improved; detailed numbers live in `benchmarks.md`.
- The bounded colour-metadata boundary recognizes CMYK (12), default-parameter
  CIELab (14), e-sRGB (20), and e-sYCC (24). Explicit writer output and strict
  decode preserve native planes exactly; sampled e-sYCC retains the bounded
  YCC geometry, while TIFF/display conversion remains fail-closed.

## Ordered Queue

### 1. Colour And ICC Conversion Boundary

Keep native component decode and byte-preserving ICC storage unchanged. The
current boundary recognizes EnumCS 18 and converts unsigned 8/16-bit sYCC
4:4:4 plus 4:2:2/4:2:0 directly from native planes at the JP2-to-TIFF boundary,
including the pinned odd-origin OpenJPEG edge phase. Aligned Kakadu fixtures
match the complete OpenJPEG and Grok sRGB rasters; the odd-origin fixture
matches OpenJPEG exactly. The separate conversion API supports bounded ICC v2/v4
RGB matrix/TRC profiles, with official eciRGB v2 and CC0 Adobe RGB-compatible
fixtures matching LittleCMS reference vectors. CMYK, default-parameter CIELab,
e-sRGB, and e-sYCC now have explicit, plane-exact signalling/preservation APIs;
they remain deliberately unavailable to TIFF/display conversion. This bounded
colour slice is complete.

No colour conversion belongs inside T1/T2, and no component layout may be
silently interpreted as RGB or YCC.

### 2. Format And Metadata Adapters

The first bounded BMP slice is complete: isolated 24/32-bit BI_RGB parsing,
top-down/bottom-up row semantics, checked padding/size arithmetic, explicit
single-file and batch CLI dispatch, malformed/truncation/mutation sweeps, an
independent ImageMagick BMP3 pixel oracle, and end-to-end BMP -> JP2 -> TIFF
interop.

The bounded PNG slice is also complete: critical chunks plus `PLTE`/`tRNS`,
all standard color types and legal bit depths, exact zlib/filter reconstruction,
CRC/order validation, packed-sample expansion, CLI/batch dispatch, mutation
sweeps, independent ImageMagick pixel oracles, and pixel-exact z2000/OpenJPEG/
Grok interop. Adam7 and color/metadata mappings remain explicitly closed.

The bounded baseline JPEG raster slice is complete as well: one 8-bit SOF0/interleaved
Huffman scan, checked DQT/DHT/DRI/RST and marker state, grayscale plus JFIF
4:4:4/4:2:2/4:2:0, reference IDCT, centered chroma interpolation, CLI/batch,
malformed/mutation sweeps, independent ImageMagick oracles, and exact
OpenJPEG/Grok reconstruction of the resulting reversible JP2. Progressive,
arithmetic, CMYK/YCCK, and multi-scan JPEG remain closed.

The bounded LinearRaw DNG slice is complete: exactly one IFD0/direct-SubIFD
uncompressed chunky unsigned three-channel 8/16-bit raster, checked strips,
orientation 1, optional linearization and black/white normalization, and a
one-illuminant camera-to-PCS matrix carried as a restricted linear ICC profile.
Grok preserves the synthetic linear raster exactly; OpenJPEG's ICC-rendered
TIFF agrees with the explicit z2000 sRGB path within two 16-bit sample values.
CFA/demosaicing, compression, tiles, crop/opcodes, multiple calibrations, and
unmapped metadata remain closed.

The bounded normalized-linear OpenEXR slice is complete: one single-part,
uncompressed scanline image with exact HALF B/G/R channels, matching windows,
explicit chromaticities, checked chunk coverage, CLI/batch, mutation gates,
and ImageMagick/OpenJPEG/Grok interop. Only finite `[0,1]` samples enter the
unsigned 16-bit carrier. HDR/negative values, compression, tiles,
multipart/deep data, arbitrary channels, alpha, and metadata remain closed.

The first metadata slice is complete: standalone-TIFF EXIF, UTF-8 XML XMP, and
IPTC-IIM map byte-for-byte into canonical checked JP2 UUID boxes, extraction
accepts the deployed alternate EXIF/IPTC identifiers, and malformed/duplicate
families fail closed. Bounded baseline JPEG now ingests standard Exif/XMP APP1
and exactly one Photoshop APP13 IPTC resource without changing the reversible
JP2 codestream. Extended XMP, ICC APP2, arbitrary Photoshop resources, semantic
tag interpretation, and JP2-to-TIFF restoration remain explicit later breadth.
Evaluate depths above 16 bits only after a source format and target JP2 profile
have checked semantics. This first format/metadata campaign is complete.

### 3. Release Readiness

Prepare intentional prereleases rather than commit-triggered releases. Keep
Windows/Linux/macOS builds, portable RISC-V and optional RVV compile/functional
gates, strict corruption tests, deterministic threading, current interop,
concise docs, and benchmark provenance green. See `versioning.md`.

`v0.3.0-rc.3` was published on 2026-12-28 from commit `e988dfa` (build 775)
on `main`, the third candidate of the 0.3.0 line (rc.2 with regions and
reduced sizes of the planar and native decodes at their own cost, and
an opened codestream for both). `tools/release_local.ps1 -Tag
v0.3.0-rc.3 -SkipMacos -AllowUnpushed -RiscvQemuUser` assembled it with
Zig 0.17.1 in one clean run that day, before the commit was pushed:
native Windows Debug and ReleaseFast suites (721 tests each), the corpus
with the optional T.803 and WG1 HTJ2K streams (197 passes, 22 expected
rejections, no mismatch), the x86_64-linux-musl and riscv64-linux-musl
ReleaseFast suites in Alpine 3.22 (RISC-V through `qemu-riscv64`
installed in each container), both CLI names reporting
`z2000 0.3.0-rc.3+build.775.ge988dfa7` on every platform, and one
fixture converted to identical bytes on all three. The commit was then
pushed, tagged, and the archives of that run uploaded with the commands
the script prints. Before it the interop scripts passed against Kakadu
8.4.1, OpenJPEG 2.5.4, and Grok 22.1.1; the encoder is rc.2's, so the
HT encodes of the rc.1 check were not decoded again. No macOS archive;
the uploaded archives were checked against `SHA256SUMS` before the
draft was published as a prerelease, `v0.2.0` staying the latest
release. The next release action is to collect feedback on the
candidate, on the region, tile, and reduced decodes and the API changes
in particular, and decide between a final `v0.3.0` and `v0.3.0-rc.4`.

`v0.3.0-rc.2` was published on 2026-12-26 from commit `b559bb6` (build 768)
on `main`, the second candidate of the 0.3.0 line (regions, tiles, and
reduced sizes decoded at their own cost, a codestream opened once for
many requests, the several-thread 9/7 pipeline, decoder and writer
fixes, outputs named when complete). `tools/release_local.ps1 -Tag
v0.3.0-rc.2 -SkipMacos -AllowUnpushed -RiscvQemuUser` assembled it with
Zig 0.17.1 in one clean run on 2026-12-25, before the commit was pushed:
native Windows Debug and ReleaseFast suites (716 tests each), the corpus
with the optional T.803 and WG1 HTJ2K streams (197 passes, 22 expected
rejections, no mismatch), the x86_64-linux-musl and riscv64-linux-musl
ReleaseFast suites in Alpine 3.22, both CLI names reporting
`z2000 0.3.0-rc.2+build.768.gb559bb6e` on every platform, and one
fixture converted to identical bytes on all three. The Docker VM had no
riscv64 binfmt handler that day (a first run, from `35e7ade`, stopped at
the RISC-V suite), so the RISC-V binaries ran through `qemu-riscv64`
10.0.0 installed in each container, which `-RiscvQemuUser` was added
for. The commit was then pushed, tagged, and the archives of that run
uploaded with the commands the script prints. Before it the interop
scripts passed against Kakadu 8.4.1, OpenJPEG 2.5.4, and Grok 22.1.1,
and the ten HT encodes of the rc.1 check decoded in all four references
as the release notes state. No macOS archive; the uploaded archives
were checked against `SHA256SUMS` before the draft was published as a
prerelease, `v0.2.0` staying the latest release.

`v0.3.0-rc.1` was published on 2026-12-07 from commit `3defca9` (build 725)
on `main`, the first candidate of the 0.3.0 line (HTJ2K decode and encode,
JPH files, faster decoding). `tools/release_local.ps1 -Tag v0.3.0-rc.1
-SkipMacos -CreateDraft` assembled it with Zig 0.17.1 in one clean run:
native Windows Debug and ReleaseFast suites (682 tests each), the corpus
with the optional T.803 and WG1 HTJ2K streams (188 passes, 23 expected
rejections, no mismatch), the x86_64-linux-musl and riscv64-linux-musl
ReleaseFast suites in Alpine 3.22 (RISC-V under QEMU), both CLI names
reporting `z2000 0.3.0-rc.1+build.725.g3defca9a` on every platform, and one
fixture converted to identical bytes on all three. Before it the interop
scripts passed against Kakadu 8.4.1, OpenJPEG 2.5.4, and Grok 20.4.19 and
21.1.0, and ten HT encodes (lossless on one tile and on 512x512 tiles,
three layers in LRCP, CPRL with 32x32 blocks, vertically causal; 9/7,
`--qstep`, and `--rates` with layers and tiles) decoded in all four
references as the release notes state. No macOS archive; the uploaded
archives were checked against `SHA256SUMS` before the draft was published
as a prerelease, `v0.2.0` staying the latest release.

`v0.2.0` was published on 2026-12-07 from commit `cfb6c20` (build 690) on
the `release/0.2` branch: rc.7's code (`c6fb074`) plus the HTJ2K fail-closed
error change (`f659f5f`) and the release documentation, cut off `main`
because `main` carries the HTJ2K work of the 0.3.0 line. rc.7 had been out
for six weeks without a reported problem. `tools/release_local.ps1 -Tag
v0.2.0 -SkipMacos -CreateDraft` assembled it with Zig 0.17.1 in one clean
run: native Windows Debug and ReleaseFast suites (656 tests each), the
corpus with all optional T.803 streams (127 passes, 20 expected
rejections, no mismatch), the x86_64-linux-musl and riscv64-linux-musl
ReleaseFast suites in Alpine 3.22 (RISC-V under the Docker VM's QEMU),
both CLI names reporting `z2000 0.2.0+build.690.gcfb6c206` on every
platform, and one fixture converted to identical bytes on all three. The
interop scripts were not rerun: the code differs from rc.7, for which
they passed on 2026-10-26, only in the error an HTJ2K codestream reports.
No macOS archive. The uploaded archives were checked against `SHA256SUMS`
before the draft was published. `VERSION` then moved to `0.3.0`.

The reporter of the rc.6 reduced-decode failure reran their integration on
2026-10-27 (the official rc.7 Linux CLI and a source-built library behind
their image server, six RGB JP2s): all 60 CLI cases at `--reduce` 1 to 5
on 1, 2, 4, and 20 threads byte-identical to one thread, all 60 rendering
scenarios on four threads pixel-exact to one thread and to rc.6 on one, and
no failed request in their timing, concurrency, and memory runs.

`v0.2.0-rc.7` was published on 2026-10-27 from commit `c6fb074` (build 686).
`tools/release_local.ps1` assembled it like rc.6, in one clean run: native
Windows Debug and ReleaseFast suites (655 tests each), the corpus with all
optional T.803 streams (127 passes, 19 expected rejections, no mismatch),
and the Linux x86-64 and RISC-V 64 ReleaseFast suites in an `alpine:3.22`
container. Every binary reports `0.2.0-rc.7+build.686.gc6fb0749` under both
CLI names, one fixture converts to identical bytes on all three platforms,
and `SHA256SUMS` covers the Windows, Linux x86-64, and Linux RISC-V
archives. It has no macOS archive: hosted Actions minutes are still
exhausted. The rc.6 test period brought one report: every
resolution-reduced decode on more than one thread failed with
`InvalidCodestream` once a plane was tall enough for two row bands of the
block coverage check (rc.5 and rc.6; a 2761x3870 Grok 9/7 RGB JP2). rc.7
is rc.6 with that fix and the coarser 5/3 levels inside Tier-1
(byte-identical codestreams); it changes no format or CLI behaviour. Before
it, on 2026-10-27, the same interop scripts as for rc.6 passed, and
`wide_encode_interop.py` at 1 to 34 bits gave rc.6's results exactly.

`v0.2.0-rc.6` was published on 2026-10-26 from commit `ea92249` (build 679).
`tools/release_local.ps1` assembled it like rc.5 (a first run stopped on a
transient Zig `Unexpected` file error in the Windows release build after
every test gate had passed; the rerun was clean): native Windows Debug and
ReleaseFast suites (653 tests each), the corpus with all optional T.803
streams (127 passes, 19 expected rejections, no mismatch), and the Linux
x86-64 and RISC-V 64 ReleaseFast suites in an `alpine:3.22` container. Every
binary reports `0.2.0-rc.6+build.679.gea92249b` under both CLI names, one
fixture converts to identical bytes on all three platforms, and `SHA256SUMS`
covers the Windows, Linux x86-64, and Linux RISC-V archives. It has no macOS
archive: hosted Actions minutes are still exhausted. It changes no format
or CLI behaviour: encode is
32-38% faster than rc.5's and decode 9-22% faster (on one thread z2000 now
encodes as fast as Kakadu 8.4.1 and decodes 20% faster on the i5-14500),
all codestreams and decoded samples stay identical, and the threaded 9/7
transform of a one-row level at an odd vertical origin is fixed. Before
it, on 2026-10-26, the interop scripts passed against Kakadu 8.4.1,
OpenJPEG 2.5.4, and Grok 20.4.19 (`interop_kakadu_styles`,
`interop_erterm`, `interop_pltless_multitile`, `interop_rate_multitile`,
the BMP, PNG, JPEG, DNG, and OpenEXR adapter gates, and
`wide_encode_interop.py` at 1 to 34 bits, every reference exact within its
own precision limit). The next release action after publication is again
to collect feedback and decide between a final `v0.2.0` and
`v0.2.0-rc.7`.

`v0.2.0-rc.5` was published on 2026-10-26 from commit `bc3c02e` (build 653).
`tools/release_local.ps1` assembled it like rc.4 (a first run stopped on a
transient Zig `Unexpected` file error in the RISC-V test build after every
earlier gate had passed; the rerun was clean): native Windows Debug and
ReleaseFast suites (646 tests each), the corpus with all optional T.803
streams (127 passes, 19 expected rejections, no mismatch), and the Linux
x86-64 and RISC-V 64 ReleaseFast suites in an `alpine:3.22` container. Every
binary reports `0.2.0-rc.5+build.653.gbc3c02e8` under both CLI names, one
fixture converts to identical bytes on all three platforms, and `SHA256SUMS`
covers the Windows, Linux x86-64, and Linux RISC-V archives. It has no macOS
archive: hosted Actions minutes, which the native macOS build needs, were
exhausted. It changes no format or CLI behaviour: decode is
35-37% faster at 20 threads and 24-25% at one than rc.4's (level with
Kakadu 8.4.1 at one thread on the i5-14500), encode 13-15% faster, and all
output stays identical; irreversible 9/7 now decodes above 24 bits in f64
and the wide encoder runs on all threads. Before it, on 2026-10-26, the
interop scripts passed against Kakadu 8.4.1, OpenJPEG 2.5.4, and Grok
20.4.19 (`interop_kakadu_styles`, `interop_erterm`,
`interop_pltless_multitile`, `interop_rate_multitile`, the BMP, PNG, JPEG,
DNG, and OpenEXR adapter gates, and `wide_encode_interop.py` at 1 to 34
bits, every reference exact within its own precision limit). The next
release action after publication is again to collect feedback and decide
between a final `v0.2.0` and `v0.2.0-rc.6`.
`v0.2.0-rc.4` was published on 2026-10-24 from commit `5854aee` (build 614)
and replaces rc.3: rc.3 ended quality layers at undecodable pass lengths, so
its layered streams misdecode their intermediate layers in every decoder. It
also brings 1- to 38-bit decode, the seven T.803 profile-1 streams, and the
native encoder. `tools/release_local.ps1` assembled it like rc.3 (a first run
stopped on a transient Zig `Unexpected` file error after every gate had
passed; the rerun was clean): native Windows Debug and ReleaseFast suites
(632 tests each), the corpus with all optional T.803 streams (127 passes, 19
expected rejections, no mismatch), and the Linux x86-64 and RISC-V 64
ReleaseFast suites in an `alpine:3.22` container. Every binary reports
`0.2.0-rc.4+build.614.g5854aeef` under both CLI names, one fixture converts
to identical bytes on all three platforms, and `SHA256SUMS` covers the
Windows, Linux x86-64, and Linux RISC-V archives. It has no macOS archive
either. The next release action is again to collect feedback and decide
between a final `v0.2.0` and `v0.2.0-rc.5`.
`v0.2.0-rc.3` was published on 2026-10-22 from commit `14dfa4a` (build 586).
It replaces rc.2, which rejected Part 1 profile streams and rate-truncated
reversible files. `tools/release_local.ps1` assembled it end to end: native
Windows Debug and ReleaseFast suites (609 tests each), the corpus with all
optional T.803 streams (106 passes, 19 expected rejections, no mismatch), and
the Linux x86-64 and RISC-V 64 ReleaseFast suites in an `alpine:3.22`
container (RISC-V under the Docker VM's QEMU). Every binary reports
`0.2.0-rc.3+build.586.g14dfa4a6` under both CLI names, one fixture converts to
identical bytes on all three platforms, and `SHA256SUMS` covers the Windows,
Linux x86-64, and Linux RISC-V archives. No macOS archive was published:
hosted Actions minutes were exhausted and a cross-built binary could not be
tested locally. The next release action is to collect feedback and decide
between a final `v0.2.0` and `v0.2.0-rc.4`, with a macOS archive when one
can be built and tested.

`v0.2.0-rc.2` was published on 2026-10-05 from commit `6435591`, built with
Zig 0.17.0. Windows x86-64 passed local Debug/ReleaseFast gates and was built
locally; Linux x86-64 and RISC-V 64 (musl) were cross-built locally and
checked in a local Docker Linux container, where the full RISC-V ReleaseFast
suite (607 tests) passed under the Docker VM's binfmt QEMU; macOS arm64 was
built and tested natively by the hosted `Release` workflow, whose archive was
used as is. Linux x86-64, Windows, and macOS also passed the hosted native
gates. The hosted RISC-V job failed with SIGSEGV under the runner's
`qemu-riscv64`, while the same tests pass locally, so the hosted workflow
cannot assemble a release until that runner difference is understood; local
assembly is the publication path. Every archive contains both CLI names,
reports `0.2.0-rc.2+build.575.g64355911` without `.dirty`, and is covered by
the published `SHA256SUMS`. Release
maintenance may run in parallel; general codec development resumes at item 4.

### 4. General Part 1 Decode Foundation — Next Active

Start by separating broad Part 1 readiness from the completed bounded
scorecards. This item is intentionally decode-first.

#### 4.1 Capability And Corpus Matrix

The foundation landed on 2026-07-17:

- `iso_coverage.md` now has an unscored broad matrix separating parser, strict
  decode, encode, malformed-input, and independent-interop status.
- `src/testdata/part1-corpus.json` records capability rows, provenance,
  licence/redistribution status, input hashes, expected native hashes/errors,
  optional environment-rooted local paths, and exact checksummed PGX
  references.
- `zig build part1-corpus` verifies inputs and reports decode pass, expected
  fail-closed, unexpected acceptance, mismatch, and skipped optional assets.
- Twenty-eight foreign-encoded streams now pin sampled multi-precinct/origin/POC,
  Grok four-component CMYK, all six T1 style bits, uniform `COC/QCC`, a
  24-part `TLM` layout, signed 8-bit single-/multi-tile native decode, five-
  component native assembly, signed 20-bit, mixed signed 5/12/19-bit plus
  8/16/20-bit, independently sampled signed 7/13/23-bit native decode, and
  genuinely divergent ICT/9-7 QCC, and reversible no-MCT components with
  decomposition counts 3/2/1 plus component-local precinct geometry, and
  component-local 4x4/default, 8x8/RESET, and 4x16/CAUSAL+SEGMARK block
  profiles, plus four-tile streams with local `COD/QCD` and component-specific
  `COC/QCC` decomposition/block/band-table overrides, including inherited
  state across RPCL resolution parts and empty padding parts, tile/component
  9/7 quantization, mixed component and tile transforms, and B.7 effective
  block clamping and three-level main/tile/tile-component transform
  precedence. Fifteen mutations
  pin reserved COC/QCC values, TLM length accounting, and unsupported payload
  behavior.
- Each entry selects the real legacy-planar, generic-native, or interleaved RGB
  strict path. Legacy planar/RGB results normalize to one component-major hash;
  native signed output uses exact PGX references. JP2 entries validate their
  container metadata before codestream extraction.
- The official WG1 T.803 corpus is pinned at commit `f6b9ede0` through
  `tools/setup_part1_corpus.ps1` and remains local under its conformance-use
  terms. All 16 profile-0 inputs and 18 class-0 PGX references now run with
  `Z2000_PART4_ROOT`: all sixteen pass; `p0_13` is checked against its
  class-1 references because its class-0 reference holds component 1's value. QCD-before-COD moved `p0_01`
  to an exact pass;
  uniform full COC, LRCP layers, SOP/EPH, T1 termination styles, and reserved
  segment-less marker handling move `p0_02` to an exact pass;
  bounded single-span edge clipping plus NL=0/EPH/SEGMARK move `p0_11` to an
  exact 128x1 pass; the later tenth G2 slice generalizes strict decode to
  per-subband B.7 effective block dimensions; the matching encoder clamp is
  now covered by the thirteenth G2 slice;
  component-specific irreversible QCC plus reduced ICT/9-7 codestream-component
  output covers `p0_04`; reduced no-MCT 9/7 and reversible saturation cover
  `p0_09`/`p0_14`; and legal zero
  guard bits plus sampled RCT and inline PLT-less multipart state cover
  `p0_10`.
- The PGX oracle now accepts reference lists, component selectors, signed or
  unsigned 1..31-bit ML/LM samples, reduction metadata, peak-error limits, and
  independent MSE limits. Every declared reference is checksum-verified even
  when its input is an expected fail-closed profile.
- `DecodeOptions.resolution_reduction` now drives direct partial synthesis for
  bounded single-tile decode: reversible 5/3 no-MCT through planar, grayscale,
  sampled native-component, and interleaved output, reversible RCT/5/3 through
  interleaved RGB, and irreversible 9/7 with either no MCT or ICT through
  interleaved RGB. Component-local sampling factors and nonzero image/tile
  origins drive each reduced native plane independently. It preserves odd
  dimensions, dequantizes only retained 9/7 bands, applies the inverse
  component transform before checked output saturation, rejects reductions
  above COD/NL, and is wired into each corpus reference. It does not synthesize
  a full raster and downsample it.
- Common-grid multi-tile interleaved RGB now applies the same selection inside
  every tile catalog and assembles reduced tiles by their absolute ceil-div
  boundaries. An odd 3x3 RCT/5-3 grid is exact against a manually assembled
  per-tile oracle; ICT/9-7 reduced output is deterministic across worker counts
  and reports discarded T1 blocks/bytes.
- Sampled multi-tile no-MCT 9/7 now applies component-local packet selection,
  selective dequantization, partial inverse synthesis, and reduced absolute
  assembly on each native grid. A committed Kakadu 8.4.1 four-tile RPCL/PLT
  fixture pins full and reduction-1 output for all three components against six
  PGX references (peak <= 1, MSE <= 0.12) and proves 1/8-thread determinism.
  A matching independent PLT-less stream additionally drives inline, PPT, and
  PPM full/reduced decode, packed-marker corruption, and 1/8-thread gates. PPT
  and PPM are deterministic structural repacks, not foreign encoder output.
- Reduced decode now validates the complete packet-header catalog but skips T1
  entropy reconstruction for detail subbands at or below the discarded DWT
  levels. Both sequential and parallel paths report skipped blocks and payload
  bytes through `DecodeTimings`; full-resolution decode reports zero.
- After that complete validation, reduced decode compacts each component's
  working block catalog to retain payload only for the selected subbands.
  Discarded blocks keep their lengths, segmentation, and geometry for audit;
  `DecodeTimings` reports retained and discarded catalog bytes.
- Resolution selection now reaches packet assembly itself. Discarded payload
  spans are range-checked and consumed according to the fully decoded headers,
  but are not appended to component-owned buffers. The materialized-byte
  counter equals the final retained-byte count in sequential and parallel
  regression paths.
- The production single-tile inline reader now uses absolute checked spans into
  the caller-owned codestream and allocates packet entries but no normalized
  packet-byte copy. SOP advances the borrowed packet start after validating its
  marker/sequence; EPH is represented by separate header/body spans whose
  consumption is checked independently. The public catalog remains owned, and
  PPT/PPM store only their decoded T2 headers in an auxiliary owned buffer while
  borrowing SOD body spans. Timings report borrowed versus materialized input
  bytes; the internal single-tile production path no longer normalizes a full
  packet-byte stream for inline, PPT, or PPM headers.
- `DecodeOptions.quality_layer_limit` now selects a leading quality-layer
  prefix through that same strict catalog on single- and multi-tile decode.
  Zero retains every layer; limits above COD/Layers fail closed. T2 still walks
  and validates the complete packet schedule, but later bodies are not appended
  to block assemblies or sent to T1. Profile counters prove the retained and
  discarded payload split, explicit full-layer selection equals default decode,
  and selected prefixes are deterministic with 1 or 8 workers.
- `DecodeOptions.tile_index` now selects one row-major SIZ tile on bounded
  multi-tile RGB, planar, and native decode. Output allocation is limited to the
  clipped tile rectangle; only that tile reaches T1/DWT/MCT. Stage B and the
  stateful T2 audit still validate all tile-parts and skipped tile headers.
  Exact crop oracles cover edge tiles, a 12-tile sampled/nonzero-origin layout,
  native absolute component coordinates, resolution composition, skipped-part
  corruption, and 1/8-thread determinism. Profiled decode reports total,
  decoded, and skipped tile counts.
- `DecodeOptions.reference_region` now selects a contained absolute SIZ
  `x0,y0,width,height` rectangle across bounded multi-tile RGB, planar, and
  reversible native decode. Only intersecting tiles retain bodies or enter
  T1/DWT/MCT; output allocation and copies are limited to the requested reduced
  intersections. Exact RGB and 12-tile sampled/nonzero-origin oracles cover
  reduction, native component phase, 1/8-thread determinism, invalid selector
  combinations, and corruption in a skipped tile.
- The same selector now reaches bounded single-tile RGB, component-local
  planar, and reversible native decode through one shared validation and
  component-local crop. Exact crop oracles cover reduction, a 4:2:0 stream at a
  nonzero image origin, whole-image equivalence with the default decode,
  1/8-thread determinism, and rejected empty, out-of-image, reduction-emptied,
  and combined tile/region selectors; an independent Kakadu signed 8-bit stream
  matches its full-decode crop byte-for-byte.
- Region selection now also prunes code blocks inside every decoded tile.
  Per-resolution coefficient windows follow the subband recursion from the
  component-local intersection with a conservative synthesis margin; pruned
  blocks stay validated and covered but never reach T1, and
  `t1_skipped_blocks`/`t1_skipped_payload_bytes` report the share. An offset
  sweep over reversible 5/3 and irreversible ICT/9-7 streams pins every result
  against the matching full-decode crop at full and reduced resolution.
- Packet assembly shares those windows, so a pruned block's payload is never
  materialized into its component buffer.
  `packet_catalog_payload_bytes_materialized` is pinned strictly below the
  matching full decode.
- Reference-grid upsampling accepts both selectors and resolution reduction. A
  selected tile resolves to its clipped rectangle, the native source window
  widens by `XRsiz-1`/`YRsiz-1` scaled by the reduction factor so
  nearest-neighbour replication keeps its absolute phase, and a 4:2:0
  twelve-tile stream at a nonzero origin pins every chroma phase against the
  full upsampled decode at reduction 0 and 1.
- The bounded sampled sYCC display conversion accepts both selectors through
  `chromaAlignedSelection`, which aligns the decoded window down to a chroma
  boundary so the conversion sees the same absolute phase as a full image, and
  `cropConvertedChromaAlignedSelection`, which cuts the requested rectangle out
  afterwards.
- `decodeLosslessPlanarToSink`, `decodeLosslessTemporaryToSink`, and
  `decodeLosslessNativeToSink` publish the tile-oriented output contract for
  planar, interleaved RGB, and native output: `begin` reports the complete
  window once, `writeTile` then hands over one window per non-empty selected
  tile in codestream tile order. No multi-tile loop allocates the whole output,
  and each legacy whole-raster API is implemented as one sink over its loop.
  Native windows carry their component's precision, signedness, sampling step,
  and CRG registration. `decodeLosslessPlanarUpsampledToSink` adds the banded
  variant for reference-grid upsampled output, and `decode-temp-jp2` streams a
  subsampled three-component conversion through `tiff.RgbBandWriter` without
  holding the raster or the output file, and a one-component conversion through
  `tiff.GrayBandWriter`, two-/four-component conversions through
  `tiff.AlphaBandWriter`, and palette streams through a band expansion into
  `tiff.RgbBandWriter`. Every bounded JP2-to-TIFF conversion now streams;
  incremental codestream input and row-oriented synthesis inside a single large
  tile remain open.

The active G0/G4 corpus expansion is:

1. Extend sampling through the remaining applicable colour transforms and
   component layouts. Uniform sampled RCT now decodes in output-component and
   codestream-component space and passes multipart T.803 `p0_10`. Native-planar
   no-MCT 9/7 output now covers bounded single-tile scalar-derived and scalar-
   expounded streams at full and reduced resolution. Sampled no-MCT 5/3
   selection now covers single- and multi-tile streams: tile-component packet
   selection, T1 skipping, partial
   synthesis, and assembly all use the independent sampled/reduced grid.
   The 9/7 slice already pins reduced support extents, selective
   dequantization, floating-point workspace bounds, inverse ICT,
   nearest-integer reconstruction, and precision saturation; reduced RCT pins
   post-transform rather than chroma-plane saturation. The sampled multi-tile
   oracle covers odd image/tile bounds and inline, PPT, and PPM headers. Keep
   the public packet catalog owned and the production scatter/gather
   validation pinned throughout. Sampled multi-tile no-MCT 9/7 additionally
   covers odd tile bounds with independent inline PLT/PLT-less Kakadu payloads
   and full/reduced PGX references. Deterministic PPT/PPM repacks preserve the
   foreign T1 bodies and pass the same gates; a natively emitted packed-header
   fixture from an independent producer remains useful matrix breadth.
2. Add class-1 all-component reference lists as G1/G2 make those profiles
   decodable, retaining the published peak and MSE bounds per component.
3. Expand the landed signed mixed-precision evidence beyond the pinned
   5/7/8/12/13/16/19/20/23/29-bit payloads. `PLM` decode and the fail-closed
   `Rsiz`/`CAP`/`PRF` syntax-consistency gate are explicit now; add actual CAP
   capabilities or extended PRF profiles only where their payload semantics
   apply. Broaden the
   seeded `TLM` case as G3 requires. Inline PLT-less multipart packet-count
   derivation and bounded one-part-per-tile sampled PPM+POC are complete, and
   general multipart packed-header/POC combinations now decode in all three
   placements: thirty-six tile-parts across four tiles under a two-record POC
   schedule, inline, with one PPM group per part, and with one tile-level PPT
   per tile. Single-tile multipart streams are covered too: a tile-part count
   deferred to a later part (TNsot 0, ISO A.4.2) is accepted in the single-tile
   audit and reader, with the same three placements pinned against one raster.
4. Record OpenJPEG, Grok, and Kakadu disagreement instead of selecting a
   convenient oracle. Part 4 expected results and exact samples take priority
   when available. The one open disagreement is now resolved: Grok `-u R --plt`
   puts one PLT in each tile's first tile-part covering the whole tile, while
   Kakadu and OpenJPEG write one per tile-part. Both layouts decode — a PLT that
   reaches past its own SOD body is split at the body boundary and the remainder
   carried to the tile's later parts — so per-tile-part accounting and the
   PLT-flip corruption detection are kept rather than traded away. A second
   disagreement is recorded rather than resolved, because it is one producer
   against itself: `kdu_compress ORGgen_plt=yes ORGtparts=R|L|C` on a single
   tile writes 27 tile-parts that Kakadu's own `kdu_expand` refuses to read,
   while OpenJPEG, Grok, and z2000 reconstruct the raster and every part's PLT
   sums exactly to its own SOD body.
5a. Two gaps found by a 120-stream tile-shape sweep, both independent of the
   empty-resolution work:
   - ~~The JP2 audit caps tile counts at 256.~~ **Done.** `parseInfo` and
     `extractCodestream` now take an allocator and the tile-part sequence audit
     allocates its per-tile state, so the wrapper bounds tile counts at 65535
     like `SOT` does. `TLM` entries are collected into allocated lists as
     well, so a TLM-carrying grid is no longer capped at 4096 tile-parts.
   - ~~Irreversible 9/7 drifts on small-by-small tiles.~~ **Done, and the
     earlier diagnosis was wrong.** The synthesis matches an independent
     ISO F.3.8 implementation exactly. The drift came from dequantization adding
     the midpoint offset to coefficients T1 had already centered, in blocks
     whose passes stop before the end of bitplane zero. The whole tile-size
     map is now within one LSB.
5e. **Done.** The reader accepts `cdef` Asoc 0 for the single colour channel
   of a gray+alpha layout, which is what Kakadu writes; pinned by
   `kakadu-12bit-gray-alpha-tiles`.
5d. **Done.** Irreversible ROI components now follow the per-block midpoint
   rule; the ICT ROI stream that was 2 LSB from both references is within one
   LSB of each, and is committed as `kakadu-roi-ict-tiles`.
5c. **Done.** Every RGBA layout from the `decode-temp-jp2` sweep over common
   `kdu_compress` output now decodes: multi-tile reversible RGBA, its reduced
   decode, and irreversible RGBA (ICT over the colour channels plus an
   independent alpha, previously rejected by the JP2 COD audit).
5b. **Done.** Resolution reduction no longer rejects a stream in which an edge
   tile has no samples left at the requested reduction. Such a tile is treated
   like an unselected one: its headers are still validated, but it is not
   decoded. (The previous note here claimed Kakadu 8.4.1 decodes these streams.
   That was never checked, and it is wrong: `kdu_expand` exits 127 with empty
   output at `-reduce 2`. OpenJPEG 2.5.4 decodes them, and it is the reference
   used.)
5. Empty resolutions and empty subbands (ISO B.5/B.6) are carried through
   decode. A tile grid anchored away from the image origin can leave a narrow
   edge tile whose deepest resolutions are empty in one axis — `Sorigin={3,5}
   Stile_origin={1,2}` with 16x16 tiles and two levels gives a two-pixel-wide
   column. Both halves of the committed pair now decode, as does a 108-part
   `R|L|C` variant and a fifteen-stream sweep over image origin, tile-grid
   origin, and zero to two levels. Four things index by level and all of them
   carry the emptiness now: the subband list keeps its empty bands, the packet
   plan gives the resolution no precincts and no packets, the component plan
   requires precincts only of a non-empty resolution, and the inverse 5/3
   descends through it as a no-op. T2 packet-header parsing and tag trees
   needed nothing. The encoder dropped `canDecompose53Region` later, once its
   forward transforms descended every level the same way.
   The irreversible 9/7 path now carries the same geometry: its descent
   reaches every signalled level, and a one-sample span at an odd origin is
   halved per ISO F.3.7 rather than passed through. Both were reachable without
   any tile-grid origin offset — three-sample-wide tiles on an ordinary grid hit
   them — and both are pinned by committed fixtures within the measured one-LSB
   reference spread. Reduced-resolution native decode of this geometry stays
   untested because the native profile rejects these streams for an unrelated
   reason: it requires no MCT, and they carry RCT.
6. Map the remaining public profiles to manifested decode and malformed cases.
   `tools/release_local.ps1` runs the optional assets with
   `--require-optional` whenever `Z2000_PART4_ROOT` is set. `p0_15` (exact) and
   `p0_08` (bit-exact against Kakadu, within its T.803 bounds) now pass, and
   The profile-1 streams now run as well: `p1_01`, `p1_02`, `p1_03`, `p1_05`,
   `p1_06`, `p1_04` (tile overrides under LRCP), and `p1_07` (4x1 sampling
   with a component COC) pass, so all 23 T.803 profile-0 and profile-1
   streams decode. The JP2 wrapper audit now leaves
   component QCC to strict decode, so `p1_02` also converts as JP2.
   So do `p0_07` (RLCP multipart POC), `p0_13` (257 components with RCT), and
   `p0_05` (mixed 5/3 and 9/7 with a QCD shared across level counts), so every
   T.803 profile-0 stream passes. The clamping policy was decided again on
   2026-12-25: every decode clamps a sample outside its component's range,
   a complete reversible one included, as the reference decoders do (see
   `architecture.md`). Before that only an encoder-truncated, reduced,
   layer-limited, or windowed reversible decode clamped, and a complete
   whole-image one refused the stream.

Exit when every existing public profile maps to the new matrix and the runner
can evaluate the relevant T.803 references and tolerances without inflating
the current 100/100 bounded scores.

#### 4.2 Generic Native Sample Carrier

The first non-breaking foundation is now in place. `src/native_samples.zig`
adds a caller-limited SIZ inspector and dynamic `i64` planes carrying per-
component 1..38-bit precision, signedness, native origin, subsampling, and
dimensions. It validates sample ranges and emits checked PGX for 8/16/32-bit
storage widths. A five-component mixed 1/8/12/20/38-bit regression plus the
existing signed-SIZ mutation pin metadata preservation, allocation ceilings,
range failures, and Zig 0.16 behavior. The legacy `u16` decoder remains
unchanged and unsigned-only. Committed Kakadu 8.4.1 signed 8-bit single- and
four-tile streams now pass exact PGX comparison through `decodeLosslessNative`
at full and reduction-1 resolution. A third Kakadu fixture carries five signed
components across four tiles and matches ten per-component PGX references. A
fourth fixture carries signed 20-bit samples, including both extrema and zero,
and matches Kakadu at full and reduction-1 resolution. A fifth Kakadu stream combines signed
8/16/20-bit components and matches all six full/reduction-1 PGX references,
proving that T2/T1/DWT reconstruction retains component-local precision. The
bounded native payload path (since extended to RCT, per-component 9/7, and
16384 components) started as reversible 5/3, no-MCT, caller-limited up to
256 components at every precision from 1 through 29 bits, including mixed
precision and independent component sampling, with exact
1/8-thread output and caller-controlled lower limits. A 19-component,
four-tile Kakadu fixture pins full and reduction-1 assembly beyond the former
strict ceiling. A further mixed 5/12/19-bit Kakadu fixture matches all six
full/reduction-1 PGX references exactly and pins sub-byte plus intermediate
precision reconstruction. A signed 29-bit four-tile fixture reaches the
31-magnitude-bitplane T1/HH boundary and matches Kakadu full/reduction-1 PGX
exactly. Native full and reduced inverse 5/3 synthesis now uses `i64` lifting
sums with checked `i32` stores; a 30-bit mutation keeps the wider boundary closed.
Packet pruning and per-tile partial synthesis retain reduced absolute
component origins and dimensions; reductions above COD/NL fail closed. Signed
components skip the unsigned DC shift; the same codestreams remain fail-closed
in legacy planar/gray APIs.
A signed mixed 7/13/23-bit four-tile fixture now pins independent 1x1, 2x1,
and 2x2 component grids against all six Kakadu full/reduction-1 PGX outputs;
one/eight-thread decode and canonical ZRAW round-trip remain exact.
The first six strict-storage migrations are complete: component assembly,
public block catalog, component packet plans, deduplicated geometry storage,
RPCL indexes, the strict metadata header/parser state, persistent precinct
groups, assembly block-count scratch, parallel job handles, and generic
irreversible component working tables now allocate exact-length component
slices rather than reserving 16 slots. Direct 19-component storage, planning,
SIZ-parser, active precinct-state, end-to-end 19-component multi-tile, and
19-job tests pin this foundation. Metadata and reversible native decode are
now bounded at the Part 1 maximum of 16384 components; legacy colour/encode APIs retain their narrower
contracts, and generic irreversible output remains on that legacy carrier.

1. Continue the audit of every `u16`, RGB, three/four-component, and common-
   grid assumption through T1/DWT, tile assembly, JP2 validation, and CLI
   conversion boundaries. The SIZ/API allocation boundary is complete.
2. Continue replacing bounded strict-pipeline arrays with caller-limited
   dynamic structures as they enter the generic path. Assembly, final block-
   catalog storage, component packet plans/geometries, RPCL indexes, metadata,
   precinct groups, parallel component jobs, and generic irreversible working
   tables are complete; reversible native tile output/assembly and the job
   runner now pass beyond 16 components. The reversible native T1/DWT path now
   carries every 1..38-bit precision without clipping or bias ambiguity: i32
   up to 29 bits and 31 bitplanes, an i64 T1/5/3 carrier beyond, up to the
   QCD ceiling of 37 bitplanes, with block-parallel T1 on both. Irreversible
   components above 24 bits decode in f64 from i64 coefficients.
3. The landed PGX writer is wired into direct raw `.j2k`/`.j2c` CLI
   decode without a JP2 wrapper. Explicit, extension-inferred, and unquoted
   batch forms select one component, resolution reduction, threads, T1
   backend, and `ML`/`LM` byte order. Canonical ZRAW now covers the exact all-
   component case through the same three CLI forms, retaining signedness,
   component grids, and origins with a bounded round-trip parser. The ZRAW
   API/container spans 1..38 bits, and so does direct reversible codestream
   payload decode. A future PAM adapter
   should be added only for the subset
   PAM can represent faithfully; it must not replace ZRAW or silently narrow.
4. **Complete:** independently subsampled signed components without MCT now
   have a committed mixed 7/13/23-bit, four-tile Kakadu fixture. Signed data,
   continuous 1..29-bit payload support, mixed precision, more-than-four-
   component assembly, and the independent 29-bit boundary fixture are all
   covered within the current bounded path.

Exit achieved: the fixtures round-trip through the native API and exact PGX/
ZRAW diagnostics, while legacy JP2/TIFF paths remain unchanged. Continue with
4.3 divergent component and tile overrides.

#### 4.3 Component And Tile Overrides

The first G2 slice is complete: a committed Kakadu ICT/9-7 stream leaves
component 0 on QCD while components 1 and 2 carry distinct scalar-expounded
QCC tables. Full and reduction-1 decode matches six Kakadu PGX references
within peak 2/MSE 0.098, one/eight-thread output is identical, and a paired
reserved-`Sqcc` mutation fails before T1 allocation.

The second G2 slice is also complete: a committed Kakadu reversible no-MCT
stream carries effective component decomposition counts 3/2/1, component-sized
COC precinct lists, and matching QCD/QCC band tables. The strict metadata,
packet scheduler, T2/T1 geometry, reduced-catalog compaction, and inverse 5/3
path all consume the component-local level count. All three components match
Kakadu exactly at full resolution and reduction 1 with identical one/eight-
thread output. Reduction above the minimum component level, duplicate COC, and
a divergent transform fail closed. This bounded slice remains single-tile,
no-MCT, reversible, and common-code-block/style only.

The third G2 slice is complete: a second reversible no-MCT Kakadu stream keeps
NL=3 and common 32x32 precincts while assigning component-local 4x4/default,
8x8/RESET, and 4x16/CAUSAL+SEGMARK code-block profiles. Geometry construction,
packet-header state, T1 metadata, and sequential/parallel reconstruction use
the effective component block dimensions and style. All six full/reduction-1
PGX references match exactly. A reserved style bit is malformed, and changing
only COC to a 64-wide block while retaining packets for the old partition
remains fail-closed as an inconsistent codestream.

The fourth G2 slice is complete: a four-tile reversible no-MCT Kakadu stream
keeps main NL=2, 4x4 blocks, and a seven-band QCD while tile 1 supplies a
first-part NL=1, 8x8 `COD` plus its matching four-band `QCD`. Tile packet plans,
component coding/QCD tables, T1 geometry, full synthesis, and reduced assembly
consume the effective tile header. All six full/reduction-1 PGX references are
exact and one/eight-thread output agrees. A second-marker transform mutation
fails closed before packet reconstruction.

The fifth G2 slice is complete: another four-tile reversible no-MCT Kakadu
stream keeps the main NL=2/4x4/seven-band profile everywhere except tile 1
component 1, whose first tile-part carries NL=1/8x8 `COC` plus a matching
four-band `QCC`. The tile-and-component-local packet schedule, precinct state,
T1 geometry, catalog compaction, and inverse 5/3 synthesis all consume the
effective two-dimensional override table. All six full/reduction-1 PGX
references are exact and one/eight-thread output agrees. Reduction above the
overridden component level, a divergent COC transform, and reserved QCC style
bits fail closed.

The sixth G2 slice is complete: Kakadu divides the fifth slice into three
non-empty RPCL resolution parts plus three empty padding parts per tile. The
first-part tile/component override persists through every continuation part;
per-tile packet cursors, PLT accounting, and T2 state join the parts before
T1/DWT reconstruction. Full and reduction-1 output remains exact against the
same six Kakadu PGX references. A corpus mutation duplicates the fifth SOT's
`TPsot` and fails before inherited state can be reused.

The seventh G2 slice is complete: two additional Kakadu PLT-less streams keep
the fifth slice's tile/component COC/QCC divergence in one-part and RPCL
resolution-part layouts. A deterministic test repacker moves only the foreign
T2 headers: the multipart stream decodes through tile-part PPT+PLT and the
one-part-per-tile stream through main-header PPM. Both match the same six
Kakadu full/reduction-1 PGX references exactly, agree at one/eight threads,
retain the COC/QCC markers, and reject truncated packed-marker payloads. The
packed framing is structural evidence, not claimed as Kakadu-produced.

The eighth G2 slice is complete: a directly emitted four-tile Kakadu no-MCT
9/7 stream uses scalar-expounded Qstep 1/256 in the main QCD, replaces tile 1
with Qstep 0.01 in a tile QCD, and replaces that tile's component 1 again with
Qstep 0.02 in QCC. The component-local planar path now consumes those effective
tables at full and reduction-1 resolution. All six Kakadu PGX references stay
within peak 1; measured MSE is at most 0.0381 full and 0.125 reduced, and
one/eight-thread output agrees. A manifested reserved-`Sqcc` mutation fails
before packet reconstruction.

The ninth G2 slice is complete: a directly emitted single-tile Kakadu no-MCT
RPCL stream keeps components 0 and 2 on the main reversible 5/3 COD/QCD while
component 1 selects irreversible 9/7 through COC and scalar-expounded Qstep
0.01 through QCC. Per-component reconstruction dispatches the effective
integer or float inverse DWT at full and reduction-1 resolution. Reversible
planes match Kakadu exactly; the 9/7 plane stays within peak 1 and measured MSE
0.03125 full/0.0625 reduced, with identical one/eight-thread output. Reassigning
the QCC to a reversible component fails before packet reconstruction.

The tenth G2 slice is complete: a directly emitted reversible no-MCT Kakadu
stream gives component 1 a nominal 64x8 code block against 32x32 precincts.
Strict geometry clamps the effective block width to 32 in LL and 16 in detail
subbands, and uses that same partition for the block catalog and packet
tag-tree grid. All six full/reduction-1 PGX references match exactly. A paired
mutation that changes only COC while retaining packet headers and bodies for
the former partition fails as `InvalidCodestream`.

The eleventh G2 slice is complete: another directly emitted single-tile
Kakadu no-MCT RPCL stream keeps components 0 and 2 on reversible NL=3, 4x4
blocks, and 32x32 precincts while component 1 simultaneously selects
irreversible 9/7, NL=2, 8x8 blocks, 16x16 precincts, and its own seven-band
scalar-expounded QCC. Per-component packet planning, reduced catalog
compaction, T1 geometry, and inverse DWT reconstruct all six full/reduction-1
PGX references exactly with identical one/eight-thread output. Reassigning
the QCC to a reversible component fails before packet reconstruction.

The twelfth G2 slice is complete: a directly emitted four-tile Kakadu no-MCT
RPCL stream keeps the main COD/QCD reversible 5/3 while tile 1 replaces both
through its first tile-part header with irreversible 9/7 and scalar-expounded
Qstep 0.01. Effective tile coding and quantization now drive packet planning,
reduced catalog compaction, integer/float inverse DWT dispatch, and absolute-
grid assembly. All six full/reduction-1 PGX references stay within peak 1
(measured MSE 0.0049 full and zero reduced), with identical one/eight-thread
output. Reverting only the tile COD transform while retaining its irreversible
QCD fails before packet reconstruction.

The thirteenth G2 slice is complete: the bounded lossless RGB, planar, sampled,
and multi-tile encoders now apply the same Part 1 B.7 effective code-block
geometry as strict decode. COD retains the requested nominal 64x64 block while
64x64 precincts produce 32x32 detail-band blocks; block construction, packet
selection, tag-tree locations, temporary audit catalogs, and strict decode all
consume the shared T2 calculation. Single-/multi-tile and sampled regressions
are exact, one/eight-thread multi-tile output is deterministic, and OpenJPEG,
Grok, and Kakadu reproduce a live 32x32 JP2 pixel-exactly.

The fourteenth G2 slice is complete: a directly emitted four-tile Kakadu
no-MCT RPCL stream proves the complete effective precedence chain in one
codestream. Main `COD/QCD` select reversible 5/3, tile 1 `COD/QCD` replace
that state with irreversible 9/7 plus scalar-expounded Qstep 0.01, and tile 1
component 1 `COC/QCC` replaces the tile state again with reversible 5/3 and
no quantization. All six full/reduction-1 PGX references stay within peak 1
and their declared MSE bounds, one/eight-thread output is identical, and
reassigning the reversible QCC to an irreversible component fails before
packet reconstruction.

The fifteenth G2/G3 slice is complete: PLT-less multipart PPM without POC now
defers each part's packet count to the checked `Nppm` header-group and `Psot`
body boundaries instead of inferring an RPCL resolution count from `TPsot`.
Tile-local T2 state persists across parts, and the joined count must equal the
complete effective packet plan. A structural repack of the 12-part Kakadu
COC/QCC source preserves its foreign T1 bodies and matches all six full/
reduction-1 PGX references at one and eight threads; malformed PPM framing
fails closed. Kakadu did not emit the PPM framing, so this is not claimed as an
independent packed-header stream. The following bounded sampled PPM+POC slice
now covers one part per tile; remaining packed-header/TLM combinations
remain outside this slice.

The first complete G3 marker-to-raster slice is now landed. Main-header `RGN`
Maxshift state is inherited per component and a first tile-part `RGN` can
replace it; the effective shift expands the T1 nominal-bitplane budget and is
undone before dequantization/IDWT. The official T.803 `p0_06` stream exercises
main shift 11, tile shift 9, four differently sampled unsigned 12-bit
components, and late COC/QCC mixed 9/7/5/3 state. At reduction 3 its formatted
component-0 reference passes at peak 28/MSE 46.654299 against limits 109/743.
Malformed RGN lengths/components/styles and state inheritance are unit-gated.

The second G3 marker slice is complete. One main-header `CRG` carries exactly
one checked X/Y registration pair per SIZ component; duplicates, malformed
lengths, and tile-header placement fail closed. The values are exposed on the
native component layout and survive canonical ZRAW round-trip. They remain
rendering metadata in units of 1/65536 of the component sampling step, so Part
1 codestream reconstruction deliberately does not shift the sample grid.
Official T.803 `p0_03` now decodes exactly against both references: the
upper-left 128x128 crop of full output and the complete reduction-1 output.
That stream also closes a bounded combination of signed 4-bit samples, eight
layers, four tiles, QCC, POC, TLM, RGN, and CRG.

The third G3 marker implementation is complete for bounded `PLM` decode.
Ordered main-header segments preserve tile-part `Nplm` groups across segment
boundaries, reject unfinished `Iplm` values, and drive the same checked packet
catalog as PLT. Every group is reconciled with `Psot`, inline or packed packet-
header semantics, decoded body lengths, and any coexisting PLT. Structurally
PLM-framed single- and multi-tile Kakadu streams retain their foreign packet/T1
payloads and decode pixel-exactly; corruption and PLM+PLT disagreement fail
closed. The valid PLM marker placement is test-produced, however, so formal
slice promotion still needs one valid independently emitted PLM stream. PLM
emission remains open.

The following G3 profile-signalling gate is complete without broadening the
decoded profile: raw codestream and JP2 paths share strict SIZ/CAP/PRF order,
exact `Pcap`/`Ccap` cardinality, canonical PRF word framing, the `Rsiz` bit-14
CAP requirement, and the PRF extended-profile range. Unrestricted Part 1 and
the Part 1 profiles of Table A.10 reach the payload decoder; Part 2, CAP, PRF,
and reserved declarations return unsupported because their payload semantics
are not implemented; syntax recognition alone is not a raster capability.

Implement genuinely divergent main- and tile-header `COD`, `COC`, `QCD`, and
`QCC` semantics. Cover per-component decomposition, code-block, precinct,
style, transform, and quantization choices where Part 1 permits them. Reject
illegal transform/component combinations before allocation. Decode independent
foreign streams first; expose encoder controls only under item 7.

Exit when byte-redundant override shortcuts are no longer required for claimed
profiles and every accepted override combination has a divergent fixture plus
a malformed counterpart.

### 5. Remaining Part 1 Codestream Breadth

Implement in small marker-to-raster slices:

1. **`RGN` Maxshift ROI decode and `CRG` registration — complete for the
   bounded decoder.** RGN main/tile inheritance, T1 bitplane accounting,
   coefficient reconstruction, malformed syntax, and independent T.803 raster
   evidence are landed. CRG main-header cardinality, component metadata, ZRAW
   preservation, and T.803 `p0_03` exact full/reduced evidence are landed;
   CRG has no codestream-decoding effect. RGN/CRG encode remains item 7.
2. **`PLM` packet-length decode — implementation complete, independent valid-
   marker promotion evidence pending.** Ordered and continued groups,
   inline/packed length semantics, `Psot`/packet-body accounting, PLM+PLT
   equality, malformed syntax, raw codestream, and JP2 wrapper validation are
   landed over unchanged foreign Kakadu packet/T1 bytes. Add one valid stream
   whose PLM marker was emitted independently before closing the slice. PLM
   encode remains item 7.
3. **Applicable `CAP`/`PRF` profile signalling — syntax/consistency gate
   complete.** Both raw and JP2 readers enforce the ordered prefix, exact CAP
   capability-word count, canonical PRF words, and `Rsiz` consistency. No CAP
   capability or extended PRF profile is accepted for reconstruction until
   its external specification and actual payload behavior are implemented and
   independently evidenced. `Rsiz` values naming Part 1 profiles (Profile 0/1,
   digital cinema, long-term storage, broadcast, IMF) decode like unrestricted
   Part 1. The first version of this gate rejected them, which silently broke
   eight T.803 streams until an optional-asset corpus run found it; four
   committed Kakadu/OpenJPEG profile streams now keep that in the default
   gate.
4. General legal tile-part ordering and repetition beyond the landed inline
   PLT-less state machine and bounded COC/QCC PPT-resolution-part profile.
   **The TLM width sub-slice is complete.** Raw and JP2 paths share all six
   `ST=0/1/2` x `SP=0/1` layouts, implicit-index continuation, strict syntax,
   and exact SOT/`Psot` reconciliation. Independent Kakadu packet/T1 bytes stay
   exact under four explicit-width rewrites, and `kdu_maketlm` supplies the
   independently emitted alternate-width stream that was blocking promotion: it
   chooses `ST=1`/`SP=0` itself and decodes plane-identically to the untouched
   source fixture.
   PLT-less multipart PPM without POC is complete through the shared deferred-
   count state machine.
5. **Legal `POC` schedules across inline, `PPT`, and `PPM` headers — complete
   for the bounded sampled one-part-per-tile profile.** Main-header schedules
   exercise all five progression orders; first-tile-header POC, single- and
   multi-tile decode, SOP/EPH, exact packet-catalog identity, corruption, and
   1/8-thread deterministic PPM emission are pinned. Structural PPM repacks
   retain independent Kakadu POC packet/T1 bytes and decode plane-exactly.
   `kdu_makeppm` now supplies an independently written multi-tile PPM framing,
   with and without a Kakadu-written main-header POC schedule, that decodes
   identically to its inline source; packed headers no longer rest only on
   deterministic self-repacks. **General multipart POC decode is complete.** Tile-parts
   are treated as consecutive runs of the tile's composed sequence rather than
   having to align with a progression grouping, and POC is accepted in any
   tile-part header. Three independently produced Kakadu streams — 36
   resolution tile-parts, 28 layer tile-parts, and a POC in a `TPsot=1` header —
   reconstruct the schedule-free fixture's raster byte for byte, corroborated by
   Kakadu 8.4.1, OpenJPEG 2.5.4, and Grok 20.3.6. Subsampled components are
   covered by the same model, pinned against their committed source planes.
   **Checked against the standard text (ITU-T T.800 08/2002, A.6.6, B.11,
   B.12.2/B.12.3).** The consecutive-run and later-part append semantics,
   skipping of sent packets, and complete coverage match the text. Three
   rules did not and are corrected: a tile's own POC replaces the main-header
   POC rather than appending to it (`Tile-part POC > Main POC > Tile-part COD >
   Main COD`), at most one POC marker segment may appear in a header, and a
   tile that uses POC must carry one in its first tile-part header. Still open:
   enforcing that each progression volume is declared in a tile-part header
   before its first packet. **POC emission for `R`, `L`, and `C` divisions is
   complete:** under any schedule the writer cuts each tile's composed
   sequence into runs of constant resolution, layer, or component (Kakadu's
   `ORGtparts` behaviour) and keeps every record in the main header or
   `TPsot=0`. `P` parts still require the canonical PCRL position sequence. A reproduced
   `kdu_makeppm` defect is pinned fail-closed: with a PLT-carrying source it
   strips the PLT segments without shrinking each tile-part `Psot`.
6. **Single normalized packet index — bounded foundation landed.** Strict
   decode, diagnostics, resolution selection, and quality-layer selection share
   the same fail-closed packet walk and stateful T2 headers. Preserve that
   boundary while adding remaining tile layouts, region, and incremental
   selection; do not add a second
   permissive packet parser.

Each marker slice needs parser/state-machine corruption cases, exact sample
evidence, and at least one independently produced stream. Syntax recognition
alone does not complete an item.

### 6. Scalable And Bounded-Memory Decode

Quality-layer-prefix, resolution-reduction, bounded tile-index selection,
reference-grid region selection on single- and multi-tile streams, and
intra-tile code-block pruning that reaches packet assembly are now public on the
shared normalized packet index, and reference-grid upsampling accepts the same
selectors. The bounded colour layouts are done: selected and reduced
reference-grid upsampling and selected sampled sYCC conversion all share the
same absolute window arithmetic.

The output end now has an agreed contract on all three bounded decode output
shapes. `decodeLosslessPlanarToSink`, `decodeLosslessTemporaryToSink`, and
`decodeLosslessNativeToSink` report the complete output geometry once through
`begin` and then one `writeTile` per non-empty selected tile, in codestream
tile order, in absolute reduced reference- and component-grid coordinates. The
planar and RGB windows borrow the tile raster with a stride; native windows are
materialized per tile because native decode converts `i32` coefficients into
level-shifted, range-checked `i64` samples on the way out. No multi-tile loop
allocates the whole output; each legacy whole-raster API is one sink over its
own loop, so both shapes accept exactly the same codestreams through
`checkStrictPlanarProfile`, `checkStrictRgbProfile`, and
`checkStrictNativeProfile`, and the RGB path shares its private BP8 sidecar
shortcut through `legacyTemporaryRgbImage`. Peak decoder allocation on any sink
path is one tile plus whatever the sink retains, pinned by a tracking
allocator, and a reassembling sink pins that the regions are exact, disjoint,
and complete across full, reduced, tile-selected, and region-selected
combinations at 1 and 8 threads.

The reference-grid upsampled path is banded rather than tiled, and the
arithmetic forces it: replication reads `floor(reference/XRsiz)`, which for a
subsampled component sits one sample outside a tile's own ceil-div window, and
the edge clamp would silently substitute the tile's first sample there. A
per-tile contract would therefore disagree with a full decode at every internal
tile boundary of a subsampled image. `decodeLosslessPlanarUpsampledToSink`
emits one band per SIZ tile row across the full requested width, each produced
by the unchanged whole-image upsampling path with the band as its
`reference_region`, so a band is by construction the matching crop. The cost is
that the source widening reaches one reference row into the tile row above, so
a subsampled multi-row grid reconstructs that tile row again for the next band.

The CLI conversion boundary now consumes the banded contract.
`tiff.RgbBandWriter` streams the bounded chunky RGB TIFF layout — every offset
follows from dimensions, precision, and ICC length, so the header precedes any
raster byte — and `tiff.RgbBandSink` interleaves each band onto it.
`decode-temp-jp2` uses that pair for a subsampled three-component JP2 with no
palette, no sYCC conversion, and no `--convert-to-srgb`, which is the one
layout where both the upsampled raster and the whole output file would
otherwise be held in memory. Output is byte-identical, checked in-tree and
against a binary built from the previous commit over the committed Kakadu
4:2:0 fixtures with and without selectors.

`decodeLosslessPlanarBandsToSink` adds the same banded shape without
replication, and `tiff.GrayBandWriter`/`GrayBandSink` stream a one-component
conversion.

Multi-tile reversible no-MCT RPCL is now accepted by the planar surface with or
without subsampling, so a one-component multi-tile stream is decodable and its
bands are real. Opening that gate exposed a genuine gap it had been masking: the
planar reconstruction used the header decomposition count instead of
`componentLevelsForHeader`, ignoring a component-local COC level count in block
reconstruction and in both inverse 5/3 paths. Two committed four-tile Kakadu
override fixtures pin the fix against their PGX-exact native decode.

What remains on this item:

1. Commit or obtain an independently written one-component multi-tile
   fixture. The grayscale banded case currently rides on the shared per-tile
   path; z2000's gray and wide encoders now write that layout, but the
   evidence should not come from the codec under test alone.
2. Broaden independent evidence for multi-tile uniform-sampling encode. Kakadu
   8.4.1 reconstructs the one-component stream exactly; the two-component
   layout has z2000 round-trip evidence only, and OpenJPEG/Grok legs are not
   run yet.
2. A large selected tile still runs a full inverse DWT into a full-tile plane.
   Row-oriented output inside one tile needs banded synthesis, not just a
   different sink shape.
3. The codestream is still read whole. Incremental input changes the reader
   side of the public API and interacts with PLT/TLM random access and with the
   borrowed spans the production single-tile reader already returns; agree that
   reader contract before implementing it.

For every selection mode, compare the result with the corresponding crop or
reduction of a full strict decode. Cover odd origins, subsampling, ROI, tile
boundaries, packed headers, truncation, cancellation, and caller-provided
resource ceilings. A benchmark improvement is useful evidence but not the
correctness gate.

### 7. General Part 1 Encoder

Promote decoder-proven capabilities to the writer in this order:

1. **Complete on the wide encoder:** generic component counts (up to 16384),
   signedness, precision (1 to 38 bits), subsampling, reference-grid origins,
   CRG registration, and direct raw-codestream output (`zraw-to-j2k`). Open:
   tile-part divisions and empty tile-components on that componentwise path;
2. **Coding style complete on the wide encoder:** per-component levels,
   code-block size, precincts, and code-block style written as COC, with QCC
   following each component's precision and band count. Reversible
   quantization has no further per-component choice; a per-component guard
   bit count and 9/7 quantization remain;
3. **Complete on the wide encoder:** `RGN` Maxshift ROI with a ROI-first
   layer, CRG component registration, and R/L/C tile-parts on any component
   layout (P on the uniform layout). Open: `P` parts and tile-header
   COD/COC/QCC/RGN schedules on the componentwise path;
4. deterministic layer formation with practical exact-byte and quality-target
   modes, with overshoot and distortion reported explicitly (the wide encoder
   now shares the global PCRD of the main encoders, for 1 to 38 bits and any
   component layout; header-overhead charging, quality targets, and reporting
   remain);
5. streaming/memory-bounded tile encode and public resource limits.

Every writer option needs z2000 exact decode plus OpenJPEG, Grok, and Kakadu
interop where supported. An independently accepted codestream is necessary
but not sufficient: decoded samples, requested layer behavior, marker
semantics, and 1/8/all-thread determinism must also match.

### 8. General JP2 And Conversion Surface

Complete legal Part 1 palette, component mapping, channel definition, colour,
resolution, XML/UUID/IPR, and metadata-order/preservation behavior without
assuming that all images are sRGB display rasters. Preserve unrecognized
permitted metadata byte-for-byte where safe, and keep any rendering conversion
explicit and opt-in.

Raw codestream-to-PGX behavior is now consistent across the API, single-file
CLI, and unquoted batch syntax. Extend the same distinction to future targets
and add representability diagnostics
when TIFF, PNG, BMP, or another target cannot preserve native components.
Multiple codestreams, JPX composition, and Part 2-only boxes stay outside this
item.

### 9. Conformance, Hardening, And 1.0 Gate

Run the claimed Part 4 decoder and encoder classes, the full manifested foreign
corpus, mutation/fuzz campaigns, deterministic threading, allocation/resource
limits, and Windows/Linux/macOS/RISC-V builds. Keep exact tool versions,
commands, hashes, and discrepancies in the release evidence.

Before `1.0.0`, freeze the public API/CLI for one release-candidate cycle,
publish the broad capability matrix, verify every claimed row from clean
archives, and close or explicitly unclaim every discrepancy. Internal success
must not be described as formal third-party certification.

The reviewed maintenance backlog is deliberately subordinate to codec
correctness slices:

1. **Complete:** direct EBCOT regressions cover `minInt(i32)` in both the
   scalar tail and a full SIMD-width block. The shared symbol/direct statistics
   pass rejects that unsupported 32-bitplane coefficient as `InvalidBlock`
   before signed vector negation, preserving the current 31-magnitude-bitplane
   `i32` carrier boundary without adding a second hot-path scan.
2. Before the API/CLI freeze, decide whether the legacy private `.z2000`
   PGM codec and its float 5/3 path are deprecated, removed, or explicitly
   retained outside the JPEG 2000 Part 1 surface.
3. Split `main.zig` command/option parsing and extract low-coupling EBCOT
   types, lookup tables, and scan helpers only in behavior-neutral steps.
   Do not merge the specialized inferred/plain T1 paths without an A/B
   performance gate.
4. Treat T2 rollback-buffer reuse and hybrid spin/OS-wait DWT barriers as
   measured candidates, not assumed improvements. The current rollback
   helpers are not on the production decode path, and the persistent DWT pool
   already has positive benchmark evidence.

After this gate, scope JPX/Part 2, MJ2/JPM, or JPIP as separate programs
rather than silently broadening the Part 1 claim.

### 10. HTJ2K / Part 15 — The 0.3.0 Line

HTJ2K is the planned main program after `v0.2.0` (`roadmap.md`, section 6,
has the order and the evidence). Done, 2026-10-27: a Part 15 CAP fails
closed as `UnsupportedPayload` instead of `InvalidCodestream`, pinned by a
Kakadu `Cmodes=HT` fixture in the unit tests and the corpus. Done,
2026-10-28: Ccap15, CPF, and the HT code-block style bits are parsed and
checked against each other. Done, 2026-10-28: the HT block decoder
(`ht.zig`) and the HT Tier-2 rules decode all 37 non-MIXED WG1 HT
codestreams and the codestreams of the 20 WG1 JPH files; the changelog has
the evidence. Done, 2026-10-28: JPH files decode through the JP2 path
(brand `jph `, METH 3 and METH 5 colour; 16 of the 20 WG1 JPH files).
Speed, first pass, 2026-10-28: on the 2048x2048 RGB lossless HT encode one
thread went from 207.6 to 138.3 ms (block decoding 141 -> 75 ms) against
Kakadu 8.4.1's 67.6 ms; at twenty threads z2000 takes 60.7 ms against 45.0.
What remains in the block decoder is the per-sample MagSgn and per-quad VLC
work; closing the gap needs the OpenJPH/Kakadu style (quad pairs through
joint tables, vectorized MagSgn unpacking), and at many threads the stages
around Tier-1. Speed, second pass, 2026-11-12: the block decoder reads
unstuffed MagSgn and VLC bits without refills (Tier-1 at one thread 80 ->
58 ms, the `--timings` total 124 -> 103 ms; twenty threads 37 -> 36 ms;
these are in-process totals, not the wall times above). At one thread the rest is about 44 ms of block
decoding, 9 ms of first touches of the coefficient planes, and 12 ms of
5/3 synthesis (24 before the two-sweep 5/3 and 9/7 synthesis of
2026-11-12, which with a vector ICT clamp also took the lossy HT decode
from 134 to 110 ms); vector MagSgn lanes and a separate VLC pass per quad
row were slower. Twenty threads: 21.6 ms since the planes are faulted in
run by run before Tier-1 (was about 28; first touches in block order
cost the workers some 10 ms each). One thread, after the decode-tail
changes of 2026-11-12: 81 ms lossless, 95 ms 9/7. Done, 2026-10-28: MIXED tile-components, each block's coder
told from its first non-empty codeword segment (T.814 A.4); all 40 WG1 HT
streams decode. MULTIHT (more than one HT set per block) waits for the
encoder: no WG1 stream has it, and Kakadu 8.4.1 with `Cplex` and
`SCP15_caps=SETS` only sets the Ccap15 bit. Done, 2026-10-28: lossless HT
encoding (`--ht`), one cleanup pass per block through every raster and
wide writer, decoded exactly by Kakadu, Grok, and OpenJPEG, at Kakadu's
file size. Speed, three passes, 2026-10-28: one thread codes the
2048x2048 RGB image's blocks in 29 ms (was 155) and the whole encode takes
about 65 ms against Kakadu's 35 ms; twenty threads take 25 ms, level with
Kakadu (`benchmarks.md`). What remains at one thread is the line analysis
(7 ms), the serial codeword loop (about 10), MagSgn (7), and outside the
block coder the TIFF read, RCT, and DWT passes over fresh 32-bit planes
(about 26 ms together) and the segment and codestream copies. Done,
2026-10-28: quantization-driven lossy HT, `--ht` with the 9/7 transform
coding every quantized band whole; Kakadu, OpenJPEG, and z2000 decode it
exactly as the Part 1 stream of the same quantization (89 inputs and
option sets), Grok within 2 LSB as on Kakadu's own HT streams. At z2000's
default step sizes (Kakadu's `Qstep` 1/256 at 8 bits) the 2048x2048 RGB
image codes to 8.13 MB, as Kakadu's `Cmodes=HT` default does. Done,
2026-10-28: `--qstep`, the 9/7 base step relative to the sample range
(Kakadu's `Qstep`), the quality setting of lossy HT; file sizes and PSNR
follow Kakadu's at the same `Qstep` (`changelog.md`). Done, 2026-10-28:
`--rates` with `--ht` (SINGLEHT): every HT set a block could keep is coded,
from cleanup plane 0 to its top bit-plane, each with its SigProp and MagRef
passes and the distortion each pass leaves; one slope threshold picks a set
and its passes per block for the final rate, which unlike Part 1 is met too
(the ratios are of the lossless or fully quantized HT payload), and the
earlier layers take passes of that set. At the same size the 2048x2048 RGB
image decodes within 0.1 to 0.4 dB of Kakadu's `Cmodes=HT -rate` (5/3) and
at or above it (9/7). Since then each block's plane is estimated from its
bit-length histogram and only the sets of three planes around it are coded
(the wide encoder still codes all): 342 ms at one thread and 74 at twenty
(was 689 and 133), at the same quality. What is left is the three sets'
cleanup passes and SigProp, scalar; Kakadu takes about 30 ms. MULTIHT
streams for quality layers that keep a complete final layer wait.

The HT packet headers need one rule T.814 leaves implicit. Kakadu's
transcodes of multi-layer Part 1 streams keep each packet's coding passes,
so the passes before the final cleanup become placeholder passes (`3 P0`
of them), and a contribution of only placeholder passes is legal (B.3,
note 4). Where a contribution's codeword segments split depends on `P0`,
which the decoder learns only at the first HT cleanup pass. The FFmpeg
decoder (placeholder-pass patch of June 2024, by the OpenHTJ2K author,
after WG1's guideline on placeholder passes and multiple HT sets) reads it
speculatively: the cleanup pass can only sit at the last pass index
that is a multiple of 3 in the contribution, so the first length is read with that
segment's bit count; non-zero is the cleanup (length at least 2), zero
means placeholders only, and the rest of the wider field is read and must
be zero too. OpenJPH assumes the first contribution holds the cleanup.

## Parallel Performance Track

Performance work may run between correctness slices under
[`optimization_plan.md`](optimization_plan.md).

The decode campaign of 2026-10-24 to 2026-10-26 (single-thread Tier-1, one
shared worker pool, Tier-1 overlapped with the inverse DWT, the packet
catalog and the decode tail on all workers) is complete and frozen for
`v0.2.0-rc.5`: on the i5-14500 z2000 now decodes the 2048x2048 RGB benchmark
level with Kakadu 8.4.1 at t1 and within 1.03x (lossless) and 1.13x (lossy)
of it at t20, ahead of OpenJPEG and Grok in both. Since then the lossy tail
runs its finest 9/7 level and the ICT in row bands as well. The 9/7
driver runs on the shared pool as the 5/3 one does. Encode, the larger gap
to Kakadu at rc.5 (1.7x at t20, 1.5x at t1), was the active track after it:
by the 2026-10-26 checkpoint (`d638c08`) the lossless encode is 1.01x
Kakadu's time at t1 and 1.27x at t20, and the decode, through the same
branch-free MQ coding and significance-pass bitmaps, 0.78x (lossless) and
0.85x (lossy) at t1 and level at t20; see `benchmarks.md` and
`optimization_plan.md`. Reopen broad T1 SWAR/packed-column work only with a
new layout hypothesis and the normal keep rule.

The same rc.7 integration report (four CPUs, its own RGB `u16` bridge, not
the RGB8 raster API) shows two weaknesses for the `0.3.0` line. Small
reduced windows: a 512-square window reduced to 128 takes about 49 ms on
four threads against Grok's 23 ms on one, and four such windows at once
74 ms against 28 ms, which points at fixed per-decode cost (whole
codestream parse, block catalog, coverage checks) rather than Tier-1.
Peak memory: four concurrent near-full previews peak at about 785 MiB of
process RSS against Grok's 303 MiB and OpenJPEG's 512 MiB.

The profile of 2026-12-23 (in-process harness, a 3539x5120 scan as Grok
22.1.1 and Kakadu 8.4.1 files, a 512-square window at reduction 2) found
three fixed costs. (1) Reduced RGB decodes worked in coefficient planes of
the whole tile: over half the time of a single-tile window was clearing
and faulting in 217 MB, and the memory followed. Fixed the same day: the
planes have the reduced size (`changelog.md`). (2) On tiled files the
packet catalog dominated (15 to 23 ms of 20 to 28 ms on four threads):
every tile's packets were copied twice and each code-block's packet
header result, close to a kilobyte, cleared and copied twice. Fixed too:
tile catalogs borrow the codestream and block headers are read into
reused slots. (3) Inside a decoded tile the inverse transform,
dequantization, and colour transform still run over the whole reduced
tile, and the synthesis margin keeps 147 blocks for a 128-square output.
Fixed for RGB decodes on 2026-12-23: the region's part of a tile decodes
as a tile of its own (`StrictWindowView`, `changelog.md`), in a tiled
image for each tile the region meets, and a region keeps exactly the
blocks its synthesis reads (`StrictRegionLevelWindow`). The decodes that
return a plane per component (grayscale, sub-sampled components) got the
same view on 2026-12-28 (`StrictWindowView.initPlanar`): an area of the
reference grid, each component's part of it by ceiling division; a
512-square window of a 3539x5120 grayscale 9/7 image went from 168 to
24 ms on four threads.

State after the three, four threads, z2000 against Grok 22.1.1, the
512-square window at reduction 2: single 9/7 tile 15 against 12 ms (one
thread 35 against 33), single lossless tile 16 against 12 ms, Grok's
1024-sample 9/7 tiles 12.5 against 4.5 ms, Kakadu's twelve-layer
1024-sample tiles 15 against 6 ms, lossless 4096-sample tiles 23 against
10 ms. The same window at full resolution: single 9/7 tile 22 against 17
ms (one thread 63 against 47), single lossless tile 39 against 34 ms,
Grok's 1024-sample 9/7 tiles 17 against 14 ms, Kakadu's 24 against 12
ms, lossless 4096-sample tiles 46 against 25 ms. Seven to fourteen
milliseconds of each is the catalog.

The catalog was then made cheaper without changing what it validates
(`changelog.md`, "Packet Headers Cost Less On Every Request"): the
precinct-to-block index in one pass, a 56-byte block header result,
a vector marker search, and an audit of unselected tiles that fills no
assemblies and does not read headers twice. The 512-square window at
reduction 2 on four threads is now 9.9 against Grok 22.1.1's 9.4 ms
(single 9/7 tile), 10.5 against 9.7 (single lossless tile), 7.6 against
5.4 (Grok's 1024-sample tiles), 11.9 against 7.9 (Kakadu's twelve-layer
tiles), and 13.4 against 8.9 ms (lossless 4096-sample tiles); at full
resolution 16.6 against 18.8, 31.2 against 32.9, 13.5 against 13.0, 16.8
against 13.6, and 34.9 against 26.2 ms. These are best-of-seven times on
a noisy host; medians are 2 to 5 ms higher.
Four concurrent whole-image decodes at reduction 3 take 43 ms and 55 MiB
on the single 9/7 tile (139 ms and 1,275 MiB before).

What is left, in the order of expected gain:

- Since 2026-12-25 a caller with many requests opens the codestream once
  (`codestream.OpenedCodestream`, see the changelog): the walk over every
  tile's packet headers happens at `open`, a request reads the tiles it
  selects and the packets it keeps. On the five files below the catalog
  stage of a 512-square window at reduction 2 went from 3.5 to 8.4 ms
  down to 0.4 to 3.1 ms. Since 2026-12-28 `open` keeps the packet
  catalog of each tile, and since 2026-12-29 the geometry of its
  code-blocks, up to `OpenOptions.kept_tile_bytes` (64 MiB by default),
  so a selected tile's packets are not located again and its
  code-blocks not derived again: the stage about halved and then fell
  to a third to three quarters of that (0.91 to 0.31 ms on a lossless
  4096-sample tile with precincts, 0.051 to 0.039 ms on a 512-sample HT
  tile). Since 2026-12-29 a request also visits only the tiles under
  its window, where it walked the grid four times: a 16-square window
  of a 9/7 image in 17,760 tiles of 32 samples takes 0.06 ms (1.34
  before). Since 2026-12-29 a region request on a tile whose geometry
  is kept also sets up and lists only the code-blocks its window view
  holds, where it set up an assembly entry and a catalog entry for
  every code-block of the tile: on a single 3539x5120 tile the stage of
  a 16-square window went from 0.4 to 0.1 ms (gray) and from 1.3 or 1.6
  to 0.3 ms (RGB), which on an HT image is the request from 1.6 to
  0.46 ms. Since 2026-12-29 the check that such a tile's code-blocks
  cover its bands, which read a bit per sample of the reduced
  tile-component (1.3 ms at full resolution of that tile, whatever the
  window), is made by the first request at a reduction and its answer
  kept with the geometry: a 64-square window at full resolution of the
  gray HT image went from 2.1 to 0.9 ms, of the RGB one from 4.1 to
  2.7 ms. What an opened request still pays in the stage: two passes
  over a bit or a record per code-block of the tile (which the region
  keeps, which the view holds), together about 13% of a 16-square HT
  request at reduction 3 on a tile of 5,900 to 17,700 code-blocks and
  under 5% of a 64-square one at full resolution; a request that
  decodes a whole tile or more than half of one still makes the
  coverage check on its own catalog (in row bands on several threads),
  where the kept answer would do if its catalog carried the geometry;
  the copy of the kept code-blocks' bytes into the
  request's buffer takes four times as long in some processes, 0.2 ms
  of a 512-square window on 8-layer tiles, by where the allocator puts
  the buffers (cause not found, see the changelog). A request whose
  view would be more than half the tile, and a tile whose geometry did
  not fit `kept_tile_bytes`, take the whole assembly as before. The one
  call still
  derives a tile's geometry twice, in the tile's reader and in the walk
  over its packets, where `open` now derives it once. Tiles of 32
  samples are slower on four threads than on one (a 512-square window
  at reduction 2 over them, 5.8 against 2.5 ms), which has not been
  looked into. Past it a small request is Tier-1 of whole
  code-blocks, and since 2026-12-30 an opened codestream keeps the
  code-blocks its requests decode, in memory allocated at `open`
  (`OpenOptions.decoded_block_bytes`, 32 MiB by default, one to four
  bytes a sample, the oldest written over): a request that needs a
  block again takes its samples. On the 3539x5120 images a 64-square
  window at full resolution asked again takes 0.21 ms where it took
  0.87 (gray HT), 0.59 where 2.73 (RGB HT), 0.92 where 17.5 (gray
  Part 1), and 3.5 where 38.3 (RGB 9/7 Part 1); moved four samples at
  a time it finds 94 to 98% of its blocks (0.67 to 0.25, 2.04 to 0.64,
  11.2 to 1.5, and 36.7 to 5.6 ms a request), at random places of the
  image 30 to 68% (0.57 to 0.36, 2.11 to 1.12, 9.9 to 6.9, and 22.5
  to 17.1 ms). The request that decodes a block first pays for the
  copy and for the page faults of memory not written before: 8 to 22%
  of the first request after `open` on HT images, under 2% on Part 1
  ones. What a request that finds everything still pays is the catalog
  stage above (0.17 of 0.21 ms), the copy out, and the transform; on
  four threads the gain on HT is smaller for the same reason. The
  32- and 64-bit decodes do not share blocks, the blocks written over
  are the oldest and not the least used, and the one call keeps
  nothing. Since 2026-12-30 `open` also keeps what the packet headers
  say of each code-block (the passes and bytes each layer adds and
  where the bytes lie, 32 bytes for each layer a block is in), and a
  request with a window makes its code-blocks of that without reading
  a packet header again; in a codestream of one layer the bytes stay
  in the packets. The 64-square window asked again takes 0.11 ms where
  it took 0.20 (gray HT), 0.31 where 0.58 (RGB HT), 0.115 where 0.92
  (gray Part 1, one precinct a resolution), and 0.79 where 3.7 (RGB
  9/7 Part 1); a window asked for the first time saves the same 0.15
  to 4 ms. `open` takes 2 to 7% longer on one-layer images and up to
  16% on an 8-layer one, and keeps 0.16 to 2 MB more for a 3539x5120
  image. `open` also makes a grid of each kept tile-component's code-
  blocks (`StrictBlockGrid`: each band's column and row edges and the
  block of each cell), by which a request marks the blocks its region
  keeps and its view holds without asking the others: the same window
  asked again then takes 0.076 ms (gray HT), 0.19 (RGB HT), 0.074
  (gray Part 1), and 0.65 (RGB 9/7 Part 1), and a 16-square window at
  reduction 3 0.006 and 0.011 ms. Tiles of a few hundred samples gain
  nothing from the grid, and a request without a view and the one call
  walk the packets as before. A planar decode also writes its samples
  in vector lanes (`color.shiftedRowToSamples`, the inverse RCT and
  ICT into planes), in row bands on its threads, and of a window view
  only the region's (`StrictPlanarCrop`), where it shifted and clamped
  every sample of the view and its caller then cut the planes:
  the 64-square planar request asked again takes 0.054 ms
  where it took 0.074 (gray HT), 0.162 where 0.234 (RGB HT), and 0.44
  where 0.60 (gray 9/7 in 256-sample tiles), and a whole gray HT image
  on eight threads 68 ms where 76. A request for interleaved RGB does
  the same (`strictCroppedImage`, the window forms of the four
  inverses in `color`), and in one tile returns the image its decode
  cut instead of a copy: the 64-square request asked again takes 0.158
  ms where it took 0.201 (5/3 HT), 0.513 where 0.650 (9/7 HT), and
  0.517 where 0.904 (9/7 without a component transform), a 256-square
  one 0.554 where 0.699. A planar request in one tile returns the
  planes its decode cut too, where it copied them: a 256-square gray
  window takes 0.181 ms where it took 0.230, a 1024-square RGB one 6.7
  where 8.0. What is left of such a request is the view, the copy of
  the decoded blocks, the transform, and the first touch of a large
  window's output; the native decode writes its samples one at a time.
  A plane's inverse 5/3 runs on the worker threads at any reference
  origin (`wavelet_int.inverse53ThreadedOrigin`, levels of 2^19
  samples or more): a whole gray HT image decodes on eight threads in
  38 ms where it took 68 and an RGB one as planes in 105 where 194, a
  2048-square window of interleaved RGB asked again takes 13.5 ms
  where 18.9, and the RGB image reduced by one 24.7 where 38.2. A
  whole plane of such a decode at the reference origin has its finest
  level in the row bands that write its samples
  (`writeStrictPlanarBands53`): the transform and sample stages of the
  gray image take 9.0 ms on eight threads where they took 12.4, and
  29.5 on one where 36.2. On several threads such a decode releases
  its coefficient planes in the background, as the decode for
  interleaved RGB does (6 ms a 3539x5120 plane, which it spent before
  returning): the RGB image as planes takes 79 ms on eight threads
  where it took 92, and its interleaved decode 76. The bands read a
  plane at the origin alone, so a tile away from it and a window's
  view still run every level in place and read the plane again for the
  samples; the columns of a level with an odd first row are gathered
  one at a time; a decode on one thread releases its planes before it
  returns (6 to 21 ms of these images); and a planar decode of an
  image in tiles spends 16 to 48 ms outside its timed stages, which
  nothing has looked into.
  The planar and native
  decodes have the
  opened form since
  2026-12-28 (`decodePlanar`, `decodeNative`: a 512-square window at
  reduction 2 of a 3539x5120 grayscale image in 256-sample tiles with
  twelve layers, 11.4 to 4.1 ms on one thread). The sink, upsampled, and
  banded planar entry points have none; the one call, and with it the
  command line, is as described next.
- The packet headers of every tile are still read on every request of
  the one call: 4.4
  to 8.5 ms of a request is this stage (4.4 ms on a single 9/7 tile,
  6 ms on a single lossless tile, 4.4 and 8.5 ms on Grok's and Kakadu's
  1024-sample tiles, 7 ms on lossless 4096-sample tiles with precincts),
  nearly all of the smallest requests. Two experiments, not kept, show
  what the rest is: the smallest request on Kakadu's twelve-layer tiles
  takes 7.6 ms now, 4.1 ms when unselected tiles are located but not
  audited, and 2.2 ms when they are not read at all (Grok's tiles 4.8,
  4.3, and 1.5 ms; lossless 4096-sample tiles 10.8, 9.3, and 8.8 ms,
  where the selected tile is the cost). So what is left is mostly a
  decision, not an optimization: not reading unselected tiles,
  or reading them once for many requests (an opened codestream that
  keeps its validated index), changes the API or the rule that every
  decode validates the whole codestream. Within the rule there is a long
  tail of small costs: the tile geometry is built once for the reader
  and once for the assemblies, per-band values are recomputed per block
  in the assembly set-up, the tile header is passed by value, the
  JP2 wrapper and the codestream reader each scan the packets for
  markers, and a stream without packet lengths in one tile has its
  headers read twice.
- The planar and native decoders have the reduced planes of the RGB
  path since 2026-12-28 (a 3539x5120 grayscale 9/7 image at reduction 3:
  planar 69 to 39 ms on one thread and 149 to 13 MiB, native 72 to
  56 ms and 156 to 20 MiB), and the native decoder the window view of
  the planar one (a 512-square window of a 3539x5120 RGB 5/3 image:
  1846 to 143 ms on one thread, 246 to 41 MiB). Components with a
  transform or decomposition levels of their own still decode whole
  tiles for a region, and the planar decode of such components whole
  planes for a reduction.
- With a view the block stage is most of what is left beside the catalog.
  The region's block windows are exact now, so what remains there is the
  block decoder itself and 64-sample blocks decoded whole for the few
  rows or columns a window's edge needs of them. The tile's coverage
  check before a view is down to 1.35 ms for the single 3539x5120 tile
  at full resolution (one bitmap of the plane, marked block by block)
  and 0.15 ms at reduction 2; measured alone it was never more than
  4 ms, so nothing more is to be had there.
- `decode-temp-jp2` takes `--reduce N` since 2026-12-24, so these
  requests can be made and timed (`--timings`) from the command line;
  the timings above came from an in-process harness. A reduced decode
  of an sYCC JP2 was refused there until 2026-12-25; it is converted on
  the reduced grid now (see the changelog).

Noted here on 2026-12-23 as a gap and withdrawn on 2026-12-24:
`kdu_makeppm -ppt` output of a multi-layer RPCL stream with PLT, SOP,
and EPH in resolution tile-parts, and of a single-part HT stream with
`-eph`, is rejected with InvalidCodestream while Kakadu 8.4.1 decodes
both. The streams are malformed and the rejection is right: it is the
stale `Psot` that `docs/reference_tools.md` records and the fixture
`kakadu-makeppm-stale-psot` pins. What the two had in common was not
the layers, the progression, or HT, but a source with PLT. Looking into
it found two faults of the writer instead, both fixed: an HT stream with
PPT or a tile-part POC did not say it is heterogeneous, and packed
headers asked for one tile-part of a planar image were not written (see
the changelog).

The two gaps found on 2026-12-23 while making tiled test streams were
closed on 2026-12-24: Kakadu `Cmodes=RESTART` streams with truncated
blocks, and a tile in which a subsampled component has no samples (a
34x34 luma plane with 17x17 chroma planes and `Stiles={33,33}`), together
with a tile-component that a reduction empties and a tile with no samples
and no tile-part. A region, a single tile, or a reduction that leaves a
component with no samples in the requested window was still refused then
(`InvalidCodestream`), because the returned planes could not hold a
component without any. Since 2026-12-25 such a component is returned
empty, 0 by 0, by every decode that returns a plane per component, as
Kakadu writes it (see the changelog). What stays refused: a request with
nothing on the reduced reference grid, where every component would be
empty; Grok refuses it as well and Kakadu writes files of 0 by 0, so
returning it is a possible later step, not a gap. The writer also still
refuses a tile grid that leaves a tile-component empty (item 7), and no
encoder takes planes with an empty component.

The up-sampled decode, the one path that answered such windows before,
had two refusals of its own, closed the same day: every request on
three components of one sampling under the RCT (T.803 `p0_10`), and a
window before a component's first sample at an image edge that is not on
that component's grid (see the changelog). What it still refuses is an
image in which a component has no sample at the requested reduction.
A failed streaming `decode-temp-jp2` left a partial TIFF behind, in
place of whatever had the output's name; the streaming writers now write
under a temporary name and rename when the image is complete, and the
outputs written in one call (the whole-raster TIFF writers, the
encoders' files, PGX, ZRAW) go the same way. `SamplePlanes.width`/`height`
of three components of one sampling under the RCT were the first
component's and not the reference grid's, a historical shape that callers
had to know; they are the reference grid's now, as everywhere else.

Seen on the way and closed on 2026-12-25: the decoder treated a
reversible sample outside its component's range in two ways. A whole
decode refused the stream (`InvalidCodestream`, `SampleOutOfRange` on
the native path), while the same decode asked for as a region covering
the whole image clamped and returned it, as Kakadu and Grok do; so did a
reduction, a tile through the band sink, and a whole tiled image through
it. Every decode now clamps (see the changelog). Streams that showed it
come from `opj_compress -i a.raw -F 35,34,3,8,u@1x1:2x2:2x2 -t 34,34
-n 3` (OpenJPEG 2.5.4 reads the 18-wide chroma planes of the raw file as
17 wide and writes a stream whose last chroma column leaves the range),
or from any lossless stream whose SIZ precision is lowered by one bit.

Seen on the way and left as it is: for one of 600 random geometries
(two components sampled 1x2, 9/7, no decomposition, 50x25 in tiles of
11x1, where every second tile row has no samples) `kdu_compress` wrote a
codestream without EOC. Kakadu, Grok, and OpenJPEG decode it; z2000
requires the marker and refuses it, as it always has.

The writer refused `--terminate-all` with more than one layer until
2026-12-25; it writes them now (see the changelog), checked against the
decoder that already read such streams from Kakadu, OpenJPEG, and Grok
at every layer prefix. The sampled planar encoder still takes no
code-block style at all.

## Gate For Every Slice

```powershell
zig build test
zig build test -Doptimize=ReleaseFast -Dtarget=native
zig build -Doptimize=ReleaseFast -Dtarget=native
```

Also run focused tests, `git diff --check`, and the relevant
OpenJPEG/Grok/Kakadu smoke. Update `changelog.md`, `iso_coverage.md` when its
boundary changes, API/architecture for behavioral changes, and this queue in
the same commit.
