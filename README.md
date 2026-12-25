# z2000

z2000 is a JPEG2000-style codec project written from scratch in Zig.

The main goal is a correct, inspectable TIFF -> JP2 conversion path before
broadening into a general-purpose codec. Unsupported JPEG2000 options are meant
to fail closed instead of silently producing payloads whose behavior is not
implemented.

Current status is tracked in [docs/iso_coverage.md](docs/iso_coverage.md). As
of 2026-08-05, both the narrow RGB lossless JP2 target and the broader bounded
Part 1 engineering scorecard are estimated at **100/100 within their declared
profiles**. This is separate from the general-purpose G0-G7 plan, estimated at
about 65% (+/- 8 points) in [the roadmap](docs/roadmap.md) as of 2026-10-24.
All 16 official T.803 profile-0 conformance streams and all 7 profile-1
streams decode against their references ([Part 1 corpus](docs/part1_corpus.md)).
Neither figure nor that result is a formal ISO conformance certification.
On `main` (the 0.3.0 line, not yet released) raw HTJ2K (Part 15)
codestreams and JPH files decode as well, including all 40 WG1 HT
conformance streams and 16 of the 20 WG1 JPH files, and `--ht` writes
lossless and lossy HTJ2K codestreams and JPH files, to a quantization
step or a rate target.

The current release is [`v0.2.0`](https://github.com/bezverec/z2000/releases/tag/v0.2.0),
with binaries for Windows x86-64, Linux x86-64, and Linux RISC-V 64. The
current prerelease, [`v0.3.0-rc.2`](https://github.com/bezverec/z2000/releases/tag/v0.3.0-rc.2),
adds HTJ2K (Part 15) decode and encode and JPH files. Neither has a macOS
archive; on macOS, build from source with Zig 0.17.

## Features

- TIFF 6.0 RGB, grayscale, gray+alpha, and RGBA input: chunky or
  separate-plane strips or tiles, uncompressed, JPEG, or LZW, Deflate (8 and 32946), or PackBits compressed, with
  horizontal-differencing prediction, at any uniform unsigned depth from 1
  to 16 bits (depths other than 8 and 16 packed MSB-first, as libtiff writes
  them), including optional ICC profile preservation and
  associated/unassociated alpha semantics.
- Bounded Windows BMP input: uncompressed 24/32-bit `BITMAPINFOHEADER` pixels,
  including DWORD row padding and top-down or bottom-up storage. Unsupported
  compression, bitfields, palettes, alpha interpretation, and newer DIB
  headers fail closed.
- Bounded PNG input: non-interlaced grayscale, truecolor, indexed-color,
  grayscale+alpha, and RGBA with every legal 1/2/4/8/16-bit combination,
  `PLTE`/`tRNS`, all five scanline filters, zlib, and strict chunk CRC/order
  validation. Grayscale keeps its native 1/2/4/8/16-bit precision; palette
  indices and transparency expand into existing grayscale, RGB, or
  unassociated-alpha carriers.
- Bounded JPEG input: 8-bit Huffman-coded baseline sequential DCT with one
  complete interleaved scan, grayscale or JFIF YCbCr 4:4:4/4:2:2/4:2:0,
  centered chroma interpolation, optional restart intervals, and exact
  preservation of standard Exif/XMP APP1 plus one Photoshop APP13 IPTC-IIM
  resource. Progressive, arithmetic/lossless, CMYK/YCCK, multi-scan, extended
  XMP, ICC APP2, and arbitrary Photoshop resources fail closed.
- Lossless JP2 encoding with RCT, reversible 5/3 DWT, quality layers, all five
  progression orders, PLT/TLM, and strict no-sidecar decode. Raw and JP2
  readers accept all six legal TLM `ST=0/1/2` x `SP=0/1` entry widths and
  reconcile every listed tile index/length with the actual SOT sequence.
  The sampled encoder also emits common-grid multi-tile streams, which the
  single-tile planar entry point cannot; Kakadu reconstructs the one-component
  case exactly.
- Lossy JP2 encoding with irreversible 9/7 DWT, ICT or bounded single-tile
  no-MCT component coding, scalar-derived or scalar-expounded quantization,
  and rate allocation. Single-tile no-MCT or transform-appropriate RCT/ICT
  decode can reconstruct a selected lower DWT resolution directly.
- Strict foreign ICT/9-7 decode consumes bounded component-specific QCC steps;
  full and reduced output is pinned against a genuinely divergent Kakadu
  fixture, and the conformance API can expose reduced pre-ICT components.
- Strict native reversible no-MCT decode accepts bounded single-tile COC
  divergence in decomposition count, precinct geometry, code-block dimensions,
  and T1 style. Kakadu fixtures match every component exactly at full
  resolution and reduction 1. A multi-tile Kakadu fixture also applies a
  first-tile-part local `COD/QCD` decomposition/block/band-table override
  exactly at both resolutions. A second four-tile fixture changes only tile 1
  component 1 through local `COC/QCC` levels, block geometry, and band tables,
  also exact at both resolutions and when divided into RPCL resolution parts
  with empty Kakadu padding parts. PLT-less Kakadu variants additionally pass
  deterministic packed-header repacks as multipart PPT+PLT or one-part-per-
  tile PPM, including full/reduced PGX, 1/8-thread, and malformed-marker gates.
  A separate four-tile no-MCT 9/7 Kakadu profile consumes a tile-local scalar-
  expounded QCD plus a component-specific QCC at full/reduced resolution with
  peak error at most one. A bounded single-tile no-MCT profile also mixes
  reversible 5/3 components with one COC-selected 9/7 component and its
  scalar-expounded QCC, pinned at full/reduced resolution. A second fixture
  simultaneously changes that component to NL=2, 8x8 blocks, and 16x16
  precincts while the reversible components retain NL=3, 4x4, and 32x32; all
  full/reduced PGX planes are exact. A four-tile Kakadu stream additionally
  keeps the main profile reversible while tile 1 replaces its `COD/QCD` with
  irreversible 9/7 and scalar-expounded quantization; all six full/reduced
  native planes stay within peak error one. Strict decode also
  applies the Part 1 B.7 effective code-block clamp per resolution/subband;
  a Kakadu component-local 64x8-vs-32x32 fixture is exact at full/reduced
  resolution. Lossless single-/multi-tile and sampled encoders now use the
  same effective geometry while retaining the nominal COD block size; a
  64x64-block/64x64-precinct stream is pixel-exact through z2000, OpenJPEG,
  Grok, and Kakadu. Another directly emitted four-tile Kakadu stream proves
  full override precedence: reversible main `COD/QCD`, irreversible tile 1
  `COD/QCD`, then reversible tile 1 component 1 `COC/QCC`; all six
  full/reduced PGX planes pass and a mismatched QCC fails closed. PLT-less
  multipart PPM without POC now derives per-part packet counts from checked
  `Nppm` and `Psot` boundaries. On common-grid components, general multipart
  POC decodes across arbitrary tile-part divisions: a POC composes one packet
  sequence per tile and tile-parts only cut it into consecutive runs, so the
  cuts need not align with a progression grouping, and POC is accepted in any
  tile-part header. Subsampled components are covered too: 4:2:0 streams split
  into 36 resolution tile-parts under a POC reconstruct their source planes
  exactly.
- Reference-grid-aware single- and multi-tile encode/decode, including odd
  tile origins and global cross-tile rate targets.
- Direct lower-resolution reconstruction for bounded 5/3 and 9/7 profiles,
  including no-MCT/RCT/ICT RGB and native sampled no-MCT planes. Common-grid
  multi-tile RCT/5/3 and ICT/9/7 plus sampled multi-tile no-MCT 5/3 and 9/7
  are assembled directly at the requested reduced resolution.
- ISO-MQ T1 coding with all six Part 1 code-block style bits, plus in-band,
  PPM, and PPT packet headers on their documented profiles. Bounded main-
  header PLM decode cross-checks ordered tile-part packet lengths against
  `Psot`, decoded packet framing, and any coexisting PLT; PLM emission remains
  future work. Streams declaring a Part 1 profile in `Rsiz` (Profile 0/1,
  digital cinema, broadcast, IMF) decode like unrestricted ones; `CAP`/`PRF`,
  Part 2, and reserved `Rsiz` declarations are structurally validated,
  ordered, and kept fail-closed until their extension is implemented end to
  end.
- Marker evidence from independent writers, not only from repacks by this
  project's own tests: `kdu_maketlm` chooses `ST=1`/`SP=0` TLM entry widths
  itself, and `kdu_makeppm` writes multi-tile PPM framing with and without a
  Kakadu-written main-header POC schedule. All decode plane-identically to their
  inline sources. A reproduced `kdu_makeppm` defect is pinned fail-closed: given
  a source carrying PLT it strips those segments without shrinking each
  tile-part's `Psot`, which strict `Psot` reconciliation rejects. Independently
  emitted `PLM` remains outstanding because Kakadu ships no PLM writer.
- Bounded grayscale and palette JP2 profiles, plus bounded 1..4-component
  planar layouts, alpha-aware JP2 `cdef` signalling, and reversible RGBA RCT
  over the RGB triplet only, with strict malformed-input handling and
  OpenJPEG/Grok/Kakadu interoperability tests.
- Explicit JP2 colour metadata with sRGB, grayscale, restricted ICC, sYCC,
  CMYK, default-parameter CIELab, e-sRGB, and e-sYCC recognition. The latter
  four are lossless signalling/native-plane preservation boundaries and are
  never silently treated as RGB. The JP2-to-TIFF path converts unsigned
  8/16-bit sYCC 4:4:4,
  4:2:2, and 4:2:0 to sRGB, including the explicit odd-origin edge phase, and
  `--tile-index`/`--region` return the matching crop by decoding a
  chroma-aligned window first;
  `--convert-to-srgb` separately converts bounded ICC v2/v4 RGB matrix/TRC
  PCSXYZ profiles. General/LUT ICC transforms remain fail-closed.
- Byte-preserving EXIF, XMP, and IPTC-IIM metadata carriers in checked JP2 UUID
  boxes, with bounded baseline JPEG APP1/APP13 ingestion. Managed duplicates
  and malformed TIFF/XML/IIM payloads fail closed.
- Bounded planar encode/decode for mixed unsigned 8/16-bit component
  precision, including JP2 `BPCC`/codestream `SIZ` agreement and
  per-component QCD/QCC on the single-tile RPCL 5/3 path. z2000 output is
  pixel-exact through OpenJPEG, Grok, and Kakadu PGX decode.
- A separate generic native-sample foundation inspects raw Part 1 `SIZ`
  layouts with caller-provided resource limits and preserves 1..38-bit
  signedness, arbitrary component counts, origins, and subsampling in dynamic
  `i64` planes. The bounded native payload path decodes single- and multi-tile
  signed/unsigned reversible and irreversible streams of every Part 1
  precision, 1..38 bits (9/7 above 24 bits in f64), without MCT or with RCT or ICT over the
  first three components, including mixed component precision and independent
  component sampling, with caller-limited counts up to the Part 1 maximum of
  16384 components at full or requested lower DWT resolutions
  without DC-bias ambiguity. Up to 29 bits and 31 magnitude bitplanes the
  coefficients stay in `i32` (with checked `i64` lifting sums); a reversible
  component of more than 29 bits, or with any band deeper than 31 bitplanes,
  decodes through `i64` T1 and 5/3 up to the QCD ceiling of 37 bitplanes. No
  other codec we test decodes above 30 bits (OpenJPEG 2.5.4 stops there,
  Kakadu 8.4.1 stops at 28 and is not lossless there, Grok 20.4.19 at 16). The
  legacy `u16` planar API remains unsigned-only and now accepts component
  precision across 1..16 bits. Checked PGX diagnostics cover one component up to 32-bit
  storage; canonical ZRAW preserves all components, signedness, 1..38-bit
  precision, sampling geometry, and origins without narrowing.
- A native reversible encoder (`zraw-to-j2k`, `encodeNativeLosslessWithOptions`)
  for any Part 1 component layout: up to 16384 components, each signed or
  unsigned with its own precision from 1 to 38 bits and its own subsampling,
  image origins, and CRG registration; tile grids encoded in parallel, RCT,
  every progression order, POC, R/L/C/P tile-parts, PPM/PPT, per-component
  COC coding, Maxshift ROI whose region decodes losslessly from the first
  layer, and rate-targeted layers by global PCRD. At 8 and 16 bits it writes
  the existing RGB, planar, gray, and sampled encoders' bytes.
- Bounded component-subsampling decode with per-component SIZ `XRsiz/YRsiz`,
  reference-grid RPCL merging across unequal component precinct grids,
  component-local T1/DWT geometry, and variable-size planar output. Embedded
  Kakadu 4:2:0 fixtures reconstruct one- and multi-precinct single-tile planes
  plus multi-tile planes at zero, matching, or distinct image/tile-partition
  origins exactly, with or without PLT. Checked POC schedules may use LRCP, RLCP, RPCL, PCRL,
  or CPRL from the main or first tile-part header. A reference-grid
  nearest-neighbour API expands native
  planes without colour conversion, and the extension-inferred JP2-to-TIFF
  path uses it for bounded
  three-component sRGB output. Inline, PPT, and PPM headers plus SOP/EPH are
  covered. The sampled reversible API emits single- and multi-tile RPCL with
  inline PLT/PLT-less, PPT, or PPM packet headers; all layouts carry one or
  more quality layers. `DecodeOptions.quality_layer_limit` reconstructs a
  validated leading layer prefix without materializing later packet bodies;
  zero retains all layers and a limit above COD/Layers fails closed.
  `DecodeOptions.tile_index` selects one row-major SIZ tile, allocates only its
  clipped output region, and skips T1/DWT work for the remaining validated
  tiles. `DecodeOptions.reference_region` selects an absolute
  `x0,y0,width,height` rectangle on bounded single- and multi-tile RGB, planar,
  and native paths; only intersecting tiles are reconstructed, code blocks that
  cannot influence the window skip both T1 and payload materialization inside
  them, and only the requested crop is returned. Requested
  resolution reduction is performed directly
  per native component for single- and multi-tile sampled 5/3 streams and the
  bounded multi-tile sampled no-MCT 9/7 decode profile. The 9/7 gate covers a
  foreign Kakadu inline PLT/PLT-less payload plus deterministic PPT/PPM
  structural repacks at full and reduced resolution.
- Push-based decode output, so a bounded decode no longer has to allocate the
  whole raster. `decodeLosslessPlanarToSink`, `decodeLosslessTemporaryToSink`,
  and `decodeLosslessNativeToSink` report the output geometry once and then
  hand over one window per non-empty selected tile, in codestream tile order and
  in absolute reduced coordinates; each legacy whole-raster API is now one sink
  over that same loop, so the two shapes cannot diverge in what they accept or
  produce. `decodeLosslessPlanarUpsampledToSink` is banded rather than tiled
  because it has to be: nearest-neighbour replication reads a component sample
  that can sit outside a tile's own window, so it emits one full-width band per
  SIZ tile row. `decodeLosslessPlanarBandsToSink` offers the same banded shape
  on the native grids for consumers that place rows rather than tiles; nothing
  is replicated there, so no tile is decoded twice.
  `tiff.RgbBandWriter` and `tiff.GrayBandWriter` stream the bounded
  TIFF layouts, and `decode-temp-jp2` uses them for every bounded conversion —
  subsampled three-component, one-component, gray+alpha, RGBA, and
  palette-expanded — so neither the raster nor the output file is held whole.
  Streamed output is byte-identical to the buffered path.
- Multi-tile reversible no-MCT RPCL decodes through the planar surface with or
  without component subsampling, and planar reconstruction consumes
  component-local COC decomposition counts. Two committed four-tile Kakadu
  tile-`COD/QCD` and tile-component-`COC/QCC` fixtures are sample-exact against
  their PGX-pinned native decode at full resolution and reduction 1.
- Bounded JPEG 2000 Part 1 `RGN` Maxshift ROI decode. Component-local
  main-header shifts are inherited or replaced by first-tile-part RGN markers,
  included in T1 bitplane accounting, and undone before dequantization/IDWT.
  Official T.803 `p0_06` supplies independent reduced-raster evidence for a
  four-component, subsampled, unsigned 12-bit mixed 9/7/5/3 stream.
- Bounded Part 1 `CRG` component registration. Strict decode accepts exactly
  one main-header X/Y pair per SIZ component, exposes the 1/65536-step values
  in native layouts, and preserves them through ZRAW. As required by Part 1,
  CRG remains rendering metadata and does not move the decoded sample grid.
  T.803 `p0_03` is exact for its published full-resolution crop and complete
  reduction-1 output; malformed, duplicate, and misplaced marker forms fail
  closed.
- Custom educational grayscale `.z2000` path for early wavelet experiments.
- SIMD-aware kernels using Zig vectors for portable AVX2/AVX-512/NEON-style
  execution where supported by the target CPU.

Not yet complete: arbitrary JP2/JPX profiles, component layouts beyond the
bounded 1..4 envelope (including mixed-precision sampled multi-tile/MCT),
POC emission for general tile-part divisions, PLM emission, broad color management, CFA/general RAW
and HDR/general OpenEXR input, broader BMP/PNG/JPEG/DNG/EXR profiles, and metadata handling
beyond the staged ICC and JPEG UUID-carrier paths. See the [ISO coverage scorecard](docs/iso_coverage.md) for the exact
supported envelope.

## Build From Source

Requirements:

- Zig 0.17.x (the build script and sources use 0.17 APIs; migration notes
  and standard-library defects are in the
  [toolchain notes](docs/toolchain_notes.md))
- Git

```sh
git clone https://github.com/bezverec/z2000.git
cd z2000
zig build
zig build test
zig build part1-corpus
```

The official T.803 profile-0 files are optional and stay outside the
repository. On PowerShell, pin the maintained WG1 checkout and require every
local corpus entry with:

```powershell
.\tools\setup_part1_corpus.ps1
$env:Z2000_PART4_ROOT = (Resolve-Path .zig-cache\part4\htj2k-codestreams).Path
zig build part1-corpus -- --require-optional
```

Build an optimized native binary:

```sh
zig build -Doptimize=ReleaseFast -Dtarget=native
```

The executable is written to `zig-out/bin` under two equivalent names:

```sh
zig-out/bin/z2000
zig-out/bin/z2k
```

Inspect the application version and exact source provenance:

```sh
zig build run -- --version
# z2000 0.2.0-dev.BUILD+gCOMMIT
```

The active development line is `0.2.x`. Development builds use the SemVer
form `0.2.0-dev.BUILD+gCOMMIT`; release builds use
`0.2.0+build.BUILD.gCOMMIT`, and release candidates use
`0.2.0-rc.N+build.BUILD.gCOMMIT`. `BUILD` is the reachable Git commit count
and `COMMIT` is the eight-character revision. See
[Versioning](docs/versioning.md) for release and source-archive rules.

## Command Examples

The examples call the built binary directly; add `zig-out/bin` to `PATH` or
prefix the commands with `./zig-out/bin/`. The build installs the binary
twice: as `z2000` and as the short alias `z2k` — every command works
identically under both names. Conversions need no subcommand — the
direction is inferred from the file extensions (`.tif`/`.tiff`, `.bmp`,
`.png`, `.jpg`/`.jpeg`, `.dng`, `.exr`, `.jp2`, `.j2k`/`.j2c`, `.pgx`, and `.zraw`,
case-insensitive); the explicit `tiff-to-jp2` and `decode-temp-jp2`
subcommands keep working, as do `bmp-to-jp2`, `png-to-jp2`, and
`jpeg-to-jp2`, `dng-to-jp2`, `exr-to-jp2`, `j2k-to-pgx`, and `j2k-to-zraw`. All commands
default to using every logical CPU thread; pass `--threads N` to limit the
worker count.

Convert TIFF to lossless JP2 (the defaults already produce the archival
RCT + reversible 5/3 profile):

```sh
z2k input.tif output.jp2
```

Convert a bounded 24/32-bit BMP to lossless JP2:

```sh
z2k input.bmp output.jp2
```

Convert a bounded PNG to lossless JP2:

```sh
z2k input.png output.jp2
```

Decode a bounded baseline JPEG and store its reconstructed raster losslessly
in JP2:

```sh
z2k input.jpg output.jp2
```

Convert a bounded three-channel LinearRaw DNG while retaining its linear
camera-to-PCS interpretation in a restricted ICC profile:

```sh
z2k input.dng output.jp2
```

Convert a bounded normalized-linear OpenEXR to JP2:

```sh
z2k input.exr output.jp2
```

Convert every matching TIFF in one directory, keeping each basename:

```sh
z2k *.tif .jp2
z2k *.bmp .jp2
z2k *.png .jp2
z2k *.jpg .jp2
z2k *.dng .jp2
z2k *.exr .jp2
z2k incoming/*.tiff .jp2 --threads 8
```

Batch patterns support `*` and `?`, are non-recursive and case-insensitive,
and must have a concrete parent directory. The target is a bare extension.
Quotes are not part of the syntax: PowerShell passes the pattern to z2000 for
internal expansion, while shells such as Bash may expand it to an explicit
input list that z2000 accepts as the same batch. All normal conversion options
apply to every match. Output-name collisions, including the per-page names of
multi-page TIFFs, are rejected before conversion; names are compared ignoring
case, as Windows and macOS file systems do, so `Scan.tif` and `scan.tiff`
collide on `scan.jp2`. Existing target files retain the single-file overwrite
behavior.

Convert TIFF to a rate-layered JP2 (the `--rates` list sets the layer count;
the final layer always carries the complete stream, so a trailing `1` makes
the lossless-final intent explicit):

```sh
z2k input.tif output.jp2 --rates 16,8,1 --timings
```

Decode a JP2 back to TIFF and inspect it:

```sh
z2k output.jp2 reconstructed.tif
z2k jp2-info output.jp2
z2k jp2-stats output.jp2
```

Decode one native component from a raw codestream to checked PGX. Component 0
  and big-endian `ML` output are the defaults; `--layers` selects a leading
  quality-layer prefix and `--reduce` selects a lower DWT resolution directly:

```sh
z2k input.j2k component0.pgx
z2k input.j2c component2-r1.pgx --component 2 --layers 2 --reduce 1 --pgx-order LM
z2k *.j2k .pgx --component 0
```

Decode every native component without losing mixed precision, signedness,
subsampling, or component origins. ZRAW is a canonical z2000 diagnostic
container rather than a display image format:

```sh
z2k input.j2k all-components.zraw
z2k input.j2c reduced.zraw --reduce 1
z2k *.j2k .zraw --threads 4
```

Inspect TIFF or DNG metadata:

```sh
z2000 tiff-info input.tif
z2000 dng-info input.dng
```

Run the older educational grayscale codec:

```sh
z2000 encode input.pgm output.z2000 --wavelet 5-3 --levels 3 --quant 1
z2000 decode output.z2000 reconstructed.pgm
```

## CLI Reference

Main conversion command (the subcommand is optional when the extensions
identify the direction):

```sh
z2000 input.tif output.jp2 [options]
z2000 tiff-to-jp2 input.tif output.jp2 [options]
z2000 input.bmp output.jp2 [options]
z2000 bmp-to-jp2 input.bmp output.jp2 [options]
z2000 input.png output.jp2 [options]
z2000 png-to-jp2 input.png output.jp2 [options]
z2000 input.jpg output.jp2 [options]
z2000 jpeg-to-jp2 input.jpg output.jp2 [options]
z2000 input.dng output.jp2 [options]
z2000 dng-to-jp2 input.dng output.jp2 [options]
z2000 input.exr output.jp2 [options]
z2000 exr-to-jp2 input.exr output.jp2 [options]
z2000 input.j2k output.pgx [--component N] [--tile-index N|--region X,Y,W,H] [--layers N] [--reduce N] [--threads N] [--t1-backend BACKEND] [--pgx-order ML|LM]
z2000 j2k-to-pgx input.j2c output.pgx [options]
z2000 input.j2k output.zraw [--tile-index N|--region X,Y,W,H] [--layers N] [--reduce N] [--threads N] [--t1-backend BACKEND]
z2000 j2k-to-zraw input.j2c output.zraw [options]
z2000 zraw-to-j2k input.zraw output.j2k [--tile W,H] [--mct none|rct] [--component C:levels=N/block=WxH/precincts=[w,h]../STYLE] [--roi [C:]X,Y,W,H] [--rates R1,R2,...] [--progression ORDER] [--tile-parts R|L|C|P|none] [--poc RECORDS] [--levels N] [--layers N] [--block N] [framing and code-block style flags]
```

The DNG adapter accepts exactly one uncompressed, chunky, unsigned 8/16-bit
three-channel `LinearRaw` IFD at orientation 1 and DNG version 1.2 through
1.7.1. It applies optional
`LinearizationTable`, scalar/per-channel black and white levels, and the
bounded one-illuminant `ForwardMatrix1`/`AsShotNeutral` path. The normalized
samples remain linear and carry a matrix/identity-TRC ICC profile; they are not
silently relabelled as sRGB. CFA mosaics, tiles, compression, crop/opcode
processing, multiple calibrations, and EXIF/XMP/IPTC payloads fail closed.

This product includes DNG technology under license by Adobe.

The OpenEXR adapter accepts a single-part, uncompressed scanline image with
exactly full-resolution HALF `R`, `G`, and `B` channels, matching data/display
windows, square pixels, explicit chromaticities, and no unmapped attributes.
Only finite linear samples in `[0,1]` are accepted; they are scaled to the
unsigned 16-bit carrier and retain their primaries through a generated linear
ICC profile. Negative/HDR values, alpha/arbitrary channels, compression,
tiles, multipart/deep files, and metadata fail closed until their OpenEXR
source semantics have an explicit mapping into the existing JP2 carriers.

For normal lossless conversion, the defaults are usually sufficient. The most
useful options are grouped below. Unsupported combinations fail closed rather
than silently changing the codestream profile.

### Profile And Quality

- **--mct MODE**: Color transform: **rct** for reversible RGB, **ict** for
  irreversible RGB, or **none** for component-independent coding. Colour
  input defaults to **rct** with 5-3 and **ict** with 9-7 (RGBA over RGB
  only); gray+alpha always uses **none**.
- **--transform MODE**: Wavelet transform: reversible **5-3** or irreversible
  **9-7**.
- **--qstyle STYLE**: Quantization: **none**, **scalar-derived**, or
  **scalar-expounded**. Use none with 5-3 and a scalar style with 9-7, which
  defaults to **scalar-expounded**.
- **--qstep STEP**: With 9-7, the base quantization step relative to the
  sample range, as Kakadu's `Qstep`: each band's step is STEP divided by its
  synthesis norm. The default is 1/2^depth (1/256 at 8 bits); larger steps
  give smaller, lossier files.
- **--guard-bits N**: Number of QCD guard bits.
- **--layers N**: On encode, number of untargeted quality layers. On decode,
  reconstruct only the leading N layers; zero means all signalled layers.
- **--rates LIST**: Comma-separated compression-ratio targets, for example
  **16,8,1**, relative to the complete (lossless or fully quantized) coded
  size. The list sets the layer count; Part 1 keeps the final layer
  complete whatever its rate, `--ht` meets the final rate too.

### Resolution, Tiles, And Packet Order

- **--levels N**: Number of wavelet decomposition levels.
- **--resolutions N**: Alternative spelling where resolutions equal levels
  plus one.
- **--block N**: Nominal square code-block size. When a precinct induces a
  smaller Part 1 B.7 band span, the effective block partition is clamped while
  `COD` retains this nominal value.
- **--precincts LIST**: Per-resolution precinct sizes, for example
  **"[256,256],[128,128]"**.
- **--tile W,H**: Tile dimensions. A tile smaller than the image enables the
  bounded multi-tile path.
- **--tile-index N**: On decode, return one row-major SIZ tile.
- **--region X,Y,W,H**: On bounded single- and multi-tile decode, return the
  contained absolute SIZ reference-grid rectangle. It is mutually exclusive with
  `--tile-index`; tiles outside the rectangle are validated but not
  reconstructed, and code blocks that cannot influence the rectangle are
  validated but neither entropy-decoded nor materialized.
- **--progression ORDER**: Packet order: **RPCL**, **LRCP**, **RLCP**,
  **PCRL**, or **CPRL**.
- **--tile-parts MODE**: Tile-part division: **none**, **R**, **L**, **C**,
  or **P**. The mode must match a compatible packet order.
- **--poc RECORDS**: Advanced progression changes using ISO fields in the
  form **RSpoc,CSpoc,LYEpoc,REpoc,CEpoc,ORDER**. Separate records with a
  semicolon.
- **--poc-location PLACE**: Write POC in the **main** header or first **tile**
  header. The current RGB CLI path does not combine POC with PPM or PPT; the
  sampled library API has a bounded one-part-per-tile packed-header profile.

### Markers And T1 Resilience

Boolean marker and style options also accept a **--no-...** form.

- **--sop**, **--eph**, **--tlm**: Emit SOP, EPH, or TLM markers.
- **--ppm**, **--ppt**: Move packet headers into PPM or PPT markers. These
  options are mutually exclusive and profile-bounded.
- **--t1-backend BACKEND**: Use the normal **iso-mq** backend or the internal
  **legacy-mq** compatibility backend.
- **--ht**: Code every block with the HTJ2K (Part 15) block coder, one
  cleanup pass each; the output is a JPH file (brand `jph `) and needs a
  decoder that reads HTJ2K. With the reversible 5/3 transform the image is
  lossless; with `--transform 9-7` every quantized band is coded whole, so
  the quantization (`--qstep`) alone sets the quality, and the image decodes
  as the Part 1 stream of the same options does. With `--rates` each block
  keeps one HT set (a cleanup pass at a coarser bit-plane, and its SigProp
  and MagRef passes) chosen to meet the target, the last rate included:
  unlike Part 1, whose final layer is always complete, an HT stream ends at
  the final rate (`1` for lossless).
- **--bypass**: Enable selective arithmetic-coding bypass.
- **--reset-context**: Reset MQ contexts at coding-pass boundaries.
- **--terminate-all**: Terminate every coding pass. With `--layers` or
  `--rates` a layer may then end a code-block after any pass.
- **--vertical-causal**: Enable vertical-causal context formation.
- **--predictable-termination**: Enable ER-TERM predictable termination.
- **--segmentation-symbols**: Append cleanup-pass segmentation symbols.

### Multi-Page TIFF

- A TIFF with several pages is written as one JP2 per page, named after the
  output with `-p001`, `-p002`, ... before the extension (four or more
  digits past 999 pages). A one-page TIFF is written to the output as given.
  Batch conversion splits multi-page inputs the same way, and first counts
  every input's pages: if two outputs would share a name (`scan.tif` with
  two pages beside `scan-p001.tif`, compared ignoring case), it stops
  before writing anything and names both inputs.
- **--page N**: Write only page N (counting from 1) to the output. TIFF input
  only.
- `tiff-info` reports the page count of a multi-page file.

### Runtime And Diagnostics

- **--threads N**: Worker count. The default already uses all logical CPU
  threads; pass an explicit N to limit the workers (0 also means all).
- **--timings**: Print encode/decode phase timings and T1 work profiles.
- **--debug-temp-sidecar**: Emit the private BP8 COM sidecar for diagnostics.
  Normal files omit it.

Other commands:

- **tiff-info INPUT**: Inspect supported TIFF metadata.
- **dng-info INPUT**: Inspect TIFF-style DNG metadata.
- **jp2-info INPUT**: Show the JP2 container and codestream summary.
- **jp2-stats INPUT**: Audit packet headers, block catalogs, and payload sizes.
- **decode-temp-jp2 INPUT OUTPUT**: Strict-decode JP2 into TIFF. The command
  keeps its historical name for compatibility and accepts --tile-index or
  --region,
  --layers, --reduce, --threads, --t1-backend, --convert-to-srgb, and --timings. ICC conversion is opt-in;
  without the flag, profile bytes and samples are preserved unchanged.
  `--reduce N` decodes N resolution levels fewer, so each side is the full
  one divided by 2^N and rounded up; a region or tile is still given in
  full-size coordinates. More reductions than the codestream has levels,
  or one that leaves the image without samples, is refused. A reduced
  sYCC image is converted with its chroma placed on the reduced grid.
  Grayscale, gray+alpha, RGBA, palette, and subsampled RGB conversions are
  written band by band through a streaming TIFF writer, so peak memory is one
  tile-row band rather than the whole raster plus the whole file. The rows
  go to a temporary file next to the output (`OUTPUT.<8 hex digits>.tmp`)
  that takes the output's name when the image is complete, so a failed
  decode leaves an earlier OUTPUT as it was, or no file. Every other
  command writes its output the same way. A
  full-resolution 8-bit RGB decode instead writes its samples straight into
  the TIFF file buffer (header and ICC room around them) and writes that
  buffer once; the bytes are identical either way.
- **j2k-to-pgx INPUT OUTPUT**: Decode one selected component from a raw `.j2k`
  or `.j2c` codestream through the native reversible path. `--component`
  defaults to 0, `--tile-index`/`--region` default to the complete image, and `--layers`
  and `--reduce` to 0 (all layers/full resolution),
  and `--pgx-order` to big-endian `ML`.
  Extension shorthand and non-recursive unquoted batch syntax are supported.
- **j2k-to-zraw INPUT OUTPUT**: Decode all components from a raw `.j2k` or
  `.j2c` codestream into canonical big-endian ZRAW. Precision, signedness,
  component-local dimensions, sampling steps, and origins are retained.
  `--tile-index`, `--region`, `--layers`, `--reduce`, `--threads`, and `--t1-backend` work in explicit, shorthand,
  and non-recursive batch forms.
- **zraw-to-j2k INPUT OUTPUT**: Reversible encode of a canonical ZRAW in any
  Part 1 component layout: up to 16384 components, each with its own
  precision (1 to 38 bits), signedness, and SIZ subsampling, on a reference
  grid with any origin, with CRG registration carried over. It writes a raw
  codestream on one tile or a tile grid (`--tile W,H`, encoded on `--threads`
  workers), without MCT or with RCT over the first three components
  (`--mct rct`, which needs them on one grid with one precision), in every
  progression order with POC, TLM, PPM/PPT, SOP/EPH, layers, and the
  code-block style flags of `tiff-to-jp2`. `--component C:...` (repeatable)
  gives component C its own decomposition levels, code-block size,
  precincts, and code-block style, written as a COC marker with a QCC for
  its band count, e.g. `--component 2:levels=3/block=32x16/bypass`.
  `--roi [C:]X,Y,W,H` (repeatable) marks a Maxshift region of interest on
  the reference grid for component C or every component: its coefficients
  are scaled above the background and signalled by RGN, and with several
  layers the first layer carries exactly the region, which then decodes
  losslessly from that layer alone. `--rates R1,R2,...` forms one layer per
  compression ratio (layer k holds about 1/Rk of the lossless size, the last
  layer is lossless) by global PCRD over every block of every tile and
  component; with a ROI, PCRD orders the layers instead and the upshifted
  region still comes first. Tile-parts follow `--tile-parts R|L|C`
  for any layout, and `P` too for one to four full-resolution components of
  one precision at the origin. It
  is the only encoder for signed, more than 16-bit, or more than four
  components and works through i64 coefficients; at 8 and 16 bits its output
  is byte for byte that of the RGB, planar, gray, and sampled encoders. A
  tile that would hold no sample of a subsampled component is refused. Up to 34 bits (33 with RCT,
  whose colour differences carry one more bit) every band keeps the main
  encoder's two guard bits; above that the guard shrinks toward the 37
  magnitude bitplanes QCD can signal, and an image whose coefficients outgrow
  them (a flat region at the extreme of a small tile, opposite extremes side
  by side) is refused rather than truncated.

The full profile matrix and internal API surface are documented in
[API notes](docs/api.md).

## Supported Input Boundary

The BMP adapter accepts only the 14-byte Windows file header followed by the
40-byte `BITMAPINFOHEADER`, `BI_RGB`, one plane, and 24- or 32-bit pixels.
Widths must be positive; positive and negative heights select bottom-up and
top-down storage. Rows are DWORD-aligned, BGR is converted to RGB, and the
reserved fourth byte in 32-bit `BI_RGB` is ignored. Header lengths, offsets,
dimensions, raster sizes, and arithmetic are checked before allocation.

The PNG adapter accepts all standard color types and legal bit depths in the
non-interlaced profile. It validates the signature, every chunk CRC, critical
chunk ordering, palette/transparency bounds, exact decompressed size, zlib
checksum, and scanline filters before expanding samples. Packed grayscale is
scaled exactly to 8 bits; palette and `tRNS` are expanded without compositing;
16-bit samples remain 16-bit. Adam7, APNG, ICC/cICP, and non-sRGB chromaticity/
gamma chunks fail closed. Other ancillary metadata is not yet preserved.

The JPEG adapter accepts one 8-bit SOF0 frame and one complete interleaved
baseline scan using Huffman entropy coding and 8-bit quantization tables.
One-component grayscale and three-component JFIF YCbCr with 1x1, 2x1, or 2x2
luma sampling are decoded through dequantization, reference IDCT, and centered
chroma interpolation. DRI/RST intervals are supported. Because JPEG input is
already lossy, the JP2 contains the chosen decoded 8-bit raster losslessly; it
does not preserve JPEG DCT coefficients. Standard Exif APP1 is normalized to a
standalone TIFF payload, standard XMP APP1 to its UTF-8 XML packet, and one
Photoshop APP13 IPTC resource to its exact IIM bytes; all three are stored in
checked JP2 UUID boxes. Progressive/multi-scan, arithmetic,
lossless/hierarchical, CMYK/YCCK, non-8-bit, extended XMP, ICC APP2, arbitrary
Photoshop resources, and unsupported sampling fail closed. Metadata is not yet
restored by the JP2-to-TIFF command.

The production `tiff-to-jp2` path is deliberately narrow:

- every page of a multi-page TIFF, one JP2 each (`out-p001.jp2`, ...), or
  the single page `--page N` selects; reduced-resolution IFDs (thumbnails,
  pyramid levels marked by NewSubfileType) are not pages;
- RGB, BlackIsZero grayscale, or WhiteIsZero grayscale photometric
  interpretation, optionally with one final associated or unassociated alpha
  sample;
- chunky (interleaved) or separate-plane (PlanarConfiguration 2) samples;
- 1 to 16 unsigned bits per channel, the same for every channel, with
  FillOrder 1;
- strip or tile storage, uncompressed or LZW, Deflate (8 or 32946), or PackBits,
  with Predictor 1, or 2 on 8- and 16-bit samples; or baseline JPEG
  (compression 7) for 8-bit gray, RGB, or YCbCr with 1x1, 2x1, or 2x2
  subsampling, which is decoded (lossy source) and then encoded as given;
- optional ICC tag 34675 copied into JP2 restricted ICC `colr`.

The one-component CLI path is currently single-tile RPCL with reversible 5/3,
ISO MQ, in-band packet headers, PLT, optional TLM/SOP/EPH, and either one tile
part or `R` resolution tile-parts. OpenJPEG 2.5.4 and Grok 20.3.6 decode the
8-bit and 16-bit output pixel-exactly; z2000 strict-decodes both references'
grayscale output pixel-exactly too. The same planar engine also serves
bounded 2- and 4-component planar layouts through the library API
(`encodeLosslessPlanarWithOptions`/`decodeLosslessPlanar`, OpenJPEG/Grok
pixel-exact). The CLI now maps TIFF `ExtraSamples` values 1/2 to strict
gray+alpha or RGBA JP2 `cdef` semantics and back without changing
associated/unassociated samples. Gray+alpha uses no MCT; RGBA defaults to RCT
over RGB while alpha remains an independently level-shifted component.
Explicit `--mct none` remains available for RGBA. Mixed unsigned 8/16-bit
foreign codestreams can be reconstructed through the strict planar library
API when they are single-tile RPCL, reversible 5/3, and no-MCT; the same
bounded library path can encode them and emit JP2 `BPCC`. The TIFF CLI remains
uniform-depth and mixed multi-tile/MCT profiles stay fail-closed. The planar
decoder also accepts the bounded RPCL/no-MCT/5-3 subsampling
profile with inline packet headers, with or without PLT, including unequal
component precinct grids; component dimensions are available through
`SamplePlanes.componentDimensions`. Matching or distinct image and
tile-partition origins are supported for single- and multi-tile streams, which
assemble native component planes tile by tile.
Separate decode-only RPCL/no-MCT profiles cover scalar-quantized 9/7 native
planes, component-local COC/QCC selection between 5/3 and 9/7, and a
multi-tile stream whose first tile-part COD/QCD switches one tile from the
reversible main profile to irreversible 9/7. Matching quantization is required
for every effective component/tile transform; the public encoder does not yet
expose these general override controls.
`decodeLosslessPlanarUpsampled` provides explicit
origin-anchored nearest-neighbour expansion to full reference-grid planes;
the JP2-to-TIFF CLI interleaves those planes only after the JP2 wrapper has
established bounded sRGB semantics. Sampled PPT/PPM and SOP/EPH decode are
covered; the sampled writer emits single- and multi-tile RPCL with inline PLT,
inline PLT-less, PPT, or PPM packet headers, untargeted layers, and SOP/EPH
  framing. Reordered sampled POC is supported with inline, PPT, or PPM headers
  for the bounded one-part-per-tile profile. The sampled
library encoder accepts absolute SIZ origins through
`LosslessOptions.image_origin_x/y` and `tile_origin_x/y`; the TIFF CLI
continues to emit zero-origin images.

Unsupported compression, palette color, CMYK,
floating-point samples, unspecified or multiple auxiliary channels, mixed bit
depth, signed sample formats, and a broken IFD chain (a loop, or a next-IFD
pointer outside the file) fail closed.

## Documentation

Detailed notes live in `docs/`:

- [Documentation index](docs/README.md)
- [Architecture](docs/architecture.md)
- [API notes](docs/api.md)
- [ISO coverage scorecard](docs/iso_coverage.md)
- [Part 1 corpus gate](docs/part1_corpus.md)
- [Reference tool behaviour](docs/reference_tools.md)
- [Toolchain notes](docs/toolchain_notes.md)
- [Roadmap](docs/roadmap.md)
- [Next steps](docs/next_steps.md)
- [Optimization plan](docs/optimization_plan.md)
- [Comparative benchmarks](docs/benchmarks.md)
- [Versioning](docs/versioning.md)
- [Changelog](docs/changelog.md)
- [Completed plan archive](docs/archive/README.md)

Run the maintained four-codec benchmark on Windows with an optional lossy
ICT/9/7 rate-target profile:

```powershell
.\tools\bench_compare.ps1 -InputPath .\zig-out\bench-rgb-2048.tif `
  -Runs 8 -Warmup 2 -Threads all -IncludeLossy
```

The POSIX harness accepts the same extension through `INCLUDE_LOSSY=1`.
Locally licensed Kakadu demo applications can be supplied on Linux or macOS
without copying them into the repository:

```sh
KDU_HOME=/path/to/kakadu-8.4.1 INCLUDE_LOSSY=1 \
  sh tools/bench_compare.sh bench-rgb-2048.tif
```

For the standard macOS package, use `KDU_HOME=/Library/Kakadu/8.4.1`.

Run the bounded BMP adapter gate (z2000 roundtrip, OpenJPEG/Grok decode, and
batch dispatch) with paths to locally installed reference tools when needed:

```powershell
.\tools\interop_bmp.ps1 -Magick magick `
  -OpenJpeg C:\tools\openjpeg\bin\opj_decompress.exe `
  -Grok C:\tools\grok\bin\grk_decompress.exe
```

Run the corresponding PNG matrix, including packed/palette/alpha and 8/16-bit
fixtures:

```powershell
.\tools\interop_png.ps1 -Magick magick `
  -OpenJpeg C:\tools\openjpeg\bin\opj_decompress.exe `
  -Grok C:\tools\grok\bin\grk_decompress.exe
```

Run the baseline JPEG matrix, including grayscale, 4:4:4/4:2:2/4:2:0,
restart markers, and lossless JP2 decode through OpenJPEG/Grok:

```powershell
.\tools\interop_jpeg.ps1 -Magick magick `
  -OpenJpeg C:\tools\openjpeg\bin\opj_decompress.exe `
  -Grok C:\tools\grok\bin\grk_decompress.exe
```

## Project Direction

Near term: keep both engineering scorecards at 100/100 while maintaining the
completed sampled-component profiles, hardening release gates and
interoperability, and improving performance inside the documented profile
envelope. The score is for that bounded envelope, not a claim that every Part 1
or JPX profile is implemented.

Full codec target: complete the G0-G7 plan across generic integer components,
remaining Part 1 markers and ROI, a general encoder, broader JP2 mappings, and
the final conformance/hardening gate. Tile/region-selective decode and the
output end of memory-bounded decode are landed for the bounded profiles;
incremental codestream input and row-oriented synthesis inside one large tile
are the remaining scaling boundaries. The
phase-by-phase estimate and its uncertainty are maintained in the roadmap;
the bounded 100/100 scorecards are not used as a proxy for this progress.

Later conversion-tool target: broaden the bounded DNG/OpenEXR front ends,
add display conversion for the preserved extended YCC,
CIELab, and CMYK spaces; extend EXIF/IPTC/XMP ingestion beyond the bounded JPEG
profile and restore mapped metadata on JP2 output conversion; and evaluate
component depths above 16 bits where the source format and JPEG2000 profile
support them cleanly.
