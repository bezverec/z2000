# Roadmap

This is the strategic plan for z2000. The exact execution order lives in
[`next_steps.md`](next_steps.md); the measured performance campaign lives in
[`optimization_plan.md`](optimization_plan.md). Completed feature campaigns
are preserved under `archive/`.

## Current Baseline

The two project scorecards are 100/100 for their explicitly bounded targets.
That does **not** mean every JPEG2000 Part 1 profile or JPX feature exists.
The production baseline is a strict, fail-closed codec family with tested
lossless and lossy RGB paths, real T1/T2 payloads, quality layers, all five
progression orders, bounded tile-part divisions, multi-tile support, code-block
style coverage, JP2 wrapping, strict foreign decode, and reference-decoder
interop. See [`iso_coverage.md`](iso_coverage.md) for the exact envelope.

The component-generic campaign has additionally landed grayscale, bounded
palette and alpha layouts, mixed 8/16-bit planar precision, and native-plane
decode for bounded RPCL/no-MCT/reversible-5/3 component subsampling. F3b now
includes component-local packet/T1/DWT geometry, PLT and PLT-less streams,
independent image/tile-partition origins, multi-tile assembly, complete POC
schedules using all five progression orders, sampled PPT and PPM with SOP/EPH
coverage, and explicit origin-anchored reference-grid
upsampling for bounded sRGB JP2-to-TIFF output. The matching single-tile
reversible writer emits canonical sampled RPCL or checked POC schedules on
single- and multi-tile grids
with inline PLT/PLT-less, PPT, or PPM packet headers, plus SOP/EPH and one or
more quality layers. OpenJPEG, Grok, and Kakadu reproduce the tested component
data.

## Rules For Promotion

- Unsupported payload behavior fails closed; metadata parsing alone never
  unlocks an encode/decode profile.
- A profile becomes public only after writer/reader symmetry or a deliberate
  decode-only contract, malformed-input tests, and deterministic threading.
- Interop gates use z2000 strict decode plus OpenJPEG, Grok, and Kakadu where
  the reference tool supports the profile. Validators are useful evidence,
  not an absolute source of truth.
- Performance changes are kept only when profile-matched measurements improve
  without changing pixels, packet semantics, safety, or determinism.
- Native component planes remain the codec boundary. Upsampling, colour
  conversion, alpha interpretation, and metadata mapping stay explicit in the
  conversion/container layer.

## Strategic Sequence

### 1. Maintain F3 Component Layout Breadth

The bounded F3 campaign is complete. Distinct tile-partition origins have an
independent Kakadu fixture and bidirectional exact interop; reordered sampled
POC and the multi-tile diagnostic packet catalog share production decode's
component-local topology. Keep sampled MCT and irreversible combinations closed
unless their transform and registration semantics are explicit; bounded
sampled no-MCT 9/7 native-plane decode is the documented exception.

### 2. Colour And ICC

Preserve ICC profiles byte-for-byte as today and keep optional colour
conversion as a separate tool-layer operation. The first bounded slice now
recognizes sYCC and converts unsigned 8/16-bit 4:4:4 plus 4:2:2/4:2:0 input to
sRGB, including the pinned odd-origin OpenJPEG edge phase. Aligned Kakadu
fixtures match OpenJPEG and Grok rasters; an odd-origin Kakadu codestream
matches the complete OpenJPEG reference raster. A separate,
opt-in tool-layer path now converts bounded ICC v2/v4 RGB matrix/TRC profiles;
official eciRGB v2 and CC0 Adobe RGB-compatible fixtures match LittleCMS
reference vectors. The signalling-first slice now recognizes and emits native
CMYK, default-parameter CIELab, e-sRGB, and e-sYCC planes without conversion;
sampled e-sYCC preserves bounded YCC geometry. Follow with explicit display
conversion, monochrome refinements, and palette breadth. Never silently
reinterpret component samples from codestream metadata alone.

### 3. Format Front Ends And Metadata

The bounded 24/32-bit BI_RGB BMP adapter is complete with checked row/storage
semantics, fail-closed malformed coverage, CLI/batch dispatch, and an
independent ImageMagick oracle. The non-interlaced PNG adapter is likewise
complete for all standard color types/bit depths, `PLTE`/`tRNS`, filters,
CRC/zlib validation, CLI/batch, mutation sweeps, and independent pixel oracles.
The 8-bit baseline sequential JPEG adapter is complete for gray and JFIF
4:4:4/4:2:2/4:2:0 with Huffman/DCT/restart decoding, strict malformed gates,
CLI/batch, and independent ImageMagick/OpenJPEG/Grok evidence. The bounded
LinearRaw DNG adapter now covers uncompressed chunky 8/16-bit RGB,
normalization, camera-to-PCS ICC signalling, CLI/batch, mutation gates, and
OpenJPEG/Grok interop. The bounded OpenEXR adapter now covers normalized
finite `[0,1]` HALF RGB in one uncompressed scanline part, explicit
chromaticities, CLI/batch, mutation gates, and independent interop. HDR,
negative, compressed, tiled, multipart/deep, alpha/arbitrary-channel, and
metadata-bearing EXR remain future boundaries. The first explicit metadata
mapping is complete: bounded JPEG Exif/XMP APP1 and Photoshop APP13 IPTC-IIM
payloads map byte-for-byte into checked JP2 UUID boxes. Continue with extended
XMP, broader source ingestion, semantic mapping, and JP2-to-output restoration;
CFA/demosaicing and broader RAW profiles stay separate. Evaluate depths above
16 bits only after the internal sample carrier and each source format have
checked semantics.

### 4. Performance And Scale

Continue separate 5/3 lossless and 9/7 lossy campaigns. At `v0.2.0-rc.6`
(the last Part 1 benchmark checkpoint; rc.7 only shaved about 1 ms off the
threaded lossless encode)
z2000 encodes as fast as Kakadu 8.4.1 at one thread and decodes 15-22%
faster, and is ahead of OpenJPEG and Grok everywhere; at 20 threads it
takes 1.17x Kakadu's time to encode and 1.09x to decode. Tier-1 is already
faster per symbol than Kakadu's, so the remaining gap is the stages around
it that are not overlapped (about 18 ms of the encode against about 9 ms);
a row-pipelined front end that feeds Tier-1 band by band is the next large
step there, with an uncertain return. Portable Zig vectors remain the default SIMD abstraction;
AVX2, AVX-512, NEON, and RVV must share scalar-oracle tests. The long-term goal
is to exceed Grok and then Kakadu without relaxing correctness or safety.

### 5. Release Readiness

Keep prereleases intentional rather than commit-triggered. Prefer locally
assembled and verified release archives so the RISC-V functional gate does not
consume hosted Actions minutes. A release candidate still requires Windows,
Linux, and RISC-V evidence, and macOS evidence for any macOS archive it ships
(`v0.2.0-rc.3` to `v0.2.0-rc.7` shipped none because no macOS build could be tested), the full corruption suite, deterministic
threaded output, current four-codec interop, documented CLI/API boundaries, and
reproducible benchmark provenance. The detailed policy is in
[`versioning.md`](versioning.md).

### 6. HTJ2K (Part 15) For The 0.3.0 Line

[ITU-T T.814 | ISO/IEC 15444-15](https://www.itu.int/rec/T-REC-T.814/en)
replaces only the Part 1 block coder: the HT coder codes all magnitude
bit-planes above a chosen one in a single Cleanup pass of 2x2 quads, from
three loosely coupled byte-streams (raw MagSgn bits, MEL run lengths, and
context VLC codes for significance and exponent bounds), plus at most one
SigProp and one MagRef refinement pass, all without arithmetic coding.
WG1's primer ([N87018](https://ds.jpeg.org/whitepapers/jpeg-htj2k-whitepaper.pdf))
measures about 10x the Part 1 throughput at professional rates and about 30x
lossless, for 5-10% larger files and no quality scalability; transcoding
between HT and Part 1 blocks is lossless in the quantized domain. DWT, MCT,
quantization, tiles, precincts, packets, progression orders, resolution
reduction, and regions are unchanged, so z2000's Tier-2, transform, and
threading stack carries over. HT gives no speed-up for existing Part 1
archives; it serves new HT content and transcoding.

Order, each step under the normal slice gates:

1. Signalling: a Part 15 CAP fails closed as unsupported (done, 2026-10-27);
   Ccap15, CPF, and the HT bits of SPcod/SPcoc are parsed and checked
   against each other (done, 2026-10-28), with MIXED tile-components still
   closed.
2. HT block decoder: Cleanup (MEL, CxtVLC tables of Annex C, U-VLC, MagSgn),
   SigProp, MagRef, and the Annex B packet rules (HT segments, placeholder
   passes, Lblock). Done, 2026-10-28, for HTONLY/HTDECLARED SINGLEHT
   streams: all 37 non-MIXED WG1 HT conformance streams decode (lossless
   transcodes against their T.803 originals' references, B-limited ones
   against Kakadu 8.4.1 and Grok 20.4.19), and so do the codestreams of the
   20 WG1 JPH files. OpenJPEG 2.5.4 fails on most multi-layer transcodes,
   so it is no oracle here. Decode speed, 2026-11-12: the block decoder
   reads its MagSgn and VLC bits from unstuffed copies without refills;
   the 2048x2048 RGB lossless image's `--timings` total went from 124 to
   103 ms at one thread (Tier-1 80 -> 58 ms) and from 37 to 36 ms at
   twenty. At one thread that is still well behind Kakadu 8.4.1 (67.6 ms
   wall on 2026-10-28): about 44 ms of pure block decoding, 9 ms of first
   touches of the coefficient planes, and the 12 ms 5/3 synthesis (24
   before its two-sweep rewrite, 2026-11-12; the whole decode 92 ms). At
   twenty threads the decode takes 21.6 ms (`--timings`) since the
   coefficient planes are faulted in run by run before Tier-1. Wall time
   with TIFF output against Kakadu 8.4.1 (`benchmarks.md`, 2026-11-12):
   lossless 97.9 against 94.3 ms at one thread and 41.9 against 57.9 at
   twenty; 9/7 108.4 against 91.7 and 43.5 against 54.8 (`23f4ec5`). What
   is left is the one-thread 9/7 decode.
3. JPH file format: the `jph ` brand and parametrized (H.273) colour.
   Done, 2026-10-28: 16 of the 20 WG1 JPH files render through the JP2
   path; a channel-reordering `cdef` and an unspecified colour space stay
   closed, as for JP2.
4. HT block encoder: lossless first (one Cleanup pass at bit-plane 0), then
   quantization-driven lossy, then `--rates` through complexity control
   (two HT sets generated, at most three passes kept per block). Lossless
   done, 2026-10-28: `--ht` on every raster and wide writer; Kakadu 8.4.1,
   Grok 20.4.19, and OpenJPEG 2.5.4 decode the output exactly, at Kakadu's
   file size. Quantization-driven lossy done, 2026-10-28: `--ht` with the
   9/7 transform codes each quantized band whole (HTIRV, Ccap15 bit 5);
   Kakadu, OpenJPEG, and z2000 decode it exactly as the Part 1 stream of
   the same quantization; `--qstep` (Kakadu's `Qstep`) sets its quality.
   `--rates` done, 2026-10-28: every block offers an HT set at each cleanup
   plane with its SigProp and MagRef passes, one slope threshold picks a
   set and its passes per block for the final rate (SINGLEHT), and earlier
   layers take passes of that set; Kakadu and Grok decode it exactly as
   z2000 does. Each block's plane is estimated and three sets around it
   coded (the encode 5x a lossless one at one thread, 3x at twenty).
5. Later: MIXED and MULTIHT streams and lossless JP2 <-> JPH transcoding,
   which z2000 can do at the quantized-sample level with both block coders.
   MIXED done, 2026-10-28 (all 40 WG1 HT streams decode).

## Path To A General-Purpose Part 1 Codec

The next product target is a general-purpose JPEG 2000 Part 1 codestream and
JP2 codec, not an attempt to claim the entire JPEG 2000 family at once. Part 1
defines the core codestream and JP2 file format; JPX/Part 2 and HTJ2K/Part 15
are separate standards and therefore separate programs (HTJ2K is section 6
above). The target is
grounded in the [T.800 marker and syntax inventory](https://www.itu.int/dms_pubrec/itu-t/rec/t/T-REC-T.800-201906-S%21%21TOC-HTM-E.htm),
the [JPEG 2000 standards overview](https://jpeg.org/jpeg2000/index.html), and
the [Part 4 conformance framework](https://www.iso.org/standard/85636.html).

Decode breadth comes first because accepting independent codestreams exposes
format assumptions earlier than adding writer switches. Encode support follows
only after the matching decoder and conformance evidence exist. The current
bounded scorecards remain frozen evidence for their defined profiles; a new
broad Part 1 matrix will track each capability independently as parsed,
decoded, encoded, malformed-tested, and independently reproduced.

| Phase | Deliverable | Promotion evidence |
| --- | --- | --- |
| G0 | Capability matrix, licensed corpus manifest, differential runner, and Part 4 test integration | Every claimed row has a pinned input, expected result, malformed cases, and provenance |
| G1 | Generic integer component/sample model | Part 1-legal signedness, precision, component counts, and mixed sampling decode without an RGB/u16 assumption |
| G2 | General coding-style and quantization overrides | Divergent `COC`/`QCC` plus main- and tile-header `COD`/`QCD`/`COC`/`QCC` combinations reconstruct independently |
| G3 | Remaining Part 1 marker, tile-part, packet, and ROI breadth | `RGN` Maxshift, `CRG`, `PLM`, applicable `CAP`/`PRF`, legal `POC`/`PPM`/`PPT`, and non-trivial tile-part schedules pass strict decode and corruption gates |
| G4 | Scalable, selective, and bounded-memory decode | Layer, resolution, tile, and region selection plus incremental input/output produce the same requested samples as full decode |
| G5 | General Part 1 encoder | Generic components, per-component styles, ROI, tile-part scheduling, and practical rate/quality control round-trip through independent codecs |
| G6 | General JP2 tool surface | Raw codestream and JP2 workflows, legal palette/channel/colour/resolution mappings, and checked metadata preservation work without assuming sRGB |
| G7 | 1.0 conformance and hardening gate | Part 4 evidence, fuzz/corruption campaigns, resource limits, deterministic cross-platform builds, stable API/CLI, and no unresolved claimed-row discrepancy |

### Current Completion Estimate

As of 2026-10-23, the general-purpose G0-G7 program is estimated at **about
65% complete**, with an uncertainty of roughly **+/- 8 percentage points**.
This is a planning estimate, not a conformance score. It gives every phase
equal weight because the remaining effort is too uncertain for a more precise
cost model; the headline is the rounded mean of the phase estimates below.
The decode-first foundation G0-G4 is approximately **75% complete** by the same
method. Neither number changes the bounded 100/100 scorecards.

| Phase | Estimate | Evidence already landed | Largest remaining work |
| --- | ---: | --- | --- |
| G0 | 85% | Manifest, differential runner, 146 cases, all 16 T.803 profile-0 and all 7 profile-1 streams decoding against their references (profile 1 against class-1 references for every component), optional assets run in release evidence | Map every claimed public profile, class-1 references for every component of the profile-0 streams |
| G1 | 86% | Dynamic native carrier, signed/mixed sampling, reversible payload decode at every Part 1 precision (1..38 bits, block-parallel i64 T1 and i64 5/3 beyond 29 bits or 31 bitplanes), the Part 1 maximum of 16384 components with two-byte selectors, native RCT and ICT, per-component 5/3 and 9/7 and other component-local coding on single- and multi-tile grids, 9/7 at every precision (f64 above 24 bits) | Remaining legacy-fixed assumptions, reduction beyond a shallow component's levels |
| G2 | 80% | Thirteen independent decode override slices through three-level main/tile/tile-component 5/3/9/7 precedence plus shared encoder/decoder B.7 geometry | Arbitrary PLT-less multipart PPM and broader packed combinations |
| G3 | 55% | Broad T1/T2 styles, progression, complete TLM ST/SP parsing with SOT reconciliation, POC including bounded sampled PPM composition, multipart foundations, bounded main/tile `RGN` Maxshift reconstruction, main-header `CRG` registration metadata with exact T.803 evidence, checked `PLM` decode over foreign Kakadu packet/T1 payloads, a shared raw/JP2 `Rsiz`/`CAP`/`PRF` syntax-consistency gate, and decode of every Part 1 profile in Table A.10 (Profile 0/1, cinema, broadcast, IMF) with T.803, Kakadu, and OpenJPEG evidence | Independently emitted PLM marker evidence, actual externally specified CAP/PRF payload profiles where relevant, PLM encode, POC emission for `P` divisions beyond the canonical PCRL sequence, and enforcing that each POC volume is declared before its first packet (the remaining A.6.6 rule; the rest is now checked against the T.800 text) |
| G4 | 70% | Direct resolution reduction, quality-layer-prefix, bounded row-major tile selection, single-/multi-tile reference-region selection whose intra-tile pruning reaches packet assembly, selected and reduced reference-grid upsampling, selected sampled sYCC conversion, push-based tile and band output sinks on every bounded decode shape with streaming bounded-TIFF conversion, plus T1 skipping, catalog compaction, and borrowed packet spans | Incremental codestream input, tile-local synthesis planes, and the remaining conversion layouts |
| G5 | 58% | Strong bounded multi-tile, progression, style, and rate-control encoder; a wide i64 encoder for any Part 1 component layout (16384 components, 1- to 38-bit mixed precision and signedness, subsampling, origins, CRG, per-component COC coding, Maxshift ROI with a ROI-first layer, R/L/C tile-parts, global PCRD rate targets) with tile grids, RCT, every progression, POC, and packed headers, byte-identical to the main and sampled encoders at 8/16 bits | Quality targets and overhead-charged byte targets, P tile-parts and tile-header schedules on the componentwise path, PLM encode, and streaming encode |
| G6 | 50% | Raw PGX/ZRAW, core JP2, bounded palette/alpha/colour/metadata workflows | General legal mappings, preservation rules, and representability diagnostics |
| G7 | 37% | Extensive corruption tests, deterministic builds, four-codec interop, cross-platform prerelease evidence assembled and tested locally, a defined clamping policy (every decode clamps to the component range) | Claimed Part 4 classes, wider fuzz/resource gates, API/CLI stability, clean 1.0 evidence |

These values should move only when a phase promotion criterion changes state,
not after every small fixture. The 2026-10-22 re-estimate rests on three such
changes: every T.803 profile-0 stream now decodes against its references with
optional assets in release evidence (G0); the native carrier reaches the Part 1
component maximum with RCT and per-component wavelets (G1); and the Part 1
profiles of Table A.10 decode with independent T.803, Kakadu, and OpenJPEG
evidence (G3). G7 moved for locally assembled, fully tested release archives
and an explicit exact-versus-lossy clamping rule. The CAP/PRF syntax-consistency gate deliberately does
not move G3 because it exposes no new decoded profile. The TLM width parser was
withheld for the same reason until `kdu_maketlm` supplied an independently
emitted alternate-width stream; that evidence has now landed, so the sub-slice
is complete even though the phase estimate is left for a maintainer to re-weigh.
This re-estimate gave G3 a small promotion because sampled PPM+POC exposed a
real decoded and emitted profile with complete packet identity, corruption, and
deterministic-output gates. It then withheld broader promotion until valid
independently emitted PLM, alternate-width TLM, and native PPM+POC evidence
landed, or an externally specified profile-signalling capability was implemented
through actual payload behavior.

Three of those withholding reasons have since been satisfied and the phase
estimate is deliberately left for a maintainer to re-weigh. `kdu_maketlm`
supplied the alternate-width TLM; `kdu_makeppm` supplied a multi-tile PPM
framing, with and without a Kakadu-written POC schedule; and general multipart
POC now decodes across arbitrary tile-part divisions, verified byte for byte
against Kakadu, OpenJPEG, and Grok. Independently emitted PLM remains open —
none of Kakadu, OpenJPEG, or Grok ships a PLM writer — as does confirming the
empirically derived POC semantics against the standard's own text. A
producer-diversity sweep over OpenJPEG and Grok added the corpus's first
non-Kakadu, non-CMYK decode entries and turned up one more narrow gate, now
open: a tile-level PLT covering all of a tile's parts decodes alongside the
per-tile-part PLT that Kakadu and OpenJPEG write.
G4 advances again because absolute reference-region selection now changes both
work scheduling and peak output allocation across multiple tiles, with exact
RGB/sampled/native reduced-crop oracles and fail-closed skipped-tile
validation. Extending the same selector to single-tile streams did not move the
estimate again, because it completes the public selector surface without
changing the work. Intra-tile code-block pruning does move it: a region now
changes which code blocks are entropy-decoded and which payload is
materialized, with exact full-decode-crop oracles for both transforms and
pinned materialized-byte reductions. Extending both selectors to reference-grid
upsampling, reduced upsampling, and the bounded sampled sYCC conversion closes
the output-layout gaps in that slice. The output end itself is now push-based:
every bounded decode shape hands each decoded tile — or, where replication
crosses a tile's own component window, each full-width tile-row band — to a
caller sink, each legacy whole-raster API is implemented as one sink over that
same loop so the shapes cannot diverge, and the bounded TIFF conversion path
writes every bounded layout — subsampled three-component, one-component,
gray+alpha, RGBA, and palette-expanded — through streaming writers with
byte-identical results. Incremental input and tile-local synthesis planes remain
substantial, so the G4 estimate is deliberately left where it is until a
maintainer re-weighs it. Note that a single-tile stream is one band, so the
benefit there is the unbuffered output file rather than an unbuffered raster;
bounding a large tile needs line-based T1 as well as banded synthesis, because
the `i32` coefficient plane dominates the `u16` output raster.

G0 evidence expansion and G1/G2/G4 implementation are active. The 2026-07-17
G0 foundation includes an unscored broad capability
matrix plus a provenance/checksum/oracle manifest and strict corpus runner.
Thirty-seven committed foreign-encoded streams cover sampled origins/POC and sampled
multi-tile no-MCT 9/7 reduction,
signed 8-bit single-/multi-tile, signed 20-bit, mixed signed 5/12/19-bit plus
8/16/20-bit, and independently sampled signed 7/13/23-bit
full/reduced native decode, four-component
CMYK, all T1 style bits, uniform COC/QCC, genuinely divergent ICT/9-7 QCC,
reversible component-local COC decomposition/precinct geometry, divergent
component block geometry/T1 style, reversible tile-local COD/QCD and COC/QCC
including resolution-part continuation, irreversible tile/component QCD/QCC,
mixed 5/3/9/7 component transforms with common and divergent geometry,
tile-local mixed 5/3/9/7 COD/QCD, full main/tile/tile-component transform
precedence, and padded multipart TLM; fifteen mutations pin malformed and unsupported
fail-closed behavior. The
official WG1 T.803 checkout is additionally pinned as a local-only corpus: all
16 profile-0 streams and 18 class-0 PGX references are checksummed. Eleven streams
pass their class-0 references and five pin expected fail-closed boundaries, for
a complete 60-entry result of 40 decode passes and 20 expected fail-closed
cases. The oracle represents component/reduction selectors, pre-/post-MCT
reference space,
signed 1..31-bit PGX data, peak error, and MSE. G0 remains open for independent
fixtures covering the remaining rows. G4 has started with a bounded
`DecodeOptions.quality_layer_limit` and `resolution_reduction` slice. Layer
selection validates the complete T2 progression and payload spans but
materializes and T1-decodes only the requested leading prefix; zero selects all
layers, an excessive limit fails closed, and explicit full-layer output equals
the default decode. Single- and multi-tile prefix results are deterministic
across worker counts, with retained/discarded payload accounting. Resolution
selection composes with `DecodeOptions.tile_index` and
`DecodeOptions.reference_region`: the bounded multi-tile RGB, planar, and
native paths allocate only the selected row-major tile or absolute reference
rectangle and schedule T1/DWT/MCT only for intersecting tiles, while Stage B
and stateful T2 audit the full tile-part grid. Edge-tile, cross-tile RGB, and
12-tile sampled/nonzero-origin oracles are exact at full and reduced
resolution, including native absolute component coordinates and 1/8-thread
determinism. Resolution
selection supports single-tile reversible 5/3 and
irreversible 9/7 decode stop synthesis at the requested DWT level and compact
the reduced grid. Interleaved RGB supports no MCT plus the transform-appropriate
RCT or ICT; 5/3 no-MCT also supports native planar/grayscale output, including
component-sampled planes with independent dimensions and nonzero registered
origins. The 9/7 path dequantizes only retained bands and uses checked
nearest-integer rounding plus precision saturation. Reduced RCT and ICT are
applied to the compact planes before output saturation. Packet headers remain fully validated,
but discarded detail subbands are now skipped before T1 entropy decode in both
sequential and parallel paths, with explicit skipped-block/byte timings. The
post-validation working catalog retains only selected subband payloads and
reports the retained/discarded byte split. Packet assembly receives the same
selection and never appends discarded bodies to its component-owned buffers;
the common single-tile inline path also borrows checked spans from the input
instead of owning a normalized packet-stream copy. SOP is validated and skipped
by span offset; EPH uses independently checked header/body spans. PPT/PPM retain
only decoded T2 headers in an auxiliary owned buffer and borrow their SOD
bodies. Common-grid multi-tile RCT/5/3 and ICT/9/7 now select and reconstruct
per tile, then assemble by reduced absolute tile boundaries; the odd-grid RCT
path has an exact manual oracle. Sampled multi-tile no-MCT 5/3 reduction now
uses component-local partial synthesis and reduced absolute assembly across
odd image/tile origins. Native-planar no-MCT 9/7 now reconstructs bounded
single-tile scalar-derived/expounded streams directly. A committed Kakadu
four-tile sampled no-MCT 9/7 stream now pins full and reduction-1 native
planes against six PGX references. A second Kakadu PLT-less stream supplies
the unchanged foreign packet bodies for inline/PPT/PPM full and reduced gates;
the PPT/PPM framing is a deterministic structural repack, not independent
encoder evidence. Remaining sampled colour-transform layouts are a later G4
gate. Class-1 all-component evaluation advances with G1/G2 decode breadth.

G1 now has its non-breaking carrier foundation plus the first payload slice: a
caller-limited SIZ inspector and dynamic `i64` planes preserve 1..38-bit
signed/unsigned metadata, while committed Kakadu signed 8-bit single- and
four-tile streams decode exactly at full and reduction-1 resolution through
bounded reversible no-MCT T1/DWT reconstruction and absolute native-grid
assembly. A five-component, four-tile Kakadu stream additionally matches ten
full/reduction-1 PGX references, and a 19-component four-tile stream now pins
the caller-limited native path beyond the former 16-slot strict bound.
An independent signed 20-bit Kakadu stream matches full and reduction-1
PGX output exactly, including both extrema. A mixed signed 8/16/20-bit Kakadu stream additionally matches all six
component/reduction references exactly, proving component-local precision
through T2/T1/DWT. A second mixed signed 5/12/19-bit stream matches all six
references exactly. A signed 29-bit four-tile Kakadu stream reaches the
31-magnitude-bitplane T1/HH boundary and matches full/reduction-1 PGX exactly;
checked `i64` inverse-lifting intermediates prevent `i32` overflow, while a
30-bit mutation stays fail-closed. The native payload contract is therefore
continuous across 1..29 bits. The native 5/3/no-MCT profile now also
reconstructs mixed signed 7/13/23-bit components on independent 1x1, 2x1, and
2x2 grids across four tiles, with
exact full/reduction-1 Kakadu PGX and ZRAW round-trip evidence. Caller limits and the
legacy four-component, unsigned 8/16-bit `u16` surface remain intact.
Precisions above 29 bits, and bands deeper than 31 bitplanes, now decode
through an i64 T1/5/3 carrier up to the Part 1 ceilings of 38 bits and 37
bitplanes; the same 29-bit fixture relabelled as 30 bits decodes identically
on that path. The first
dynamic strict-storage campaign has reached its documented exit: component
assembly, the public block catalog, component
packet plans, geometry/index state, RPCL indexes, strict metadata, and
persistent precinct groups, parallel job handles, and generic irreversible
working tables now own exact-length allocator-backed slices.
Metadata parsing is independently capped at the Part 1 maximum of 16384
components, with 19-, 257-, and 260-component storage, planning, SIZ, active
precinct-state, and full/reduced native regressions. Reversible native decode
is caller-limited through that metadata boundary; a direct 19-job regression also crosses the former runner
limit. Legacy colour and encode carriers remain intentionally narrower, so the
generic irreversible output is not yet a public high-component profile.
Further fixed-array removal belongs to the continuing G1 audit rather than the
next active implementation slice.
Part 1 samples are integers;
floating-point codestream samples and general multiple-component transforms
belong to extension work rather than being smuggled into this milestone.
Checked PGX exists for 8/16/32-bit storage. Canonical all-component ZRAW now
covers combinations that PGX, TIFF, or a display conversion cannot represent
faithfully, including signed mixed precision and divergent component grids.
PAM remains an optional bounded adapter for representable display-oriented
layouts, not an exact-native substitute.
The first G6 diagnostic surface now decodes one selected native component from
raw `.j2k`/`.j2c` directly to PGX through explicit, extension-inferred, or
non-recursive batch CLI syntax, with reduction and byte order kept explicit.
The second surface writes all native components to exact ZRAW through the same
dispatch forms and round-trips its self-describing metadata and payload.

G2 now has fourteen pinned slices. Genuinely component-specific
scalar-expounded QCC works in the bounded three-component ICT/9-7 profile at
full and reduced resolution. A reversible single-tile no-MCT Kakadu stream also
decodes component-local decomposition counts 3/2/1, component-sized precinct
lists, and matching QCD/QCC tables exactly at full resolution and reduction 1.
Its packet scheduling, T1 geometry, reduced-catalog compaction, and inverse DWT
all use effective component levels. A second reversible fixture combines
component-local 4x4/default, 8x8/RESET, and 4x16/CAUSAL+SEGMARK block profiles;
all six full/reduction references are exact. A separate Kakadu fixture
advertises a nominal component-local 64x8 block against 32x32 precincts and
pins exact B.7 effective clamping in both LL and detail subbands; changing only
the older fixture's COC while retaining its original packets remains malformed.
A four-tile reversible fixture additionally replaces main
NL=2/4x4/seven-band QCD on tile 1 with tile-local NL=1/8x8/four-band COD/QCD;
all six full/reduction references are exact and a transform change without
matching quantization fails closed. A second four-tile fixture keeps that main
profile but changes only tile 1 component 1 through first-part NL=1/8x8 COC
and four-band QCC;
tile-and-component-local packet/T1/DWT state is exact at both resolutions, and
reserved QCC style remains malformed. Common transform/quantization plus
RPCL resolution parts now preserve that first-part state across non-empty and
empty padding parts, with exact full/reduced output and a malformed repeated-
`TPsot` counterpart. Two additional Kakadu PLT-less sources retain the same
tile/component divergence while a deterministic structural repack moves only
their T2 headers: multipart PPT+PLT and one-part-per-tile PPM both match the
same six full/reduced PGX references and one/eight-thread output, with packed-
marker corruption failing closed. The packed framing itself is not claimed as
foreign-encoder output. A directly emitted four-tile no-MCT 9/7 stream now
layers tile QCD and component QCC scalar-expounded steps over the main QCD;
all six full/reduced Kakadu PGX references stay within peak 1/MSE 0.125 and a
reserved-`Sqcc` mutation fails closed. A single-tile Kakadu no-MCT stream now
keeps two components on reversible 5/3 while a COC/QCC pair selects
scalar-expounded 9/7 for component 1. The reversible planes are exact, the 9/7
plane stays within peak 1/MSE 0.0625 at full/reduced resolution, and a
transform/QCC mismatch fails closed. A second mixed-transform stream removes
the equal-geometry constraint: the 9/7 component also changes to NL=2, 8x8
blocks, and 16x16 precincts while the 5/3 components retain NL=3, 4x4, and
32x32. All six full/reduced planes are exact and a mismatched QCC remains
closed. A directly emitted four-tile stream now retains reversible main
COD/QCD while tile 1 switches through tile-header COD/QCD to
scalar-expounded 9/7; all six full/reduced Kakadu planes stay within peak 1
and a transform/QCD mismatch fails closed. The thirteenth slice opens
encoder-side B.7 clamping across bounded lossless RGB, planar, sampled, and
multi-tile front ends: one T2-owned calculation derives each effective block
partition for T1, packet selection, and tag-tree geometry while COD preserves
the nominal size. Single-/multi-tile and sampled roundtrips are exact and a
live 64x64-block/64x64-precinct JP2 is pixel-exact through OpenJPEG, Grok, and
Kakadu. The fourteenth slice proves all three override levels in one directly
emitted four-tile Kakadu stream: reversible main COD/QCD, irreversible tile 1
COD/QCD, then reversible tile 1 component 1 COC/QCC. All six full/reduced PGX
planes pass, one/eight-thread output agrees, and QCC reassignment fails before
packet reconstruction. A follow-up G2/G3 slice now derives PLT-less multipart
PPM packet counts from checked `Nppm`/`Psot` boundaries and final tile-plan
accounting without POC; packed TLM/POC combinations remain G3.
Together with G3 they replace the
remaining byte-redundant/uniform shortcuts with real component- and tile-local
semantics. Unknown or profile-inapplicable
markers must be validated deliberately, not blindly ignored. Packet indexing
created here becomes the basis for G4 random access instead of a second packet
parser.

G4 is part of codec completeness, not only an optimization campaign. Its first
bounded reduced-resolution synthesis, T1-selection, and post-validation
catalog-compaction slice has landed, and component assembly no longer creates
a complete-payload duplicate. The common unframed inline packet catalog is now
span-backed, including SOP/EPH framing; PPT/PPM use auxiliary header storage and
borrowed bodies rather than a full normalized stream. Reduced single-tile 5/3
and 9/7 now share the same selection and partial-synthesis path, including
no-MCT, RCT, and ICT output; 9/7 additionally performs selective
dequantization. Sampled no-MCT 5/3 now reconstructs each native component grid
directly across single- and multi-tile inline, PPT, and PPM headers. Multi-tile
assembly reduces each tile-component's absolute sampled bounds independently.
Native-planar no-MCT 9/7 covers bounded single-tile and sampled multi-tile
decode, with the latter independently reference-relative through Kakadu.
Remaining sampled colour-transform layouts are a later functional gate;
common-grid multi-tile RCT/ICT and bounded uniform sampled RCT selection have
landed. Cross-tile reference-region output now retains only intersecting tile
bodies and allocates only the requested reduced crop, and single-tile streams
accept the same absolute selector through a shared component-local crop. Inside
every decoded tile, code blocks outside the window's synthesis support skip both
T1 and payload materialization, under exact windows pinned by an offset
sweep over 5/3 and ICT/9-7 streams. Reference-grid upsampling accepts the same
selectors and resolution reduction, and the bounded sampled sYCC display
conversion accepts them through a chroma-aligned decode window; both widen their
source window so absolute component phase survives. Decoded output is handed to
caller sinks per tile or per tile-row band instead of being assembled into a
whole raster, and the bounded TIFF conversion path consumes that directly. A
large tile still runs a full inverse DWT into a full-tile plane and codestream
input is still read whole, so the input end is not incremental yet.
Performance work continues in parallel, but no throughput result substitutes
for the phase evidence above.

G7 is an evidence gate, not a promise of third-party certification. A 1.0
release may claim only the conformance classes and matrix rows actually run;
formal certification must remain distinct from internal test success.

## Still Outside The Bounded Baseline Today

- generic irreversible high-component output, and encoder controls for the
  native component model,
  remaining under G1/G7;
- broader divergent component/tile coding-style combinations, remaining Part 1
  ROI/registration markers, broad tile-part schedules, and selective decode,
  planned under G2-G4;
- automatic colour conversion beyond bounded sYCC 4:4:4/4:2:2/4:2:0;
- tiled/compressed TIFF variants and broad camera-RAW workflows;
- unchecked architecture-specific fast paths.

JPX composition and other Part 2-only box/codestream extensions, arbitrary
multiple-component transforms, floating-point extensions, MJ2, JPM, and JPIP
remain outside the Part 1/JP2 1.0 target. Each needs its own scope, corpus,
interoperability matrix, and release claim after G7. HTJ2K/Part 15 is a
separate program as well, planned for the 0.3.0 line (section 6).
