# Part 1 Corpus Gate

The broad JPEG 2000 Part 1 readiness gate is driven by
[`src/testdata/part1-corpus.json`](../src/testdata/part1-corpus.json). It is
separate from the two completed bounded scorecards: a corpus pass proves only
the rows and profiles named by its entries.

Run the committed corpus with the production strict decoder:

```sh
zig build part1-corpus
```

Measured behaviour of the reference implementations that supply these
fixtures — what they cannot emit, where they disagree with each other or with
themselves, and how much lossy reconstruction spread to expect — is collected in
[`reference_tools.md`](reference_tools.md).

The runner verifies the SHA-256 of every input before extraction or mutation.
JP2 entries first pass strict container metadata validation. Each manifest
entry then selects the production `planar` or `interleaved_rgb` strict decoder
and reports these outcomes separately:

- `decode-pass` — decode succeeded and the canonical native-plane hash or
  declared PGX reference/tolerance oracle matches;
- `expected-fail-closed` — the declared unsupported profile returned the exact
  expected error;
- `unexpected-acceptance` — an expected unsupported profile decoded;
- `mismatch` — input, error, or native samples differ from the manifest;
- `skipped` — an optional local corpus root is unavailable.

Any unexpected acceptance or mismatch fails the command. Add
`-- --require-optional` when a release or conformance run must also fail if an
optional local corpus is unavailable.

## Official T.803 Profile-0 Corpus

The optional Part 4 layer is pinned to the
[official WG1 corpus](https://gitlab.com/wg1/htj2k-codestreams/-/tree/master)
commit `f6b9ede094a0bd6e1e0427e12721e3f3ee1b704b`. Its files are not copied into
this repository: `COPYRIGHT.txt` grants their use for JPEG 2000 standards
conformance/testing and requires retention of its notice, so the checkout
stays local under the ignored `.zig-cache` tree.

Set up the pinned checkout and run every optional entry in PowerShell:

```powershell
.\tools\setup_part1_corpus.ps1
$env:Z2000_PART4_ROOT = (Resolve-Path .zig-cache\part4\htj2k-codestreams).Path
zig build part1-corpus -- --require-optional
```

The 2026-10-27 gate (the `v0.2.0-rc.7` release run, as for rc.4 to rc.6) contains 146 entries:
123 committed entries plus all 23 optional T.803 inputs, the 16 profile-0
and the 7 profile-1 streams, and **all 23 T.803 inputs pass**. Every input
and every declared reference is independently checksummed. `p0_13` is checked
against its class-1 references for components 0 to 3, because its class-0
reference holds component 1's value in z2000, OpenJPEG, and Kakadu alike; the
other fifteen profile-0 streams use their class-0 references, and the
profile-1 streams their class-1 references for every component. With the
optional root present the result is 127 decode passes, 19 expected
fail-closed cases, zero mismatches, and zero skips; without it, 104 passes,
19 expected fail-closed cases, and 23 skips. The paragraphs below record how each stream was promoted; the
history up to 2026-07-26, when ten passed, comes first.

Since 2026-10-28 (`main`, the 0.3.0 line) the manifest also holds the
same checkout's 40 HTJ2K codestreams (`htj2k_bsets_profile0/1`, Kakadu
`kdu_transcode` outputs of the T.803 streams at several magnitude bounds B)
and three committed Kakadu HT fixtures; then the checkout's 20 JPH files
(`testfiles_jph`) and committed Kakadu JPH and mixed-coder files, 211
entries in all: 188 decode passes, 23 expected fail-closed cases, and no
mismatch with the optional root; 109 passes, 19 fail-closed cases, and 83
skips without it. Two Kakadu RESTART fixtures with truncated blocks,
added on 2026-12-24 with Kakadu's decodes as references, make it 213
entries and 190 passes (111 without the root); four Kakadu fixtures of
tiles without samples of a component, added the same day with Kakadu's
decodes as references, make it 217 entries and 194 passes (115 without
the root). On 2026-12-25 `grok-roi-shift-below-bitplanes` moved from
fail-closed to a decode pinned to Kakadu's output, when a reversible
sample outside its component's range began to be clamped on every
decode: 195 passes and 22 fail-closed cases (116 and 18 without the
root). Two Kakadu fixtures of three 2x2-sampled components under the
RCT at an odd image origin, added the same day with their source planes
as references, make it 219 entries and 197 passes (118 without the
root). The 25
lossless transcodes reuse their originals' T.803 references, since z2000
decodes each exactly as it decodes the original. The 15 B-limited ones,
which drop coding passes, are pinned by native hashes, checked when they
were added against Kakadu 8.4.1 and Grok 20.4.19: exact on the 5/3 streams,
one LSB on the 9/7 ones, except `ds0_ht_06` component 0, where both
references differ from z2000 by up to 570 exactly as they do on `p0_06`
itself (an ROI reconstruction of truncated background; all three are far
from the class-1 reference, z2000 least). Of the three MIXED `ds0_hm`
streams, `hm_06_b18` and `hm_15_b8` decode exactly as their originals and
use their references, and the B-limited `hm_06_b11` is hash-pinned. The 16 renderable JPH files are pinned
by native hashes of codestreams that decode exactly as Kakadu decodes
them; `file2` (a colour-reordering channel definition) and `file10` (no
colour box, five application-defined channels) are expected
`UnsupportedProfile` and `UnsupportedColorSpace`.

`p0_01`, `p0_02`, `p0_03`, `p0_11`, `p0_12`, `p0_16`, `p0_04`, `p0_09`,
`p0_10`, and `p0_14` were the first to pass their declared references. `p0_03` is exact both for the published upper-left 128x128 crop of
the 256x256 full output and for the complete 128x128 reduction-1 output. It
pins signed 4-bit native decode, QCC, POC, TLM, RGN, and CRG across four tiles.
The other original reduction-0 cases are exact; `p0_02` additionally
covers a
uniform full COC override, six LRCP layers, no-PLT inline SOP/EPH packets,
TERMALL+ERTERM+SEGMARK, component sampling, and reserved segment-less `FF30`;
`p0_11` covers a 128x1 NL=0 edge-clipped block, LRCP, PLT-less EPH, and
SEGMARK;
`p0_04` covers reduced 20-layer RLCP ICT/9-7 with component-specific
scalar-expounded QCC steps in pre-ICT codestream-component space,
`p0_09` covers reduced irreversible 9/7,
`p0_10` covers uniform 4x4-sampled RCT across interleaved PLT-less tile-parts,
and `p0_14` covers exact reduced reversible saturation (and, since native RCT,
matches its class-1 references exactly at full resolution too). The `p0_01`
result also pins legal QCD-before-COD ordering. `p0_06` followed with RGN.

In October 2026 the remaining five were promoted: `p0_15` (signed 4-bit RGN
and POC, exact), `p0_08` (component levels 6/7/8 with a QCD serving only the
7-level component; bit-exact against Kakadu), `p0_07` (multipart POC under a
main RLCP progression; exact), `p0_13` (257 components, two-byte component
selectors, RCT), and `p0_05` (four components mixing 5/3 and 9/7, with one QCD
serving a 3-level and a 6-level component; within one LSB of Kakadu and
OpenJPEG). The same run exposed a regression: from July to October the
`Rsiz` gate rejected every Profile 0/1 stream, so eight previously passing
inputs failed while the default corpus, which skips optional assets, stayed
green. Committed Kakadu/OpenJPEG profile streams now keep that case in the
default gate, and `tools/release_local.ps1` runs `--require-optional` when the
root is set.

### Profile 1

The same checkout carries seven profile-1 streams with class-1 references for
every component; the corpus pins them against those. `p1_01` is exact, `p1_03`
is within one LSB, and `p1_06` and `p1_05` pass through the interleaved RGB
path. `p1_05` (odd image and tile origins, PCRL, 16x16 precincts, bypass,
SOP/EPH, PPM) exposed a PCRL ordering defect on tiles that start inside a
precinct; after the fix it is within one LSB of Kakadu and OpenJPEG, while all
three decoders are 7 to 15 from the class-1 reference, so its bounds record
that spread. `p1_02` (PPT without PLT, ending in empty packets) passes since
the tile's last part reads every remaining PPT header, within the peak-2
spread Kakadu and OpenJPEG show. `p1_04` (tile QCD under LRCP) passes its
class-0 references; its class-1 reference is 253 from Kakadu, OpenJPEG, and
z2000 alike and is not pinned. `p1_07` (4x1 sampling with a component COC)
is exact, so every profile-1 stream passes.

Two additional committed passes are Kakadu 8.4.1 single- and four-tile signed
8-bit reversible/no-MCT codestreams. The corpus selects the native `i64`
decoder and compares Kakadu's signed PGX output exactly at full and reduction-1
resolution. The multi-tile oracle deliberately differs at reduction 1 because
each tile synthesizes its own low-resolution grid. Unit tests also pin legacy
planar/gray fail-closed behavior, invalid excessive reduction, and 1/8-thread
determinism.

The third native signed entry is a Kakadu five-component, four-tile stream.
All five components compare exactly at full and reduction-1 output (ten PGX
references total), while a four-component caller limit and the unchanged legacy
planar API reject it before sample allocation/reinterpretation.

The fourth native signed entry is a Kakadu 20-bit stream. Full and reduction-1
output compare byte-exactly with Kakadu PGX, including the signed extrema and
zero; 1/8-thread decoding is deterministic. Legacy planar decode still rejects
the stream. The native boundary is now pinned separately at 29/30 bits.

The fifth native signed entry combines 8-, 16-, and 20-bit components in one
Kakadu stream. All three native planes compare byte-exactly at full and
reduction-1 resolution, including each precision's extrema, and remain
deterministic at one and eight threads. A two-component caller limit and the
legacy planar API reject the stream without reinterpretation.

The sixth native signed entry is a Kakadu 19-component, four-tile stream. All
nineteen native planes compare byte-exactly at full and reduction-1 resolution;
an 18-component caller limit and the unchanged legacy planar API reject it.

The seventh native signed entry combines 5-, 12-, and 19-bit components. All
six full/reduction-1 PGX references match Kakadu byte-exactly, including the
sub-byte plane and every component's extrema. Together with the existing
8/16/20-bit stream it pins representative storage widths across the continuous
lower and intermediate widths of the continuous native payload contract.

The eighth native signed entry is a Kakadu 29-bit, four-tile stream. Full and
reduction-1 output compare byte-exactly with Kakadu PGX, including both signed
extrema, and 1/8-thread output is deterministic. It reaches the 31-magnitude-
bitplane T1/HH limit of the current `i32` carrier. Checked `i64` inverse 5/3
lifting intermediates fail overflow closed, and a 30-bit SIZ mutation pins the
unsupported wider boundary.

The ninth native signed entry combines 7-, 13-, and 23-bit components on
independent 16x16, 8x16, and 8x8 grids across four reference-grid tiles. All
six full/reduction-1 PGX references match Kakadu byte-exactly, one- and
eight-thread reductions agree, and canonical ZRAW round-trips the divergent
component layouts and signed samples exactly. The unchanged legacy planar API
rejects the stream.

The first G2 entry is a Kakadu ICT/9-7 stream whose component 0 inherits QCD
while components 1 and 2 carry distinct scalar-expounded QCC step tables. All
six full/reduction-1 output-component PGX references stay within peak 2 and
MSE 0.098, and one/eight-thread output is identical. A paired mutation changes
the first `Sqcc` to reserved style 3 and must fail with `InvalidCodestream`
before reconstruction.

The second G2 entry is a reversible single-tile no-MCT Kakadu stream with
effective component decomposition counts 3/2/1, component-sized precinct
lists, and matching QCD/QCC band tables. All six full/reduction-1 native PGX
references match exactly and one/eight-thread output is identical. Reduction
above the minimum component level and duplicate COC fail closed. A manifested
transform mutation without the matching irreversible QCC also fails closed.

The third G2 entry keeps the same reversible single-tile no-MCT transform and
three decomposition levels while assigning component-local 4x4/default,
8x8/RESET, and 4x16/CAUSAL+SEGMARK code-block profiles. All six
full/reduction-1 PGX references match Kakadu exactly and one/eight-thread output
is identical. A reserved style bit is malformed; a manifested 64-wide local
block mutation whose packet headers/bodies still describe the former partition
fails closed as an inconsistent codestream.

The fourth G2 entry is a four-tile reversible no-MCT Kakadu stream. Tile 1
replaces the main NL=2/4x4 COD and seven-band QCD with a first-tile-part
NL=1/8x8 COD plus its matching four-band QCD. Tile packet plans, component
coding/quantization tables, full synthesis, and reduced assembly consume the
effective state; all six PGX references are exact. A manifested mutation uses
the second COD occurrence to select 9/7 without replacing the reversible QCD
and must fail closed before packet reconstruction.

The fifth G2 entry keeps that four-tile main profile but changes only tile 1
component 1 through a first-tile-part NL=1/8x8 COC and matching four-band QCC.
The packet schedule, precinct state, T1 geometry, reduced catalog compaction,
and inverse 5/3 synthesis use the effective tile-by-component tables; all six
full/reduction-1 PGX references match Kakadu exactly. A manifested reserved-
Sqcc mutation is structurally invalid, while unit tests also pin excessive
reduction and a transform override without matching quantization.

The sixth G2 entry divides that profile into Kakadu RPCL resolution tile-parts.
Each tile has three non-empty PLT-backed parts followed by three empty padding
parts; the first-part COC/QCC state persists throughout the tile. Full and
reduction-1 output reuses and exactly matches the same six Kakadu PGX
references. The manifest's marker patch vocabulary now includes SOT, and a
paired mutation duplicates the fifth part's `TPsot` to pin checked per-tile
continuation ordering.

The seventh G2 decode gate deliberately remains a unit-test structural gate
rather than a new manifest entry. Kakadu supplies separate PLT-less one-part
and resolution-part COC/QCC codestreams; the test repacker moves only their T2
packet headers into one-part-per-tile PPM or multipart PPT+PLT. The unchanged
foreign T1 bodies match the same six full/reduction-1 PGX references exactly,
one/eight-thread output agrees, and shortened PPT/PPM segments fail closed.
Because Kakadu did not emit the packed framing, it is not counted among the
manifest's independent packed-header streams or the 60-entry corpus totals.
Both sources use Kakadu 8.4.1 with `Creversible=yes`, `Cycc=no`,
`Stiles={16,16}`, `Clevels=2`, `Corder=RPCL`, three 16x16 precinct levels,
4x4 main code blocks, `Clevels:T1C1=1`, `Cblk:T1C1={8,8}`, and one layer;
the multipart source adds `ORGtparts=R`. Neither source requests PLT or TLM.

A follow-up structural G2/G3 gate repacks all twelve non-empty resolution
parts of the multipart source into main-header PPM without PLT or POC. Checked
`Nppm` groups and `Psot` bodies derive each deferred packet count; the joined
tile must consume the complete effective packet plan. Full/reduction-1 output
still matches the six Kakadu PGX references exactly at one/eight threads, and
shortened PPM framing fails closed. The PPM marker placement remains
test-produced rather than independent-encoder evidence.

The next bounded G3 gate composes PPM with complete sampled POC schedules for
one part per tile. Main-header writer tests cover LRCP, RLCP, RPCL, PCRL, and
CPRL intervals; first-tile-header POC, SOP/EPH, exact packet-catalog identity,
and one/eight-thread determinism are also pinned. Structural PPM repacks of the
single- and multi-tile Kakadu sampled POC fixtures preserve their foreign T1
bodies and decode plane-exactly. The packed framing is still test-produced, so
a natively emitted independent PPM+POC stream remains promotion evidence.

A parallel G3 unit-test gate adds main-header PLM groups to independent Kakadu
single- and multi-tile inline streams without changing their packet headers or
T1 code-block bodies. The PLM-framed streams decode pixel-exactly, including
through a rebuilt JP2 `jp2c` box. A second gate copies z2000 PLT length bytes
into coexisting PLM groups and proves that a one-bit PLM disagreement fails
before reconstruction. PLM syntax/payload corruption is therefore runnable
evidence, but the PLM marker placement remains test-produced and is not
counted as an independently emitted corpus asset.

The G3 TLM width gate reuses the independently emitted 24-part Kakadu TLM
asset without changing any SOT, packet-header, or T1 bytes. Its explicit tile
indexes and lengths are losslessly re-expressed as `ST=1/2` and `SP=0/1`; all
four variants decode pixel-exactly through raw and JP2 validation. A separate
one-part-per-tile stream covers `ST=0` with both length widths, while applying
`ST=0` to the multipart Kakadu sequence fails at exact TLM/SOT reconciliation.
The alternate marker widths are test-produced, so an independently emitted
`ST=0`, `ST=1`, or `SP=0` stream remains useful promotion evidence.

The eighth G2 entry is independently emitted by Kakadu rather than structurally
repacked. Its four-tile no-MCT 9/7 stream starts with main Qstep 1/256, replaces
tile 1 with Qstep 0.01 through QCD, and replaces component 1 in that tile with
Qstep 0.02 through QCC. Six full/reduction-1 PGX references pin effective
tile-by-component dequantization with peak error at most one and measured MSE
at most 0.125. A paired manifest mutation changes the tile QCC from scalar-
expounded style two to reserved style three and fails before packet decode.

The ninth G2 entry is a directly emitted single-tile no-MCT Kakadu stream.
Main COD/QCD keep components 0 and 2 reversible 5/3, while component 1 selects
irreversible 9/7 through COC and scalar-expounded Qstep 0.01 through QCC.
Components 0 and 2 match all full/reduction-1 PGX samples exactly; component 1
stays within peak 1 with measured MSE 0.03125 full and 0.0625 reduced.
One/eight-thread output agrees. A paired mutation reassigns the irreversible
QCC to reversible component 0 and fails before packet reconstruction.

The tenth G2 entry is a directly emitted reversible no-MCT Kakadu stream whose
component 1 advertises nominal 64x8 blocks against 32x32 precincts. The Part 1
B.7 effective partition uses 32-wide LL blocks and 16-wide detail blocks; the
strict catalog and packet tag-tree geometry share those dimensions. All six
full/reduction-1 PGX references match Kakadu exactly. The older manifest
mutation now pins a different boundary: changing only COC without re-encoding
the packet headers and bodies is structurally inconsistent and fails with
`InvalidCodestream`.

The eleventh G2 entry removes the equal-geometry limit from the bounded
single-tile mixed-transform profile. Components 0 and 2 retain reversible
NL=3, 4x4 blocks, and 32x32 precincts; component 1 simultaneously selects
irreversible 9/7, NL=2, 8x8 blocks, 16x16 precincts, and a seven-band
scalar-expounded QCC. Per-component packet planning, reduction compaction, T1,
and inverse DWT match all six Kakadu full/reduction-1 PGX references exactly.
A paired QCC reassignment to reversible component 0 fails with
`UnsupportedPayload`.

The twelfth G2 entry is a directly emitted four-tile no-MCT Kakadu stream.
Main COD/QCD keep the image reversible 5/3, while tile 1 replaces both in its
first tile-part header with irreversible 9/7 and scalar-expounded Qstep 0.01.
Effective tile coding drives packet planning, reduced catalog compaction,
integer or float inverse DWT, and absolute-grid assembly. All six full/
reduction-1 PGX references stay within peak 1; measured MSE is 0.0049 full and
zero reduced, and one/eight-thread output agrees. A paired mutation changes
only tile 1 COD back to reversible while retaining the irreversible QCD and
fails with `UnsupportedPayload`.

The thirteenth G2 entry proves all three Part 1 override levels together in a
directly emitted four-tile no-MCT Kakadu stream. Main COD/QCD select reversible
5/3, tile 1 COD/QCD replace that state with irreversible 9/7 and
scalar-expounded Qstep 0.01, then tile 1 component 1 COC/QCC replace the tile
state with reversible 5/3 and no quantization. All six full/reduction-1 PGX
references remain within peak 1 and the declared MSE limits, and one/eight-
thread output agrees. A paired mutation reassigns the reversible QCC to an
irreversible component, leaving both affected components with incompatible
quantization, and fails with `UnsupportedPayload`.

The first reduced-resolution production slice now reconstructs bounded
single-tile reversible 5/3 no-MCT streams directly from the requested DWT
level, with precision saturation and checked reduced dimensions. The runner
passes each reference's reduction selector to the production decoder. The
bounded reduction path now also covers sampled reversible 5/3 across
single- and multi-tile streams plus native-planar no-MCT 9/7 for bounded
single- and sampled multi-tile streams. The committed Kakadu four-tile 9/7
entry compares every component at full and reduction-1 output against six PGX
references with peak <= 1 and MSE <= 0.12. T.803 `p0_04`, `p0_06`, `p0_09`,
`p0_14`, and exact signed `p0_03` exercise those reduced paths. `p0_06` is the
first complete G3 RGN Maxshift oracle: its main shift 11 is replaced by tile
shift 9, and the
12-bit component-0 result is explicitly high-bit formatted to the published
8-bit reduction-3 PGX before measuring peak 28/MSE 46.654299. `p0_03` adds the
second bounded G3 marker slice: CRG registration is retained as metadata while
the signed 4-bit reduction-1 image saturates to its declared sample range and
matches the Part 4 PGX exactly.
Class-1 all-component comparison can reuse the reference-list oracle as G1 and
G2 remove those boundaries.

## Manifest Policy

Each entry records its producer, version, origin, licence, redistribution
status, optional reproduction command, expected-result oracle, input checksum,
capability rows, input format, strict decoder, and expected result. A decode
pass may pin either the canonical native hash or a list of PGX `references`,
each with its own checksum, component index, resolution reduction, peak-error
limit, MSE limit, and explicit `space`: normal output components after MCT or
codestream components before inverse MCT. An optional explicit `sample_shift`
describes conformance references that high-bit-format a wider decoded component
to a narrower PGX; no automatic precision conversion is inferred. An optional
`crop` object selects an explicit source-view X/Y origin when Part 4 publishes
a cropped PGX; its dimensions still come from the PGX header and bounds are
checked against the decoded plane. The PGX
reader accepts big- or little-endian signed and
unsigned integer samples from 1 through 31 bits, and evaluates peak error and
MSE independently. Multiple component and reduction records are represented
without ambiguity. The runner decodes each reference at its declared
reduction; non-zero-reduction references whose inputs remain expected
fail-closed are still fetched and checksum-verified, never silently compared
to full-resolution samples.
Committed assets must be redistributable. A corpus whose binary files cannot
be committed may still have an `optional` manifest entry with a relative
`path` and a `root_env` such as `Z2000_PART4_ROOT`; the runner joins the path
under that environment-provided root without copying the asset into the
repository. Absolute paths and parent traversal are rejected.

Part 4 or independent sample values take priority over agreement between
decoders. OpenJPEG, Grok, and Kakadu disagreements must be recorded rather
than resolved by selecting one convenient raster.

## Native Hash Version 1

`expected_native_sha256` hashes the exact component planes, not a converted
RGB/TIFF raster. The byte sequence begins with
`z2000-part1-native-v1\0`, followed by big-endian reference width, reference
height, and component count. Each component then contributes its bit depth,
big-endian width, height and sample count, followed by its unsigned `u16`
samples in big-endian order.

The interleaved RGB decoder is canonicalized into the same component-major
sequence before hashing. It therefore produces the same hash as an equivalent
three-plane decode; TIFF layout, metadata, and row serialization never enter
the digest.

This hash version deliberately remains the unsigned `u16` canonical form used
by legacy planar/interleaved entries. Signed or wider native entries use exact
PGX references instead, so adding the 20-bit slice does not reinterpret v1. A
future native hash format must use a new version tag.

`zig build part1-corpus -- --bless` only prints observed hashes. It does not
edit the manifest. Before copying a hash into the manifest, compare the samples
with the source planes, a Part 4 expected result, or an explicitly documented
independent oracle.

## Adding A Case

1. Add or reuse a capability row in the manifest.
2. Record exact provenance and redistribution status; keep unclear binaries
   local.
3. Pin the unmodified input SHA-256 and the expected error, native hash, or
   PGX reference list with checksums, component/reduction selectors, and exact
   or tolerance-based limits.
4. Add a malformed or expected-unsupported counterpart where applicable.
5. Run the corpus gate in Debug and ReleaseFast and update
   `iso_coverage.md`, `next_steps.md`, and `changelog.md` when the public
   boundary changes.
