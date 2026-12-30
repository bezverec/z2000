# API Notes

z2000 is not yet a stable library. This document describes the current internal
APIs and CLI surface so future changes have a map.

## CLI

Build:

```sh
zig build
zig build test
```

The binary installs as both `z2000` and the `z2k` alias; conversions accept
the extension-inferred shorthand (`z2k input.tif output.jp2`,
`z2k input.bmp output.jp2`, `z2k input.png output.jp2`,
`z2k input.jpg output.jp2`, `z2k input.dng output.jp2`,
`z2k input.exr output.jp2`, `z2k input.j2k output.pgx`, or
`z2k input.j2k output.zraw`). The custom
grayscale codec:

```sh
z2000 encode input.pgm output.z2000 --wavelet 5-3 --levels 3 --quant 1
z2000 decode output.z2000 reconstructed.pgm
```

TIFF and JP2 conversion:

```sh
zig build run -- --version
zig build run -- tiff-info input.tif
zig build run -- dng-info input.dng
zig build run -- tiff-to-jp2 input.tif output.jp2 [options]
zig build run -- bmp-to-jp2 input.bmp output.jp2 [options]
zig build run -- png-to-jp2 input.png output.jp2 [options]
zig build run -- jpeg-to-jp2 input.jpg output.jp2 [options]
zig build run -- dng-to-jp2 input.dng output.jp2 [options]
zig build run -- exr-to-jp2 input.exr output.jp2 [options]
zig build run -- jp2-info output.jp2
zig build run -- jp2-stats output.jp2
zig build run -- decode-temp-jp2 output.jp2 reconstructed.tif [--tile-index N|--region X,Y,W,H] [--layers N] [--reduce N] [--threads N] [--convert-to-srgb]
zig build run -- *.tif .jp2 [tiff-to-jp2 options]
zig build run -- *.bmp .jp2 [tiff-to-jp2 options]
zig build run -- *.png .jp2 [tiff-to-jp2 options]
zig build run -- *.jpg .jp2 [tiff-to-jp2 options]
zig build run -- *.dng .jp2 [tiff-to-jp2 options]
zig build run -- *.exr .jp2 [tiff-to-jp2 options]
zig build run -- *.jp2 .tif [decode-temp-jp2 options]
zig build run -- j2k-to-pgx input.j2k component.pgx [--component N] [--tile-index N|--region X,Y,W,H] [--layers N] [--reduce N] [--threads N] [--t1-backend iso-mq|legacy-mq] [--pgx-order ML|LM]
zig build run -- *.j2c .pgx [j2k-to-pgx options]
zig build run -- j2k-to-zraw input.j2k components.zraw [--tile-index N|--region X,Y,W,H] [--layers N] [--reduce N] [--threads N] [--t1-backend iso-mq|legacy-mq]
zig build run -- *.j2c .zraw [j2k-to-zraw options]
zig build run -- zraw-to-j2k components.zraw output.j2k [--tile W,H] [--mct none|rct] [--component C:levels=N/block=WxH/precincts=[w,h]../bypass/reset-context/terminate-all/vertical-causal/predictable-termination/segmentation-symbols/style=none] [--roi [C:]X,Y,W,H] [--rates R1,R2,...] [--progression ORDER] [--tile-parts R|L|C|P|none] [--poc RECORDS] [--poc-location main|tile] [--levels N] [--layers N] [--block N] [--sop|--no-sop] [--eph|--no-eph] [--tlm|--no-tlm] [--ppm] [--ppt] [--threads N] [--ht] [--bypass] [--reset-context] [--terminate-all] [--vertical-causal] [--predictable-termination] [--segmentation-symbols]
```

`--version` (or `-V`) prints the generated SemVer application version including
its Git-derived build number and revision. It does not describe the internal
legacy `.z2000` payload version or JPEG2000 marker/profile syntax.

`tiff.pageOffsets(allocator, bytes)` walks the whole IFD chain (failing
closed on a loop or an out-of-file pointer) and returns the offsets of the
full-resolution pages; `tiff.parsePage(allocator, bytes, offset)` reads one
(`tiff.parsePageThreaded` converts a large uncompressed raster's samples
on up to `threads` pool threads), and `tiff.readBytes` loads a file under the reader's size limit. `parse`
still reads the first IFD. The TIFF module exposes `read`/`parse` for tagged RGB, grayscale, or alpha
dispatch over uncompressed, LZW, Deflate (8/32946), PackBits, and baseline JPEG
(compression 7, through `jpeg.decodeTiffChunk`) strips or tiles, chunky or in
separate component planes
(`tiff_compression.zig`; Predictor 2 on 8- and 16-bit samples), plus strict `readRgb`/`parseRgb`, `readGray`/`parseGray`, and
`readAlpha`/`parseAlpha` adapters. `AlphaImage` carries chunky gray+alpha or
RGBA samples plus `color.AlphaMode`; `writeAlpha` emits exactly one final TIFF
`ExtraSamples` value 1/2. The public `tiff-to-jp2` dispatches all three image
families. The grayscale branch
normalizes WhiteIsZero, selects no MCT by default, and emits the bounded
single-tile reversible 5/3/RPCL/ISO-MQ profile. Explicit incompatible options
fail closed. The alpha branch normalizes only a WhiteIsZero gray plane and
preserves alpha samples verbatim. Gray+alpha selects no MCT; RGBA selects RCT
by default, transforming only RGB while alpha receives the ordinary unsigned
DC level shift. Explicit `--mct none` keeps all four components independent.
`decode-temp-jp2` dispatches one- through four-component bounded JP2 output to
the matching TIFF writer; a supported one-component `pclr`/`cmap` stream is
expanded to RGB first. Every bounded conversion is written band by band. A subsampled three-component stream with no sYCC conversion and no
`--convert-to-srgb` feeds `tiff.RgbBandSink` from
`decodeLosslessPlanarUpsampledToSink`; one-, two-, and four-component streams
feed `tiff.GrayBandSink` or `tiff.AlphaBandSink` from
`decodeLosslessPlanarBandsToSink`. Peak memory for those conversions is one
tile-row band rather than the complete raster plus the complete output file,
and the bytes written are identical to the whole-raster path.

`tiff.RgbBandWriter` is the streaming chunky RGB TIFF writer. Every offset in
the bounded RGB layout follows from dimensions, precision, and ICC length
alone, so `init` emits the header, IFD, and BitsPerSample array, `writeRows`
appends complete interleaved rows in top-to-bottom order, and `finish` appends
the optional ICC profile and closes the file. It shares `RgbLayout` and the
raster serialization with `writeRgb`, so the two cannot disagree. A partial
row, more rows than declared, fewer rows at `finish`, and samples outside the
declared precision all fail closed. `init` creates a temporary file next to
the destination, `<path>.<8 hex digits>.tmp`, and `finish` renames it to
`path` (borrowed until then): an earlier file of that name stays whole while
rows arrive, and a writer released by `deinit` without a completed `finish`
removes the temporary file and leaves the destination as it was. The
destination is written in place instead when it is not a regular file (a
device, a pipe, a symbolic link), when it has other hard links, and when no
file can be created next to it; a complete image whose temporary file cannot
be renamed over a file another program holds open is copied over it. A
destination that cannot be opened for writing is refused by `init`. The gray
and alpha writers do the same, and so does every output that is written at
once: `output_file.write(io, allocator, path, parts)` creates the same
temporary file, writes the parts, and renames it, and `writeRgb`,
`writeRgbThreaded`, `writeRgb8Raster`, `writeGray`, `writeAlpha`,
`image.writePgm`, and the command line's codestream, JP2, PGX, and ZRAW
outputs go through it. `tiff.RgbBandSink` adapts upsampled band
regions onto it and takes those regions as `anytype`, so the TIFF layer gains
no dependency on the codestream layer. `tiff.GrayBandWriter`/`tiff.GrayBandSink` and
`tiff.AlphaBandWriter`/`tiff.AlphaBandSink` are the single-channel and
gray+alpha/RGBA counterparts, sharing `GrayLayout` and `AlphaLayout` with
`writeGray` and `writeAlpha`; `decode-temp-jp2` streams one-, two-, and
four-component conversions through them. A palette stream is expanded band by
band into `tiff.RgbBandWriter` by an adapter above the TIFF layer, using
`jp2.Palette.expandSamples`, which `Palette.expand` also uses so both reject the
same out-of-range index; output precision is the palette's rather than the index
component's.

`src/convert.zig` owns the conversion itself. `convert.jp2ToTiff(io, allocator,
bytes, output_path, options, convert_to_srgb, collect_decode_timings)` takes
already-read input and returns the output geometry, phase timings, and a
`streamed` flag recording whether the layout was written band by band. The
command layer keeps argument parsing, file reading, and reporting, so the
dispatch is directly testable.

`j2k-to-pgx` is the raw-codestream diagnostic boundary. It accepts `.j2k` or
`.j2c` without a JP2 wrapper, decodes through `decodeLosslessNativeWithOptions`,
and writes exactly one caller-selected component. Component 0, full resolution,
all logical CPUs, the ISO MQ backend, and big-endian `ML` PGX are defaults.
`--component N`, `--tile-index N`, `--region X,Y,W,H`, `--layers N`,
`--reduce N`, `--threads N`, `--t1-backend`, and
`--pgx-order ML|LM` are available in explicit, shorthand, and batch forms.
Invalid component indexes and profiles outside the native contract fail before
an output file is written, and so does a component that has no sample in the
requested region, tile, or reduction (`EmptyComponent`; `j2k-to-zraw` writes
it as a component of no samples). That contract covers reversible 5/3 and, since the
native decoder gained an irreversible path, 9/7 without MCT at every
precision (in f64 above 24 bits), including single-tile streams that mix 5/3
and 9/7 components;
irreversible samples are rounded and clamped to the component range.

`j2k-to-zraw` uses the same raw-codestream decode boundary but writes every
native component. ZRAW begins with the eight-byte `Z2KRAW1\n` magic, four
big-endian `u32` reference-grid coordinates, a `u16` component count, and a
`u16` format-flags field. Flag bit 0 selects the current 32-byte component
record, which stores precision, signedness, sampling steps, origin, dimensions,
the Part 1 CRG X/Y registration pair, and a checked `u64` sample count. The
reader remains backward-compatible with flag-zero 28-byte records, assigning
zero registration to them. Component-major sample payloads use canonical big-
endian two's-complement/unsigned words of 1, 2, 4, or 8 bytes as required by
the declared 1..38-bit precision. The parser rejects reserved flags, inconsistent counts,
out-of-range/noncanonical sample words, truncation, trailing bytes, and caller
limit violations. ZRAW is a private exact diagnostic interchange format, not
an ISO JPEG 2000 box or a display-oriented raster standard.

`formats/bmp.zig` exposes `read` and `parse` for the bounded Windows BMP input
profile: a 14-byte file header, 40-byte `BITMAPINFOHEADER`, one plane,
`BI_RGB`, and 24/32-bit BGR pixels in top-down or bottom-up DWORD-aligned
rows. It returns an owned 8-bit `RgbImage`; the reserved byte in 32-bit
`BI_RGB` is not interpreted as alpha. Other DIB headers, palettes,
compression/bitfields, and embedded colour profiles fail closed.

`formats/png.zig` exposes `read` and `parse`, returning the same decoded-image
union used by the raster encode boundary. The bounded profile accepts
non-interlaced PNG color types 0/2/3/4/6 at their legal bit depths, validates
all chunk CRCs and critical ordering, joins consecutive `IDAT`, inflates one
exactly sized zlib stream, reverses filters 0..4, and expands `PLTE`/`tRNS`.
PNG alpha is unassociated. Grayscale keeps its own precision, including
1/2/4-bit packed samples (and a `tRNS` alpha plane at the same precision);
palette indices expand into the 8-bit `PLTE` entries; 8/16-bit samples are
unchanged. `cHRM` and `gAMA` carrying exactly the
sRGB values from the PNG specification (ImageMagick's default `cHRM`, gamma
45455) are accepted as sRGB, as are any values under an `sRGB` chunk, which
overrides them; other values, `iCCP`, `cICP`, Adam7, and APNG fail closed.

`formats/jpeg.zig` exposes `read` and `parse` for the bounded 8-bit baseline
sequential JPEG profile, plus `readPreservingMetadata` and
`parsePreservingMetadata` for the CLI preservation boundary. It parses
SOI/SOF0/DQT/DHT/DRI/SOS/EOI, validates
canonical Huffman tables and marker order, decodes DC/AC coefficients with
byte stuffing and RST sequencing, dequantizes and applies an 8x8 reference
IDCT, then converts JFIF YCbCr to RGB with centered 4:4:4/4:2:2/4:2:0 sampling.
One-component input returns `GrayImage`; three-component input returns
`RgbImage`. The preservation entry points accept standard Exif/XMP APP1 and
exactly one Photoshop APP13 IPTC-IIM resource. The legacy entry points retain
their fail-closed metadata contract. The resulting JPEG raster is encoded
reversibly into JP2, then normalized metadata payloads are attached without
changing the codestream. Progressive, arithmetic, lossless, multiple scans,
CMYK/YCCK, ICC APP2, extended XMP, arbitrary Photoshop resources, and other
unmapped metadata fail closed.

`formats/dng.zig` exposes metadata-only `parseInfo` plus owned-raster `read`
and `parse`. Raster decode selects exactly one IFD0 or direct-SubIFD
`LinearRaw` image and accepts uncompressed chunky unsigned RGB at 8 or 16 bits
with orientation 1 and DNG version 1.2 through 1.7.1. Optional SHORT
`LinearizationTable`, scalar/per-channel
`BlackLevel`, and scalar/per-channel `WhiteLevel` are applied before scaling
to the full output range. A one-calibration profile with `ColorMatrix1`,
`CalibrationIlluminant1`, `AsShotNeutral`, and `ForwardMatrix1` produces a
restricted ICC v4 matrix/identity-TRC profile, so JP2 storage retains linear
camera-to-PCS semantics. CFA mosaics, tiles, compression, crop/opcodes,
multiple calibrations, and EXIF/XMP/IPTC payloads fail closed.

`formats/openexr.zig` exposes `read` and `parse` for a single-part,
uncompressed scanline profile with exactly alphabetically stored HALF
`B`/`G`/`R` channels, unit sampling, matching data/display windows, square
pixels, explicit `chromaticities`, and no unmapped attributes. Each finite
linear sample must be in `[0,1]` and is rounded onto the unsigned 16-bit
carrier. The RGB chromaticities are converted to a Bradford-adapted PCSXYZ D50
matrix and stored in the same restricted linear ICC profile used by the JP2
boundary. Negative/HDR values, UINT/FLOAT, alpha/arbitrary channels,
compression, tiles, multipart/deep files, and metadata fail closed.

The shorthand also has a non-recursive batch form. A first argument whose
filename contains `*` or `?` is expanded internally within its concrete parent
directory, and the second argument must be a bare target extension such as
`.jp2` or `.tif`. Matching is ASCII case-insensitive, results are sorted before
conversion, and all remaining options are applied to every file. Quoting the
pattern is unnecessary: z2000 accepts both an intact wildcard and the explicit
input list produced by shells that expand globs themselves. Empty matches,
wildcard parent directories, and two inputs mapping to one output fail before
any conversion; ordinary per-file errors stop the batch. Existing targets
follow the same overwrite behavior as single-file conversion.

Important `tiff-to-jp2` options:

- `--levels N` or `--resolutions N`
- `--tile W,H`
- `--progression RPCL|LRCP|RLCP|PCRL|CPRL`
- `--poc "RSpoc,CSpoc,LYEpoc,REpoc,CEpoc,ORDER;..."`
- `--poc-location main|tile`
- `--precincts "[256,256],[128,128]"`
- `--block N` (nominal block edge; the effective per-band partition is clamped
  to the Part 1 B.7 precinct span)
- `--layers N`
- `--rates R1,R2,...`
- `--mct rct|ict|none`
- `--transform 5-3|9-7`
- `--qstyle none|scalar-derived|scalar-expounded`
- `--qstep STEP` (9/7 base step relative to the sample range, Kakadu's
  `Qstep`; default 1/2^depth)
- `--tile-parts none|R|L|C|P`
- `--sop`, `--eph`, `--ppm`, `--ppt`, `--tlm`
- `--t1-backend iso-mq|legacy-mq`
- `--ht` (HTJ2K block coder, one HT set per block: lossless with 5/3, the
  quantized bands whole with 9/7, or under `--rates` the set and passes the
  allocation picks; writes a JPH file)
- `--bypass`
- `--threads N`
- `--debug-temp-sidecar`
- `--timings`

Supported public JP2 profiles are still narrow:

- lossless RGB: `--mct rct --transform 5-3 --qstyle none`
- irreversible RGB: `--transform 9-7` with scalar-expounded or scalar-derived
  quantization and either `--mct ict` or `--mct none`, single- or
  multi-tile; multi-tile irreversible RGB uses origin-aware 9/7 lifting,
  including odd tile origins, and global rate targets
- reversible component-independent RGB: `--mct none --transform 5-3 --qstyle none`,
  single- or multi-tile with the full multi-tile option set
- grayscale: one component, `--mct none`, reversible 5/3 or irreversible
  9/7 (`--transform 9-7` with scalar-expounded or scalar-derived
  quantization); a single tile in RPCL with in-band headers, PLT, and
  optional `R` resolution tile-parts/TLM/SOP/EPH keeps its dedicated writer,
  and every other request (another progression order, POC, PPT/PPM, 9/7, a
  tile grid) takes the full multi-tile option set at a uniform 8- or 16-bit
  depth
- gray+alpha: two components with one final Typ 1/2 alpha channel,
  `--mct none`, 5/3 or 9/7, with the same envelopes as grayscale
- RGBA: four components with one final Typ 1/2 alpha channel; with 5/3,
  `--mct rct` transforms only RGB and is the CLI default; with 9/7, `--mct
  ict` does the same; `--mct none` keeps all four components independent;
  envelopes as for grayscale
- all five Part 1 progression orders on the documented single-tile path;
  multi-layer LRCP and position-major PCRL/CPRL use one tile-part because their
  streams cannot be divided per resolution
- checked main- or first-tile-part-header POC schedules on single- and multi-tile grids with one
  tile-part per tile, or with `R`, `L`, or `C` parts for any schedule: each
  part is a run of the tile's composed sequence over which the resolution,
  layer, or component stays the same (ISO B.11), so a contiguous schedule
  gets one part per value and an interleaved one a part per run, at most 255
  per tile (more is `UnsupportedPayload`). Under a POC the COD order no longer
  has to match the division. `P` parts require the canonical PCRL position
  sequence while allowing packet reordering inside each position. The writer
  emits the requested order independently for each tile and strict decode
  follows ISO A.6.6 precedence (a tile's own POC replaces the main-header
  POC; records from the tile's later tile-part headers append to its first
  part's) before normalizing each catalog to RPCL. A second POC in one header,
  or a tile POC that first appears after the tile's first tile-part, is
  rejected. `--poc-location tile` emits the marker in
  `TPsot=0`, updates `Psot` and TLM, and is not combined with PPM/PPT
- a bounded multi-tile lossless envelope: RCT/5-3, one or more quality layers
  for all five progression orders, deterministic row-major encode, reordered
  foreign tile decode, global cross-tile PCRD, and PLT-backed `R`/RPCL,
  `L`/LRCP, `C`/CPRL, and `P`/PCRL tile-part divisions; plus the
  implemented CAUSAL/SEGMARK/terminated resilience styles, reference-grid
  precinct/code-block/tag-tree partitions, and origin-aware reversible 5/3 lifting;
  any tile size is accepted at the global level count, including tiles whose
  low-pass region empties (a one-sample edge column at an odd origin, or tiles
  smaller than 2^levels), and `R` divisions give such a tile one part per
  resolution that has packets
- chunky RGB, grayscale, gray+alpha, and RGBA TIFF input at any uniform
  unsigned depth 1..16 (packed MSB-first below 16 bits), with optional ICC tag
  preservation; the encoders and JP2 wrappers take the same precisions and
  reject samples above the declared one
- 24/32-bit uncompressed Windows BMP input through the bounded adapter
- non-interlaced PNG gray/RGB/palette/gray-alpha/RGBA input with `PLTE`/`tRNS`
- 8-bit baseline sequential JPEG grayscale/JFIF YCbCr with restart intervals
- `--bypass` for the ISO-MQ backend, including terminated raw/MQ codeword
  segments and packet-header segment length accounting
- all six Part 1 code-block style bits in the documented ISO-MQ envelope,
  including BYPASS, RESET, TERMALL, vertical-causal, predictable termination,
  segmentation symbols, and their tested combinations
- tile-part packed packet headers via `--ppt` for RPCL with optional SOP/EPH:
  single-tile streams use one part or `R` resolution parts, and multi-tile
  streams require `R` parts; PLT measures SOD-resident SOP plus packet bodies,
  while PPT carries T2 headers plus EPH in one ordered stream per tile
- main-header packed packet headers via `--ppm` for RPCL with `R` resolution
  parts and optional SOP/EPH, including multi-tile streams; one checked
  `Nppm/Ippm` group maps to each codestream-order tile-part and drives a
  tile-local strict T2 packed-header state. PPM output omits redundant PLT and
  derives SOD body spans from decoded packet headers

Unsupported combinations still fail closed. Examples include tile-part
division/progression mismatches, JPX features, unsupported component layouts,
and profile mixes outside the bounded envelope. BYPASS and TERMALL, alone or
together, are written across quality layers and rate targets in single- and
multi-tile streams; a layer ends a code-block's contribution on a boundary
of its codeword segments, which under TERMALL is after any pass.
The sampled library API combines inline,
PPT, or PPM headers with complete main- or first-tile-header POC schedules for
one part per tile; the generic RGB CLI path and broader multipart packed POC
combinations remain closed. Inline PLT-less multipart streams derive
packet counts from stateful T2 headers at each checked `Psot` boundary. PPM/PPT are
mutually exclusive and multi-tile PPT
additionally rejects non-`R` layouts.
SOP is enabled by default for the current narrow profile. EPH is available via `--eph`; current OpenJPEG/Grok
smoke tests cover the common no-EPH and archival EPH paths, while
valid2000/jpylyzer-style validators remain diagnostic gates rather than
absolute sources of truth.

Future conversion-surface goals are deliberately not part of the current CLI
contract yet: broader BMP/PNG/JPEG/DNG/OpenEXR profiles, CFA/general RAW conversion, HDR handling,
display conversion for preserved e-sRGB/e-sYCC/CIELab/CMYK samples,
metadata beyond the bounded JPEG EXIF/XMP/IPTC carrier, and component precision
above 16 bits. Each should get
an explicit option, fail-closed parser policy, and interop fixture before
becoming public.

## `src/codestream.zig`

Primary public types:

- `CodestreamError`
- `ProgressionOrder`
- `PocProgression`
- `PocRecord`
- `PrecinctSize`
- `MultipleComponentTransform`
- `WaveletTransform`
- `QuantizationStyle`
- `LosslessOptions`
- `EncodeTimings`
- `DecodeTimings`
- `DecodeOptions`
- `Rgb8Raster`
- `Rgb8RowSink`
- `Rgb16RowSink`
- `TileSinkInfo`
- `TileSinkComponentLayout`
- `TileSinkRegion`
- `TileSinkComponent`
- `RgbTileSinkInfo`
- `RgbTileSinkRegion`
- `NativeTileSinkInfo`
- `NativeTileSinkRegion`
- `NativeTileSinkComponent`
- `BandSinkInfo`
- `BandSinkRegion`
- `TemporaryStats`
- `ComponentStats`
- `QualityLayerStats`
- `EbcotSegmentStats`
- `StrictPacketBlock`
- `StrictPacketBlockCatalog`
- `NativeSampleLimits`
- `NativeCodestreamLayout`
- `NativeComponentLayout`
- `NativeSamplePlanes`
- `NativePgxByteOrder`

Primary public functions:

- `encodeLosslessSkeleton(allocator, rgb, requested_levels)`
- `encodeLosslessWithOptions(allocator, rgb, options)`
- `encodeLosslessWithOptionsProfiled(allocator, rgb, options, timings)`
- `encodeLosslessSampledPlanarWithOptions(allocator, planes, sampling, options)`
  — the sampled encode boundary. A single-tile all-1 sampling layout is
  rejected because it is exactly the planar profile. A multi-tile all-1
  layout is still accepted here, although `encodeLosslessPlanarWithOptions`
  now encodes common-grid tile grids too, with the full multi-tile option set.
  Kakadu 8.4.1 reconstructs the one-component multi-tile case exactly
- `encodeLosslessPlanarWithOptions(allocator, planes, options)` — bounded
  1..4-component layouts over `color.SamplePlanes`; reversible RGBA may use
  RCT over planes 0..2 while plane 3 remains independent. Mixed unsigned
  8/16-bit planes are supported for single-tile RPCL, reversible 5/3, no-MCT
  encoding and emit component-specific SIZ/QCC state
- `jp2.wrapPlanarCodestream(allocator, planes, icc, bytes)` — wraps bounded
  one-/three-component planar streams; mixed precision emits variable-BPC
  `ihdr` plus `BPCC`
- `jp2.AlphaMode` and
  `jp2.wrapPlanarAlphaCodestream(allocator, planes, alpha_mode, icc, bytes)` —
  bounded gray+alpha/RGBA JP2 wrapping for 2/4-component reversible streams;
  alpha is the final plane and is signalled explicitly through `cdef`
- `inspectNativeCodestreamLayout(allocator, bytes, limits)` — reads the
  mandatory raw-codestream SIZ marker without applying the legacy 1..4,
  unsigned 8/16-bit decode envelope. It preserves 1..38-bit precision,
  signedness, component origin, sampling step, native dimensions, tile grid,
  and `Rsiz`; caller limits bound component count, reference pixels, and total
  component samples before allocation. `NativeSamplePlanes.initFromLayout`
  allocates dynamic `i64` planes, validates every sample against its declared
  signed range, exports checked PGX for precisions with 8/16/32-bit PGX
  storage, and exports canonical all-component ZRAW without precision loss
- `decodeLosslessNativeToSink(allocator, bytes, options, limits, sink)` —
  push-based native decode over the same bounded profile, selectors, limits,
  and strict validation as `decodeLosslessNativeWithOptions`. `sink` is a
  pointer whose pointee exposes
  `pub fn begin(self, info: NativeTileSinkInfo) !void` and
  `pub fn writeTile(self, region: NativeTileSinkRegion) !void`. The contract
  matches `decodeLosslessPlanarToSink`: `begin` runs once with the requested
  reduced reference-grid window plus one `NativeComponentLayout` per component,
  then one `writeTile` per non-empty selected tile in codestream tile order,
  with disjoint regions that together cover that window exactly. Every
  `NativeTileSinkComponent` carries the component's own precision, signedness,
  sampling step, and CRG registration, with `layout.x0/y0/width/height`
  describing the window on the absolute reduced component grid; a window
  collapsed by subsampling or reduction reports `width` and `height` as zero
  together, in a region and, when the whole request holds no sample of the
  component, in the layout `begin` reports. Native decode converts `i32` coefficients into level-shifted,
  range-clamped `i64` samples on the way out, so windows are materialized per
  tile rather than borrowed from a tile raster; the buffers are tile-sized. That
  conversion also enforces the declared sample range by clamping to it, on
  every decode and for every request, so each window carries the guarantee
  `validateSamples` gives the whole-plane shape. No decode refuses a stream
  for a sample outside its component's range: a complete reversible decode
  clamps it as a lossy one does, and as Kakadu, Grok, and OpenJPEG do. A
  single-tile stream
  is reported as one region
- `NativeSamplePlanes.encodeRawPlanar(allocator)` /
  `decodeNativeRawPlanar(allocator, bytes, limits)` — serialize or parse the
  exact ZRAW diagnostic carrier with allocation limits and exact payload-
  boundary validation. An empty component is a record of zero width and
  height with no sample words, and reads back as one; a record with one
  zero extent is invalid. `encodePgx` has no file for a component of no
  samples and returns `NativeSampleError.EmptyComponent`
- `encodeNativeLosslessWithOptions(allocator, source, options)` — reversible
  encode of `NativeSamplePlanes` in any Part 1 layout, each component signed
  or unsigned with up to `max_wide_encode_precision` (38) bits, without MCT
  or with RCT over the first three components. `rates`/`rate_count` form the
  layers by the global PCRD of the tile pipeline (`applyGridPcrdTargets`):
  each block keeps its 5/3-norm-weighted per-pass distortion reductions
  (`ebcot.passDistortions`, generic over i32 and i64), and one slope
  threshold over every block of every tile and component meets the byte
  targets (lossless size / rate; the last layer is lossless). At 8 and 16
  bits this is the planar and gray encoders' allocation byte for byte, and
  the RGB encoder's on tile grids (on one tile that encoder also charges the
  measured packet-header bytes). With rates, a ROI's first-layer rule gives
  way to PCRD. One to
  four full-resolution components of one precision at the origin without CRG
  registration (`nativeLayoutIsUniform`) take the uniform path below. Every
  other layout — up to 16384 components, mixed precision and signedness, SIZ
  subsampling, a reference-grid origin, CRG — takes
  `encodeNativeWideComponentwise`: each (tile, component) pair is shifted,
  transformed, and coded on its own on the component's tile rectangle, in
  parallel on `options.threads` workers, and each tile's packets are merged
  into the sampled B.12 order by `mergeSampledComponentPacketStreams` (the
  progression without POC is its one-record schedule). Its main header is
  SIZ with every component's precision, signedness, and sampling, COD, QCD
  for component 0, QCC for each component of another precision (two-byte
  selectors above 256 components), and CRG when any component is registered;
  tiles are written by the sampled encoder's writers, one tile-part each. POC
  needs at most 256 components there, a tile without any sample of a
  subsampled component is refused, and at 8 and 16 bits the output equals
  `encodeLosslessSampledPlanarWithOptions` byte for byte.
  `LosslessOptions.component_coding` lists `ComponentCodingOverride`s that
  give single components their own decomposition levels, code-block size,
  precincts, and code-block style (`ComponentBlockStyle`); unset fields keep
  COD's value. Such a request takes the componentwise path, which writes a
  main-header COC for each component whose effective coding differs from COD
  and a QCC for each component whose precision or band count differs from
  QCD's, both with two-byte selectors above 256 components; the progression
  and POC resolution ranges reach the deepest component. An override for a
  missing component or a component named twice is `InvalidCodestream`; every
  other encoder refuses a non-empty list.
  `LosslessOptions.roi_regions` lists `RoiRegion`s (half-open rectangles on
  the reference grid, for one component or every component) coded as
  Maxshift ROI (Annex H): the componentwise path transforms every
  tile-component first, marks the coefficients whose band position falls
  within the rectangle widened by three at every level
  (`markWideRoiCoefficients`), takes s one bit above the largest background
  magnitude of the component, shifts the marked coefficients up by s, and
  writes a main-header RGN per ROI component; every band then needs
  Mb + s <= 37 bitplanes, or the request is `UnsupportedPayload`. With
  several layers the first ends, block by block, just past the passes of the
  bitplanes at or above s (`computeRoiLayerTruncations`), so the region
  decodes exactly from it. `tile_part_divisions` `R`, `L`, and `C` cut each
  tile's merged packet sequence into runs of one resolution, layer, or
  component (`writeSampledTilePartsCodestream`); `P` is refused there. On the uniform path
  samples go through i64 throughout: the DC
  level shift, the RCT (`forwardRctWide`), the origin-aware
  `wavelet_int.forward53WideOrigin`, and
  `ebcot.encodeCodeBlockSegmentIsoMqWideWithStyle`. Routing follows
  `encodeLosslessPlanarWithOptions`: one tile in RPCL without POC or packed
  headers goes to the single-tile writer; a tile grid, another progression
  order, POC, PPM/PPT, or other tile-part divisions go to
  `assembleMultiTileArtifactsCodestream`, the main multi-tile writer, with
  tiles built on `options.threads` workers and their packets in any
  progression order (`buildWideTileRpclEncodeArtifacts` honours
  `packet_order`). Up to 16 bits the RGB (RCT), RGBA (RCT), and gray encoders
  write the same bytes, single-tile and tiled. QCD carries
  `WideReversibleQuantization`: Mb = precision + gain + 1 per band within the
  Part 1 ceiling of 37, with the guard bits raised above 2 only where epsilon
  would not fit 5 bits. Up to 16 bits a one-component unsigned stream is
  byte-identical to `encodeLosslessGrayWithOptions`. From 35 bits a band can
  need more than 37 bitplanes for some images; those return
  `UnsupportedPayload` rather than a truncated stream.
- `decodeLosslessNative(allocator, bytes, limits)` /
  `decodeLosslessNativeWithOptions(allocator, bytes, options, limits)` — first
  native payload profile: strict single- and multi-tile reversible 5/3 or
  irreversible 9/7 (dequantized and synthesized in f32 up to
  `max_f32_irreversible_precision`, 24 bits, and above it in f64 from i64
  T1 coefficients through `wavelet.inverse97ReducedOriginF64`, with the
  inverse ICT in f64 too), chosen per component where COC
  overrides the transform, no MCT or a component transform over the first
  three components (RCT when they are 5/3, ICT when they are 9/7 with equal
  precision), and caller-limited signed or unsigned
  1..38-bit components (`max_native_decode_precision`), including mixed
  component precision, independent SIZ
  sampling grids, and counts up to the Part 1 maximum of 16384 components,
  additionally bounded by `limits.max_components` (default 16384). ICT output
  equals the interleaved RGB decode sample for sample. Multi-tile T2/T1/DWT runs
  independently per tile and assembles by absolute component coordinates.
  Native inverse 5/3 synthesis forms every lifting sum in `i64`, checks the
  result before storing it in the `i32` T1/DWT plane, and fails malformed
  overflow cases closed. A reversible component of more than 29 bits
  (`max_native_payload_precision`), or with a band whose Mb exceeds 31, takes
  the wide path instead: `ebcot.WideDecodeBlockScratch` (T1 over i64, up to
  `ebcot.max_wide_magnitude_bitplanes` = 37) and the checked
  `wavelet_int.inverse53WideReducedOrigin`; its code blocks go through the
  same block-parallel scheduler as the i32 path (`options.threads`), and RCT
  over a wide component runs in i64 too. QCD is accepted up to Mb = 37
  and ROI-shifted Mb up to 37; every i32 decode path refuses deeper blocks
  (`EbcotError.InvalidBlock`).
  `options.resolution_reduction`
  selects full or lower DWT resolutions through the production packet-pruning
  and partial-synthesis path; values above COD/NL fail as invalid. Signed
  components receive no DC shift, while unsigned components receive the
  declared half-range shift.
  Output samples and allocation limits are checked through
  `NativeSamplePlanes`. With a region, a tile, or a reduction, a component
  with no sample in the request (a region narrower than the component's
  sampling step can lie between two of its samples) is returned with an
  empty layout, `layout.isEmpty()`: width and height zero together, no
  samples, and `x0`/`y0` where its first sample at or after the window's
  origin would be. Until 2026-12-25 such a request was refused. A request
  with nothing on the reduced reference grid still is
  (`InvalidCodestream`). Existing planar/gray/JP2/TIFF APIs remain unsigned,
  retain their 1..4-component ceiling, and reject the same signed codestream
  rather than reinterpreting it
- `decodeLosslessPlanar(allocator, bytes)` /
  `decodeLosslessPlanarWithOptions(allocator, bytes, options)` — strict
  decode of bounded reversible 5/3 and no-MCT irreversible 9/7 streams with
  SIZ Csiz 1..4, including
  single-tile no-MCT layouts, four-component RGB-triplet RCT, and bounded mixed unsigned
  8/16-bit no-MCT streams. Mixed output uses `SamplePlanes.bit_depth == 0` and
  exposes each precision through `component_bit_depths`/
  `componentBitDepth(component)`. Bounded subsampled no-MCT streams expose
  variable plane shapes through `component_widths`, `component_heights`, and
  `componentDimensions(component)`. A component with no sample in a
  requested region, tile, or reduction is returned empty: its plane has
  length zero, `componentDimensions` gives `{ 0, 0 }`, and
  `componentIsEmpty(component)` / `hasEmptyComponent()` report it (the
  stored `component_widths` entry is zero too, which elsewhere means the
  carrier's width, so ask through the methods). Converters to one raster
  (`interleaveRgb`, `syccToSrgb`, the TIFF writers) and the encoders
  refuse planes with an empty component. Uniform sampled RCT decode is additionally
  supported when all three transformed components share sampling and precision.
  `SamplePlanes.width` and `height` are the size of the request on the
  reference grid (the whole image, a tile, or a region, at the requested
  reduction) for every layout; a component's own size comes from
  `componentDimensions(component)`. Until 2026-12-25 three components of one
  sampling under the RCT carried the first component's size there instead.
  A bounded no-MCT RPCL decode profile may select 5/3 or 9/7 per component
  through matching COC/QCC at single-tile scope, including component-local
  levels, precincts, and block geometry. Multi-tile planar decode may likewise
  replace a tile's reversible main COD/QCD with matching irreversible
  scalar-expounded COD/QCD; each tile is reconstructed through its effective
  transform before absolute-grid assembly. These are decode-only profile
  extensions, not general encoder controls.
  `DecodeOptions.tile_index` selects one row-major SIZ tile. Null decodes the
  complete grid; index zero also names the only tile in a single-tile stream,
  and an out-of-range index fails closed. Multi-tile RGB, planar, and native
  paths allocate only the selected clipped output rectangle and schedule T1,
  inverse DWT, and inverse MCT only for that tile. Stage B still validates the
  complete tile-part sequence, and skipped tiles run the same stateful T2 header
  audit without retaining block bodies. Tile selection composes with layer and
  resolution selection; sampled native output preserves the selected tile's
  absolute component origins. `DecodeTimings.tiles_total`, `tiles_decoded`, and
  `tiles_skipped` expose the split. Reference-grid upsampling of selected
  subsampled tiles is not yet public.
  `DecodeOptions.reference_region` accepts an absolute SIZ reference-grid
  `x0`, `y0`, `width`, and `height` through `DecodeRegion`. The rectangle must
  be non-empty and fully contained in the image, and cannot be combined with
  `tile_index`. On the bounded multi-tile RGB, component-local planar, and
  reversible native paths, output allocation is limited to the requested
  rectangle and only intersecting tiles retain bodies or enter T1/DWT/MCT.
  Intersection copies use absolute reduced component coordinates, preserving
  subsampling phase and native plane origins. Tiles outside the rectangle still
  undergo the complete tile-part and stateful T2 audit. The CLI spelling is
  `--region X,Y,W,H`. Single-tile streams accept the same selector on the RGB,
  component-local planar, and reversible native paths, where
  `tiles_total`/`tiles_decoded` report one decoded tile. Inside every decoded
  tile, code blocks that cannot influence the window skip T1 and are reported
  through `t1_skipped_blocks`/`t1_skipped_payload_bytes`; packet assembly also
  stops materializing their payload, which
  `packet_catalog_payload_bytes_materialized` reports. Codestream input is still
  read whole. The region's part of a tile is synthesized as a tile of its own
  unless that part is more than half of the tile; on the planar and native
  paths also not when components differ in transform or decomposition levels.
  Like the resolution and quality-layer selectors, region decode
  saturates intermediate samples to the declared range, and only the returned
  window is guaranteed exact.
  `decodeLosslessPlanarUpsampled*` accepts both selectors plus
  `resolution_reduction`, and returns exactly the matching crop of a full
  upsampled decode. A selected tile resolves to its clipped reference
  rectangle; the native source window widens by `XRsiz-1` and `YRsiz-1` scaled
  by the reduction factor, clamped to the image, because nearest-neighbour
  replication reads `floor(reference/XRsiz)` and stays anchored to absolute
  coordinates. Reduction commutes with the component ceil-div, so replication
  runs unchanged in reduced coordinates. Reference positions before a
  component's first sample (the first column of an image that starts at an
  odd column, for a component sampled every second one) take that first
  sample, in a window as in the whole image: the source window reaches right
  or down to hold it. Three components of one sampling under the RCT
  (T.803 `p0_10`) are expanded like any others, although their
  per-component decode carries the component size as `width`/`height`.
  A component with no sample in the image at the requested reduction leaves
  nothing to replicate, and the up-sampled decode refuses it
  (`InvalidCodestream`) where the per-component decodes return it empty.
- `decodeLosslessPlanarUpsampledToSink(allocator, bytes, options, sink)` /
  `decodeLosslessPlanarUpsampledToSinkProfiled(...)` — push-based upsampled
  output over the same bounded profile and selectors. `sink` is a pointer whose
  pointee exposes `pub fn begin(self, info: BandSinkInfo) !void` and
  `pub fn writeBand(self, region: BandSinkRegion) !void`. This contract
  is banded rather than tiled because replication reads
  `floor(reference/XRsiz)`, which for a subsampled component sits one sample
  outside a tile's own ceil-div window; a per-tile contract could not supply
  that neighbouring sample, and the edge clamp would silently substitute the
  tile's first sample at every internal boundary. A band spans the full
  requested width and one complete SIZ tile row, is produced by the unchanged
  whole-image upsampling path with the band as its `reference_region`, and is
  therefore exactly the corresponding crop of a full upsampled decode. Bands are
  emitted top to bottom, are disjoint, and cover the reported window exactly;
  every component shares the reference grid, so all layouts describe the same
  rectangle and differ only in precision. Peak output memory is one band; the
  cost is that the source widening reaches one reference row into the tile row
  above, so a subsampled multi-row grid reconstructs that tile row again for the
  next band
- `decodeLosslessPlanarBandsToSink(allocator, bytes, options, sink)` /
  `decodeLosslessPlanarBandsToSinkProfiled(...)` — the row-oriented counterpart
  of `decodeLosslessPlanarToSink`, using the same `begin`/`writeBand` contract
  as the upsampled band sink. A band spans the full requested width and one
  complete SIZ tile row and is decoded through the unchanged whole-image planar
  path with the band as its `reference_region`, so it is exactly the matching
  crop. Output stays on the native component grids, so a subsampled component's
  window is its own ceil-div intersection of the band and can be shorter than
  the band itself. Nothing is replicated, so unlike the upsampled contract there
  is no source widening and no tile is reconstructed twice
- `chromaAlignedSelection` and `cropConvertedChromaAlignedSelection` carry the
  same selectors through a colour conversion whose chroma phase depends on the
  absolute image origin. The first resolves `tile_index`/`reference_region` to
  a decode window whose origin is aligned down to a chroma boundary — clamped
  to the image origin, where the real edge phase already applies — and reports
  the requested rectangle's offset inside it; the second cuts that rectangle
  out of the converted window. The bounded sampled sYCC-to-sRGB CLI path uses
  them, so `--tile-index` and `--region` return exactly the corresponding crop
  of a full conversion. With `resolution_reduction` the alignment is done on
  the reduced grid, where the reduced planes are an image of their own:
  `source` stays in full-size coordinates, `origin_x`/`origin_y` give the
  window's origin on the reduced grid, which is the image origin
  `color.syccToSrgb` has to be given, and the offsets and size are in decoded
  samples. A reduced conversion of the whole image takes
  `reducedReferenceCoordinate(image_origin, reduction)` as its origin. So
  `--reduce` composes with `--tile-index` and `--region` on an sYCC JP2.
  `DecodeOptions.rgb8_raster` points at an `Rgb8Raster` with room requested
  before (`prefix_len`) and after (`suffix_len`) the pixels. Where it applies
  (a single-tile, full-resolution, uncropped interleaved RGB decode of 8-bit
  samples with RCT or ICT), the colour transform writes the 8-bit samples
  straight into `bytes`, which the decode allocates with the decode allocator
  and the caller frees, and the returned image carries no samples; elsewhere
  `bytes` stays empty and the image carries its 16-bit samples as usual. The
  JP2-to-TIFF command uses it to decode into the TIFF file buffer. With
  `Rgb8Raster.rows` set to an `Rgb8RowSink`, a decode that produces its
  pixels in row bands (8-bit 9/7 with ICT) instead hands them to the sink
  in order in bands of whole rows (on one thread about 1 MiB each; on
  several, as many finished bands as are ready, after an empty band that
  lets the sink open its file early; always with the image's width and
  height) and sets `streamed`; the image is complete only if the decode
  returns without an error. One thread leaves `bytes` empty; several fill
  it on the way, and the caller frees it as usual. JP2-to-TIFF conversions
  use it to write the file band by band. With `Rgb8Raster.rows16` set to an
  `Rgb16RowSink`, a decode that returns 16-bit samples and produces them in
  row bands (9/7 on several threads, other than 8-bit with ICT: any depth,
  ICT or no MCT) hands them to that sink the same way, with the image's
  width, height, and bit depth, and sets `streamed`; the returned image
  still carries all its samples.
  `DecodeOptions.quality_layer_limit` selects the first N quality layers on the
  shared strict packet catalog; zero keeps all layers. Values above COD/Layers
  fail closed. Every later packet header and payload span is still parsed and
  validated, but its body is not appended to the block assembly or sent to T1.
  The bounded single- and multi-tile planar, gray, native, and interleaved paths
  share this behavior. Partial output is precision-saturated. An explicit limit
  equal to COD/Layers is sample-identical to the default full decode, and the
  selected prefix is deterministic across worker counts.
  `DecodeOptions.resolution_reduction`
  reconstructs a requested lower DWT resolution directly for bounded
  reversible 5/3 and irreversible no-MCT 9/7 streams, including component-
  sampled single- and multi-tile layouts. Each sampled plane preserves its own
  reduced dimensions and absolute registered origin; the value must not exceed
  COD/NL. Reduced samples are saturated to their declared unsigned precision.
  Packet headers
  remain fully validated, while T1 entropy decode skips detail subbands
  discarded by the selected resolution. Profiled calls expose the
  saved work through `DecodeTimings.t1_skipped_blocks` and
  `t1_skipped_payload_bytes`. After complete packet-header and payload-length
  validation, the working block catalog is compacted to retain only selected
  subband payloads. `packet_catalog_payload_bytes_retained` and
  `packet_catalog_payload_bytes_discarded` expose that split. Resolution
  selection is passed into packet assembly, so discarded payload is validated
  and consumed but never appended to the component-owned buffer;
  `packet_catalog_payload_bytes_materialized` proves the assembly allocation
  equals the retained split. The internal single-tile inline path stores
  checked packet spans into the caller-owned codestream instead of
  materializing a normalized packet-byte copy. SOP is excluded by advancing
  the borrowed start; EPH uses separate header/body spans. PPT/PPM packed-header
  paths retain only decoded T2 headers in a small auxiliary owned buffer while
  borrowing SOD bodies. Public `readStrictPacketCatalog` always returns a fully
  normalized owned catalog
- `decodeLosslessCodestreamComponentsWithOptions(allocator, bytes, options)` —
  conformance/diagnostic variant that returns unsigned formatted codestream
  components after inverse DWT but before inverse RCT in the current bounded
  profile. This is distinct
  from normal output-component decode and is used for T.803 class-0 PGX
  references; transformed chroma components saturate to their declared output
  precision
- `encodeLosslessSampledPlanarWithOptions(allocator, planes, sampling, options)`
  — sampled reversible encode: per-component dimensions + `ComponentSampling`
  (XRsiz/YRsiz), RPCL, one or more untargeted quality layers, and reversible
  5/3. Single- and multi-tile output support inline headers with or without
  PLT, PPT with body-length PLT, or main-header PPM without PLT, with one
  tile-part per tile. `LosslessOptions.plt` defaults to true. Each
  tile-component is encoded independently and its packet streams are merged
  into canonical sampled RPCL order by default; complete POC schedules may
  compose LRCP, RLCP, RPCL, PCRL, and CPRL intervals. Absolute SIZ image and
  tile-partition origins use `LosslessOptions.image_origin_x/y` and
  `tile_origin_x/y`; these fields remain fail-closed on non-sampled encoders
- `decodeLosslessPlanarUpsampled(allocator, bytes)` /
  `decodeLosslessPlanarUpsampledWithOptions(allocator, bytes, options)` /
  `decodeLosslessPlanarUpsampledWithOptionsProfiled(...)` — decodes the same
  bounded planar profile and expands every component to the full SIZ reference
  grid by nearest-neighbour replication anchored to absolute image origin;
  no colour transform is implied. `resolution_reduction`, a region, and a
  tile are taken as described under the selectors above
- `decodeLosslessPlanarToSink(allocator, bytes, options, sink)` /
  `decodeLosslessPlanarToSinkProfiled(allocator, bytes, options, sink, timings)`
  — push-based output over the same bounded profile, selectors, and strict
  validation as `decodeLosslessPlanarWithOptions`. `sink` is a pointer whose
  pointee exposes `pub fn begin(self, info: TileSinkInfo) !void` and
  `pub fn writeTile(self, region: TileSinkRegion) !void`. `begin` runs once and
  reports the requested reduced reference-grid window plus one
  `TileSinkComponentLayout` per component; `writeTile` then runs once per
  non-empty selected tile in codestream tile order. Regions are disjoint,
  contained in that window, and together cover it exactly, so
  `info.tiles_selected` equals the number of `writeTile` calls.
  `TileSinkComponent` carries absolute reduced component coordinates and a
  borrowed strided span, so no copy happens inside the decoder; subsampling or
  reduction may collapse a component window, which is reported with `width` and
  `height` both zero, and when the whole request holds no sample of a
  component its `TileSinkComponentLayout` has both zero as well. Sample spans are released when the callback returns, and
  a sink error aborts the decode and propagates unchanged. On a multi-tile
  stream the decoder never allocates the complete raster, so peak output memory
  is one tile plus whatever the sink retains; a single-tile stream is reported
  as one region so callers never branch on the tile grid. Codestream input is
  still read whole, and a large tile still synthesizes its full plane.
- `decodeLosslessPlanarWithOptionsProfiled(allocator, bytes, options, timings)`
  — native-size planar decode with the same timing breakdown as the upsampled
  entry point
- `color.interleaveRgb(allocator, planes)` — checked conversion of three
  equal-precision, full-resolution planes to `RgbImage`; callers remain
  responsible for establishing RGB semantics from the container
- `color.syccToSrgb(allocator, planes, sampling)` — explicit unsigned 8/16-bit
  sYCC 4:4:4, 4:2:2, or 4:2:0 native-plane conversion with checked dimensions,
  chroma-grid registration, range, and clipping; an odd image origin uses the
  pinned OpenJPEG edge phase without changing the native planes
- `color.sycc444ToSrgb(allocator, planes)` — full-resolution convenience
  entry point delegating to `syccToSrgb`
- `jp2.wrapPlanarColorCodestream(allocator, planes, color_space, codestream)` —
  emits full-resolution native planes with explicit CMYK (12),
  default-parameter CIELab (14), e-sRGB (20), or e-sYCC (24) signalling; it
  preserves samples and does not perform display conversion
- `icc.convertRgbToSrgb(allocator, input, profile_bytes)` — converts an
  unsigned 8/16-bit full-resolution RGB image through a bounded ICC v2/v4
  matrix/TRC PCSXYZ profile to an owned sRGB raster; source pixels/profile stay
  untouched and malformed, LUT, non-RGB, or non-PCSXYZ profiles fail closed
- `decodeLosslessTemporary(allocator, bytes)`
- `decodeLosslessTemporaryWithOptions(allocator, bytes, options)` — the
  interleaved RGB boundary accepts bounded single-tile `resolution_reduction`
  for reversible no-MCT/RCT 5/3 and irreversible no-MCT/ICT 9/7. The latter
  dequantizes only selected bands and performs partial float synthesis. Inverse
  RCT/ICT is applied to the compact planes before RGB samples are rounded where
  applicable and saturated to the declared unsigned precision. Common-grid
  multi-tile RCT/5/3 and ICT/9/7 are reconstructed independently per tile and
  copied directly into their reduced absolute grid bounds
- `OpenedCodestream.open(allocator, bytes)`, then any number of
  `opened.decodeRgb(allocator, options)` /
  `opened.decodeRgbProfiled(allocator, options, timings)`,
  `opened.decodePlanar(allocator, options)` /
  `opened.decodePlanarProfiled(allocator, options, timings)`, and
  `opened.decodeNative(allocator, options, limits)`, and
  `opened.deinit()` — many requests on one codestream.
  `decodeLosslessTemporaryWithOptions`, `decodeLosslessPlanarWithOptions`,
  and `decodeLosslessNativeWithOptions` check the whole codestream on every
  call, the packet headers of every tile included, which is most of what a
  small region or tile request costs. `open` does that once and keeps the
  tile-part index and where the packets of each tile are. A request
  then reads only the tiles it selects, and of them only the packets that
  hold something it keeps, and returns what its one call returns for the
  same options, or refuses with the same error.
  A request visits only the tiles its window can meet, so what it costs
  does not grow with the number of tiles in the image. A region request
  that decodes a window of a tile (at most half of it) also leaves the
  tile's other code-blocks alone where the tile's geometry is kept, so a
  small window of an image in one tile costs little more than its own
  code-blocks. The check that such a tile's code-blocks cover its bands
  is made by the first request at each resolution reduction and its
  answer kept with the geometry. With the geometry `open` keeps what the
  packet headers say of each code-block and a grid of the code-blocks of
  each band, so such a request reads no packet header again and looks
  only at the code-blocks of its window. A planar request and one for
  interleaved RGB write only the window's samples, though the transform
  works in a wider area.
  `OpenedCodestream.openWithOptions(allocator, bytes, .{ .kept_tile_bytes = n })`
  bounds what `open` keeps of a tiled codestream's tiles: a tile's packet
  catalog (a record of about 80 bytes per packet, and a copy of the packets
  of a tile with packed packet headers), the geometry of its code-blocks
  (a record per code-block and precinct, 4 bytes a code-block for the
  grid of each band's, and a few kilobytes a tile), and
  with the geometry what the packet headers hold of each code-block (32
  bytes for each layer a block is in and 4 a block); the
  default is `OpenedCodestream.default_kept_tile_bytes`, 64 MiB. Tiles are
  taken in order while their catalogs fit, and geometry is kept, from the
  first tile on, in what the catalogs leave. What was not kept of a tile
  is derived again at each request that selects it, and the answers are
  the same. `opened.keptTileBytes()` says how much is held. A codestream
  that is one tile keeps both whatever the limit.
  An opened codestream also keeps the code-blocks its requests decode: a
  request that needs a code-block an earlier one decoded, with the same
  coding passes, takes its samples instead of decoding it again, and
  Tier-1 is most of what a small request costs. Requests near one another
  share most of their code-blocks, and every request shares those of the
  coarse resolutions, so a viewer that pans or zooms decodes few blocks
  twice. `.decoded_block_bytes = n` in the open options bounds the memory;
  the default is `OpenedCodestream.default_decoded_block_bytes`, 32 MiB,
  and an image all of whose samples fit in less takes less (five bytes a
  sample and 128 KiB). The memory is allocated by `open` and never grows;
  when it is full the blocks kept longest are written over. A block is
  kept in one, two, or four bytes a sample, the fewest its samples fit in.
  A request whose output would not fit in the memory at four bytes a
  sample (a whole large image) decodes without it, and zero keeps
  nothing. The answers are the same with any limit;
  `opened.decodedBlockBytes()` says how much is held,
  `opened.decodedBlockCounts()` how many blocks requests found, did not
  find, and kept, and a profiled request counts the blocks it did not
  decode in `DecodeTimings.t1_cached_blocks`. A block a request decodes
  for the first time is copied into the memory, which costs about a
  tenth of an HT block's decode while the memory has not been written
  before, less after, and nothing measurable of a Part 1 block's.
  A damaged codestream is
  refused by `open`, as is one the native decode's reader does not take;
  an image that one decode does not take (a grayscale image for
  `decodeRgb`, a signed one for `decodePlanar`) opens and is refused by
  that decode at the request. `bytes` is
  borrowed: it must outlive the opened codestream and not change. Requests
  change nothing of an opened codestream that an answer depends on (they
  leave the coverage answer above, the same whichever request finds it,
  set atomically, and the decoded code-blocks, copied in and out under a
  lock), so threads may share one, each with
  its own or a thread-safe allocator. For a JP2 or JPH file, open
  `jp2.extractCodestream(allocator, file)`. A stream with the private BP8
  sidecar is decoded, and checked, per request as by the one call
- `decodeLosslessTemporaryToSink(allocator, bytes, options, sink)` /
  `decodeLosslessTemporaryToSinkProfiled(allocator, bytes, options, sink, timings)`
  — push-based interleaved RGB output over the same bounded profile, selectors,
  and strict validation as `decodeLosslessTemporaryWithOptions`. `sink` is a
  pointer whose pointee exposes `pub fn begin(self, info: RgbTileSinkInfo) !void`
  and `pub fn writeTile(self, region: RgbTileSinkRegion) !void`. The contract
  matches `decodeLosslessPlanarToSink`: `begin` runs once with the requested
  reduced reference-grid window, then one `writeTile` per non-empty selected
  tile in codestream tile order, with disjoint regions that together cover that
  window exactly. `RgbTileSinkRegion.samples` borrows tile-local memory holding
  three interleaved samples per pixel, and `row(index)` returns the
  `width * 3` samples of one row. A multi-tile stream never materializes the
  complete raster; a single-tile stream and the private BP8 sidecar shortcut
  have one tile by definition and are reported as one region, so acceptance
  stays identical to the whole-raster entry point
- `analyzeLosslessTemporary(bytes)`
- `hasMarker(bytes, marker)`
- `markerValue(name)`
- `firstSotPsot(bytes)`
- `firstTlmPtlm(bytes)`
- `readStrictPacketCatalog(allocator, bytes)`
- `auditStrictPacketHeaders(allocator, bytes)`
- `readStrictPacketBlockCatalog(allocator, bytes)`

Notes:

- `EncodeTimings.t1_pass_stats` accounts for MQ/RAW significance,
  refinement, and cleanup passes during measured single-thread encode. The
  CLI prints pass, symbol, and CPU-time totals under `--timings`; parallel
  encode leaves this diagnostic profile empty to avoid shared counters in
  worker hot paths.
- `encodeLosslessWithOptions` writes JPEG2000 markers with strict packet
  payloads in `SOD`. Despite the historical name, it now covers the reversible
  RCT/5-3 path, reversible `mct none`, the irreversible ICT/9-7 scalar
  quantization path, and bounded single-tile irreversible 9/7 with `mct none`,
  all five progression orders on the documented single-tile path, and the v1
  bounded multi-tile lossless envelope.
- The latest private payload is BP8 and is emitted only when
  `emit_temporary_payload_sidecar` / `--debug-temp-sidecar` is enabled.
- `decodeLosslessTemporary*` decodes normal no-sidecar codestreams by
  reconstructing T2 block payloads from strict `SOD` packets and inferring
  continuous MQ/T1 pass metadata from the payload. The strict path covers
  z2000-produced RCT/5-3, ICT/9-7, progression-order, quality-layer, and v1
  multi-tile profiles, plus selected foreign OpenJPEG/Grok/Kakadu streams where
  packet spans can be derived, including the current PLT-less single-tile
  lossless matrix. Reference-grid-aware PLT-less multi-tile streams are also
  covered for explicit and default precincts, including an OpenJPEG/Grok/Kakadu smoke where Kakadu orders
  tile-parts as `0,1,3,2`.
  Debug BP8 sidecar files are still accepted as an oracle/compat path for the
  reversible profile.
- `readStrictPacketBlockCatalog` reconstructs per-component code-block packet
  metadata and owned payload views from strict `SOD`/PLT/T2 state without
  requiring private BP8 `COM` payloads. Its public component metadata, block,
  and payload collections are allocator-owned slices whose length equals
  `component_count`; callers must not rely on inactive padding slots.
- `readStrictPacketCatalog` also covers sampled multi-tile streams by joining
  the independently validated tile-local catalogs used by production decode;
  returned byte offsets address one normalized owned packet buffer.
- Strict decode accepts checked main-header and first-tile-part-header `POC` schedules on single- and
  multi-tile grids with one part per tile or compatible `R`/`L`/`C`/`P` parts,
  composes overlapping progression intervals without duplicate packets, and
  normalizes the resulting block catalog back to its internal RPCL grouping.
  `LosslessOptions.poc_records` writes the same bounded schedule independently
  for every tile. `LosslessOptions.poc_in_tile_header` selects `TPsot=0`
  instead of the default main-header placement; later tile-part POC markers
  fail closed.
- `DecodeTimings` reports the strict decode split for metadata, packet catalog,
  T1 block payload, inverse DWT, and inverse MCT. The packet catalog timing is
  further split into SOD/PLT scan, packet-header assembly, and final block
  catalog materialization; quality-layer- or reduced-resolution calls
  additionally report bytes materialized during assembly plus bytes retained
  and discarded by selection.
  `packet_catalog_input_bytes_borrowed` and
  `packet_catalog_input_bytes_materialized` distinguish the internal zero-copy
  packet/body view from inline or packed-header bytes that must be owned.
  Strict block-payload timing also includes worker balance counters for
  max/average job wall time, decoded block count, and payload bytes. T1/MQ pass
  and branch counters are collected only for timed decodes, keeping the normal
  strict decode hot path free of profiling writes.
- Encode-side RPCL catalog construction uses a deterministic cost-ordered
  queue across Y/Cb/Cr code-blocks when `threads > 3`; worker-local bitplane
  and EBCOT scratch buffers are reused while packet emission still reads stable
  per-component catalog indexes.
- Strict packet catalog parsing validates SOT/TLM/PLT marker accounting,
  ordered multi-segment TLM/PLT indexes, every legal TLM `ST=0/1/2` and
  `SP=0/1` width, SOP/EPH marker policy, packet-header
  marker stuffing, and terminal `0xff` packet-header padding. It also has a
  PLT-less catalog branch that derives packet spans from packet headers; the
  current foreign-stream gate covers OpenJPEG/Grok/Kakadu default lossless
  files, OpenJPEG/Grok multi-layer lossless ladders, and explicit/default-
  precinct PLT-less multi-tile smokes from OpenJPEG/Grok/Kakadu.

## `src/jp2.zig`

Primary public types:

- `Jp2Error`
- `Info`
- `Palette`

`Info.bits_per_component` contains the common precision for uniform files and
is zero for mixed `BPCC` layouts. In the latter case
`Info.component_bit_depths[0..Info.components]` carries the unsigned 8/16-bit
precision of every codestream component; `componentBitDepth(index)` provides a
checked lookup. The strict planar decoder reconstructs matching single-tile
RPCL, reversible 5/3, no-MCT codestreams with per-component QCD/QCC state. It
also returns native planes for the bounded uniform unsigned no-MCT 9/7 profile,
using scalar-derived or scalar-expounded quantization at full or reduced
resolution. `decodeLosslessCodestreamComponentsWithOptions` additionally
returns reduced pre-ICT planes for bounded three-component ICT/9/7 streams with
component-specific scalar-expounded QCC steps. A Kakadu fixture with distinct
component 1/2 step tables pins full and reduction-1 output-component PGX
agreement plus reserved-style rejection. The legacy RGB/TIFF API remains
uniform-depth; mixed multi-tile and broader quantized planar profiles remain
fail-closed.

`Info.component_xrsiz` and `Info.component_yrsiz` expose each codestream
component's SIZ sampling factors; `componentSampling(index)` returns the pair.
`Info.image_origin_x/y` and `Info.tile_origin_x/y` retain the independent SIZ
image and tile-partition origins for container/tool-layer registration.
Metadata parsing accepts nonzero factors, while normal JP2 wrapping still
requires unit sampling. Strict planar decode supports reversible 5/3
no-MCT subsampling with inline, PPT, or PPM packet headers and all SOP/EPH
combinations; PLT is optional where the layout permits it. Multi-tile no-MCT
streams, reversible or irreversible, may use any of the five progression
orders or a POC schedule; each tile's packets are normalized to RPCL before
reconstruction. It merges unequal
component precinct grids in reference-grid RPCL order and uses component-local
sampled bounds, subbands, code-block catalogs, T1 planes, and origin-aware
inverse DWT. Image and tile-partition origins are retained independently in
single- and multi-tile component plans; absolute tile rectangles are translated
into native-size image-local output planes per component. PPM combined with sampled
POC and MCT over subsampled planes remain fail-closed. The explicit
  `DecodeOptions.quality_layer_limit` applies before T1 reconstruction on the
  same sampled packet catalog and may be combined with resolution reduction.
  `DecodeOptions.resolution_reduction` applies to sampled no-MCT reversible 5/3
on single- and multi-tile streams and bounded irreversible 9/7 with inline PLT.
It returns each component at its independently
reduced native dimensions while retaining complete packet-header validation
and skipping discarded T1 detail payloads. Inline, PPT, and PPM headers are
supported for 5/3; the committed 9/7 profile is pinned by a four-tile Kakadu
RPCL/PLT stream at full and reduction-1 output. The explicit
`decodeLosslessPlanarUpsampled` boundary expands native planes using absolute
reference-grid registration; `decode-temp-jp2` interleaves them only for a
bounded three-component sRGB JP2 wrapper. `Info.color_space` preserves the
selected grayscale, sRGB, sYCC, CMYK, default-parameter CIELab, e-sRGB,
e-sYCC, or restricted-ICC interpretation. For sYCC,
`decode-temp-jp2` converts unsigned uniform 8/16-bit 4:4:4, 4:2:2, and 4:2:0
native planes directly through `color.syccToSrgb`. For sampled input with an
odd `XOsiz/YOsiz`, missing leading chroma positions use code zero and 4:2:0
retains OpenJPEG's two-row edge phase. Invalid component geometry remains
fail-closed.
CMYK, CIELab, e-sRGB, and e-sYCC remain native planar interpretations: strict
codestream decode is plane-exact, while `decode-temp-jp2` rejects them until a
target-format conversion/mapping is explicit. Sampled e-sYCC preserves the
same bounded 4:4:4/4:2:2/4:2:0 geometry as sYCC without applying the sYCC
matrix. CIELab currently accepts only the standard default encoding (no EP
fields); partial or non-default parameter blocks fail closed.
Explicit POC in the main or first
tile-part header may compose LRCP, RLCP, RPCL, PCRL, and CPRL intervals when
the schedule covers every component-local packet exactly once. Sampled encode
covers single- and multi-tile RPCL with inline
PLT/PLT-less, PPT, or PPM headers, all with SOP/EPH framing and one or more
untargeted layers. Mixed-precision sampled multi-tile output fails closed.

Primary public functions:

- `encodeLosslessGrayWithOptions(allocator, input, options)`
- `decodeLosslessGray(allocator, codestream)`
- `decodeLosslessGrayWithOptions(allocator, codestream, options)`
- `decodeLosslessGrayWithOptionsProfiled(allocator, codestream, options, timings)`
- `wrapRgbCodestream(allocator, input, codestream)`
- `wrapRgbCodestreamHeader(allocator, input, codestream)` (the file's bytes
  before the codestream, for writing the codestream without a copy)
- `wrapGrayCodestream(allocator, input, codestream)`
- `wrapPlanarCodestream(allocator, planes, icc, codestream)`
- `wrapPlanarAlphaCodestream(allocator, planes, alpha_mode, icc, codestream)`
- `wrapPaletteCodestream(allocator, indexed, palette, codestream)`
- `parseInfo(allocator, bytes)`
- `extractCodestream(allocator, bytes)`
- `extractIccProfile(allocator, bytes)`
- `extractPalette(allocator, bytes)`

The supported box profile is intentionally narrow: signature box first, `ftyp`
second with `jp2 ` compatibility, a basic `jp2h` containing first `ihdr` and
enumerated CMYK (12), default-parameter CIELab (14), sRGB (16), grayscale (17),
bounded sYCC (18), e-sRGB (20), or bounded e-sYCC (24) `colr`, and one
contiguous `jp2c` codestream. The reader accepts bounded unsigned one- through
four-component metadata at any uniform depth of 1..16 bits (`ihdr` BPC);
`decode-temp-jp2` writes depths other than 8 and 16 as packed TIFF samples
(`BitsPerSample` = N, MSB-first, rows padded to a byte), the layout libtiff and
`kdu_expand` produce. A variable-BPC `ihdr` plus `BPCC` may describe a
bounded mixture of unsigned 8/16-bit component precisions and is checked
component-by-component against SIZ. Two additional bounded extensions are a
palette layout with
one index component, three uniform unsigned 8/16-bit `pclr` columns, and
explicit `cmap` records to sRGB output channels; and 2/4-component
gray+alpha/RGBA layouts whose final plane has complete Typ 1/2, Asoc 0 `cdef`
semantics; the lone colour channel of a gray+alpha layout may carry Asoc 0
("the whole image", ISO I.5.3.6) as Kakadu writes it, or Asoc 1. `Info.alpha_mode` preserves whether that plane is unassociated or
associated. Reversible RGBA with RCT on the colour channels (what
`kdu_compress` writes for an RGBA TIFF) decodes on single- and multi-tile
grids, at full or reduced resolution, and a partial decode (a quality-layer
prefix or a reduction) saturates to the component range as it does for plain
RGB. Irreversible RGBA, with ICT over the colour channels and the same
independent alpha plane, decodes on the same grids; its planes carry the usual
lossy 9/7 reference spread. A Maxshift `RGN` marker is accepted in the main
header or a first tile-part header, with its length, component index, and
style checked; the codestream decoder applies the shift. Signed/mixed palettes, arbitrary auxiliary-channel mappings, and
JPX-only features fail closed. The writers require non-empty
dimensions, 8/16 bit depth, matching sample counts, codestream/JP2 shape
agreement, and no MCT for one component. `wrapGrayCodestream` accepts only
BlackIsZero-normalized samples; WhiteIsZero must be explicitly inverted before
codestream encoding. `Palette.expand` validates every index before copying an
interleaved RGB triplet, and reports `PaletteIndexOutOfRange` on malformed data.
`wrapPlanarAlphaCodestream` requires alpha to be the final plane. Gray+alpha
must use no MCT; RGBA accepts either no MCT or reversible MCT=1, interpreted as
RCT over RGB only with alpha independent. TIFF ExtraSamples input/output is
connected to both profiles.

`Metadata`, `OwnedMetadata`, `attachMetadata`, and `extractMetadata` provide a
checked byte-preserving carrier for EXIF, XMP, and IPTC. EXIF is a standalone
classic-TIFF stream without the JPEG `Exif\0\0` identifier, XMP is one nonempty
NUL-free UTF-8 XML packet, and IPTC is one or more complete IIM datasets.
Canonical writer UUIDs are `JpgTiffExif->JP2`,
`be7acfcb-97a9-42e8-9c71-999491e3afac`, and
`33c7a4d2-b81d-4723-a0ba-f1a3e097ad38`; extraction also accepts the deployed
Adobe EXIF and alternate IPTC identifiers. Boxes are inserted immediately
before `jp2c`; existing managed UUIDs and duplicate families fail closed.
Unknown UUID boxes remain opaque. This API does not interpret metadata values
or restore them into TIFF output.

TIFF tag 34675 is stored as owned RGB, grayscale, or alpha image metadata;
wrappers write a JP2 restricted ICC `colr` box when present, `parseInfo`
reports ICC presence and profile byte count, and `extractIccProfile` returns an
owned copy of the profile payload. Default decode treats profiles as opaque and
preserves them without transforming samples. `decode-temp-jp2
--convert-to-srgb` opts into the separate `src/icc.zig` matrix/TRC converter
for full-resolution three-component restricted-ICC JP2 input. It supports ICC
v2/v4 RGB input, display, or colour-space profiles with PCSXYZ matrix columns
and curve/parametric TRCs; LUT profiles and broader colour management remain
fail-closed. Successful conversion emits sRGB samples and does not attach the
source profile to the output TIFF.

## `src/t2.zig`

Primary public types:

- `PacketHeaderWriter`
- `PacketHeaderReader`
- `TagTreeEncoder`
- `TagTreeDecoder`
- `PacketBlock`
- `PacketBlockLocation`
- `CodeBlockGrid`
- `CodeBlockPacketState`
- `LayerTruncation`
- `LayerPacketBlock`
- `EncodedLayerBlock`
- `PrecinctPacketWriterState`
- `PrecinctPacketReaderState`

Primary public functions:

- `layerContribution(previous, current)`
- `packetBlockForLayer(location, nominal_bitplanes, encoded_bitplanes, previous, current)`
- `layerPayloadSlice(bytes, previous, current)`
- `bandResolutionIndex(levels, band)`
- `codeBlockPacketRect(block)`
- `codeBlockIntersectsRpclPacket(plan, packet, levels, bands, block)`
- `collectRpclCodeBlockIndexes(allocator, plan, packet, levels, bands, blocks)`
- `layerPacketBlockFor(encoded, layer_index)`
- `layerPacketBlocksForIndexes(allocator, encoded_blocks, indexes, layer_index)`
- `appendRpclPacketForIndexes(state, allocator, out, packet, expected_resolution, expected_component, expected_precinct, encoded_blocks, indexes)`
- `appendPrecinctLayerPacket(...)`
- `readPrecinctLayerPacket(...)`
- `zeroBitPlaneCount(nominal_bitplanes, encoded_bitplanes)`

Usage pattern for the new RPCL bridge:

1. Build an array of `EncodedLayerBlock` for one precinct in tag-tree leaf order.
2. Initialize `PrecinctPacketWriterState.initForEncodedBlocks`.
3. Use `collectRpclCodeBlockIndexes` to select packet-relevant code-blocks.
4. Use `appendRpclPacketForIndexes` for each layer packet.
5. Keep the writer state alive across layers for the same precinct.

The RPCL writer/reader state is intentionally strict: it tracks the configured
layer count, next layer, next sequence, precinct coordinates, tag-tree lows and
known-node state, `numlenbits`, and cumulative pass/byte deltas.
`readRpclPacket` consumes exactly one packet slice and rejects trailing bytes.

## `src/packet_plan.zig`

Primary public types:

- `Precinct`
- `Rect`
- `Resolution`
- `Plan`
- `Packet`
- `RpclIterator`
- `LrcpIterator`
- `RlcpIterator`

Primary public functions:

- `rpclSingleTile(width, height, levels, components, layers, precincts)`
- `rpclPacketAt(plan, components, layers, sequence)`
- `precinctRect(plan, resolution_index, precinct_index)`
- `rectsIntersect(a, b)`

`RpclIterator` emits packets in resolution, precinct, component, layer order.
The non-RPCL progression orders are implemented as stream-order permutations
over the same packet body model: LRCP, RLCP, PCRL, and CPRL build deterministic
packet sequences for the writer and strict reader, then catalog entries are
reordered back to the internal RPCL grouping used by downstream reconstruction.
Future progression/tile-part combinations must still stay fail-closed until
their packet writer, strict reader, packet-state lifetime, corruption tests, and
interop gates exist.

## `src/ebcot.zig`

Primary public types:

- `PassKind`
- `Context`
- `SymbolKind`
- `Symbol`
- `Pass`
- `CodeBlockPassPayload`
- `EncodedBlock`
- `CodeBlockSegment`
- `CodeBlockStyle`
- `EncodedBlockView`
- `BlockScratch`
- `DirectBlockScratch`

Primary public functions:

- `encodeBlock(allocator, plane, stride, rect)`
- `encodeBlockScratch(scratch, plane, stride, rect)`
- `encodeSymbolsMq(allocator, symbols)`
- `decodeSymbolBitsMq(allocator, bytes, symbol_count, symbols)`
- `encodeCodeBlockSegment(allocator, plane, stride, rect)`
- `encodeCodeBlockSegmentContinuous(allocator, plane, stride, rect)`
- `encodeCodeBlockSegmentDirect(allocator, plane, stride, rect)`
- `encodeCodeBlockSegmentDirectScratch(scratch, plane, stride, rect)`
- `encodeBlockSymbolsSegment(allocator, block)`
- `decodeCodeBlockSegmentBits(allocator, segment, symbols)`
- `decodeCodeBlockSegmentCoefficients(allocator, segment, width, height)`
- `decodeCodeBlockPayloadContinuousInferred(allocator, bitplanes, pass_count, bytes, width, height)`
- `decodeCodeBlockSegmentCoefficientsPartial(allocator, segment, width, height)`
- `decodeCodeBlockSegmentCoefficientsContinuousPartial(allocator, segment, width, height)`

`CodeBlockSegment` carries MQ bytes plus per-pass byte offsets and cumulative
truncation points. It is the bridge from T1 work into T2 packet payloads.
`decodeCodeBlockSegmentCoefficients` reconstructs a single current-model
code-block from those MQ pass payloads without using the old private bitplane
payload; the partial variant decodes complete coding-pass prefixes from quality
layer truncation points for strict ISO packet validation.
The current codestream path uses continuous MQ code-block segments for quality
layers. The symbol oracle and direct MQ path remain useful test and comparison
surfaces, and share SIMD-aware block-stat scanning so bitplane and non-zero
metadata stay aligned across portable, AVX2-width, and NEON-width builds.

The direct ISO-MQ path is the default T1 backend. Cleanup run mode, directional
sign prediction contexts, refined magnitude-refinement contexts, direct MQ
emission, BYPASS raw segments, and terminated codeword segment metadata are
covered by oracle tests. All six Part 1 code-block style bits and every style
byte `0x00..0x3f` are public on the documented ISO-MQ path: BYPASS, RESET,
TERMALL, vertical causal, predictable termination, segmentation symbols, and
their combinations carry segment/style metadata through strict T2/T1 decode.
Representative single- and multi-tile combinations are pixel-exact through
OpenJPEG, Grok, and Kakadu. The inferred continuous-payload helper remains a
narrow internal API and rejects TERMALL when pass byte lengths are unavailable;
the legacy MQ backend also keeps its separate fail-closed envelope.

## `src/rate_alloc.zig`

Primary public types:

- `Block`
- `PcrdBlock`
- `Truncation`

Primary public functions:

- `allocateEven(out, block)`
- `allocateFromCompressionRatios(out, block, rates)`
- `allocatePcrdPasses(allocator, blocks, layer_targets, out_passes)`

The allocator works on cumulative pass and byte targets. The legacy helpers
keep even and compression-ratio allocation available for tests, while the
current rate-driven path uses PCRD-style slope allocation over per-block
distortion metadata. The single-tile codestream layer charges measured packet
header overhead against non-final layer budgets, then T2 converts the chosen
cumulative points into per-layer deltas. Single- and multi-tile paths use one
global slope threshold across their active code-blocks; irreversible weights
remove the subband gain before applying the 9/7 synthesis norm. The
profile-matched `tools/pcrd_psnr_ladder.ps1` diagnostic and in-tree exact PLT
prefix regression guard future allocator changes.

Rate-targeted T1 uses
`encodeCodeBlockSegmentDirectIsoScratchWithStyleAndDistortions` to return the
normal ISO-MQ segment while filling one exact distortion delta per coding pass.
The public no-rate encoder remains compile-time specialized without distortion
bookkeeping. The symbol-based `passDistortions` helper remains the test oracle
and fallback for terminated or legacy paths.

## `src/subband.zig`

Primary public types:

- `Kind`
- `Rect`
- `Band`
- `CodeBlock`

Primary public functions:

- `makeBands(allocator, width, height, levels)`
- `makeCodeBlocks(allocator, bands, block_width, block_height)`

Subband rectangles are currently used both for temporary payload ordering and
for RPCL packet selection.

## Stability Notes

- Public module functions are still internal project APIs, not a committed
  external library contract.
- Error behavior should remain fail-closed for unsupported JPEG2000 profiles.
- Existing tests are the best source of intended behavior for edge cases.
- Interop and benchmark updates should report z2000, Grok, OpenJPEG, and Kakadu
  encode/decode time, output bytes, strict reader status, and roundtrip
  correctness for single-thread and multi-thread runs.
