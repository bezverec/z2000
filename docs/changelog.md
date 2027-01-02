# Changelog

This file tracks notable project changes. The repository is still pre-release;
entries are grouped by development milestone rather than semantic version.

## Unreleased

### A Planar Decode On Several Threads Releases Its Coefficient Planes In The Background (0.3.0 line)

- The entry below left a 3539x5120 RGB image decoding as planes in
  some 95 ms on eight threads where its interleaved decode takes 75,
  and put the difference down to the components being decoded one
  after another. It is not that: the timed stages of the two decodes
  are alike, and the planar decode spent 18 ms more outside them (7 ms
  of a gray image). That time is the release of its coefficient
  planes: returning the 72 MB of a plane that many workers touched to
  the system takes about 6 ms, and the planar decode did it before it
  returned. The decode for interleaved RGB has released its planes on
  a detached thread all along (`worker_pool.deinitInBackground`).
- `decodeStrictPlanarFromBlockCatalogMeasured` does the same on two
  threads or more where its coefficient planes hold 2^20 samples or
  more together (`strict_planar_background_release_min_samples`): they
  come from the thread-safe page-level allocator instead of the
  caller's and are released on a detached thread once the samples are
  written. Smaller planes stay as they were, since the thread costs
  more to start than their release; so does a decode on one thread,
  which starts no thread of its own.
- The same answers: the program for planar and native requests, built
  from this entry, gives the files the entry below's build gave (the
  220 files, twelve damaged copies of each, and eleven 3539x5120
  images), and again built with the bound at 64 samples, where the
  planes of nearly every request on several threads take the new path;
  the program for interleaved RGB requests gives its files too. Whole,
  reduced by one, reduced by three and windowed planar decodes of
  three large images hash the same on 1, 2, 4, 8 and 20 threads and as
  the entry below's build. The command line gives the same output and
  errors in all 5,058 runs.
- 3539x5120 5/3 HT images in one tile as planes, the entry below
  against this one, in ms: the best single decode of interleaved runs
  (whole and reduced images decode their blocks each time; a window is
  asked again).

  | request | threads | gray | RGB |
  |---|---|---|---|
  | whole | 2 | 67.4 to 63.1 | |
  | whole | 4 | 42.5 to 37.5 | 124.4 to 112.2 |
  | whole | 8 | 36.3 to 29.0 | 91.8 to 79.0 |
  | whole | 20 | 29.6 to 23.3 | 78.0 to 60.5 |
  | reduced by 1 | 8 | 8.7 to 8.0 | |
  | 1024 window | 4 | 1.70 to 1.58 | 5.29 to 4.71 |
  | 2048 window | 4 | 5.77 to 5.52 | |
  | 64 window | 4 | 0.075 and 0.071 | 0.209 and 0.210 |

- The time of the whole RGB decode outside its timed stages is 0.4 ms
  on eight threads where it was 18.4, and 1.3 on two where 17.7; its
  interleaved decode takes 76.0 and 76.1 ms, unchanged.
- Not changed, and measured with it: a decode on one thread releases
  its planes before it returns (6 ms of the gray image as planes, 21
  of the RGB one, 12 of the RGB one interleaved); a planar decode of
  an image in tiles spends 16 ms (4096-sample 5/3 tiles) to 48 ms
  (256-sample 9/7 tiles) outside its timed stages, which this entry
  does not look into; a planar decode's components are still decoded
  one after another, which the stages do not show to cost anything
  against the interleaved decode.

### A Planar Decode Writes Its Samples With The Finest 5/3 Level, In Row Bands (0.3.0 line)

- A reversible planar decode ran every inverse 5/3 level of a plane in
  place, the finest one in a pass over its rows and a pass over its
  columns, and then read the plane once more to write the samples (the
  level shift, or the inverse RCT of three planes): three passes over
  72 MB a plane of a 3539x5120 image, 12.4 ms of the gray image's 40
  on eight threads. The decode for 8-bit interleaved RGB has written
  its finest level and its colour transform in one pass of row bands
  all along (`finishStrictRgb8InBands`).
- `writeStrictPlanarBands53` is that pass for planes of samples. A
  plane of 2^19 samples or more at the reference origin
  (`strict_planar_band_min_samples`) runs its coarser levels at once
  (`wavelet_int.inverse53ParallelAllButFinest`) and is left with its
  finest; bands of 32 rows on the pool then run that level into a
  scratch slot (`inverse53FinestRows`, which only reads the plane) and
  write the band's samples from there: one plane by
  `color.shiftedWindowToSamples`, three of one extent by
  `color.inverseRctIntoPlanesSaturated`, the kernels of the whole
  planes' passes on the same values. A finished plane among the three
  is read in place. The decode of one thread takes the same path.
- Left as they were: a decode that writes a part of its planes (a
  window's view, `StrictPlanarCrop`), a plane away from the origin, a
  smaller plane, a reduction past a component's levels, and the
  four-component RCT with alpha.
- The same answers. The two programs of the entries below, built from
  this entry, give the files the entry below's builds gave (the 220
  files, twelve damaged copies of each, and eleven 3539x5120 images,
  for planar and native requests and for interleaved RGB ones), and
  again built with the bound at 64 samples, where every whole and
  reduced plane of the small files at the origin goes through the
  bands. Whole, reduced by one and reduced by three planar decodes of
  three large images (gray HT, RGB HT, RGB Part 1) hash the same on 1,
  2, 4, 8 and 20 threads and as the entry below's build. The command
  line gives the same output and errors in all 5,058 runs. A new test
  writes 220 random layouts (1 to 90 samples wide, 1 to 200 high, one
  to six levels, depths 1, 8, 12 and 16, coefficients past the sample
  range both ways, four thread counts) through the bands and through
  the whole planes' passes: 120 single planes and 100 triples, 78 of
  them with a finished plane among the three, 70 of more than two
  bands; and the two layouts the bands refuse.
- 3539x5120 5/3 HT images in one tile, the entry below against this
  one, in ms. The transform and sample stages together are the mean of
  three runs; the whole decode is the best of interleaved runs, its
  block stage (20 ms of the gray image on eight threads, 59 of the RGB
  one) varying by more than this entry saves on the RGB image.

  | image | threads | transform and samples | whole decode |
  |---|---|---|---|
  | gray | 1 | 36.2 to 29.5 | 128.1 to 121.0 |
  | gray | 4 | 16.1 to 12.2 | 43.4 to 42.3 |
  | gray | 8 | 12.4 to 9.0 | 40.1 to 35.9 |
  | gray | 20 | 12.5 to 8.2 | 33.8 to 29.3 |
  | RGB | 1 | 104 to 96 | |
  | RGB | 8 | 35.0 to 23.2 | |
  | RGB | 20 | | 90.8 to 79.7 |

- Rows a band of 8, 16, 32 and 64 measure alike (gray on eight threads
  37.5, 37.0, 35.4 and 36.2 ms); the bands keep the 32 of the RGB
  decode. Windows and a decode for interleaved RGB run the code they
  ran (a 64-square gray window 0.070 and 0.068 ms, the whole RGB image
  interleaved 80.9 and 78.8).
- Not changed: the bands read a plane at the reference origin alone
  (`inverse53FinestRows`), so a tile away from it and a window's view
  still run every level in place; a planar decode's components are
  decoded one after another; the coarser levels of a plane the bands
  finish go to the threads whatever their size.

### A Plane's Inverse 5/3 Runs On The Worker Threads At Any Origin (0.3.0 line)

- The reversible planar decode ran each plane's inverse 5/3 on one
  thread whatever the thread count
  (`wavelet_int.inverse53WithWorkspaceOrigin`): 36 of the 68 ms of a
  3539x5120 gray HT image on eight threads, 103 of 194 ms of the RGB
  one. So did the decode for interleaved RGB wherever the plane is not
  at the reference origin or the decode is reduced: a window's view
  and every reduced decode. The driver that shares a level's rows and
  columns among the worker threads (`inverse53Parallel`) knew the
  origin zero alone.
- `wavelet_int.inverse53ThreadedOrigin` is that driver at a reference
  origin: the levels as the one-thread transform descends them, each
  level's rows in bands and then its columns in bands (`DwtPool`, on
  the process-wide pool's threads when it is free), every row and
  column by the one-thread transform's own line functions with the
  level's origin (`DwtBandJob.origin`; the columns of a level whose
  first row is odd by `inverse53OddOriginColumns`, the loop
  `inverse53ColumnsOrigin` ran). The steps of a row and of a column
  and their order are unchanged, so the plane is the same.
- A level of fewer than 2^19 samples (`threaded_level_min_samples`)
  runs on the calling thread, and so does every level of a plane whose
  finest is smaller: handing a phase to the threads costs some 25 us,
  which a 64-square window's view (160 samples a side) would pay ten
  times. Measured at four threads with the bound at 2^14, 2^16 and
  2^18: the 64-square gray window 0.067 to 0.109 ms at 2^14, the
  256-square one 0.229 to 0.284 at 2^16, the 512-square one on eight
  threads 0.606 to 0.681 at 2^18; from 2^19 on no window is slower,
  and a 768-square one is the first to gain.
- Its callers: `decodeStrictPlanarFromBlockCatalogMeasured` (a whole
  plane and a reduced one), `inverseComponents53` for planes away from
  the origin, and `inverseStrictCommonCompactPlanes53` (the reduced
  decode for interleaved RGB), each with the request's thread count.
  One thread, and a plane under the bound, run the code they ran.
- The same answers. The two programs of the entries below (planar and
  native requests; interleaved RGB requests), built from this entry,
  give the files the entry below's builds gave: the 220 files (11,826
  requests of 219 codestreams each), twelve damaged copies of each
  (134,568 requests of 2,492 codestreams each), and eleven 3539x5120
  images (594 requests each, whose larger windows on four threads
  reach the bound). Built with the bound at 64 samples, so that the
  small files' levels go to the threads at every origin and reduction,
  they give the same files again. Seven requests of the large RGB
  image (whole, reduced by one and two, and windows of 1024 to 3333
  samples a side at odd and even corners), planar and interleaved, HT
  and Part 1, hash the same on 1, 2, 4, 8 and 20 threads. The command
  line gives the same output and errors in all 5,058 runs. A new test
  runs 400 random planes (1 to 150 samples a side, up to seven levels,
  origins to 69, six thread counts, six bounds) through both
  transforms: 565 levels on the threads, 247 of them with an odd first
  column and 221 with an odd first row, and 167 kept beside them; and
  the one-thread transform's three errors.
- 3539x5120 5/3 HT images in one tile, the entry below against this
  one, in ms: the best single decode of interleaved runs. Whole and
  reduced images decode their blocks each time; a window is asked
  again, its blocks kept.

  | request | threads | gray planar | RGB planar | interleaved RGB |
  |---|---|---|---|---|
  | whole | 2 | 83.2 to 69.4 | | |
  | whole | 4 | 57.4 to 47.0 | 177.7 to 132.1 | |
  | whole | 8 | 67.7 to 38.3 | 193.5 to 105.5 | 73.0 and 77.9 |
  | whole | 20 | 54.9 to 33.2 | 166.0 to 87.2 | |
  | reduced by 1 | 4 | | | 33.6 to 27.5 |
  | reduced by 1 | 8 | 9.5 to 8.0 | 45.9 to 30.9 | 38.2 to 24.7 |
  | reduced by 2 | 8 | | | 6.8 to 6.1 |
  | 64 window | 4 | 0.068 and 0.071 | | 0.172 and 0.187 |
  | 512 window | 4 | 0.639 and 0.641 | | 1.18 and 1.12 |
  | 768 window | 4 | 1.17 to 1.10 | | |
  | 1024 window | 4 | 1.94 to 1.73 | 5.94 to 4.95 | 4.44 to 3.65 |
  | 1024 window | 8 | 2.07 to 1.91 | | |
  | 2048 window | 4 | 7.30 to 5.63 | 23.1 to 18.2 | 18.9 to 13.5 |
  | 2048 window | 8 | 7.69 to 6.09 | 23.4 to 18.9 | 23.2 to 14.0 |

- The whole gray image's transform stage on eight threads is 9.6 ms
  where it was 36 (14.7 on two threads, 11.0 on four, 10.0 on twenty).
  The cells with "and" are paths this entry does not change (a whole
  interleaved RGB decode at the origin shares its levels already; a
  small window stays on its thread): the second build of a pair
  measures slower in either order on this host, and the whole decode's
  transform stage is 17.9 and 18.1 ms over six runs each.
- Not changed: the transform still passes over the plane twice a level
  before the level shift or the inverse RCT passes over it again (the
  8-bit RGB decode writes its finest level and its colour transform in
  one pass of row bands); a planar decode's components are decoded and
  transformed one after another; the columns of a level with an odd
  first row are gathered one at a time; the native decode writes its
  samples one at a time.

### A Planar Request In One Tile Returns The Planes Its Decode Cut (0.3.0 line)

- With the two entries below, a planar decode of a window view writes
  the region's samples alone. A request in one tile then cut those
  planes to the region once more
  (`cropStrictSamplePlanesToReferenceRect`): a copy of every sample
  into newly allocated planes. It is nothing of a 64-square window,
  and a second first touch of the output of a large one: 0.05 of 0.23
  ms of a 256-square gray window and 1.3 of 8.0 ms of a 1024-square
  RGB one. The request for interleaved RGB lost that copy in the entry
  below.
- `decodeStrictPlanarRegionFromBlockCatalog` says when its planes are
  the part asked for (`StrictRegionPlanes.cut`), and
  `decodeStrictSingleTilePlanarMeasured` returns such planes as they
  are where they cover the requested region and every component of the
  image was decoded. `strictSamplePlanesAsCut` gives them the layout
  fields a cut has (each component's own depth and extent, and the
  common depth, or zero where the depths differ); the decodes that cut
  wrote them so already. The planes of a view whose decode did not
  cut, of a whole tile, and of an image with a component that has no
  sample at the resolution are cut as before, and each tile's part of
  a request across tiles is copied into the request's planes as
  before.
- The same answers. The program of the two entries below (the planar
  one call, the one call in codestream components, and an opened
  codestream twice a request), built before and after this entry: the
  220 files as before, 11,826 requests of 219 codestreams, 14,444
  decodes and 32,644 refusals; twelve damaged copies of each, 134,568
  requests of 2,492 codestreams, 125,611 decodes and 333,065 refusals;
  and eleven 3539x5120 images, 594 requests and 855 decodes. The two
  builds' output is the same file in each case, and the command line
  gives the same output and errors in all 5,058 runs. The test of the
  planar parts now also cuts each of its 479 parts to its own area and
  finds the planes the request returns to be that cut field for field
  (the extents, the depths, each component's layout, and the samples).
- Planar requests on 3539x5120 5/3 HT images in one tile, the entry
  below against this one, in ms: the best single request of the
  interleaved runs, the window asked again.

  | file | window, reduction | one thread | four threads |
  |---|---|---|---|
  | gray | 64, 0 | 0.055 to 0.054 | 0.068 to 0.069 |
  | gray | 256, 0 | 0.230 to 0.181 | 0.272 to 0.240 |
  | gray | 512, 0 | 0.675 to 0.546 | |
  | gray | 1024, 0 | 2.53 to 2.19 | 2.32 to 1.91 |
  | gray | 512, 2 | 0.057 to 0.056 | 0.077 to 0.078 |
  | RGB | 64, 0 | 0.164 to 0.163 | 0.210 to 0.207 |
  | RGB | 256, 0 | 0.659 to 0.564 | 0.838 to 0.708 |
  | RGB | 512, 0 | 1.94 to 1.64 | |
  | RGB | 1024, 0 | 8.02 to 6.74 | 7.32 to 5.96 |

- Requests across tiles, for interleaved RGB, and of the native decode
  are unchanged (a 64-square window in 4096-sample tiles 0.053 ms
  before and after, the RGB request 0.156 and 0.157, the native one
  0.356 and 0.355); the decode of a whole image has no region and runs
  the code it ran.

### A Request For Interleaved RGB Writes Its Window's Samples Alone (0.3.0 line)

- With the entry below a planar request writes only its window's
  samples. A request for interleaved RGB (`decodeRgb` on an opened
  codestream, the one call with a region, `decode-temp-jp2 --region`)
  still put every pixel of the window view through the inverse
  component transform into an image its caller then cut: 160 by 160
  pixels for a 64-square region, 0.05 of 0.20 ms of the reversible
  request, 0.16 of 0.65 of the 9/7 one, and 0.47 of 0.90 of a 9/7 one
  without a component transform, whose loop rounded one sample at a
  time.
- The interleaved decode now takes the part of its planes the caller
  keeps, as the planar one does (`StrictPlanarCrop`, here one part of
  three planes of one extent), and
  `decodeStrictRpclImageRegionFromBlockCatalog` asks for the region's
  part of a view. `strictCroppedImage` writes that part alone, after
  the reversible transform (the inverse RCT or the level shift) and
  after the irreversible one (the inverse ICT or the level shift), at
  the full resolution and at reduced ones, on one thread and on
  several; no decode that a view reaches leaves its image whole. A
  request in one tile then returns that image, where it made a copy of
  it: the image is the region's already. A request across tiles copies
  each tile's part into its raster as before.
- The four inverses that write interleaved samples have window forms
  (`src/color.zig`: `inverseRctWindowSaturated`,
  `inverseNoTransformWindowSaturated`, `inverseIctWindow`,
  `inverseNoTransformFloatWindow`: the pixels that start three planes,
  in rows a stride apart, in row bands on the request's threads) over
  one row kernel each, which the whole-plane forms now use too. The
  9/7 decode without a component transform rounds and clamps in vector
  lanes there, as the inverse ICT did: its whole-image decode wrote a
  sample at a time. The integer sums wrap, in the lanes and after them
  alike, so a pixel's samples do not depend on where in a row it lies.
- The same answers. One program built before and after this entry
  decodes each request as interleaved RGB by the one call and twice by
  an opened codestream, and as planes by the one call, and writes the
  extents and a hash of the samples, or the error: the 220 files as
  before (219 hold a codestream the JP2 reader gives), 11,826
  requests, 8,524 decodes and 38,564 refusals; twelve damaged copies
  of each, 134,568 requests of 2,492 codestreams, 66,026 decodes and
  392,650 refusals; and eleven 3539x5120 images, 594 requests and
  1,081 decodes. The two builds' output is the same file in each case.
  The command line (`decode-temp-jp2`, `j2k-to-zraw`, `j2k-to-pgx`
  with nine sets of options over the 220 files) gives the same output
  and errors in all 5,058 runs. A test checks the four window forms
  against the scalar arithmetic and against the whole-plane forms for
  400 random windows (strides wider than the window, offsets, every
  bit depth, extremes that overflow, NaN and infinities, and windows
  that several threads share); another decodes the window views of 22
  fixtures' tiles whole and with the part asked for, and finds the
  part to be the cut of the whole image in all 283 cases (146 after an
  inverse RCT, 64 after the level shift alone, 62 after an inverse
  ICT, 11 of a 9/7 tile without a component transform; 66 at a reduced
  resolution, 137 on three threads). `kakadu-97-no-mct-rgb.j2c` is new
  for the last kind: `kdu_compress -i
  src/testdata/kakadu-97-native-multitile-source.ppm -o
  src/testdata/kakadu-97-no-mct-rgb.j2c Creversible=no Cycc=no
  Clevels=3 Corder=RPCL Cblk={16,16} -rate 12` (Kakadu 8.4.1), which
  z2000 decodes to within 1 of `kdu_expand` in every sample.
- Requests for interleaved RGB on 3539x5120 images, the entry below
  against this one, in ms: the best single request of five interleaved
  runs, the window asked again.

  | file | window, reduction | one thread | four threads |
  |---|---|---|---|
  | 5/3 HT, one tile | 64, 0 | 0.201 to 0.158 | 0.230 to 0.177 |
  | 5/3 HT, one tile | 256, 0 | 0.699 to 0.554 | 0.605 to 0.505 |
  | 5/3 HT, one tile | 512, 2 | 0.214 to 0.174 | 0.229 to 0.200 |
  | 5/3 HT, one tile | 16, 3 | 0.011 to 0.012 | 0.061 to 0.058 |
  | 9/7 HT, one tile | 64, 0 | 0.650 to 0.513 | 0.592 to 0.525 |
  | 9/7 HT, one tile | 256, 0 | 1.785 to 1.447 | 1.159 to 1.013 |
  | 9/7 HT, one tile | 512, 2 | 0.429 to 0.384 | 0.522 to 0.478 |
  | 5/3, one tile | 64, 0 | 0.197 to 0.152 | 0.223 to 0.194 |
  | 9/7, one tile | 64, 0 | 0.646 to 0.527 | 0.671 to 0.579 |
  | 5/3, 1024-sample tiles | 64, 0 | 0.291 to 0.236 | 0.394 to 0.350 |
  | 9/7 HT, 512-sample tiles | 64, 0 | 0.988 to 0.786 | 1.399 to 1.222 |
  | 9/7, 256-sample tiles | 64, 0 | 0.992 to 0.818 | 1.601 to 1.327 |
  | 5/3, no component transform | 64, 0 | 0.201 to 0.161 | 0.225 to 0.182 |
  | 9/7, no component transform | 64, 0 | 0.904 to 0.517 | 0.743 to 0.527 |
  | 9/7, no component transform, the whole image | | 501 to 423 | 142 to 129 |

- The stage that writes the samples takes 0.003 ms of the 64-square
  reversible request where it took 0.050, 0.005 where 0.155 (9/7), and
  0.006 where 0.47 (9/7 without a component transform); of a
  256-square one 0.10 where 0.17 and 0.13 where 0.44, most of it the
  first touch of the image's 384 KiB. The whole 9/7 image without a
  component transform spends 29 ms there where it spent 117. The other
  whole images decode as before: of a pair of runs the second is the
  slower by more than the builds differ, in either order. A window as
  small as its view (16 samples at reduction 3) had nothing to cut,
  and the planar and native requests are unchanged (0.162 and 0.163
  ms, 0.342 and 0.347).
- Not changed: a planar request in one tile still copies the planes
  its decode has already cut, the native decode writes its 64-bit
  samples one at a time, and the reversible planar decode of a whole
  image runs its inverse transform on one thread.

### A Planar Decode Writes Its Samples In Vector Lanes, And A Window's Alone (0.3.0 line)

- With the two entries below, what a planar request on a window still
  did after its transform was shift and clamp every sample of the
  window view into new planes, which its caller then cut to the
  region. The view is wider than the region by what the synthesis
  reads: 160 by 160 samples for a 64-square region at full resolution,
  25,600 samples for 4,096, at about a nanosecond each with the page
  faults of planes of that size: 0.025 of 0.075 ms of the gray
  request, 0.09 of 0.25 of the RGB one (three planes, the inverse RCT
  a pixel at a time), and 0.18 of 0.60 of a 9/7 one, whose loop
  rounded one sample at a time behind a test for NaN.
- A planar decode now takes the part of its planes the caller keeps
  (`StrictPlanarCrop`: an area of the reference grid inside the one
  the planes cover, and of each component the first sample and the
  extent of its part, by the arithmetic of
  `cropStrictSamplePlanesToReferenceRect`).
  `decodeStrictPlanarRegionFromBlockCatalog` asks for the region's
  part of a view. The decodes that can cut write that part alone and
  say so (`applied`), and the planes are then the region's: the
  reversible decode with the level shift or the inverse RCT of three
  components, and the irreversible decode of whole planes, with the
  inverse ICT of an RGBA image or without. The others give their
  planes whole as before, and the caller cuts them: the 9/7 decode
  that streams rows on several threads, and RGBA with the RCT. No part
  is made where a component has no sample in the region at the
  request's resolution.
- The samples are written in vector lanes, a row at a time
  (`src/color.zig`): `shiftedRowToSamples` for the level shift and
  clamp of integer samples, `inverseRctIntoPlanesSaturated` for the
  inverse RCT into planes, `inverseIctIntoPlanes` for the inverse ICT
  into planes with the sums in the order of the scalar ones, and
  `floatRowToSamples`, which the streamed 9/7 decode had, for the
  irreversible whole-plane decode and the decode of components with
  transforms of their own. `shiftedWindowToSamples`,
  `floatWindowToSamples`, and `inverseRctIntoPlanesSaturated` take a
  window of a plane and run row bands on the request's threads, a band
  for each 65,536 samples, so a whole planar decode on several threads
  no longer ends with one thread writing every sample. The integer
  sums wrap, where the loops they replace left an overflow undefined.
- The same answers. One program built before and after this entry
  decodes each request four ways (the planar one call, the one call in
  codestream components, and an opened codestream twice) and writes
  the extents and a hash of the planes, or the error: the 220 files as
  before (219 of them hold a codestream the JP2 reader gives), 11,826
  requests (the 44 of the earlier checks and ten windows of up to 96
  samples inside the image, at reductions 0 to 3 on one and four
  threads), 14,444 decodes and 32,644 refusals; twelve damaged copies
  of each, 134,568 requests of 2,492 codestreams, 125,611 decodes and
  333,065 refusals; and eleven 3539x5120 images, 594 requests and 812
  decodes. The two builds' output is the same file in each case. The
  command line (`decode-temp-jp2`, `j2k-to-zraw`, `j2k-to-pgx` with
  nine sets of options over the 220 files) gives the same output and
  errors in all 5,058 runs. A test checks the four kernels against the
  scalar forms for 400 random windows (strides wider than the window,
  offsets, every bit depth, extremes that overflow, NaN and
  infinities, and windows that several threads share); another decodes
  the window views of twenty fixtures' tiles whole and with the part
  asked for, and finds the part to be the cut of the whole planes in
  all 479 cases where a decode cut (30 after an inverse RCT, 26
  irreversible, 45 at a reduced resolution, 77 of sampled components),
  and the planes whole in the 17 where it did not.
- Planar requests on the 3539x5120 images, the entry below against
  this one, in ms: the best single request of five interleaved runs.

  | file | window, reduction | one thread | four threads |
  |---|---|---|---|
  | gray 5/3 HT, one tile | 64, 0 | 0.074 to 0.054 | 0.092 to 0.069 |
  | gray 5/3 HT, one tile | 256, 0 | 0.277 to 0.227 | 0.314 to 0.266 |
  | gray 5/3 HT, one tile | 512, 2 | 0.077 to 0.055 | 0.099 to 0.077 |
  | gray 5/3 HT, one tile | 16, 3 | 0.006 to 0.006 | 0.015 to 0.015 |
  | RGB 5/3 HT, one tile | 64, 0 | 0.234 to 0.162 | 0.273 to 0.211 |
  | RGB 5/3 HT, one tile | 256, 0 | 0.83 to 0.70 | 1.01 to 0.84 |
  | gray 5/3, one tile | 64, 0 | 0.074 to 0.053 | 0.092 to 0.067 |
  | gray 5/3, 4096-sample tiles | 64, 0 | 0.077 to 0.055 | 0.096 to 0.067 |
  | gray 9/7, 256-sample tiles | 64, 0 | 0.596 to 0.442 | 0.731 to 0.614 |
  | gray 5/3, 64-sample tiles | 16, 0 | 0.006 to 0.006 | 0.012 to 0.011 |
  | gray 5/3 HT, the whole image | | 126 to 122 | 64 to 57 |
  | RGB 5/3 HT, the whole image | | 434 to 412 | 204 to 170 |
  | gray 9/7, 256-sample tiles, the whole image | | 1483 to 1486 | 429 to 456 |

- The stage that writes the samples takes 0.001 ms of the 64-square
  gray request where it took 0.025, 0.002 where 0.09 (RGB), and 0.002
  where 0.18 (9/7); of a whole image on one thread 8 ms where 13 (gray
  HT), 24 where 50 (RGB HT), and 15 where 39 (gray 9/7), and on eight
  threads 3 where 15 (gray HT: 76 to 68 ms the decode, RGB 217 to
  193). The whole 9/7 image on several threads streams its rows as
  before, and its two columns above differ by what two runs do. A
  window as small as its view (16 samples at reduction 3, or in a
  64-sample tile) had little to cut, and a window asked for the first
  time is its code-blocks' decode as before.
- Not changed: a request for interleaved RGB still writes the whole
  view and cuts it (0.054 of 0.20 ms of the 64-square RGB HT request,
  0.18 of 0.65 of the 9/7 one), the native decode already wrote the
  window alone, in 64-bit samples one at a time, and the reversible
  planar decode of a whole image still runs its inverse transform on
  one thread (36 of 68 ms of the gray image on eight threads, 108 of
  193 of the RGB one).

### A Request On An Opened Codestream Looks Only At Its Window's Code-Blocks (0.3.0 line)

- With the entry below, what the catalog stage of a small request
  still did was ask every code-block of the tile, twice: whether the
  region keeps its data (`StrictRegionBandWindows.retainsBlock`, as
  the request's assemblies are set up) and whether the window view
  holds it (`StrictWindowFrame.placement`, as the catalog is made). On
  an image of one tile that is 4,494 code-blocks a component for the
  few tens a 64-square window holds: 0.05 of 0.11 ms of the gray
  request, most of the stage.
- The code-blocks of a band are a grid: the precincts' and the code-
  blocks' partitions lie on one lattice, so every block is a cell
  between two column edges and two row edges. `open` makes that grid
  for each tile-component whose geometry it keeps (`StrictBlockGrid`,
  with the geometry): each band's column and row edges, in the band's
  own coordinates, and the block of each cell. Both questions ask
  whether a block's span meets an interval on each axis, so a band's
  answer is a range of columns and of rows: the first and last column
  the interval meets, the rows it meets, and the blocks of those cells
  marked in a bit set (`StrictBlockGrid.mark`).
  `initializeStrictLazyAssembliesGeometry` marks what the region keeps
  that way (`StrictRegionBandWindows.bandSelect`), and
  `strictPartialBlockCatalogFromAssemblies` what the view holds and
  what the region needs (`StrictWindowFrame.markPlacements`). The
  catalog is then made of the blocks whose bit is set in either or
  whose data a packet held (a bit the lazy assembly now keeps as it
  makes a block's entry), in the order of the blocks, as before.
- The grid is made only of what is one: `StrictBlockGrid.build` gives
  none unless every block of the tile-component is exactly one cell of
  its band, from edge to edge, with nothing the tests of one block
  would refuse; without a grid every block is asked as before. A tile-
  component of fewer than 64 code-blocks is given none, there being
  about a block a band to ask.
- The same answers. The 220 files as before, with ReleaseSafe: 28,908
  requests, 6,610 decoded the same, 22,034 refused by all with the
  same error, none answered by one and refused by another; with 20
  damaged copies of each, 529,584 requests of 4,012 codestreams,
  85,553 decoded the same, 280,615 refused by all with the same error,
  163,416 refused at `open` and by the one call, none differing; and
  nine 3539x5120 images, 1,188 requests, 440 decoded the same and 748
  refused by all. The command line (`decode-temp-jp2`, `j2k-to-zraw`,
  `j2k-to-pgx` with nine sets of options over the same files) gives
  the same output and errors as before the entry below in all 5,058
  runs. The test of the entry below now makes each of its catalogs a
  third way, with the grids taken away, and finds the same blocks;
  another builds the grid of every tile-component of six fixtures,
  checks each cell against its block and `mark` against the test of
  one block for random intervals, and that blocks which are no grid
  (one missing, one twice, one a sample wider) get none.
- The requests of the entry below, that entry against this one, in ms:
  the best single request of five interleaved runs on one thread and
  four on four.

  | file | window, reduction | again, one thread | again, four threads |
  |---|---|---|---|
  | gray 5/3 HT, one tile | 16, 3 | 0.023 to 0.006 | 0.032 to 0.017 |
  | gray 5/3 HT, one tile | 64, 0 | 0.111 to 0.076 | 0.132 to 0.091 |
  | gray 5/3 HT, one tile | 256, 0 | 0.31 to 0.28 | 0.38 to 0.34 |
  | gray 5/3 HT, one tile | 512, 2 | 0.091 to 0.077 | 0.117 to 0.095 |
  | gray 5/3 HT, one tile, native | 64, 0 | 0.38 to 0.34 | 0.42 to 0.39 |
  | RGB 5/3 HT, one tile | 16, 3 | 0.062 to 0.011 | 0.109 to 0.062 |
  | RGB 5/3 HT, one tile | 64, 0 | 0.32 to 0.19 | 0.34 to 0.23 |
  | RGB 5/3 HT, one tile | 256, 0 | 0.80 to 0.70 | 0.73 to 0.62 |
  | RGB 5/3 HT, one tile | 128, 1 | 0.19 to 0.125 | 0.23 to 0.17 |
  | RGB 9/7 HT, one tile | 64, 0 | 0.77 to 0.65 | 0.75 to 0.64 |
  | gray 5/3, one tile | 64, 0 | 0.113 to 0.074 | 0.133 to 0.089 |
  | RGB 9/7, one tile | 64, 0 | 0.79 to 0.65 | 0.77 to 0.67 |
  | gray 5/3, 4096-sample tiles, 256-sample precincts | 64, 0 | 0.104 to 0.074 | 0.117 to 0.094 |
  | RGB 5/3, 1024-sample tiles, 8 layers | 64, 0 | 0.30 to 0.29 | 0.42 to 0.43 |
  | gray 9/7, 256-sample tiles, 12 layers | 64, 0 | 0.60 to 0.59 | 0.76 to 0.75 |
  | RGB 9/7 HT, 512-sample tiles | 64, 0 | 1.01 to 1.00 | 1.42 to 1.43 |
  | gray 5/3, 64-sample tiles | 16, 0 | 0.006 to 0.006 | 0.014 to 0.014 |

  The stage itself, as the mean over a run's requests on one thread:
  0.057 to 0.011 ms for the 64-square gray HT window, 0.21 to 0.03 for
  the RGB one, 0.083 to 0.009 and 0.29 to 0.04 for the Part 1 images,
  and 0.025 to 0.004 for the 16-square window at reduction 3. With the
  entry below, the 64-square window asked again takes 0.076 ms where
  it took 0.20 (gray HT), 0.19 where 0.58 (RGB HT), 0.074 where 0.92
  (gray Part 1), and 0.65 where 3.7 (RGB 9/7 Part 1). Tiles of a few
  hundred samples have few code-blocks each and gain nothing; what a
  request spends there is the layers' bytes gathered and the tiles'
  own setup.

- What it costs: 4 bytes a code-block, 16 a band, and the edges, 0.66
  MB more for the 104 tiled fixtures (29.1 MB kept), and at `open` 0.08
  to 0.19 ms
  for the images of one tile (2.01 to 2.10 ms for the gray HT image,
  5.41 to 5.60 for the RGB one, 1.32 to 1.44 and 4.13 to 4.25 for the
  Part 1 ones), within the noise for the tiled ones.
- What is left of such a request is the window view and the listing of
  its own blocks, the copy of the decoded blocks out of the memory,
  the inverse transform, and the level shift into the output, which is
  not vectorized.

### A Request On An Opened Codestream Reads No Packet Header Again (0.3.0 line)

- With the entry below, a request that finds its code-blocks decoded
  is the catalog stage and little else: 0.17 of 0.21 ms of a 64-square
  gray HT window, 1.2 of 1.4 ms on a Part 1 image with one precinct a
  resolution. The stage walked the packets of the precincts the window
  meets and read their headers again, and a packet header is one run
  of bits about every code-block of its precinct: all the blocks of a
  resolution, where the image has one precinct a resolution, for the
  few the window holds. Every block so met was set up, and the bytes
  of the ones kept were copied into the request's catalog.
- `open` reads every packet header of every tile. It now keeps what
  they say of each code-block (`StrictTileContributions`): for every
  layer that holds data of the block, the coding passes and bytes the
  layer adds, the zero bit-planes, the codeword segment lengths where
  there is more than one segment, and where the bytes lie among the
  tile's packets. That is 32 bytes for each layer a block is in and 4
  a block. Whichever pass reads the headers at `open` records it
  (`StrictContributionRecorder`): the tile's reader where it reads
  them itself to find the packets, the audit of the headers where the
  packet lengths are signalled, so `open` still reads each header
  once. A tiled codestream keeps it with the tile's geometry, inside
  `kept_tile_bytes`; a codestream of one tile always keeps it.
- A request with a window makes its code-blocks of that
  (`strictPartialBlockCatalogFromContributions`): each block its
  region keeps is given its layers' contributions, up to the request's
  layer limit, by the step the walk gives them with
  (`appendStrictPacketAuditBlock`), and ends as the walk leaves it. No
  header is read and no precinct's tag trees are built. In a
  codestream of one layer the block's bytes stay where they are in the
  packets and the catalog points at them (`payloads_borrowed`, which
  the reduction's compaction now leaves in place); with several layers
  they are gathered into the catalog once, as before. Where it does
  not apply (nothing kept for the tile, no window view, a contribution
  the step refuses) the request walks the packets as before, and the
  walk decides and reports.
- A request no longer looks at the blocks outside its window in a
  precinct its window meets, as it has not looked at the blocks of the
  other precincts since their packets were first passed over: `open`
  read their headers, and their data is not decoded.
- The same answers. The 220 files of the entries below, as RGB,
  planar, and native requests, each asked of the one call, twice of an
  opened codestream with the default memory, and twice of one with 80
  KiB or none, in ReleaseSafe: 28,908 requests, 6,610 decoded the
  same, 22,034 refused by all with the same error, 264 refused at
  `open` and by the one call, none answered by one and refused by
  another. (The damaged copies and the large images were run with the
  entry above, which builds on this one.) A test makes the partial
  catalog both ways, by the walk and of the kept contributions, for
  random windows, reductions, and layer limits of 26 fixtures and of
  damaged copies that still open: 711 catalogs in a Debug run, 421 of
  one-layer streams with the bytes left in the packets, every block
  whose data the request keeps equal field for field and byte for
  byte, the others listed alike.
- 3539x5120 images made with Kakadu 8.4.1, a request asked again of an
  opened codestream with the default memory for decoded blocks, the
  entry below against this one, in ms: the best of 100 to 1,500
  requests in each of five interleaved runs on one thread and four on
  four.

  | file | window, reduction | again, one thread | again, four threads |
  |---|---|---|---|
  | gray 5/3 HT, one tile | 16, 3 | 0.047 to 0.023 | 0.064 to 0.033 |
  | gray 5/3 HT, one tile | 64, 0 | 0.199 to 0.111 | 0.239 to 0.136 |
  | gray 5/3 HT, one tile | 256, 0 | 0.39 to 0.31 | 0.51 to 0.37 |
  | gray 5/3 HT, one tile | 512, 2 | 0.154 to 0.092 | 0.175 to 0.115 |
  | gray 5/3 HT, one tile, native | 64, 0 | 0.49 to 0.38 | 0.54 to 0.43 |
  | RGB 5/3 HT, one tile | 16, 3 | 0.134 to 0.061 | 0.211 to 0.114 |
  | RGB 5/3 HT, one tile | 64, 0 | 0.58 to 0.31 | 0.58 to 0.36 |
  | RGB 5/3 HT, one tile | 256, 0 | 1.10 to 0.81 | 1.05 to 0.98 |
  | RGB 5/3 HT, one tile | 128, 1 | 0.41 to 0.19 | 0.44 to 0.26 |
  | RGB 9/7 HT, one tile | 64, 0 | 1.05 to 0.78 | 0.97 to 0.77 |
  | gray 5/3, one tile | 64, 0 | 0.92 to 0.115 | 1.03 to 0.14 |
  | RGB 9/7, one tile | 64, 0 | 3.68 to 0.79 | 2.28 to 1.01 |
  | gray 9/7, 256-sample tiles, 12 layers | 64, 0 | 0.73 to 0.59 | 0.87 to 0.80 |
  | gray 5/3, 4096-sample tiles, 256-sample precincts | 64, 0 | 0.193 to 0.107 | 0.239 to 0.129 |
  | RGB 5/3, 1024-sample tiles, 8 layers | 64, 0 | 0.59 to 0.31 | 0.78 to 0.44 |
  | RGB 9/7 HT, 512-sample tiles | 64, 0 | 1.28 to 1.02 | 1.76 to 1.51 |
  | RGB 9/7 HT, 512-sample tiles | 16, 3 | 0.034 to 0.014 | 0.264 to 0.226 |
  | RGB 9/7, 256-sample tiles, 12 layers | 64, 0 | 1.17 to 1.05 | 1.83 to 1.71 |
  | gray 5/3, 64-sample tiles | 16, 0 | 0.009 to 0.006 | 0.017 to 0.012 |

  The stage itself, as the mean over a run's requests on one thread:
  0.21 to 0.07 ms for the 64-square gray HT window, 0.46 to 0.23 for
  the RGB one, 1.0 to 0.07 for the gray Part 1 image, 4.0 to 0.28 for
  the RGB 9/7 Part 1 one, and 0.49 to 0.14 on the 8-layer tiles. A
  window asked for the first time saves the same: 0.23 to 0.08, 0.63
  to 0.20, 1.34 to 0.07, 4.3 to 0.22, and 0.67 to 0.18 ms of requests
  that take 2.4, 4.2, 18, 37, and 32 ms, most of it block decode.

- What it costs. `open` takes 2 to 7% longer on these images where the
  codestream has one layer (1.94 to 2.04 ms for the gray HT image,
  5.27 to 5.56 for the RGB one, 1.27 to 1.33 and 4.05 to 4.22 for the
  Part 1 ones, 3.49 to 3.71 for 512-sample HT tiles) and 10 and 16% on
  two with 12 and 8 layers (6.0 to 6.6 and 5.8 to 6.7 ms; a third, of
  12 layers, 13.0 to 13.4), the median of the best of 40 opens in each
  of twelve interleaved runs. The memory: 162 KiB for the gray image
  of one tile and 485 KiB for the RGB one (4,494 and 13,482 code-
  blocks, files of 11.7 and 26 MB), 1.5 MB for the RGB image of
  8-layer tiles and 1.8 MB for the gray one of 12-layer tiles, which
  hold 2.9 and 4.9 MB of catalogs and geometry in all, and 2.0 MB of
  21 for 4,480 tiles of 64 samples. The 104 tiled fixtures keep 28.5
  MB where they kept 26.6. Recording first into lists that were then
  sorted by block cost two to three times as much, so the items are
  kept in the order read, each naming the block's next.
- What a request that finds its blocks still pays in the stage is two
  passes over a bit or a record per code-block of the tile (which
  blocks the region keeps, which the view holds), the listing of its
  own blocks, and the window view; then the copy out of the memory and
  the transform. A request without a view (more than half of the tile)
  walks the packets as before, and so does the one call.

### An Opened Codestream Keeps The Code-Blocks It Decoded (0.3.0 line)

- With the entries below a small request on an opened codestream is
  Tier-1 of whole code-blocks and little else: block decode was 65 to
  75% of a 16- or 64-square request on an HT image and nearly all of
  one on a Part 1 image. A request decodes every code-block its window
  needs whole, at every resolution, so the next request nearby decodes
  most of the same blocks again, and any two requests share those of
  the coarse resolutions.
- An opened codestream now keeps what Tier-1 gave for a block and hands
  it to the next request that asks for the same decode. A block is
  known by its tile, its component, its index among the
  tile-component's code-blocks, the coding passes and payload bytes the
  request's layers give it, the size decoded, and whether the
  coefficients are 32 or 64 bits wide
  (`StrictPacketBlock.source_index`, `StrictCachedBlock`). Two decodes
  with one key read the same bytes with the same decoder. What is kept
  is the samples before dequantization and the ROI shift, the whole
  block even where a window view uses a part of it. A decode that fails
  keeps nothing and fails again with the same error. The serial decode
  and the block workers ask right after the checks of the block's
  catalog entry, in the reversible, irreversible, planar, and native
  decodes alike.
- The memory (`src/block_cache.zig`) is allocated once by `open`, from
  the allocator `open` was given, and never grows: up to
  `OpenOptions.decoded_block_bytes`, 32 MiB by default, and less for an
  image all of whose samples fit in less (five bytes a sample and
  128 KiB). It is cut into up to sixteen shards, each a ring of bytes
  written in order with a four-way table of what lies where; a block
  stands until the ring's writer comes round to it, so the blocks kept
  longest are written over and nothing is freed or moved. A block is
  kept in one, two, or four bytes a sample, the fewest its samples fit
  in: one or two for most blocks of an 8-bit image. A request whose
  output would not fit in the memory at four bytes a sample decodes
  without it, so that one whole-image decode does not write over what
  the small requests share. Zero keeps nothing.
  `opened.decodedBlockBytes()` says what is held,
  `opened.decodedBlockCounts()` how many blocks were found, not found,
  and kept, and `DecodeTimings.t1_cached_blocks` how many a profiled
  request did not decode. Threads that share an opened codestream share
  the memory; a shard's lock is held for one copy of a block.
- The same answers. The 220 files of the entries below and 20 damaged
  copies of each, as RGB, planar, and native requests, each asked of the
  one call, twice of an opened codestream with the default memory, and
  twice of one with 80 KiB or none (and about half, three quarters, or
  none of the tiles' catalogs), in ReleaseSafe: 529,584 requests, 85,553
  decoded the same, 280,615 refused by all with the same error, 163,416
  refused at `open` and by the one call, none answered by one and
  refused by another, the totals of the entries below. Of the undamaged
  files' 28,908 requests the opened codestreams with the default memory
  took 628,077 blocks from it and decoded 236,571. Nine 3539x5120
  images: 1,188 requests, 440 decoded the same and 748 refused alike,
  189,365 blocks taken and 27,937 decoded. The decode commands of the
  command line, which keep nothing, write the same bytes and messages as
  before in 5,058 runs over the 220 files. A new test asks random
  windows of eighteen fixtures (HT, mixed HT with ROI, every Part 1
  code-block style, layers, tiles, sampled components, origins, both
  transforms) at reductions to 3 and layer limits to 3 as native,
  planar, and RGB requests: each answers as its one call, with the
  default memory and with 80 KiB; a request that decoded finds blocks
  when asked again and answers the same; with every kept sample changed
  it answers something else nearly every time, which shows the samples
  it returns are the kept ones, and with the memory emptied it decodes
  anew. With no memory nothing is kept. In 80 KiB over a 208x176 image
  of 8- and of 16-bit samples the writer comes round several times, the
  requests answering as the one call throughout; the cache's own tests
  check each width a block is kept in at its limits. A request too large
  for the memory leaves it alone. Four threads that share an opened
  codestream decode 24 windows each as the one call does, six times
  over, with both sizes of memory.
- 3539x5120 images made with Kakadu 8.4.1, a request on an opened
  codestream without the memory and with it, in ms. "Again" is the same
  request repeated, the best of 30 to 1,500 requests in each of seven
  interleaved runs on one thread and five on four. "Pan" is the
  window moved four samples right and down 300 times, and "anywhere"
  30 to 1,500 such windows at random places of the image, both the
  mean request of the best of five runs on one thread, with the share
  of blocks found.

  | file | window, reduction | again, one thread | again, four threads | pan | anywhere |
  |---|---|---|---|---|---|
  | gray 5/3 HT, one tile | 64, 0 | 0.87 to 0.21 | 0.41 to 0.23 | 0.67 to 0.25 (97%) | 0.57 to 0.36 (68%) |
  | gray 5/3 HT, one tile | 256, 0 | 1.29 to 0.40 | 0.67 to 0.48 | 1.35 to 0.48 (98%) | 1.40 to 0.78 (67%) |
  | gray 5/3 HT, one tile | 512, 2 | 0.49 to 0.15 | 0.28 to 0.18 | | |
  | gray 5/3 HT, one tile | 16, 3 | 0.137 to 0.045 | 0.089 to 0.060 | | 0.161 to 0.063 (98%) |
  | gray 5/3 HT, one tile, native | 64, 0 | 1.15 to 0.48 | 0.69 to 0.53 | 1.12 to 0.53 (97%) | 0.93 to 0.76 (68%) |
  | RGB 5/3 HT, one tile | 64, 0 | 2.73 to 0.59 | 1.16 to 0.56 | 2.04 to 0.64 (97%) | 2.11 to 1.12 (63%) |
  | RGB 5/3 HT, one tile | 256, 0 | 4.02 to 1.09 | 1.69 to 0.95 | 4.89 to 1.39 (97%) | 4.04 to 3.42 (50%) |
  | RGB 5/3 HT, one tile | 128, 1 | 2.00 to 0.40 | 0.85 to 0.39 | | |
  | RGB 5/3 HT, one tile | 16, 3 | 0.41 to 0.13 | 0.28 to 0.21 | | 0.51 to 0.21 (97%) |
  | RGB 9/7 HT, one tile | 64, 0 | 3.76 to 1.06 | 1.65 to 0.96 | 3.39 to 1.23 (97%) | 3.13 to 2.04 (58%) |
  | gray 5/3, one tile | 64, 0 | 17.5 to 0.92 | 5.56 to 1.01 | 11.2 to 1.48 (96%) | 9.85 to 6.93 (35%) |
  | RGB 9/7, one tile | 64, 0 | 38.3 to 3.53 | 11.2 to 2.21 | 36.7 to 5.59 (94%) | 22.5 to 17.1 (30%) |
  | gray 5/3, 4096-sample tiles, 256-sample precincts | 64, 0 | 16.7 to 0.20 | 4.75 to 0.21 | 10.5 to 0.50 (97%) | 9.16 to 5.21 (43%) |
  | RGB 9/7 HT, 512-sample tiles | 64, 0 | 3.06 to 1.22 | 2.08 to 1.61 | 2.12 to 1.09 (97%) | 2.03 to 1.44 (63%) |
  | RGB 9/7 HT, 512-sample tiles | 16, 3 | 0.074 to 0.032 | 0.244 to 0.241 | | 0.118 to 0.050 (93%) |
  | gray 5/3, 64-sample tiles | 16, 0 | 0.248 to 0.009 | 0.068 to 0.018 | | 0.59 to 0.49 (23%) |

  A request at random places decodes its finest code-blocks anew and
  finds the coarser ones, which a growing part of the image shares; the
  Part 1 images gain less there because their finest blocks, three
  quarters of the samples, are what costs. The windows of a moving
  request lie where the still one does at first and cost less further
  on, which is why its times without the memory are below those of the
  request asked again.

- What a block costs the request that decodes it first: a pass to find
  its width, a copy, and the page faults of memory not written before
  (about 0.5 µs for every 4 KiB): for a 64-square block kept in one or
  two bytes a sample 0.6 to 0.8 µs into memory written before and 1.1
  to 1.8 µs into memory that was not, against roughly 20 µs to decode
  it with HT. The first request after `open`, which finds nothing, is
  8 to 22% slower with the memory on HT images (2.11 to 2.30 ms for a
  64-square gray window, 4.07 to 4.50 ms for an RGB one, 0.58 to 0.71
  ms for a 512-square gray window at reduction 2; on four threads 2 to
  11%) and within 2% on Part 1 images; the worst is a request of very
  small blocks, a 16-square window at reduction 3 of 512-sample HT
  tiles, 0.083 to 0.134 ms. Once the rings have been written through,
  the page faults are gone. Kept as 32-bit samples a block cost up to
  three times as much; a table cleared whole, at `open` or at the first
  block, cost 0.3 to 0.4 ms, so the table is cleared a page at a time
  where a block is first recorded. `open` itself is unchanged: with and
  without the memory in one process it takes the same.
- A request for the whole image at a reduction where its output fits
  the memory is kept like any other: the gray HT image at reduction 1
  (1770x2560) takes 26.8 ms on one thread without the memory, 29.5 the
  first time with it, and 11.4 asked again (15.7, 17.0, and 11.1 on
  four threads); the gray Part 1 image 426 ms and, asked again, 11.1;
  the RGB HT image at reduction 2 20.3, 23.1, and 8.7 ms. At full
  resolution these images do not fit 32 MiB and decode as before.
- On four threads a repeated HT request gains less (a 64-square gray
  window 0.41 to 0.23 ms, an RGB one 1.16 to 0.56 ms, and nothing for
  a 16-square window of 512-sample tiles), because what is left is not
  block decode. What a request that finds everything still pays is the
  catalog stage, the copy out of the memory, and the transform; of a
  64-square gray HT window the stage is then 0.17 of 0.21 ms.
- Not done: the 32- and 64-bit decodes do not share blocks (a planar
  and a native request of one window each decode it once); the blocks
  written over are the oldest kept, not the least used; the one call
  and the command line keep nothing.

### An Opened Codestream Finds Out Once Whether A Tile's Code-Blocks Cover It (0.3.0 line)

- Before a window of a tile is decoded, the tile's code-blocks are
  checked whole: those of the bands the reduction keeps must cover the
  reduced tile-component exactly, without a gap or an overlap. The
  check marks a bit per sample of that area and compares the rows, so
  at full resolution it cleared, marked, and read 2.2 MiB for a
  3539x5120 tile-component, about 1.3 ms, whatever the window: more
  than the rest of a 64-square request on a gray HT image. It was the
  one thing a region request on an opened codestream still did per
  sample of the tile rather than per code-block.
- The check reads the tile-component's size, origin, and bands, the
  places of its code-blocks, and the reduction, and nothing else of the
  request. In an opened codestream all but the reduction belong to the
  geometry `open` keeps, so the geometry now holds the answer per
  reduction (`StrictComponentGeometry.coverage`: unknown, whole, or
  broken). The first region request at a reduction makes the check and
  stores what the code-blocks answered; later ones read it. A request
  that asks something else of the code-blocks than the geometry itself
  does (another size, origin, or band list) checks for itself, and a
  check that fails for want of memory stores nothing. Threads may share
  an opened codestream, so the cells are atomic; requests that find an
  answer at the same time store the same one. A kept geometry is a byte
  per resolution larger, which `keptTileBytes` counts.
- Who takes it: the requests of the entry below, which list only the
  window's code-blocks (a region, a tile whose geometry is kept, a view
  of at most half the tile). A request that decodes a whole tile, or a
  window of more than half of one, makes the check on its own catalog
  as before, on several threads where it has them; so do the one call
  and the command line.
- The same answers. The 220 files of the entries below and 20 damaged
  copies of each, as RGB, planar, and native requests, one call against
  an opened codestream that kept everything and one that kept about
  half, three quarters, or nothing, in ReleaseSafe: 529,584 requests,
  85,553 decoded the same, 280,615 refused by all with the same error,
  163,416 refused at `open` and by the one call, none answered by one
  and refused by another, the totals of the two entries below. Nine
  3539x5120 images: 1,188 requests, 440 decoded the same and 748
  refused alike. A new test asks random small windows of twelve
  fixtures as native, planar, and RGB requests at every reduction to 4:
  each answers as its one call; where a
  request left an answer, it is for its reduction alone and is what the
  check says of the geometry directly; the request again adds none;
  with "broken" stored in its place the request that decoded is refused
  as the check refuses, and decodes again with "whole" put back; a
  request for the whole image decodes whatever is stored. Four threads
  that share an opened codestream and start without answers decode 24
  windows each as the one call does, eight times over.
- 3539x5120 images made with Kakadu 8.4.1, a request on an opened
  codestream before and after, the best of 80 to 1,500 requests in each
  of nine interleaved runs on one thread and seven on four, in ms. The
  first request at a reduction still pays the check; these are the
  later ones.

  | file | window, reduction | one thread | four threads |
  |---|---|---|---|
  | gray 5/3 HT, one tile | 64, 0 | 2.14 to 0.87 | 1.66 to 0.41 |
  | gray 5/3 HT, one tile | 128, 1 | 0.96 to 0.62 | 0.65 to 0.30 |
  | gray 5/3 HT, one tile | 512, 2 | 0.59 to 0.49 | 0.37 to 0.28 |
  | gray 5/3 HT, one tile | 16, 3 | 0.167 to 0.136 | 0.121 to 0.087 |
  | gray 5/3 HT, one tile, native | 64, 0 | 2.40 to 1.14 | 1.94 to 0.72 |
  | RGB 5/3 HT, one tile | 64, 0 | 4.08 to 2.71 | 2.50 to 1.15 |
  | RGB 5/3 HT, one tile | 256, 0 | 5.28 to 4.02 | 3.02 to 1.71 |
  | RGB 5/3 HT, one tile | 128, 1 | 2.31 to 1.99 | 1.20 to 0.83 |
  | RGB 5/3 HT, one tile | 16, 3 | 0.44 to 0.41 | 0.32 to 0.28 |
  | RGB 9/7 HT, one tile | 64, 0 | 5.04 to 3.75 | 2.97 to 1.64 |
  | gray 5/3, one tile | 64, 0 | 18.4 to 17.4 | 6.75 to 5.46 |
  | RGB 9/7, one tile | 64, 0 | 39.4 to 37.9 | 12.6 to 11.2 |
  | gray 5/3, 4096-sample tiles, 256-sample precincts | 64, 0 | 17.3 to 16.6 | 5.70 to 4.75 |

  The three components of an RGB image have one geometry and were
  checked once before as well, so the RGB images gain what the gray one
  does, of a longer request. The check costs a quarter as much at each
  further reduction, which is why the 16 window at reduction 3 gains
  0.03 ms. Tiles of 1024 samples and fewer are as they were (a 64
  window of RGB 5/3 1024-sample tiles 32.1 and 32.0 ms, of RGB 9/7 HT
  512-sample tiles 3.10 and 3.07 ms, a 16 window of gray 64-sample
  tiles 0.24 and 0.25 ms), and so is `open`, which allocates the cells:
  the best of 15 opens of 4,480 tiles of 64 samples, in eight
  interleaved runs, was 50 to 58 ms before and 50 to 57 after (53.3
  and 53.8 on average), and of the RGB 5/3 HT image 6.0 and 5.1 ms.
- In a 64-square request at full resolution on the gray HT image the
  HT block decode is now three quarters of the time; listing the
  window's code-blocks and setting up the walk, the two passes left
  over a bit or a record per code-block of the tile, are 2.5% and 2%
  there, and 8% and 4.5% of a 16-square request at reduction 3.

### A Region Request On An Opened Codestream Leaves The Tile's Other Code-Blocks Alone (0.3.0 line)

- A region request on an opened codestream read only the packets that
  hold something it keeps, but around that walk it still worked on
  every code-block of the tile: an entry of the tile's assembly was set
  up for each before the walk (about 180 bytes), and each was copied
  into the block catalog after it (about 110 bytes), where the request
  marked, compacted, placed, and checked them all. On a tile of
  thousands of code-blocks that decode fast this was most of a small
  request: a 16-square window at reduction 3 of a 3539x5120 RGB HT
  image in one tile, 17,700 code-blocks, took 1.6 ms, about 0.5 ms of
  it in the window's own code-blocks.
- Such a request now sets up an entry when a packet first holds data
  of its code-block, and lists in the block catalog only the
  code-blocks its window view holds. The view decides which those are,
  and it used to be made of the finished catalog, so what it decides
  before it looks at a block is now found first, from the tile's
  extents and the kept geometry (`StrictWindowFrame`). The walk reads,
  checks, and keeps what it did; every check the whole catalog's
  build makes of a code-block a packet held data of is still made; and
  the check that the tile's code-blocks cover its bands reads them from
  the geometry.
- Who takes it: a request with a region, on a tile whose geometry
  `open` kept (a codestream that is one tile always, a tile of many up
  to `OpenOptions.kept_tile_bytes`), when a window view applies, which
  is when the view is at most half the tile. Every other request, and
  the one call, and with it the command line, sets up and lists every
  code-block as before. Where the prediction cannot stand in for the
  catalog (the region needs a code-block outside the view) the request
  makes the whole assembly and catalog of what it read; no stream
  among the tests needs that. A profiled request counts in
  `packet_catalog_payload_bytes_discarded` the listed code-blocks
  alone.
- The same answers. The 220 files of the entries below and 20 damaged
  copies of each, as RGB, planar, and native requests with regions,
  tiles, layer limits, and reductions, one call against an opened
  codestream that kept everything and one that kept about half, three
  quarters, or nothing, in ReleaseSafe: 529,584 requests, 85,553
  decoded the same, 280,615 refused by all with the same error,
  163,416 refused at `open` and by the one call, none answered by one
  and refused by another; these are the totals of the entry below, as
  they must be. Nine 3539x5120 images, three of them HT in one tile:
  1,188 requests, 440 decoded the same and 748 refused alike. The
  command line gives the same bytes or error in 5,058 runs. A new test
  builds, for 26 fixtures and damaged copies of them, the lazy
  assemblies and the partial catalog beside the whole ones for random
  small windows, reductions, layer limits, thread counts, and both
  views: the walks count the same, lazy assemblies made whole give the
  whole catalog, and every listed code-block equals its entry in the
  whole catalog, payload included (1,836 partial catalogs with 24,483
  code-blocks listed, 2,282 of them without data, 24,980 left out, and
  224 components set aside). The existing tests of the opened
  codestream decode through a partial catalog more than a thousand
  times, in all three kinds of request.
- 3539x5120 images made with Kakadu 8.4.1, a request on an opened
  codestream before and after, on one thread, five interleaved runs of
  40 to 3,000 requests each: the catalog stage of the request (median
  of the runs' means) and, in brackets, the whole request (best) in ms.
  The window is at reduction 3 and 2, in the last file, whose tiles
  have two levels, at 0 and 2.

  | file | tiles | 16 window | 512 window |
  |---|---|---|---|
  | RGB 5/3 HT, one tile | 1 | 1.64 to 0.24 (1.60 to 0.46) | 1.69 to 0.35 (2.76 to 1.65) |
  | RGB 9/7 HT, one tile | 1 | 1.61 to 0.27 (1.94 to 0.81) | 1.74 to 0.38 (3.93 to 2.75) |
  | gray 5/3 HT, one tile | 1 | 0.55 to 0.09 (0.54 to 0.17) | 0.44 to 0.13 (0.90 to 0.59) |
  | gray 5/3, one tile | 1 | 0.43 to 0.12 (2.89 to 2.56) | 0.49 to 0.22 (10.3 to 9.9) |
  | RGB 9/7, one tile | 1 | 1.34 to 0.32 (13.0 to 12.0) | 1.53 to 0.58 (33.2 to 31.9) |
  | gray 5/3, 4096-sample tiles, 256-sample precincts | 2 | 0.36 to 0.10 (2.83 to 2.55) | 0.41 to 0.15 (10.2 to 9.9) |
  | RGB 5/3, 1024-sample tiles, precincts, 8 layers | 20 | 0.12 to 0.06 (2.94 to 2.88) | 0.56 to 0.23 (16.5 to 15.9) |
  | RGB 9/7 HT, 512-sample tiles | 70 | 0.036 to 0.036 (0.075 to 0.075) | 0.24 to 0.26 (1.19 to 1.17) |
  | gray 5/3, 64-sample tiles | 4,480 | 0.008 to 0.009 (0.25 to 0.24) | 0.37 to 0.39 (2.80 to 2.77) |

  The stage before was 1.0 to 1.6 ms from run to run on the first two
  files: the request allocated and filled about 5 MiB for the
  code-blocks it did not decode. A 256-square window at full resolution
  of those two: 1.87 to 0.71 (6.7 to 5.6) and 1.97 to 0.68 (8.3 to
  7.2). The native request, which reports no stages, on the gray HT
  image: 0.46 to 0.17 ms for the 16 window. On four threads the stage
  is the same, so the whole request gains more: the 16 window of the
  RGB 5/3 HT image takes 1.03 to 0.31 ms, of the gray one 0.40 to 0.12,
  of the RGB 9/7 image without HT 4.6 to 3.7, and of the 4096-sample
  tiles 1.15 to 0.82 ms.
- Tiles of few code-blocks have nothing to gain and lose nothing that
  can be measured: a tile that the window covers by more than half is
  set aside before anything is predicted. The 512 window over RGB 9/7
  256-sample tiles with twelve layers measured 0.42 to 0.55 ms in the
  stage, which is the two-valued copy of the entry below: over seven
  heap arrangements each build takes 0.33 to 0.57 ms, 0.44 on average
  for both.
- `open` is as it was (best of 21 in three interleaved runs: 5.5 ms for
  the RGB 5/3 HT image, 1.1 to 1.3 for the 4096-sample tiles, 53 to 57
  for the 4,480 tiles, before and after).

### A Request On An Opened Codestream Visits Only Its Tiles (0.3.0 line)

- A request on an opened tiled codestream walked the whole tile grid
  four times to pass over the tiles it does not select, with a copy of
  each tile's coding; an image may have 65,535 tiles. The tiles a
  window can meet follow from the grid (`tile_grid.Grid.tilesMeeting`),
  and a request now visits those alone. All the one call finds in a
  tile it does not select is that the request asks for more resolution
  levels or layers than the tile has, or, in the native decode, that
  the tile is outside its profile. `open` notes the fewest levels of
  any tile and whether every tile is in the native profile; a request
  past them walks every tile as before, and is refused by the tile and
  with the error of the one call.
- The geometry of a tile's code-blocks (its bands, its code-blocks, and
  the index from precincts to code-blocks) was derived again at every
  request, and twice in a tile whose packets come back to a precinct
  after those of another, as several layers in LRCP order do. `open`
  now keeps it beside the tile's packet catalog, for a codestream that
  is one tile always, and a walk over packet headers borrows the
  geometry it is given. The second derivation is gone from the one
  call as well.
- Changed, in what no candidate has: `OpenOptions.tile_catalog_bytes`
  is `kept_tile_bytes`, `default_tile_catalog_bytes` is
  `default_kept_tile_bytes`, and `tileCatalogBytes()` is
  `keptTileBytes()`, since the limit bounds catalogs and geometry
  together. Catalogs come first: tiles are taken in order while their
  catalogs fit, and geometry is kept, from the first tile on, in what
  the catalogs leave. Geometry is a record per code-block and precinct
  and a few kilobytes a tile: about 300 KiB for a 3539x5120 image in
  64-sample code-blocks, whose components of one shape share it.
- Fewer copies on the way: per code-block and packet a request copied a
  kilobyte of window bounds, a component's quantization, and a
  resolution's record to read a field of each.
- The same answers. The 220 files of the entries below and 20 damaged
  copies of each, as RGB, planar, and native requests with regions,
  tiles, layer limits, and reductions up to and past the levels of the
  tiles, one call against an opened codestream that kept everything and
  one that kept about half, three quarters, or nothing, in ReleaseSafe:
  529,584 requests, 85,553 decoded the same, 280,615 refused by all
  with the same error, 163,416 refused at `open` (whatever the limit)
  and by the one call, no request answered by one and refused by
  another. The command line, which does not open codestreams, gives the
  same bytes or error in 5,058 runs. Two new tests: the tiles a
  rectangle can meet against a walk over the grid, on 3,000 random
  grids; and eight tiled fixtures, among them tiles and components with
  fewer levels than the main header gives, held to the one calls for
  regions, tiles, layer limits, and reductions on both sides of what
  every tile has. The test of the entry below also opens with half the
  limit and with room for the catalogs alone, which keeps every catalog
  and no geometry.
- 3539x5120 images made with Kakadu 8.4.1, a request on an opened
  codestream before and after, on one thread, five interleaved runs of
  40 to 3,000 requests each: the catalog stage of the request (median
  of the runs' means) and, in brackets, the whole request (best) in ms.
  The window is at reduction 3 and 2, in the last two files, whose
  tiles have three and two levels, at 0 and 2.

  | file | tiles | kept | 16 window | 512 window |
  |---|---|---|---|---|
  | gray 5/3, 4096-sample tiles, 256-sample precincts | 2 | 323 KiB | 0.91 to 0.31 (3.22 to 2.84) | 0.96 to 0.36 (10.6 to 10.2) |
  | RGB 5/3, 1024-sample tiles, precincts, 8 layers | 20 | 1.3 MiB | 0.17 to 0.12 (3.06 to 3.04) | 0.47 to 0.31 or 0.50 (16.2 to 16.3) |
  | RGB 9/7, 256-sample tiles, 12 layers | 280 | 7.2 MiB | 0.051 to 0.036 (0.21 to 0.19) | 0.57 to 0.35 (5.5 to 5.4) |
  | RGB 9/7 HT, 512-sample tiles | 70 | 1.0 MiB | 0.051 to 0.039 (0.088 to 0.075) | 0.29 to 0.23 (1.24 to 1.21) |
  | gray 5/3, one tile | 1 | | 0.94 to 0.41 (3.26 to 2.89) | 1.08 to 0.46 (10.6 to 10.3) |
  | RGB 9/7, one tile | 1 | | 2.09 to 1.30 (13.4 to 13.1) | 1.99 to 1.47 (33.7 to 33.0) |
  | gray 5/3, 64-sample tiles | 4,480 | 18.2 MiB | 0.015 to 0.008 (0.58 to 0.25) | 0.56 to 0.33 (3.4 to 2.9) |
  | gray 9/7, 32-sample tiles | 17,760 | 63.1 MiB | 0.022 to 0.010 (1.34 to 0.058) | 1.21 to 0.60 (4.3 to 2.5) |

  In the last two rows most of the gain is outside the stage, in the
  walks over the grid. The native request, which reports no stages:
  the 16 window takes 0.64 to 0.20 ms in the 64-sample tiles, 1.89 to
  0.048 ms in the 32-sample ones, and 0.092 to 0.057 ms in gray 9/7
  256-sample tiles with twelve layers. On four threads the stage is
  the same and so a larger part: in the first row the 16 window takes
  1.55 to 1.11 ms and the 512 window 3.60 to 3.23 ms.
- The stage of one row has two values. A request copies the bytes of
  the code-blocks it keeps into a buffer it allocates, and in some
  processes that copy takes four times as long, 0.2 ms of that row's
  512 window. Which it is follows from what the process allocated
  before `open` (a few allocations ahead of it switch it), so from
  where the buffers land; time outside the program is the same in
  both, which speaks against page faults. The code before this change
  measured 0.47 to 0.61 ms in every such arrangement. The cause is not
  found.
- `open` takes as long or less. It derived a tile's geometry in each
  reading of the tile's packets, and once more for an audit that reads
  the headers of a tile with packet lengths; it now derives the one it
  keeps and lends it to them. Best of 21 in three interleaved runs, in
  ms: 4.9 to 3.6 for the HT tiles, 3.1 to 2.9 for 1024-sample tiles
  with PLT, 14.5 to 12.6 for 1,120 tiles of 128 samples with PLT, and
  within the noise for the others (1.23 to 1.22 for the 4096-sample
  tiles, 52 to 51 for the 4,480 tiles).

### An Opened Codestream Keeps Its Tiles' Packet Catalogs (0.3.0 line)

- A request on an opened tiled codestream located the packets of every
  tile it selected again: `open` read each tile's packet catalog to
  check its packet headers and freed it. The catalog depends on the
  codestream alone, so `open` now keeps it, and the RGB, planar, and
  native requests take the kept one. A codestream that is one tile has
  kept its catalog since `OpenedCodestream` exists.
- New: `OpenedCodestream.openWithOptions(allocator, bytes, .{
  .kept_tile_bytes = n })` bounds the memory in kept catalogs, about
  80 bytes per packet, and for a tile with packed packet headers (PPM,
  PPT) a copy of its packets as well. The default,
  `default_kept_tile_bytes`, is 64 MiB; zero keeps none. Tiles are
  taken in order while their catalogs fit, and a request that selects
  another tile reads its catalog as before. `keptTileBytes()` says
  how much is held. `open(allocator, bytes)` is `openWithOptions` with
  the default. (The names are those of the entry above, which made the
  limit bound a tile's geometry too.)
- The same answers. The 220 files of the entries below and 20 damaged
  copies of each, as RGB, planar, and native requests, one call against
  an opened codestream that kept every catalog and one that kept about
  half or none, in ReleaseSafe: 433,296 requests, 81,750 decoded the
  same, 217,842 refused by all with the same error, 133,704 refused at
  `open` (whatever the limit) and by the one call, no request answered
  by one and refused by another. The command line, which does not open
  codestreams, gives the same bytes or error in 5,058 runs. A new test
  holds eight tiled fixtures (packet lengths or none, PPM, PPT, POC,
  tile-parts) to the one calls with all, some, and no catalogs kept.
- 3539x5120 images made with Kakadu 8.4.1, a request on an opened
  codestream without and with kept catalogs, median of 31, on one
  thread: the catalog stage of the request and, in brackets, the whole
  request in ms.

  | file | kept | 16 window, reduction 3 | 512 window, reduction 2 |
  |---|---|---|---|
  | gray 5/3, 4096-sample tiles, 256-sample precincts | 29 KiB | 1.64 to 0.69 (3.7 to 2.7) | 1.82 to 0.76 (10.8 to 9.1) |
  | RGB 5/3, 1024-sample tiles | 28 KiB | 0.23 to 0.13 (2.5 to 2.4) | 0.77 to 0.43 (15.0 to 14.8) |
  | RGB 5/3, 1024-sample tiles, precincts, 8 layers | 900 KiB | 0.59 to 0.22 (2.9 to 2.5) | 1.38 to 0.48 (18.2 to 16.1) |
  | RGB 9/7, 256-sample tiles, 12 layers | 4.6 MiB | 0.08 to 0.03 (0.22 to 0.18) | 1.20 to 0.62 (7.6 to 5.8) |
  | RGB 9/7 HT, 512-sample tiles | 147 KiB | 0.10 to 0.04 (0.30 to 0.18) | 0.51 to 0.23 (1.7 to 1.4) |

  The stage about halves; the rest of a request is Tier-1 of the
  code-blocks the window meets, which is most of it wherever blocks are
  not HT. `open` takes as long as before: it read the catalogs already.

## 0.3.0-rc.3 — 2026-12-28

The third candidate of the 0.3.0 line: the planar and native decodes
take a region as a tile of its own and a reduction in planes of the
reduced size, as the RGB decode has since rc.2, and an opened
codestream answers planar and native requests;
`docs/releases/v0.3.0-rc.3.md` summarises it.

### An Opened Codestream Answers Planar And Native Requests (0.3.0 line)

- New: `OpenedCodestream.decodePlanar(allocator, options)`,
  `decodePlanarProfiled(allocator, options, timings)`, and
  `decodeNative(allocator, options, limits)`. They answer as
  `decodeLosslessPlanarWithOptions` and
  `decodeLosslessNativeWithOptions` do, without reading the packet
  headers of every tile again at each request: a request does not read
  the tiles it does not select, and in the tiles it selects passes over
  the packets that hold nothing it keeps. Only the interleaved RGB
  decode had this form.
- Changed: `open` no longer refuses an image because the RGB decode
  does not take it. It takes every codestream the native decode's reader
  takes (signed components, precisions to 38 bits, components on grids
  of their own) and still refuses a damaged one. A decode that does not
  take the image refuses it at the request, with the error of its one
  call: `decodeRgb` of a grayscale image returns `UnsupportedPayload`
  where `open` did. A codestream that is both damaged and outside a
  decode's profile is refused by `open` as damaged, where that decode's
  one call names the profile.
- A tile the request does not select is not read, but its coding
  parameters are still held against the request as the one call holds
  them (a reduction past the tile's decomposition levels, a layer limit
  past its layers, for the native decode the tile's own profile), in
  tile order, so a request is refused in the same place with the same
  error.
- The same answers: the 220 files of the entries below and 20 damaged
  copies of each, 4,012 codestreams, 433,296 requests in ReleaseSafe
  (whole image, reductions, layer limits, tiles, regions, one and four
  threads; each as RGB, planar, and native, put to the one call and
  twice to one opened codestream). 81,750 decode to the same samples
  (11,335 RGB, 30,069 planar, 40,346 native), 217,842 are refused by
  both with the same error, and the 133,704 on the 1,238 codestreams
  that `open` refuses are refused by the one call too. No request was
  answered by one and refused by the other.
- Tests: `an opened codestream answers planar and native requests as
  the one calls do` (eleven streams: grayscale, 4:2:0 with and without
  an origin and POC, sampled 9/7, tile COC and QCC, signed, 29-bit, and
  28-bit components, RGB; 45 requests each put twice to both decodes;
  which decode takes which stream; damage in the last tile found at
  `open`; four threads on one opened codestream).
- One call against an opened codestream, 3539x5120 grayscale (Kakadu
  8.4.1), median of fifteen requests in ms, planar and then native:

  | stream, threads | 512 window, reduction 2 | 128 window, full size | 16 window, reduction 3 | open |
  |---|---|---|---|---|
  | 9/7, 256-sample tiles, twelve layers, one | 11.4 to 4.1, 13.8 to 3.8 | 15.6 to 8.5, 19.2 to 12.0 | 6.3 to 0.3, 6.7 to 0.3 | 9.6 |
  | the same, four | 11.0 to 1.9, 10.5 to 2.2 | 13.4 to 3.8, 12.9 to 4.2 | 9.7 to 0.4, 10.9 to 0.4 | 9.2 |
  | 5/3, 512-sample tiles with precincts, one | 10.4 to 7.3, 10.1 to 7.8 | 12.9 to 11.0, 13.5 to 10.6 | 2.8 to 0.4, 4.2 to 0.4 | 4.7 |
  | the same, four | 4.6 to 2.2, 5.0 to 2.7 | 7.0 to 3.1, 7.6 to 4.1 | 2.5 to 0.3, 2.6 to 0.2 | 3.4 |
  | 9/7, one tile, four | 5.3 to 3.8, 6.2 to 3.5 | 6.3 to 5.1, 6.4 to 5.2 | | 2.1 |
  | 9/7, 1024-sample tiles, four | 3.2 to 2.1, 3.3 to 2.0 | 4.4 to 3.5, 4.6 to 3.4 | | 1.0 |

  With one layer and no precincts (the last two rows) a tile has few
  packets and there was little to save.

### A Window Of A Native Decode Decodes As A Tile Of Its Own (0.3.0 line)

- The native decode (`decodeLosslessNativeWithOptions`, `j2k-to-zraw`,
  `j2k-to-pgx`) was the last to decode a `reference_region` into the
  coefficient planes of each whole tile the region meets and copy the
  window out. It now takes the window view of the planar decode
  (`StrictWindowView.initPlanar` through `strictNativeWindowView`): the
  region's part of a tile is decoded as a tile of its own, in a single
  tile and in each tile of a tiled image, on every native path (5/3 in
  32 and 64 bits, 9/7 in f32 and f64, RCT and ICT). The native decode
  already placed its planes by the absolute component coordinates of
  the block catalog, so the view's header and catalog stand in for the
  tile's and nothing else moves. The tile's block catalog is still
  checked whole first, so a malformed tile fails as it did.
- As on the planar path there is no view when the region's part is more
  than half of the tile, or when components differ in transform or in
  decomposition levels; those decode the tile as before.
- Output unchanged. The same 220 files and 20 damaged copies of each as
  in the entry below, 139,404 requests in ReleaseSafe: 40,539 decode to
  the same samples as before the two entries, the rest fail with the
  same error; a view was taken 11,091 times. 2,904 regions of the
  undamaged files equal the same part of the whole decode. The command
  line gives the same bytes or the same error in 5,058 runs. A new test
  holds windows of colour, sub-sampled (at an image origin), tiled, HT,
  and 30-bit streams to the same part of the whole native decode at
  three resolutions, and a small window to less memory than the tile's
  planes.
- 3539x5120 (Kakadu 8.4.1), `j2k-to-zraw`, wall time of the process,
  median of five, and peak working set, against v0.3.0-rc.2 (the rows
  with a reduction include the entry below):

  | stream, window | one thread | four threads | peak |
  |---|---|---|---|
  | gray 5/3, 512 square | 650 to 68 ms | 681 to 34 ms | 89 to 20 MiB |
  | gray 9/7, 512 square | 164 to 62 ms | 126 to 43 ms | 156 to 22 MiB |
  | gray 9/7, 512 square, reduction 2 | 60 to 25 ms | 58 to 31 ms | 154 to 16 MiB |
  | gray 9/7, 2048 square | 530 to 421 ms | 227 to 149 ms | 188 to 90 MiB |
  | RGB 5/3 with RCT, 512 square | 1846 to 143 ms | 1980 to 78 ms | 246 to 41 MiB |
  | RGB 5/3 with RCT, 2048 square | 2659 to 1212 ms | 2199 to 672 ms | 342 to 186 MiB |
  | RGB 9/7 with ICT, 512 square | 442 to 92 ms | 386 to 49 ms | 443 to 41 MiB |
  | RGB 9/7 with ICT, 512 square, reduction 2 | 138 to 42 ms | 127 to 33 ms | 437 to 24 MiB |

  In 1024-sample tiles a 512-square window is within noise (69 to
  58 ms, 31 to 33 ms): the tiles were already small.

### A Reduced Native Decode Works In Planes Of The Reduced Size (0.3.0 line)

- The native decode (`decodeLosslessNativeWithOptions`, `j2k-to-zraw`,
  `j2k-to-pgx`) was the last to allocate, clear, and transform the
  coefficient plane of the whole tile-component for a reduced decode,
  for 9/7 with a float plane beside it, and with a component transform
  three such pairs at once. Its planes now have the retained
  resolution's size (`NativePlaneGeometry`), on all of its paths: 5/3 in
  32 and 64 bits, 9/7 in f32 and f64, with RCT and ICT, in one tile and
  in each tile of a tiled image.
- Output unchanged. The native decode of 220 files (the fixtures and
  the streams of the two entries below) and 20 damaged copies of each,
  139,404 requests (whole image, reductions, layer limits, tiles,
  regions, one and four threads) in ReleaseSafe: 40,539 decode to the
  same samples as the previous build, the rest fail with the same
  error. 2,904 regions of the undamaged files equal the same part of
  the whole decode. The command line gives the same bytes or the same
  error in 5,058 runs. A new test holds the reduced native decode to
  the RGB decode of the same stream, to the sample for 5/3 and to one
  step for 9/7, on one, two, and eight threads.
- 3539x5120 (Kakadu 8.4.1), `j2k-to-zraw`, wall time of the process,
  median of five, and peak working set, on one thread and on four:

  | stream, reduction | one thread | four threads | peak |
  |---|---|---|---|
  | gray 5/3, 3 | 61 to 40 ms | 39 to 28 ms | 87 to 20 MiB |
  | gray 9/7, 3 | 72 to 56 ms | 61 to 40 ms | 156 to 20 MiB |
  | gray 9/7, 5 | 50 to 22 ms | 50 to 25 ms | 153 to 16 MiB |
  | gray 9/7 in 1024-sample tiles, 3 | 97 to 48 ms | 83 to 41 ms | 26 to 19 MiB |
  | RGB 5/3 with RCT, 2 | 350 to 310 ms | 216 to 163 ms | 265 to 71 MiB |
  | RGB 5/3 with RCT, 3 | 143 to 90 ms | 103 to 57 ms | 244 to 41 MiB |
  | RGB 9/7 with ICT, 3 | 194 to 114 ms | 146 to 64 ms | 443 to 35 MiB |

### A Reduced Planar Decode Works In Planes Of The Reduced Size (0.3.0 line)

- The decodes that return a plane per component allocated, cleared, and
  faulted in the coefficient plane of the whole tile-component for a
  reduced decode (for 9/7 a float plane beside the integer one), ran the
  retained levels of the inverse transform over it with the whole
  plane's row stride, and kept the corner. Their planes now have the
  retained resolution's size, as the RGB decode's have had: that
  resolution is a tile-component of its own with `reduction` fewer
  levels, whose origin and every coarser level's are the
  tile-component's, so each lifting step is the one the whole plane's
  reduced transform ran. Blocks keep their rectangles and the coverage
  check stays the tile-component's. This holds for one tile, every tile
  of a tiled image, and a window view at a reduction. Components with a
  transform of their own (one 5/3 beside one 9/7) and a component with
  fewer levels than the reduction keep whole planes.
- Output unchanged: the 159,772 and 18,440 requests of the entry below,
  damaged copies included, give the same samples and the same errors as
  the build before both changes, in ReleaseSafe, and the command line
  the same bytes or error in 5,058 runs. A new test holds the reduced
  planar decode of three components without a component transform to
  the RGB decode of the same stream (5/3, HT, 9/7, tiles), a
  one-component stream to that component, and sub-sampled components at
  an image origin to the native decode.
- 3539x5120 grayscale (Kakadu 8.4.1), `decode-temp-jp2 --timings`,
  median of seven, in ms on one thread and on four:

  | request | 9/7, one tile | 5/3, one tile | 9/7, 1024-sample tiles |
  |---|---|---|---|
  | whole, reduction 1 | 460 to 406, 182 to 156 | 547 to 558, 178 to 157 | 467 to 437, 189 to 174 |
  | whole, reduction 2 | 162 to 132, 80 to 55 | 164 to 151, 63 to 53 | 172 to 145, 89 to 61 |
  | whole, reduction 3 | 69 to 39, 48 to 21 | 54 to 39, 33 to 21 | 77 to 47, 59 to 31 |
  | whole, reduction 5 | 41 to 9, 38 to 12 | 26 to 10, 24 to 12 | 48 to 19, 47 to 18 |
  | 2048 window, reduction 2 | 94 to 60, 59 to 27 | 82 to 70, 45 to 29 | 77 to 60, 45 to 33 |

  Peak working set of the whole image at reduction 3 on one thread:
  9/7 149 to 13 MiB, 5/3 86 to 18 MiB. What is left of a reduced decode
  is Tier-1 of the retained blocks (31 of 43 ms at reduction 3).

### A Window Of A Planar Decode Decodes As A Tile Of Its Own (0.3.0 line)

- The decodes that return a plane per component (grayscale, sub-sampled
  components, alpha, any image the RGB path does not take) decoded a
  `reference_region` into coefficient planes of the whole tile, as the
  RGB decode did before its window view: a 512-square window of a
  3539x5120 grayscale 9/7 image spent over two thirds of its 200 ms
  clearing, faulting in, and transforming planes it then cropped. The
  region's part of a tile is now decoded as a tile of its own there too
  (`StrictWindowView.initPlanar`), in a single tile and in each tile of
  a tiled image the region meets.
- Components may be sampled differently, so the view is an area of the
  reference grid, not of one component: it holds the region and, of
  every component, the samples whose bands hold what the region's
  synthesis reaches (`StrictRegionBandWindows.viewSpan`). Each
  component's part of the view is the area's by ceiling division
  (ISO B.5), exactly as a tile's is, so the planes are cut by the code
  that cuts a tile's, and a component's part is never smaller than its
  span asks. The tile's block catalog is still checked whole first. A
  view is not used when it would keep more than half of the tile, when
  the region has no sample of some component, and when a component has
  its own number of levels or its own transform.
- Output unchanged. The planar decode of 145 fixtures, 35 other small
  streams, and 30 damaged copies of each (bit flips, runs of zeros,
  truncation), 159,772 requests (whole image, reductions, layer limits,
  tiles, regions, one and four threads) in ReleaseSafe: 24,832 decode to
  the same samples as the previous build, the rest fail with the same
  error, and 3,709 requests took a view. The same for 40 Kakadu 8.4.1
  streams of 613x467 made for this (4:2:0, 4:2:2, steps of 3x2 and 2x1,
  four components on four grids, image and tile origins, tiles, 5/3 and
  9/7, HT, precincts with layers, two to five levels) and 12 damaged
  copies of each: 18,440 requests, 9,044 decoded the same, 4,855 views.
  2,288 regions of the undamaged streams equal the same part of the
  whole decode plane by plane. The command line gives the same bytes or
  the same error in 5,058 runs over the 220 files.
- 3539x5120 grayscale (Kakadu 8.4.1), `decode-temp-jp2 --timings`,
  median of seven, in ms on one thread and on four:

  | request | 9/7, one tile | 5/3, one tile | 9/7, 1024-sample tiles |
  |---|---|---|---|
  | 512 window, full size | 202 to 59, 168 to 24 | 148 to 84, 96 to 32 | 36 to 34, 22 to 15 |
  | 512 window, reduction 2 | 62 to 28, 50 to 16 | 44 to 27, 35 to 16 | 16 to 12, 10 to 9 |
  | 64 window, reduction 1 | 76 to 26, 69 to 13 | 47 to 22, 40 to 12 | 24 to 17, 15 to 8 |
  | 2048 window, reduction 1 | 207 to 163, 107 to 71 | 217 to 194, 85 to 65 | 189 to 180, 82 to 74 |

## 0.3.0-rc.2 — 2026-12-26

The second candidate of the 0.3.0 line: regions, tiles, and reduced
sizes decoded at their own cost, a codestream opened once for many
requests, the several-thread 9/7 pipeline, decoder and writer fixes, and
output files that take their name when complete;
`docs/releases/v0.3.0-rc.2.md` summarises it.

### A Codestream Opened Once Answers Many Requests (0.3.0 line)

- New: `codestream.OpenedCodestream`. `open(allocator, bytes)` reads and
  checks the codestream; `decodeRgb(allocator, options)` then answers
  any number of region, tile, reduction, and layer requests, each as
  `decodeLosslessTemporaryWithOptions` would. That call checks the whole
  codestream every time, the packet headers of every tile included,
  which was most of a small request. The rule that nothing is decoded
  from a codestream that was not checked whole stays; the check moves to
  `open`.
- A request on an opened codestream does not read the tiles it does not
  select, and in the tiles it does select passes over the packets that
  hold nothing it keeps (precincts outside the window, resolutions above
  the reduction, layers past the limit). It locates no packets again in
  a single-tile stream and parses no main header or tile-part index.
- One call against an opened codestream, 3539x5120 RGB, four threads,
  the least of five interleaved medians of fifteen requests, in ms (the
  catalog stage in brackets); the one call includes taking the
  codestream out of the JP2 file each time:

  | stream | 512 window, reduction 2 | 128 window, full size | whole, reduction 3 | open |
  |---|---|---|---|---|
  | one 9/7 tile | 10.7 (3.7) to 8.0 (1.3) | 10.8 (3.7) to 9.1 (2.1) | 19.4 (3.6) to 16.1 (1.2) | 3.6 |
  | one lossless tile | 12.2 (4.5) to 9.2 (1.5) | 18.0 (6.6) to 13.1 (2.5) | 20.7 (4.2) to 17.2 (1.2) | 5.3 |
  | Grok's 1024-sample tiles | 6.4 (3.5) to 3.2 (0.4) | 5.8 (3.9) to 2.0 (0.4) | 34.5 (8.8) to 32.5 (7.4) | 3.7 |
  | Kakadu's twelve-layer tiles | 12.7 (8.4) to 3.2 (0.4) | 9.9 (6.6) to 2.5 (0.3) | 37.7 (9.7) to 31.2 (5.2) | 7.5 |
  | lossless 4096-sample tiles | 15.5 (5.9) to 11.0 (3.1) | 17.3 (5.9) to 13.2 (3.2) | 24.7 (6.1) to 21.1 (4.1) | 6.3 |

  Opening costs about one catalog stage of the one call. The host is
  noisy: the block stage, which the change does not touch, moves these
  totals by a millisecond or two between runs; the catalog stage is
  steady.
- The same answers: 145 fixtures and 3,146 damaged copies of them (bit
  flips, runs of zeros, truncation), 113,256 requests (whole image,
  reductions, layer limits, tiles, regions, with one and four threads),
  each put to the one call and twice to one opened codestream. 11,732
  decode to the same samples, the rest are refused by both, and where
  the opened codestream opens and both refuse, the error is the same.
  No request was answered by one and refused by the other. The five
  large streams above, five tiled files, and two damaged copies of each,
  936 requests, agree the same way.
- Requests do not change an opened codestream: threads may share one.
  `bytes` is borrowed and must not change while it is open. A stream
  with the private BP8 sidecar takes the one call's path at every
  request, checks included.
- Only the interleaved RGB decode has this form. The planar and native
  decodes and the command line, which answers one request per process,
  are unchanged; `decodeLosslessTemporaryWithOptions` reads and accepts
  what it did (the fixture and corpus results are the same).
- Tests: `an opened codestream answers requests as the one call does`
  (eight streams from 1 to 1,024 tiles, 41 requests each put twice;
  damage in the last tile's bytes found at `open` where the one call
  finds it at a request for the first tile; four threads on one opened
  codestream; the sidecar form).

### Terminate-All Is Written Across Quality Layers (0.3.0 line)

- `--terminate-all` with `--layers N` or several `--rates` was refused
  (`UnsupportedPayload`, "not yet wired"), for the whole image and as one
  component's style (`--component C:terminate-all`). Under TERMALL every
  coding pass ends a codeword segment, so a layer may end a code-block's
  contribution after any pass; the writer already cut layers on the
  segment table for BYPASS, and the same rule serves here. The refusal is
  gone, and nothing else in the single-tile writer had to change.
- The tile pipeline skipped the per-pass distortions of TERMALL blocks,
  which rate targets over several layers need: `--tile` with
  `--terminate-all` and `--rates` failed with `InvalidLayer` once the
  refusal was lifted. It computes them from the block's symbols now, as
  it does for any block that did not bring them.
- 131 encodes of 8-bit RGB, 8-bit gray, and 16-bit RGB (TERMALL alone and
  with BYPASS, RESET, ERTERM, SEGMARK, CAUSAL, and all of them; whole
  image and tiles; RPCL, LRCP, CPRL with precincts; SOP, EPH, PPM, PPT,
  resolution tile-parts; 16-sample blocks; 5/3 and 9/7; two to five
  layers and rate ladders), each decoded at every layer prefix by z2000,
  Kakadu 8.4.1, OpenJPEG 2.5.4, and Grok 22.1.1: 463 prefixes, all
  decoded by all four. The 358 reversible ones are identical in all
  four and the 48 complete reversible decodes equal the source; the 105
  irreversible ones are within one sample value of Kakadu and Grok and
  within two of OpenJPEG (16-bit), as 9/7 decodes are.
- The native encoder (`zraw-to-j2k`) on four T.803 streams with
  `--terminate-all --layers 4`, with BYPASS in 64-sample tiles, and with
  one component's `terminate-all`: lossless round trips, and component 0
  at layer prefixes 1 to 3 equals Kakadu's.
- Nothing else is written differently: 828 encodes over nine styles
  (HT among them), eight shapes, four layer settings, and three images
  against the previous build give 686 files identical byte for byte,
  4 refusals that stay, and the 138 that were refused and are written.
- Tests: `terminate-all spans quality layers` (nine cases; every prefix
  decodes, none further from the source than the one before, the first
  not complete, the last exact); the per-component test round-trips a
  component's TERMALL over two and five layers in place of the refusal
  it used to expect.

### A Reduced sYCC Image Is Converted (0.3.0 line)

- `decode-temp-jp2 --reduce N` on an sYCC JP2 was refused
  (`UnsupportedPayload`): the conversion placed chroma by the full-size
  grid only. The reduced planes are an image of their own on the reduced
  grid, where a coordinate is the reference one divided by 2^N and
  rounded up and a reduced chroma sample is again every second reduced
  column or row; their sizes are exactly those of an image whose origin
  is the reduced one. They are now converted with that origin.
- `--region` and `--tile-index` compose with it.
  `codestream.chromaAlignedSelection` aligns the window on the reduced
  grid and reports its origin there (`origin_x`, `origin_y`, new fields;
  offsets and size are in decoded samples), and
  `codestream.reducedReferenceCoordinate` gives the origin of a reduced
  whole image. At full size nothing changes.
- More reductions than the codestream has levels, a tile that does not
  exist, and a region outside the image are refused with
  `InvalidCodestream` on such a file as on any other; they were
  `UnsupportedPayload` with a reduction.
- Against OpenJPEG 2.5.4 on 21 Kakadu sYCC JP2 files (61x47, 4:2:0,
  4:2:2, and 4:4:4, seven image origins) at reductions 1 to 3, 63
  conversions: the sizes agree in all. In 47 the images are the same but
  for at most three pixels one code value apart in one channel, as at
  full size. In the other 16 the reduced origin's parity differs from
  the full-size origin's on an axis with sub-sampled chroma: OpenJPEG
  keeps the full-size parity there and its chroma is one reduced sample
  off (`docs/reference_tools.md`). Grok 22.1.1 writes such files
  unconverted.
- Nothing else changed: `decode-temp-jp2` on 106 JP2 and JPH files in
  nine views each, 954 runs against the previous build, differs in the
  100 runs that reduce an sYCC file and in no other.
- Tests: the chroma-aligned selection test runs at reductions 0 to 2
  (eight regions and twelve tiles each, against the crop of the reduced
  whole conversion); the reduced conversion test converts the four sYCC
  fixtures whole and by region at every level and compares with the
  library decode, in place of the refusal it used to expect.

### Decoded Planes Carry The Reference Grid's Size For Every Layout (0.3.0 line)

- `SamplePlanes.width` and `height` are the size of the request on the
  reference grid, and a component's own size is in
  `componentDimensions`. Three components of one sampling joined by the
  RCT (T.803 `p0_10` is such a stream) were the exception:
  `decodeLosslessPlanar` returned them with the first component's size
  as the carrier's, in one tile and in several, and
  `decodeLosslessCodestreamComponentsWithOptions` did so in several tiles
  and not in one. A caller could not tell a 10x8 image from 10x8 samples
  of a 21x17 one, and the same stream without the RCT answered
  differently.
- The carrier is now the reference grid's window in every case: the whole
  image, a tile, or a region, at the requested reduction. The planes, the
  per-component sizes, and the up-sampled decode are unchanged.
- **API change for library callers**: code that read `planes.width` or
  `height` as the plane size of such a stream has to use
  `componentDimensions(0)`. Nothing in the repository depended on it.
- Command-line output is unchanged. `decode-temp-jp2`, `j2k-to-zraw`, and
  `j2k-to-pgx` on 181 files (the committed streams, the T.803 profile 0
  and 1 codestreams, five tiled images, and eight new Kakadu streams of
  one 2x2, 2x1, or 3x3 sampling with and without the RCT), each whole,
  reduced, by tile, by region, and by layer, 4,221 runs against the
  previous build: the same status, message, and bytes in every one.
- Tests: `decoded planes carry the size of the request on the reference
  grid` checks both decodes on the two `kakadu-uniform-sampled-rct`
  fixtures for the whole image, a reduction, a region, and a tile; the
  existing test of those fixtures checks the whole image's 21x17.

### The Sampling Profiler Names Who Asked For A Copy (0.3.0 line)

- A sample inside `memcpy`, `memset`, or the allocator names the routine
  and not the code that called it, and the profiler takes no call stacks.
  `tools/win_sample_profile.zig` now reads the top of the sampled thread's
  stack for such samples and lists the first three values that are
  addresses in the executable, as "routine <- function file:line". The
  version that found the per-packet struct copies of the packet catalog
  ran from a scratch directory; this is that version.
- The list holds candidates, not a call chain: a stale return address in
  a dead stack slot counts like a live one, and a pointer to a table in
  the image shows under the table's name. On a one-thread lossless decode
  of a 3539x5120 RGB image the table names the decode's sample scatter,
  the block decode, and the packet header audit, and two tables.
- Tool only: no library or command-line code changes.

### Every Output Takes Its Name When It Is Complete (0.3.0 line)

- The outputs that are written at once, after the work succeeded, were
  still written under their own name: the whole-raster TIFF writers, the
  JP2, JPH, and codestream files of the encoders, PGX, ZRAW, and the
  educational `.z2000` and PGM pair. A write that failed part-way, on a
  full disk, left part of a file there in place of an earlier one.
- They now go through the file of the streaming TIFF writers, moved out
  of `tiff.zig` into `src/output_file.zig`: `output_file.write` creates
  `<output>.<8 hex digits>.tmp` next to the destination, writes the
  parts, and renames it. `tiff.writeRgb`, `writeRgbThreaded`,
  `writeRgb8Raster`, `writeGray`, `writeAlpha`, `image.writePgm`, and the
  command line's own writes (`tiff-to-jp2` and the other `*-to-jp2`
  commands, `zraw-to-j2k`, `j2k-to-zraw`, `j2k-to-pgx`, `encode`) use
  it. No command writes a file any other way now.
- The exceptions are those of the previous entry: a destination that is
  not a regular file, one with other hard links, and one next to which
  no file can be created are written in place; a read-only file is
  refused before anything is written; a file another program holds open
  gets the complete output copied over it.
- Not changed: every byte of every output. A multi-page TIFF still
  writes one JP2 per page as each is encoded, so a conversion that fails
  at a later page leaves the files of the earlier pages.
- Cost: as in the previous entry, the rename: 0.4 to 1.5 ms on outputs
  of a few kilobytes (medians of 151 interleaved runs each way, for
  commands that take 12 to 39 ms), nothing measurable on a 54 MB TIFF
  (medians within 1.5% either way, less than the spread of this host).
  While an output is written over an earlier file, both are on the disk.
- Every command with an output, on the committed test files and ten
  larger images, each run once without and once with an earlier file
  under the output's name, 2,024 runs against the previous build
  (`decode-temp-jp2` 870, `zraw-to-j2k` 402, `j2k-to-pgx` 272,
  `tiff-to-jp2` 238, `j2k-to-zraw` 136, PNG, JPEG, and BMP input 88,
  `encode` and `decode` 18): exit status and message are the same in
  every run, the files in the output directory are the same with the
  same bytes after all 1,780 successful runs, and the 244 failed runs
  leave what they left before (all but two fail before an output is
  opened; the two are a multi-page conversion that fails at its second
  page).
  Of the 82 files a plain `decode-temp-jp2` converts, 52 take the
  whole-file TIFF write, checked with a build that reports it.
- Destinations checked with both builds on Windows, for eight commands:
  no earlier file, an earlier file, a read-only file, a directory, a
  missing directory, `NUL`, a file with a second hard link, and a file
  held open by another program. The two builds agree in every case.
- What the change is for, a write that stops part-way, was not provoked
  from the command line. The test `an output written at once takes its
  name only when it is complete` stops an output after its first part
  and finds the earlier file whole and no other file, and checks the
  whole-image writers over an earlier file, a hard-linked file, a
  directory, and on Windows a read-only file.

### A Streamed TIFF Takes Its Name When It Is Complete (0.3.0 line)

- The streaming TIFF writers put their rows under the output's name as
  they were decoded. From the first row on, an earlier file of that name
  was gone, whether or not the conversion then succeeded; since the
  previous entry a failed conversion removed the fragment, and with it
  the name.
- `tiff.RgbBandWriter`, `GrayBandWriter`, and `AlphaBandWriter` now write
  to a temporary file next to the destination,
  `<output>.<8 hex digits>.tmp`, and rename it over the destination in
  `finish`. Until then the earlier file is untouched, and after a failed
  `decode-temp-jp2` it still is; without an earlier file a failure leaves
  nothing, as before. A process that is killed leaves the temporary file,
  not a fragment under the output's name.
- Replacing a name is not rewriting a file, so the destination is still
  written in place where the difference would show: when it is not a
  regular file (`NUL`, `/dev/null`, a pipe, a symbolic link), when it has
  other hard links (both names keep showing one file), and when no file
  can be created next to it. A read-only earlier file is refused before
  anything is decoded, as it was; a rename alone would have replaced it.
  An earlier file that another program holds open can be rewritten on
  Windows and not replaced: the complete image is then copied over it.
- Corrected with it: the previous entry removed an unfinished destination
  whatever it was. A failed conversion into a device or a link now leaves
  it alone.
- Not changed here: the outputs written in one call after the work
  succeeded (`writeRgb`, `writeGray`, `writeAlpha`, the encoders) were
  still written in place; the entry above moves them. A replaced file is
  a new file: attributes and permissions set on the earlier one do not
  carry over.
- Cost: the rename, about 0.5 ms per conversion on this host and 1 ms
  over an existing file (10.1 against 9.7 ms and 10.8 against 9.6 ms for
  a small image, best of 151 runs each way); nothing measurable on images
  that take 50 ms or more.
- `decode-temp-jp2` on intact and damaged copies of the 98 JP2 and JPH
  files of the previous entry, each run once without and once with an
  earlier file under the output's name, 2,416 runs against the previous
  build: exit status and message are the same in every run, the 1,366
  files of successful runs are identical, and no run leaves a second
  file in the output directory. Of the 525 failed runs over an earlier
  file, this build kept it in all; the previous one kept it in 435 (the
  runs that failed before the output was opened) and removed it in 90.
- Destinations checked with both builds on Windows: a read-only file and
  a directory (refused with the same error, untouched), a missing
  directory, `NUL`, a file with a second hard link (one file under both
  names afterwards), and a file held open by another program (written;
  after a failed decode the previous build left its 140-byte fragment
  there, this one the earlier file). A symbolic link takes the same
  branch as a device and was not run: this host does not grant them.
- Tests: `a streamed TIFF takes its name only when it is complete`
  replaces the previous entry's writer test (nothing under the name
  while rows arrive, one temporary file that goes with an unfinished
  writer, an earlier file byte for byte during and after a failed image,
  replacement by a completed one, a hard-linked file, a directory, and
  on Windows a read-only file); the conversion test also checks the earlier file and
  the directory. The copy over a held file is covered by the command-line
  run only.

### A Failed Conversion Leaves No Partial TIFF (0.3.0 line)

- `decode-temp-jp2` writes grayscale, gray+alpha, RGBA, palette, and
  sub-sampled RGB images, and RGB images on the row-pipeline paths,
  through streaming TIFF writers that create the file with its header and append
  rows as they are decoded. When the decode failed after the file was
  opened, the command reported the error and left the file: a TIFF header
  that declares an image, with none or some of its rows. A script that
  checks for the output file took it for a result.
- `tiff.RgbBandWriter`, `GrayBandWriter`, and `AlphaBandWriter` now close
  and remove the file when they are released without a completed
  `finish`, and when writing the header fails. Every streaming path of
  the conversion goes through one of the three, so none leaves a file
  after an error. A completed file is not touched.
- Not changed here: the file is created, and an earlier file of that name
  truncated, when the first rows are ready, so a conversion that then
  fails has replaced the earlier file with nothing where it used to
  replace it with a fragment. The entry above keeps the earlier file by
  writing under a temporary name and renaming at the end; the paths that
  write the whole file at once already kept it.
- `decode-temp-jp2` on damaged copies of 98 JP2 and JPH files (the
  committed ones, the Kakadu sub-sampled ones of the previous entry, five
  3539x5120 images, five 768x640 images in 128x96 tiles), 1,710 runs
  with one or four threads, some with a reduction or a tile, against the
  previous build: the exit status and message are the same in every run,
  the 941 files of successful runs are identical, and of 769 failed runs
  the previous build left a file in 140 (134 to 154 bytes, the header
  alone each time) and this one in none.
- Tests: `a streamed TIFF that is not completed is removed` (the three
  writers with no, one, and two of three rows, and that a completed file
  stays) and `a conversion that fails after its first rows leaves no
  TIFF` (the RGB and gray band sinks under a decode stopped at a later
  band, and `convert.jp2ToTiff` on a Kakadu 4:2:0 file with a damaged
  last tile-part).

### The Up-Sampled Decode Takes Every Valid Request (0.3.0 line)

- `decodeLosslessPlanarUpsampled*` and its band sink, which put every
  component on the reference grid by nearest-neighbour replication (the
  path `decode-temp-jp2` takes for a sub-sampled three-component JP2),
  refused two kinds of valid request with `InvalidCodestream` that the
  per-component decodes answer.
- Three components of one sampling joined by the RCT, the layout of T.803
  `p0_10`: every request was refused, the whole image included. The
  per-component decode of that layout carries the component size as the
  planes' `width`/`height`, and the replication compared it with the
  reference grid. It now checks each component's size against that
  component's part of the window only.
- A window before a component's first sample. A component sampled every
  second column of an image that starts at an odd column has its first
  sample one column in, and the whole up-sampled image gives the columns
  before it that first sample. A window of those columns alone (or of the
  rows above the first sampled row, or the same one resolution down) took
  the window and the samples left of and above it, found none of the
  component, and failed. The source window now also reaches right and
  down to the component's first sample, so the window is the crop of the
  whole image there too.
- Still refused: a request with nothing on the reduced reference grid,
  and an image in which a component has no sample at the requested
  reduction, where there is nothing to replicate (the per-component
  decodes return that component empty).
- Found while checking the previous entry, where the up-sampled decode was
  the one path that refused the whole image of a Kakadu stream the others
  decoded.
- Checked against an independent replication of the whole per-component
  decode, through both entry points. The 38 Kakadu streams of the
  previous entry, 11,628 results over windows, tiles, and reductions:
  7,194 decode and equal the replication, 882 of them newly (442 on the
  two RCT streams, 440 at image edges of 13 streams), 6,312 are identical
  to the previous build, every refusal that remains is one of the two
  above or a layout the planar decode does not take. The 55 sub-sampled
  streams already in the test sets, 13,900 results: 9,474 equal the
  replication, 702 newly (234 on `p0_10`), 8,772 identical. On the 511
  streams of the regression sets, 7,665 requests through ten entry
  points: 30 differ, all on `p0_10` and its HT transcode and all an
  up-sampled refusal that now decodes; 49,552 decoded results are
  identical.
- `decode-temp-jp2` on 11 Kakadu JP2 files (4:2:0, 4:2:2, 4:1:0, a
  sub-sampled first component, uniform 2x2 with RCT, odd origins, tiles,
  16 bits, 9/7), 957 runs with small regions and reductions against the
  previous build: 406 identical files, 277 identical refusals of empty
  reduced windows, 274 requests written where they were refused, and
  each of the 680 files written is the crop of the whole decode at the
  same reduction.
- Fuzz in ReleaseSafe: 4,400 mutated sub-sampled streams with small
  windows, tiles, and reductions through all entry points, 9,888 decodes
  with samples, 34,112 errors, no crash or hang.
- Two Kakadu fixtures, `kakadu-uniform-sampled-rct` (one tile) and
  `kakadu-uniform-sampled-rct-tiles` (six), a 21x17 image at (1,1) of
  three 2x2-sampled planes under the RCT, with the source planes as
  references; Kakadu 8.4.1 and Grok 22.1.1 decode both back to them.
  Corpus: 219 entries, 197 passes, 22 fail-closed cases.
- Tests: `an up-sampled window before a component's first sample is the
  crop of the whole image` (nine encoded layouts) and `three components
  of one sampling under the RCT decode up-sampled` (the fixtures), every
  small window and tile at every reduction through the decode and the
  band sink against the replication.
- Noticed and left: when `decode-temp-jp2` fails on a streaming TIFF path
  after the output was opened, a 140-byte partial file stays behind. The
  274 requests above did that before this change; a decode that fails
  later for another reason still does.

### A Component With No Sample In The Request Is Returned Empty (0.3.0 line)

- A region, a tile, or a reduction of a valid sub-sampled image can hold
  samples of some components and none of another: a region one reference
  column wide lies between two columns of a component sampled every second
  one, an edge tile can, and so can the whole image a few resolutions
  down. The decodes that return a plane per component (planar, native,
  both tile sinks, and the band decode of a single-tile image) refused
  such a request with `InvalidCodestream`, although the stream is valid
  and the up-sampled decode answered it; only the band decode of a tiled
  image reported the component as an empty window.
- Every one of them now returns all the components, the one without
  samples as 0 by 0 with no data and the others as before. Both extents
  are zero together, never one. `NativeComponentLayout.isEmpty()`,
  `SamplePlanes.componentIsEmpty(component)`, and
  `SamplePlanes.hasEmptyComponent()` say so; `componentDimensions` returns
  `{ 0, 0 }`, and the sink layouts and windows carry zero extents. An
  empty native layout keeps `x0` and `y0`, where the component's first
  sample at or after the window's origin would be. This is how Kakadu
  8.4.1 writes it (a PGX file of 0 by 0); Grok 22.1.1 leaves such a
  component out of its output and OpenJPEG 2.5.4 fails.
- What is still refused: a request with nothing on the reduced reference
  grid (a tile or a region that the reduction empties, more reductions
  than the image has samples for). There every component is empty, and
  Grok refuses it too ("has no samples at reduction"), while Kakadu
  writes files of 0 by 0. A request that has reference-grid positions but
  no sample of any component, possible only when every component is
  sub-sampled, returns every component empty.
- Who has to know: `SamplePlanes` and `NativeSamplePlanes` could not hold
  a component without samples before, so code that takes them from a
  windowed decode of a sub-sampled image may now meet one. ZRAW carries it
  (a component record of zero extents and no sample words, read back the
  same); a PGX file of no samples is not written, `encodePgx` returns the
  new `NativeSampleError.EmptyComponent` and `j2k-to-pgx` fails with it
  before creating the file; the encoders, `interleaveRgb`, `syccToSrgb`,
  and the TIFF writers refuse such planes as they refuse any plane of the
  wrong size. Whole-image decodes at full resolution are not affected: an
  image-level component without samples is still an invalid SIZ.
- Inside, the single-tile planar and native decodes set such a component
  aside with the tile-component selection the tiled decode uses since
  2026-12-24 and decode the rest; the crops and the native layout
  reduction make a 0 by 0 component instead of failing; the band decode
  lost its special case and its own sink.
- Checked against the previous commit through nine entry points. 38 new
  Kakadu streams (4:2:0, 4:2:2, 4:4:0, 4:1:1, 4:1:0, a sub-sampled first
  component, mixed and sub-sampled alpha and gray, uniform 2x2 with RCT,
  image and tile origins, tiles down to 1x1, HT, 16 bits, layers,
  precincts, 9/7), 8,993 small windows, tiles, and reductions: 19,826
  decodes identical, every error other than the lifted refusal identical,
  10,506 newly decoded results each equal to the crop of the whole decode
  at the same reduction (2,124 of them with every component empty),
  22,388 requests with nothing on the reduced reference grid still
  refused, no other difference. The same on the 55 sub-sampled streams
  already in the test sets, 10,099 requests: 25,731 identical, 14,320
  newly decoded and equal to the crop, none wrong. On the 511 streams of
  the regression sets, 7,665 requests with random windows: 20 differ, all
  of them such a refusal that now decodes, and 44,739 decoded results are
  identical.
- Against the references on the 38 streams: whole decodes at every
  reduction equal Kakadu in 332 components (35 more within 2, all 9/7)
  and are 0 by 0 in both in 3; Grok window decodes equal in 1,217
  components (7 within 2), 312 components are empty here and absent
  there, and both refuse 135 requests. In 4 reductions Kakadu writes
  every component 0 by 0 where z2000 refuses, and in 46 windows z2000
  returns every component empty where Grok refuses.
- The command line, 1,860 runs of `j2k-to-zraw` and `j2k-to-pgx` with
  small regions, tiles, and reductions on those 93 streams against the
  previous build: 1,000 identical files and 408 identical errors; 226
  ZRAW and 83 PGX files are written where the request was refused; 143
  PGX requests for the empty component now fail with `EmptyComponent`
  instead of `InvalidCodestream`, without a file. A 3539x5120 lossless
  RGB image through `j2k-to-zraw` takes the same time whole and as a
  region (medians of 9 and 25 alternating rounds within the noise).
- Fuzz in ReleaseSafe: 4,560 mutated sub-sampled streams with small
  windows, tiles, and reductions through all entry points, 9,612 decodes
  with samples, 31,428 errors, no crash or hang.
- Tests: `a window, tile, or reduction with no sample of a component
  returns that component empty` (eleven encoded layouts and three Kakadu
  fixtures, every small window and tile at every reduction through
  planar, native, both tile sinks, and bands against the crop of the
  whole decode, with the refusals) and `planes with an empty component
  are written or refused, never misread`; the block of `a tile in which a
  sub-sampled component has no samples decodes` that pinned the refusal
  now pins the decode.

### Reversible Samples Outside The Range Are Clamped Everywhere (0.3.0 line)

- A reversible stream whose complete decode leaves a component's range (an
  encoder fed a wrong geometry, a Maxshift ROI with too small a shift, a
  SIZ precision one bit short) was treated in two ways. The whole image at
  full resolution with every layer was refused (`SampleOutOfRange`, or
  `InvalidCodestream` on the planar and grayscale paths). The same image
  asked for as a region covering all of it, at a reduction, as a tile
  through the band sink, or whole through the band sink when tiled (so
  `decode-temp-jp2` of a tiled grayscale file) was clamped and returned.
  Kakadu, Grok, and OpenJPEG clamp and return it in every case.
- Every decode now clamps such a sample to its component's range, on
  every path and for every request. The rule that a provably complete
  reversible decode is exact and refuses (`strictDecodeSaturates`,
  `strictComponentBlocksComplete`) is gone. Refusing inside a window too
  was the alternative; a trial that only stopped counting a region as
  partial refused 219 of 2,776 windows of valid streams, because the
  margin around a window lacks pruned blocks and leaves the range
  legitimately, so it would have needed a window-only check on every path
  and its answer would still have depended on the window.
- What is lost: a complete lossless stream whose only fault is a sample
  outside the range no longer fails. One corpus entry depended on it,
  `grok-roi-shift-below-bitplanes`; it is now a decode entry, equal to
  Kakadu 8.4.1 on every sample (Grok and OpenJPEG differ from Kakadu on
  64 percent of that file's samples). Corpus: 195 passes and 22
  fail-closed cases. No unit test pinned the refusal.
- The clamping colour steps are now in the vector form of the checked
  ones, so a valid stream pays nothing: `inverseRctSaturated*` was scalar
  (2.7 to 5 ms slower per 2048x2048 image on one thread), and
  untransformed RGB took a clamp pass and then a checked interleave;
  `color.inverseNoTransformSaturated` does both in one vector pass.
  Inverse MCT of a 2048x2048 lossless HT image on one thread, medians of
  15 interleaved rounds against the previous build: RCT 8-bit 4.9 to 4.7
  ms, 16-bit 5.1-5.7 to 5.0-5.5 ms (the host's noise), no transform 8-bit
  8.5 to 5.2 ms and 16-bit 7.0 to 5.4 ms.
- Checked on 24 Kakadu lossless streams with the SIZ precision lowered by
  one bit (gray, RGB with and without RCT, RGB with alpha, 4:2:0, 8, 12,
  and 16 bits, tiles, origins, layers, BYPASS, HT): 635 decodes through
  the seven entry points (whole, a region covering the image, a region
  inside, one tile, on one thread and on four) equal the clamp of the
  untouched stream's decode, and every component equals Kakadu's and
  Grok's (OpenJPEG's too, except on the two sub-sampled streams, where it
  differs from Kakadu on the untouched stream as well). Before the change
  those requests gave a mix of refusals and clamped images.
- Existing streams: 511 (the fixtures, the T.803 checkout, 270 Kakadu
  files of random layout), 6,858 requests (whole, regions, tiles,
  reductions, a layer limit) through every entry point give the samples
  and errors they gave before, 29,144 decodes in all; `decode-temp-jp2`
  writes the same 710 TIFF files. Only the fixture above changed.

### `decode-temp-jp2 --reduce N` (0.3.0 line)

- The JP2-to-TIFF command takes `--reduce N`, as `j2k-to-pgx` and
  `j2k-to-zraw` do: N resolution levels fewer, each side the full one
  divided by 2^N and rounded up. It combines with `--region` and
  `--tile-index` (given in full-size coordinates), `--layers`,
  `--convert-to-srgb`, and `--timings`, in the explicit, shorthand, and
  batch forms. The conversion beneath it took a reduction already; only
  the option was missing, so reduced windows could be timed only from an
  in-process harness.
- Refused: more reductions than the codestream has levels, a reduction
  that leaves the image without samples (`InvalidCodestream` for both),
  and a reduced decode of an sYCC JP2 (`UnsupportedPayload`), whose
  conversion places chroma by the full-size grid.
- 361 JP2 and JPH files (the 77 fixtures, 270 Kakadu files of random
  layout: gray, RGB, palette, gray and RGB with alpha, 8 to 16 bits, 5/3
  and 9/7, Part 1 and HT, tiles, image and tile origins, and fourteen
  2048x2048 bench images), every reduction up to their levels: 1,059
  reduced decodes, 915 of them equal to Kakadu's or Grok's decode of the
  file at that reduction (5/3 exactly, 9/7 within two levels) and the
  others (alpha and sub-sampled layouts, which those tools write
  differently) equal to the library decode of the codestream through the
  command's colour step.
  2,155 regions and single tiles at a reduction equal the library decode
  of the same request. The new test compares the written TIFF with the
  library decode for every layout the command dispatches.

### HT Codestreams With PPT Or A Tile-Part POC Say So (0.3.0 line)

- An HTJ2K codestream is HOMOGENEOUS (T.814 8.5) when no tile-part header
  has a functional marker segment (COD, COC, RGN, QCD, QCC, POC) and the
  codestream has no PPT; bit 11 of the CAP segment's Ccap15 word says
  which set it is in. The HT writer always left the bit clear, so
  `--ht --ppt` and `--ht --poc ... --poc-location tile` wrote streams
  that claim a set they are not in. `kdu_expand` 8.4.1 decodes them and
  warns that the "Part-15 code-stream is strictly invalid". The bit is
  now set for those two options, by all three writers (RGB, planar, and
  the native one of wide components). PPM and a POC in the main header
  leave the tile-part headers alone and the stream homogeneous.
- The decoder still does not read the bit, so streams of 0.3.0-rc.1,
  and `kdu_makeppm -ppt` output of an HT stream, which leaves the CAP
  as it was, decode as before.
- Of 750 random option sets on an RGB and a gray image, written by this
  and the previous build: 88 HT streams with PPT or a tile-part POC
  differ in that one bit and nothing else; Kakadu warns about each
  previous one and about none now, and Kakadu, Grok 22.1.1, OpenJPEG
  2.5.4, and both builds of z2000 decode the two alike. 184 others (118
  of them HT) are byte-identical, 471 are refused as before with the
  same message, and 7 are the streams of the entry below. On a grid of
  540 HT option sets, 156 are accepted: the bit is set in the 58 whose
  tile-part headers hold a PPT or a POC and clear in the other 98.
- The "PPT gap" noted on 2026-12-23 is not one. Those `kdu_makeppm`
  streams are malformed, in the way `docs/reference_tools.md` has
  recorded since September: made from a source with PLT, every
  tile-part's `Psot` is too large by the size of the PLT segments the
  tool dropped. Measured now on 349 streams of random layout: all 164
  from sources with PLT are wrong in exactly that way, in PPM mode as in
  PPT mode, and all 185 from sources without PLT are right and decode.
  With `Psot` set to each tile-part's real length, all 164 decode to
  Kakadu's decode of the source.

### Packed Headers In One Tile-Part Of A Planar Image (0.3.0 line)

- `--ppm` or `--ppt` with `--tile-parts none` on a gray image, or any
  other that is not written by the RGB writer, was accepted, reported as
  on ("PPM true", "PPT true"), and written with every packet header in
  band: the codestream had neither segment. The one tile-part now
  carries the PPM group or the PPT segment asked for, as it did for RGB
  input and does with resolution tile-parts. Several tiles still need
  resolution tile-parts for packed headers and are refused without.
- 277 such streams (Part 1 and HT, 5/3 and 9/7, one to three layers,
  with and without SOP, EPH, and TLM) have the segment asked for and
  decode in Kakadu, Grok, OpenJPEG, and z2000 as the previous build's
  stream of the same options, the one without it. In 18 of the 9/7
  ones Grok's two decodes differ by one level, as they do between that
  build's own in-band and packed layouts.

### Tiles Without Samples Of A Component Decode (0.3.0 line)

- A tile need not hold a sample of every component (ISO B.3): one
  narrower than a component's sub-sampling step can lie between two of
  its samples. Such a tile-component has no resolutions with samples, no
  precincts, no packets, and no code-blocks. z2000 refused every stream
  with one, with `InvalidCodestream` while the tile's headers were read:
  a 34x34 image with 2x2 sub-sampled chroma in 33x33 tiles
  (`kdu_compress -i y.pgm,cb.pgm,cr.pgm -o e.j2c Stiles={33,33}`), whose
  second tile column is luma column 33 and no chroma column. It decodes
  now, through the native, planar, upsampled, and band decodes and
  `decode-temp-jp2`.
- Two neighbouring cases were refused the same way and decode too. A
  tile-component with one sample at an odd coordinate has none left one
  resolution down while the tile still has samples of another component
  there, so a reduced decode of a stream that decoded at full size
  failed (35x34 with 33-wide tiles, `--reduce 1`). And a tile with no
  sample of any component has no packets, and Kakadu writes no tile-part
  for it; both the codestream reader and the JP2 audit required a
  tile-part of every tile. They still require one of every tile that has
  a sample.
- How: packet plans and subband lists are built for an empty
  tile-component too (`rpclTileRegionOrEmpty`,
  `makeBandsForRegionOrEmpty`), and one may be empty only if it has no
  code-blocks. Before a tile is reconstructed its components without
  samples at the decoded resolution are taken out
  (`StrictTileComponentSelection`), the tile is decoded as the tile it is
  without them, and each one is reported as an empty window. Components
  0 to 2 under a component transform share a grid, so they are absent
  together and the rest decodes without the transform. A tile in which
  every component has samples takes the path it took before.
- Unchanged: a request whose window leaves a component with no samples
  at all, a region or a single tile between two chroma rows, or a
  reduction that empties a whole image component, is refused with
  `InvalidCodestream` as before, since the planes a decode returns
  cannot hold a component without any. The band decode, whose bands
  follow the tile rows, hands such a band's empty windows to its sink,
  and the upsampled decode widens its window to the chroma grid first,
  as it did, so it never asks for one.
  The writer is unchanged as well: it still refuses a tile grid that
  leaves a tile-component empty (`UnsupportedPayload`), and its output
  for the grids it accepts is byte for byte what it was.
- Checked on 595 Kakadu 8.4.1 streams of random geometry (one to four
  components sampled 1 to 4 in each axis, image and tile origins, tiles
  down to one reference sample, 5/3 and 9/7, zero to four levels, all
  five progression orders, one to three layers, packet lengths, SOP,
  EPH, tile-parts, precincts, HT blocks, with and without a component
  transform); 150 have an empty tile-component at full size, 290 one
  that a reduction empties, more than 30 a tile with no tile-part.
  2,217 whole decodes at reductions 0 to 3 on one and four threads were
  compared with `kdu_expand`, Grok 22.1.1, and OpenJPEG 2.5.4: wherever
  a reference decoded, z2000 equals at least one of them, exactly for
  5/3 and within two LSB for 9/7 (Kakadu fails on some of these tiles
  under `-reduce`, and OpenJPEG sizes a reduced sub-sampled component
  differently). The native, planar, and band decodes agree with each
  other. 2,716 regions and single tiles equal the same part of the whole
  decode when every component has samples there and are refused when
  one has none. Everything the previous version decoded from these
  streams, 6,478 whole outputs and 7,192 windows, is unchanged.
- Four committed Kakadu fixtures with Kakadu's decodes as references:
  `kakadu-empty-tile-component-53` (also at reduction 1) and `-97`,
  `kakadu-empty-tile-component-rct-alpha` (tiles with the fourth
  component only), and `kakadu-sampleless-tile.jp2` (nine tile-parts for
  eighteen tiles; an empty tile-part added for such a tile decodes the
  same, one with bytes in it is refused). An OpenJPEG 2.5.4 stream of
  the first geometry, which gives every tile a tile-part, decodes as
  Kakadu and Grok decode it. The tests fail on the previous version. 7,650
  corrupted variants (bit and byte damage, truncation, changed SIZ and
  SOT fields, dropped and repeated tile-parts) in ReleaseSafe and Debug
  end in a decode or an error, none in a crash. The corpus holds 217
  entries: 194 decode passes, 23 expected rejections.

### Truncated Blocks Under RESTART Decode (0.3.0 line)

- A code-block coded with a termination on every coding pass (COD style
  bit 0x04: Kakadu's `Cmodes=RESTART`, `-M 4` in OpenJPEG and Grok) was
  decoded only when it carried every pass down to its last bit-plane.
  Rate allocation leaves most blocks a prefix of their passes, and Kakadu
  drops passes of irreversible blocks even without a rate, so every such
  stream but an unconstrained lossless one failed with `InvalidBlock`:
  `kdu_compress Cmodes=RESTART -rate 2`, with or without
  `Creversible=yes`, `Qstep=0.002` alone, with RESET, CAUSAL, ERTERM, or
  SEGMARK added, `opj_compress -M 4 -r 20`, `grk_compress -M 4 -r 20`.
  The bypass decoders got this fix on 2026-08-18; the decoder for
  termination without bypass kept the check for the whole count
  (`decodeCodeBlockPayloadTerminatedIsoMqScratchWithStyleProfiledBorrowed`).
  Only a pass count past the block's last bit-plane is malformed now; the
  count still has to equal the number of signalled segments, and their
  lengths the block's bytes. z2000's own writer was not affected: it
  refuses more than one layer under `--terminate-all` and keeps every
  pass in the one.
- Against Kakadu 8.4.1's decode: 1,536 decodes of 336 Kakadu streams
  (eight style combinations with RESTART, six of them without BYPASS; 5/3
  at one rate, with four layers ending lossless, and with three truncated
  layers; 9/7 at one rate, with five layers, and by `Qstep` with one and
  three layers; one tile, 256-sample tiles with packet lengths, precincts
  with SOP and EPH, and 300x211 tiles off the origin with 64x4 blocks;
  8-bit RGB, 8-bit and 16-bit gray), each whole, at every layer prefix,
  and at two reductions. Every 5/3 decode equals Kakadu's sample for
  sample, layer prefixes included; every 9/7 one is within one LSB.
  Eight OpenJPEG 2.5.4 and Grok 22.1.1 streams (`-M 4`, `-M 60`, `-M 62`
  at rates, layered, tiled), all refused before, decode as
  `opj_decompress` and `grk_decompress` decode them: exactly for 5/3,
  within one LSB for 9/7.
- Two committed Kakadu fixtures with Kakadu's decodes as references:
  `kakadu-restart-truncated-53` (RCT, three layers, matched exactly, and
  its first layer alone too) and `kakadu-restart-truncated-97` (ICT with
  RESET, CAUSAL, ERTERM, and SEGMARK, within one LSB), through the
  native and the interleaved decode, and the planar one for the
  reversible stream, on one and eight threads. A new block-level test
  decodes every pass prefix of 60 random blocks in five styles, more
  than 4,000 prefixes, and requires what the same passes of a continuous
  codeword decode to. Both tests fail with the old check. 3,000 corrupted RESTART streams in ReleaseSafe (raw and
  JP2, one and four threads, layer limits, reductions) end in a decode
  or an error, none in a crash. The corpus holds 213 entries: 190 decode
  passes, 23 expected rejections.

### Packet Headers Cost Less On Every Request (0.3.0 line)

- Four changes to the stage every decode pays before its first block,
  none to what is validated: every packet header of every tile is still
  read on every request, and a stream decodes or fails as before.
  (1) The index from a precinct to its code-blocks was built by letting
  every precinct of a resolution try every block of it. Precincts are a
  grid, so each block now finds its precinct rows and columns by binary
  search (`rpclPrecinctRectsAreAGrid`, with the old loop kept for
  rectangles that are no grid): 3 to 5 ms of a request on a lossless
  4096-sample-tile file with precincts. (2) A block's packet-header
  result held room for 109 segment lengths, 896 bytes that every header
  read walked over; the lengths now live in storage of the slot's owner,
  allocated only for code-block styles that have segments
  (`t2.bindSegmentLengths`), and the result is 56 bytes. (3) The search
  for SOP and EPH markers in packet bytes goes 32 bytes at a time, as
  the JP2 wrapper's already did. (4) A tile outside the request was
  audited by filling block assemblies that nothing read; the audit now
  only walks the headers, and where the tile's reader had to read every
  header to find the packets (no packet lengths, no packed headers) it
  does not read them a second time (`StrictPacketCatalog.
  parsed_payload_bytes`).
- Measured as the whole request on one thread, best of nine runs, a
  64-sample window at reduction 5 of a 3539x5120 scan, where the stage
  is nearly all there is: single 9/7 tile 11.3 -> 8.8 ms, single
  lossless tile 11.7 -> 9.2 ms, Grok's 1024-sample tiles 7.2 -> 4.8 ms,
  Kakadu's twelve-layer 1024-sample tiles 9.5 -> 7.6 ms, lossless
  4096-sample tiles with precincts 14.1 -> 10.8 ms. The 512-square
  window at reduction 2 on four threads: 12.2 -> 9.9, 13.2 -> 10.5,
  11.1 -> 7.6, 13.8 -> 11.9, and 19.1 -> 13.4 ms, against Grok 22.1.1's
  9.4, 9.7, 5.4, 7.9, and 8.9 ms.
- Identity with the previous build: 3,325 windows of the five scans and
  78 small streams (22 new tiled ones with and without packet lengths,
  layers in four progressions, SOP and EPH, tile-parts, packed headers,
  HT, BYPASS) and
  the general sweep's 6,675 cases give the same samples or the same
  error; 2,600 mutants in ReleaseSafe too, with no crash. Three new
  tests: the block index against the per-precinct scan on 300 random
  tiles (40 in a Debug build), the marker search against a search from
  one 0xFF to the next on 40,000 random payloads, and the audit of an
  unselected tile against reading its headers into assemblies, value and
  error, on 34 tiled fixtures whole and with bytes changed. The last
  fails for a planted defect in the byte count, in the choice of the
  short audit, in the precinct search's bounds, and in the walk's packet
  count. Five checks the audit repeats from the assembly set-up (a
  component without samples, a band without bit-planes, three packet
  counts) were not reached by any stream, made or mutated: readers
  before them refuse such streams.

### Block Coverage Checked Once Per Geometry (0.3.0 line)

- Before a tile's blocks are decoded, their coverage of the retained
  resolution is checked on a bitmap, and a window view checks the whole
  tile's this way first. The bitmap had the size of the whole plane, at
  any reduction, and each component was marked and checked on its own.
  It now has the rows and columns the required blocks reach, a corner of
  the plane under a reduction, and a component whose sizes, block places,
  and band levels equal an earlier one's takes that one's verdict
  (`strictCoveragePlanesAlike`), in the banded check on several threads
  and before a window view. Verdicts unchanged: a new test compares both
  checks, on one, two, and five threads, with marking every sample of
  10,000 random block layouts, whole and damaged (a block missing,
  moved, grown, doubled, outside the plane, empty, or of an unknown
  band), more than 2,000 of each verdict; it passes on the previous code
  too and fails for three planted defects. 3,240 windows and 3,730 mutants in ReleaseSafe decode or fail
  as with the previous build, as do the general sweep's 6,675 cases. The
  check before a window of the single 3539x5120 tile, measured alone:
  3.9 -> 1.35 ms on one thread at full resolution, 1.5 -> 0.15 ms at
  reduction 2, about 1.5 -> 0.8 ms and 0.35 -> 0.12 ms on four threads;
  0.2 -> 0.07 ms for a 1024-sample tile. That is 2.5 ms of a 63 ms
  window at best and under the host's noise in whole-request timings.

### A Region Keeps Only The Blocks Its Synthesis Reads (0.3.0 line)

- A `reference_region` kept, at every level, the code-blocks within
  eight samples of what the level above needed, one window for all of a
  level's bands: twice the reach of the 9/7 and four times that of the
  5/3. The windows are now exact (`StrictRegionLevelWindow.of`), by the
  transform and separately for the low-pass and the high-pass band on
  each axis: the 5/3 reads the low-pass coefficients under the region
  and the one after a last odd sample, and one more high-pass
  coefficient before them; the 9/7 one more of each at both ends. Only
  the low-pass window, not the wider of the two, carries on
  to the next level. A window view shrinks with them. Blocks decoded for
  a 512-square window of a 3539x5120 image: lossless 471 -> 384 at full
  resolution and 120 -> 78 at reduction 2, single 9/7 tile 276 -> 239
  and 110 -> 93. Output unchanged: 6,410 windows at reductions 0 to 6 on
  1, 2, 4, and 20 threads are identical to the previous build's, 4,000
  of them on 16 new Kakadu 8.4.1 streams of a noisy image in 4x4, 4x8,
  and 8x8 blocks (5/3, 9/7, HT, one to six levels, image origins of
  either parity, tiles, precincts), the rest on the single-tile and
  tiled sets of the two entries below; the general sweep's 6,675 cases
  match the release baseline. Each of eight builds with one end of one
  window a coefficient narrower differs on 84 to 191 of 960 of those
  windows and fails the new offset test. A damaged block that a region
  no longer reads no longer fails the decode, as with any block outside
  a region before: of 5,220 mutants with small windows in ReleaseSafe, 3
  decode where the previous build failed and the rest decode or fail
  identically. In process, median, previous build -> now, 512-square
  window at full resolution on one thread and four: single 9/7 tile
  78 -> 63 ms and 28 -> 22 ms, single lossless tile 154 -> 128 ms and
  54 -> 39 ms; on four threads lossless 4096-sample tiles 54 -> 46 ms,
  Grok's 1024-sample 9/7 tiles 25 -> 17 ms, Kakadu's 30 -> 24 ms. At
  reduction 2 the block stage of the lossless window takes 8.4 -> 5.9 ms
  on four threads and 35 -> 24 ms on one (46 -> 38 ms in all); the 9/7
  windows there change by less than the host's noise.

### Windows Of Tiled Images Decode Each Tile's Part Only (0.3.0 line)

- A `reference_region` in a tiled RGB image decoded every tile it meets
  whole and copied the overlap out. Each such tile now goes through the
  window view of the entry below with the region as its window, and the
  overlap is copied from the view's raster. It pays for tiles much larger
  than the window; a tile the window covers by more than half still
  decodes whole. Output unchanged: 1,960 windows of 13 tiled Kakadu 8.4.1
  and Grok 22.1.1 streams (256 to 540-sample tiles, 5/3 and 9/7, HT,
  BYPASS, RESTART, CAUSAL, layers, precincts, tile-parts, image and tile
  origins) and of the three tiled 3539x5120 files, at reductions 0 to 6
  on 1, 2, 4, and 20 threads, 520 of them in ReleaseSafe, are identical to
  the previous build's, and 2,600 mutants of the 13 streams decode or
  fail identically for small windows in ReleaseSafe. 512-square window at
  full resolution, in process, median, one thread and four: lossless
  4096-sample tiles 284 -> 166 ms and 93 -> 55 ms (Grok 22.1.1: 93 and
  25 ms), Grok's 1024-sample 9/7 tiles 65 -> 52 ms and 31 -> 21 ms (Grok:
  30 and 14 ms), Kakadu's twelve-layer 1024-sample tiles 71 -> 55 ms and
  35 -> 23 ms (Grok: 32 and 12 ms). Peak working set of the window in
  the 4096-sample tiles 284 -> 53 MiB; four such windows at once
  160 -> 69 ms. At reduction 2 the 4096-sample tiles take 30 -> 24 ms on
  four threads (Grok: 10 ms) and the 1024-sample tiles are unchanged.
  Whole-image decodes are unchanged.

### A Window Of A Single Tile Decodes As A Tile Of Its Own (0.3.0 line)

- A `reference_region` inside a single-tile RGB image decoded only the
  code-blocks its synthesis can reach, but into coefficient planes of the
  whole tile, which were then cleared, dequantized, transformed, and
  colour-converted whole for a raster cropped afterwards: a 512-square
  window of a 3539x5120 image at full resolution spent two thirds of its
  time on 217 MB of planes. The region's part of the tile is now decoded
  as a tile of its own (`StrictWindowView`): the smallest area whose band
  at every level contains what the region reaches there, with the same
  levels, quantization, and reduction. Its bands are the tile's bands cut
  to the area in the same absolute coordinates, so each lifting step
  inside is the tile's own, and a step differs only where it reaches past
  the area's edge, which the region's block windows already exclude. A
  code-block that crosses the edge of a view band is decoded whole beside
  the plane and its part copied in. The tile's block catalog is still
  checked whole first (coverage of the retained resolution, every block's
  fields), so a malformed tile fails as before. A view is not used when it
  would keep more than half of the tile, for subsampled or differing
  components, and for the planar and native decoders; windows of tiled
  images still decode each selected tile whole. Output unchanged: 2,465
  windows of 27 single-tile Kakadu 8.4.1 and Grok 22.1.1 streams (5/3 and
  9/7, HT, BYPASS, RESTART, RESET, CAUSAL, SEGMARK, one to seven levels,
  4x64 to 64x64 blocks, precincts, layers, image origins, ROI, 12 and 16
  bits, no MCT) and of the two 3539x5120 files, at reductions 0 to 6 on 1,
  2, 4, and 20 threads, 725 of them in ReleaseSafe, are identical to
  the previous build's, as are the 6,675 cases of the general sweep, and
  4,050 mutants of the 27 streams decode or fail identically for small
  windows in ReleaseSafe.
  512-square window of the 3539x5120 scan, in process, median, one thread
  and four: 9/7 at full resolution 323 -> 78 ms and 118 -> 28 ms (Grok
  22.1.1: 47 and 17 ms), 5/3 at full resolution 341 -> 159 ms and
  118 -> 47 ms (Grok: 102 and 34 ms), 9/7 at reduction 2 50 -> 40 ms and
  26 -> 16 ms (Grok: 33 and 12 ms), 5/3 at reduction 2 63 -> 52 ms and
  25 -> 18 ms (Grok: 46 and 12 ms). Peak working set of the 9/7 window at
  full resolution 327 -> 34 MiB; four such windows at once 271 -> 45 ms.
  Whole-image decodes and windows too large for a view are unchanged.

### Block Packet Headers Read Into Reused Slots (0.3.0 line)

- A packet header's result for one code-block (`t2.DecodedPacketBlock`)
  carries room for 109 codeword-segment lengths, close to a kilobyte.
  `readPrecinctPacketHeaderBody` built one for every code-block of every
  packet, cleared, and copied it into the precinct's slot, and the
  catalog walk copied each one again to look at it: with twelve quality
  layers that was a quarter of the time of walking a file's packet
  headers. `readCodeBlockPacketHeaderInto` now writes the scalar fields
  and the lengths the contribution has straight into the slot (the HT
  placeholder contribution sets its one zero length itself instead of
  relying on a cleared array), and the walks look at the slots through
  pointers. Only the first `segment_count` lengths of a slot mean
  anything, as before for every reader. Output unchanged: with this and
  the two entries below, 2,000 decodes and the errors of 4,675 rejected
  combinations are identical to the decoder before them, and 10,700
  mutants of sixteen small tiled Kakadu and Grok streams (PLT or none,
  SOP, EPH, PPM, PPT, tile-parts, four progressions, HT, BYPASS) and of
  the committed streams decode or fail identically in ReleaseSafe, apart
  from the six that used to panic. Packet-catalog stage, same files and
  window as below, on one thread and on four: Kakadu 9/7 with twelve layers
  14.5 -> 9.6 ms and 17.6 -> 10.5 ms (the request 31.8 -> 26.1 ms and
  23.8 -> 17.3 ms); its whole-image decode on eight threads 250 -> 234
  ms, catalog 28.4 -> 20.5 ms. With the three entries below, the
  512-square window at reduction 2 on four threads went from 30.9 to
  14.9 ms on that file, from 24.4 to 12.5 ms on Grok's 1024-sample
  tiles, from 66.6 to 30.5 ms on lossless 4096-sample tiles, and from
  66.5 to 23.9 ms on a single 9/7 tile; Grok 22.1.1 takes 5.8, 4.5,
  13.0, and 11.7 ms.

### Tile Packet Catalogs Leave The Packets In The Codestream (0.3.0 line)

- Every multi-tile decode copied each tile's packets twice before reading
  a single packet header: out of the codestream into a buffer per
  tile-part, and from there into one per tile. A window or single-tile
  request did that for every tile of the image, the unselected ones
  included, whose packets are only audited and then dropped; on a
  3539x5120 file in 1024-sample tiles the copies were a quarter of the
  whole request. The interleaved RGB, planar, and native tile decoders
  now ask for a catalog that borrows: its entries hold codestream offsets
  (a packet with an EPH as separate header and body spans, as the
  single-tile reader already did), and nothing is copied. A tile whose
  packet headers are packed (PPM, PPT) is still copied, and so are the
  owned catalogs of the diagnostic readers. A tile's packet sequence is
  also built once instead of once per tile-part. Output unchanged (1,994
  decodes of five 3539x5120 files and of the committed and T.803/WG1
  streams, whole and windowed, at every reduction on 1, 3, 4, and 20
  threads, and the errors of 4,681 rejected combinations, identical to
  the previous build). Packet-catalog stage of a 512-square
  window at reduction 2, in process, median on one thread and on four:
  Kakadu 9/7 in 1024-sample tiles with twelve layers 18.0 -> 14.5 ms and
  20.1 -> 17.6 ms, Grok 9/7 in 1024-sample tiles 11.8 -> 9.8 ms and
  14.1 -> 8.4 ms, Kakadu lossless in 4096-sample tiles 24.1 -> 12.6 ms
  and 24.2 -> 10.7 ms (the whole request on four threads 42.5 -> 26.9
  ms). The multi-tile RGB decoder now also reports the catalog stage's
  scan, header, and finalize times.

### A Failed Block No Longer Reaches The In-Pool Transform (0.3.0 line)

- On several threads the worker that completes the last code-block of a
  component plane runs the plane's inverse transform inside the block
  pool. A block whose Tier-1 decode failed was counted as done as well, so
  the transform ran over a plane part of which had never been written: a
  wasted transform in a decode that fails anyway, and, for 5/3, an
  integer-overflow panic in safety-checked builds (the unchecked build
  wrapped and went on to report the block's error). A failed block is no
  longer counted, so its plane never completes in the pool. Found by
  mutating small tiled Kakadu 8.4.1 and Grok 22.1.1 streams and decoding
  each mutant with the previous and the new build in ReleaseSafe: of
  8,000 mutants six panicked before (all HT lossless on three threads)
  and none does now, and every other result, image or error, is the
  same. One of them is the regression fixture
  `fuzz-ht-53-failed-block.j2c`.

### Reduced RGB Decodes Keep Planes Of The Reduced Size (0.3.0 line)

- A resolution-reduced decode of interleaved RGB (`resolution_reduction`
  on `decodeLosslessTemporary*`, single-tile and per tile) allocated,
  cleared, and faulted in the integer coefficient planes of the whole
  tile, for 9/7 a second set of float planes as well, decoded the retained
  blocks into their corner, and compacted that corner after the inverse
  transform. Memory and a large part of the time followed the full image,
  not the requested resolution: the report against rc.7 measured about
  785 MiB for four concurrent previews and 49 ms for a 512-square window
  reduced to 128. The planes now have the retained resolution's size and
  row stride from the start (`prepareStrictComponentFill` accepts such a
  compact plane; block rectangles, bands, and the coverage check stay the
  tile-component's), and the inverse 5/3 or 9/7 runs on them as on a
  tile-component of its own with fewer levels, whose level origins are
  the same because ceiling divisions nest. Output unchanged (1,981
  decodes of five 3539x5120 Grok 22.1.1 and Kakadu 8.4.1 files, 5/3 and
  9/7, one tile and 1024- and 4096-sample tiles, and of the committed and
  T.803/WG1 streams, whole and windowed, at every reduction on 1, 3, 4,
  and 20 threads, identical to the previous build, as are the errors of
  4,670 rejected combinations). One 3539x5120 single-tile 9/7 file, in
  process, median: a 512-square window at reduction 2 on one thread
  159 -> 57 ms and on four 66 -> 29 ms, peak working set 450 -> 46 MiB;
  four concurrent whole-image decodes at reduction 3 on four threads each
  131 -> 37 ms and 1,275 -> 55 MiB, at reduction 1 315 -> 211 ms and
  1,769 -> 489 MiB. Grok 22.1.1 decodes the same window in 33 ms on one
  thread and 12 ms on four: what is left is Tier-1 of the 147 blocks in
  the window's synthesis margin, the packet headers of the whole
  codestream, and the transform and colour passes over the whole reduced
  image instead of the window. Planar and native reduced decodes still
  use whole-tile planes.

### Faster HT SigProp And MagRef Decoding (0.3.0 line)

- The HT refinement passes decoded sample by sample on one byte of flags
  each: SigProp scanned the eight neighbours of every insignificant
  sample, MagRef and the signs read one bit per branch, and the final
  reconstruction branched per sample. They now keep one nibble per column
  of each four-line stripe (cleanup significance, SigProp significance,
  and a sign or MagRef bit), find a sample's context with a few bit
  operations, decode a whole column of a full stripe with one lookup in a
  16 KiB table of the next four SigProp bits, place each column's sign
  and MagRef bits with one lookup, read MagRef bits from a 64-bit buffer,
  and reconstruct the block's samples eight at a time. Lossy HT images
  with refinement passes (Kakadu `-rate` streams, z2000 `--rates`) gain;
  cleanup-only blocks are unchanged. Output unchanged (653,112 decodes of
  random blocks, coded, random, and truncated refinement segments, both
  context modes, i32 and i64, identical to the previous decoder including
  its errors; RGB and grayscale sweeps and 16 Kakadu HT streams on 1 to
  20 threads byte-identical; 360 mutated files in ReleaseSafe without a
  panic). Block stage of a 2048x2048 HT 9/7 image on one thread: gray
  56.6 -> 28.7 ms, 16-bit RGB 128.5 -> 84.9 ms.

### Several-Thread 9/7 RGB Pipeline For Every Depth, Streamed (0.3.0 line)

- The several-thread 9/7 pipeline (`StrictPipeline97`), which decodes the
  blocks in the order the image rows need them and runs every 9/7 level
  and the colour transform per row band while later blocks still decode,
  now also serves interleaved RGB other than 8-bit with ICT: any depth up
  to 16 bits, with ICT or without MCT, into the 16-bit samples of the
  returned image (`color.inverseIctBandInto`,
  `color.inverseNoTransformFloatBand`). Such a decode ran every block,
  then each plane's inverse 9/7 (one on the worker that wrote its last
  block, the rest on the pool), then the colour transform. A new
  `Rgb8Raster.rows16` (`Rgb16RowSink`) receives the finished bands in
  order the way `rows` does for 8-bit, and JP2-to-TIFF conversions use it
  to write the file while the decode goes on, through
  `RgbBandWriter.writeRows`, instead of serializing and writing the whole
  raster afterwards. Output unchanged (unit test of 8- to 16-bit, ICT and
  none, Part 1 and HT on 2, 3, and 8 threads against one thread, samples
  and streamed rows; 195 decodes of 16-bit sources and 180 of 8-bit ones
  on 1, 3, and 20 threads, and 12-bit Kakadu streams, byte-identical; 360
  mutated 12- and 16-bit files on 8 and 20 threads in ReleaseSafe without
  a panic). A 2048x2048 16-bit RGB 9/7 image on 20 threads: HT 41.0 ->
  26.7 ms, Part 1 80.1 -> 56.7 ms; process wall HT 62.1 -> 45.0 ms
  (Kakadu 59.3), Part 1 85.3 -> 73.4 ms (Kakadu 88.9).

### Several-Thread Planar 9/7 Decode In Row Bands (0.3.0 line)

- A 9/7 decode to component planes (grayscale, and any output other than
  8-bit RGB) on several threads ran each component's dequantization and
  inverse 9/7 as one job and converted the samples on one thread, so a
  grayscale image did all of that serially. At full resolution, without
  ROI or blocks left out for a region, the block pool now dequantizes
  each block in place as soon as it is decoded, and the threads take row
  bands of all components and run every 9/7 level for their band
  straight into the output samples (no float planes). The TIFF band sink
  no longer decodes a whole untiled image through a window, which copied
  the decoded planes once more. Output unchanged (330 grayscale 8- and
  16-bit decodes and 165 RGB ones on 1, 3, and 20 threads, 16 Kakadu
  streams on 1 to 20 threads byte-identical; 360 mutated grayscale files
  on 8 and 20 threads in ReleaseSafe without a panic). A 2048x2048
  grayscale 9/7 image on 20 threads: HT 35.4 -> 16.5 ms, Part 1 49.5 ->
  27.3 ms; process wall HT 50.2 -> 34.4 ms (Kakadu 27.2), Part 1 52.5 ->
  39.9 ms (Kakadu 36.2).

### 9/7 Pipeline Bands Wait For Done Blocks, Yielding (0.3.0 line)

- A job of the several-thread 9/7 pipeline takes the next row band of the
  image once the blocks it needs are decoded rather than merely handed
  out, and a band waiting for a row of blocks that are all handed out no
  longer decodes later blocks meanwhile (which finished the band, and the
  in-order TIFF write behind it, milliseconds late). Waits spin briefly,
  then yield the processor: a block's thread can be preempted on a busy
  host, and a pool spinning on every processor kept it off them for up
  to 12 ms. Output unchanged (165 decodes on 1, 3, and 20 threads, 16
  Kakadu streams and the lossy HT and Part 1 images on 2 to 20 threads
  byte-identical; 240 mutated files on 8 threads and 120 on 20 in
  ReleaseSafe without a panic or hang). The lossy HT image on 20 threads:
  16.6 ms (was 17.4), the time after its last block 1.6 ms (was 3.0).

### Several-Thread 8-Bit 9/7 Decode As One Pipeline (0.3.0 line)

- An 8-bit RGB 9/7 ICT decode on several threads no longer decodes every
  block, dequantizes, and then runs the inverse DWT and ICT: one pool
  (`StrictPipeline97`) decodes the blocks of all three planes in the
  order the image rows need them (a row of blocks about four of its
  rows, scaled to the image, above its top; heavier blocks first among
  equals), dequantizing each in place as soon as it is decoded, and
  takes a row band of the image (every 9/7 level and the ICT,
  `Inverse97Stream.seek`) once the blocks it needs are handed out. A
  band's streams wait for each row of blocks they read and decode
  further blocks meanwhile, so the order affects only the speed. The
  first job hands the finished bands to the TIFF file in order, so the
  write overlaps the block decoding too. There is no separate
  dequantization pass, plane finisher, or tail. Applies where the
  one-thread lazy block rows do (no ROI, region pruning, or reduction;
  blocks tiling every band in rows of blocks, now grouped by the shared
  `groupStrictBandBlockRows`); elsewhere whole planes as before. Output
  unchanged (unit test against the whole-plane decode on 1, 2, 3, and 8
  threads; 165 decodes on 1, 3, and 20 threads, 55 more on 2 and 8, 16
  Kakadu streams and the lossy HT and Part 1 images on 2 to 20 threads
  byte-identical; 240 mutated files on 8 threads in ReleaseSafe without
  a panic). The lossy Part 1 image decodes in 47.0 ms on 20 threads (was
  55.1), 80.3 on 8 (was 97.6), 125.3 on 4 (was 160.3); the lossy HT image
  in 15.6 ms on 12 (was 17.7), 17.5 on 8 (was 19.3).

### Several-Thread 8-Bit 9/7 TIFF Written While Its Bands Are Computed (0.3.0 line)

- An 8-bit RGB 9/7 ICT JP2-to-TIFF conversion on several threads now
  writes the file band by band too: the first row-band job opens the file
  (an empty band to `Rgb8Raster.rows`) while the others compute, then
  hands the finished bands at the head of the image to the sink in order,
  as many as are ready per write, and computes a band itself while the
  next one is not ready. The 12 MB write of a 2048x2048 image (4 to 6 ms
  on this host, the slowest part of the tail) thus overlaps the inverse
  DWT and ICT instead of following them. The bands still go through the
  raster, which the caller frees as before. The tile-part audit is
  finished before the file is created, now at the first band on any
  thread count. As on one thread, a decode error after the first band
  leaves a partial file. Output unchanged (unit test against the decoded
  samples written whole on 1, 2, 3, and 8 threads, with and without ICC,
  HT and Part 1; 165 decodes on 1, 3, and 20 threads and 16 Kakadu
  streams plus the lossy HT and Part 1 images on 2 to 20 threads
  byte-identical; 240 mutated files on 8 threads in ReleaseSafe without a
  panic). Inverse DWT, ICT, and TIFF write of the lossy HT image: 10.0 to
  7.7 ms on 20 threads, 10.5 to 7.7 on 8, 10.4 to 7.0 on 4.

### Several-Thread 8-Bit 9/7 Tail Streamed In Row Bands (0.3.0 line)

- On several threads an 8-bit RGB 9/7 ICT decode no longer runs the
  coarser inverse 9/7 levels of the unfinished planes in place on the
  pool and then each band's finest level and the inverse ICT: each job
  streams every level and the ICT for its own band of rows
  (`wavelet.Inverse97Stream` with the new `seek`, which starts each level
  four rows, the lifting reach, above the rows it delivers), four bands
  per thread taken from a shared counter, so the planes are read once and
  no level is written back. The workers' stream scratch is one block,
  faulted in on the pool with the raster (per-band scratch allocations
  stalled the workers on page faults). One thread keeps its top-to-bottom
  stream. `wavelet.inverse97ParallelAllButFinest` and
  `wavelet.inverse97FinestRows` are gone; the band driver they fed is
  reversible only. Output unchanged (165 decodes on 1, 3, and 20 threads,
  16 Kakadu streams and the lossy HT and Part 1 images on 2 to 20 threads
  byte-identical). Inverse DWT and ICT of the lossy HT image: 6.6 to
  3.8 ms on 20 threads, 7.1 to 5.0 on 8, 6.8 to 4.6 on 4.

### 9/7 Plane 0 Finished In The Block Pool Only When It Fits (0.3.0 line)

- On several threads the block pool no longer always gives the first
  colour plane's whole-plane inverse 9/7 to the worker that completes the
  plane: like the later planes, it runs there only while its serial job
  (estimated at 4 ns per sample; measured 2.2 to 2.6 ns while the other
  workers decode) fits in the pool's estimated remaining time, and joins
  the parallel tail otherwise. HT blocks on many threads drained the pool
  long before that job ended (pool 16 ms against 8 ms of blocks on 20
  threads); Part 1 blocks keep the pool busy long enough and still
  finish plane 0 there. Output unchanged (165 decodes on 1, 3, and 20
  threads, 16 Kakadu streams on 3, 8, and 20 threads, the lossy HT image
  on 2 to 20 threads byte-identical). The lossy HT image decodes in
  27.5 ms on 20 threads (was 33.5 in the same noisy run), 28.4 ms on 12
  (was 31.6).

### One-Thread 8-Bit 9/7 TIFF Written Band By Band (0.3.0 line)

- On one thread an 8-bit RGB 9/7 ICT JP2-to-TIFF conversion writes the
  file as the decode produces its rows, about 1 MiB of pixels at a time
  through `tiff.RgbBandWriter`, instead of filling a 12 MB raster for a
  2048x2048 image and writing it once: no raster allocation or page
  faults, and the kernel copies each band from the cache. New
  `Rgb8Raster.rows` (`Rgb8RowSink`) and `RgbBandWriter.writeRows8`; the
  conversion reports `streamed`. As with the other streamed conversions,
  a decode error after the first band leaves a partial file. Output
  unchanged (unit test against the two-thread whole-raster file, with and
  without ICC, HT and Part 1; 165 decodes on 1, 3, and 20 threads and 16
  Kakadu streams byte-identical; 240 mutated files in ReleaseSafe without
  a panic). The lossy HT image: 118.4 ms process wall time at one thread
  (was 119.9; Kakadu 128.9).



- The one-thread 9/7 block-row stream no longer builds the per-plane
  coverage bitmap (512 KB per 2048x2048 plane): blocks it accepts already
  tile every band in whole rows, nonzero in size, and the bands' areas
  sum to the plane's, so every sample lies in exactly one block. Streams
  it declines still get the bitmap check on the plane path. Output
  unchanged (165 decodes on 1, 3, and 20 threads and 16 Kakadu streams
  byte-identical; 360 mutated files in ReleaseSafe without a panic);
  inverse DWT and ICT of the lossy HT image 13.2 -> 12.3 ms at one thread.

### Inverse ICT Stores 8-Bit Pixels With One Shuffle (0.3.0 line)

- The inverse ICT clamps each sample to [0, max] before rounding it (the
  same result for every f32, checked over all 2^32 inputs for maxima 1 to
  65535, and fewer vector operations) and stores eight 8-bit pixels as
  one 24-byte shuffle of u32 lanes instead of 24 byte stores. Output
  unchanged (165 decodes on 1, 3, and 20 threads and 16 Kakadu streams
  byte-identical). Inverse DWT and ICT of the lossy HT image 14.9 ->
  13.1 ms at one thread, the decode 78.0 -> 76.4 ms.

### 9/7 Code-Blocks Decoded As The One-Thread Stream Needs Them (0.3.0 line)

- On one thread an 8-bit RGB 9/7 decode no longer decodes every
  code-block into full coefficient planes first: each band keeps one
  block row (blocks of equal height that tile the band) and decodes it,
  dequantized, when the synthesis stream first reads one of its rows.
  The 48 MB of planes of a 2048x2048 image are never allocated, faulted
  in, or read back from memory. Decodes the path does not cover (several
  threads, resolution reduction, regions, ROI shifts, other bit depths or
  colour transforms, blocks that do not form whole rows) keep the plane
  path. Output unchanged (unit test against the band path for five
  shapes, HT and Part 1; 165 decodes on 1, 3, and 20 threads and 16
  Kakadu streams with precincts, 7 levels, layers, BYPASS/RESTART,
  CAUSAL, and odd block sizes byte-identical; layer limits and regions
  identical; 360 mutated files in ReleaseSafe without a panic). The lossy
  HT image decodes in 78.9 ms at one thread (was 85.2 in the same run),
  121 ms process wall time with the TIFF write against Kakadu's 129.

### 9/7 Dequantization In f32 (0.3.0 line)

- Dequantization computes `(2 |q| + 1) * (delta / 2)` in f32 lanes
  instead of `(|q| + 0.5) * delta` in f64 lanes rounded to f32: a QCD step
  `2^e (1 + mu / 2^11)` has at most 12 significant bits, so for |q| below
  2^22 the f64 product is exact and both forms round the same product
  once. Steps of any other form and larger magnitudes keep the f64 lanes.
  Output unchanged (a unit test compares both forms for every mantissa at
  81 exponents; 165 decodes on 1, 3, and 20 threads byte-identical). The
  lossy HT image decodes in 80.6 ms at one thread (was 83.8), its block
  stage 54.1 ms (was 56.9).

### Streamed 9/7 Finest Level On One Thread (0.3.0 line)

- On one thread the 8-bit RGB 9/7 decode synthesizes the finest level
  row by row, top to bottom, and feeds each output row of the three
  planes straight to the inverse ICT: a row is loaded (horizontal pass
  and column scaling) when the previous one is out, and each lifting
  step runs on the row it can finish, so only eight rows per plane are
  held and the planes are read once instead of being transformed in
  place and read again by the ICT. Output is unchanged (unit test
  against the in-place transform for nine sizes, four origins, four
  level counts; 90 HT and Part 1 9/7 decodes byte-identical). Inverse
  DWT and ICT of the lossy HT image take 17.5 ms at one thread (was 23.6).
- The coarser levels stream too: each level takes a low row's low-pass
  half from the next coarser level's output row as it loads it, so on one
  thread no 9/7 level writes the coefficient planes any more, and the
  plane rows are read once. Output unchanged (the unit test now streams
  every level from the untransformed plane); inverse DWT and ICT of the
  lossy HT image 13.5 ms at one thread, the decode 81.9 ms (`--timings`,
  was 91.8 before the finest level streamed).

## 0.3.0-rc.1 — 2026-12-07

The first candidate of the 0.3.0 line: HTJ2K decode and encode, JPH
files, and faster decoding; `docs/releases/v0.3.0-rc.1.md` summarises it.

### Zig 0.17.1 (0.3.0 line)

- z2000 builds with Zig 0.17.1, and the release workflows install it,
  checked against the checksums of ziglang.org's download index. No source
  change was needed; outputs are byte-identical to 0.17.0 builds
  (`toolchain_notes.md` has the evidence).

### Coefficient Planes Faulted In First (0.3.0 line)

- On two or more threads the decoder faults in the pages of its three
  coefficient planes in 1 MiB runs on the pool before Tier-1 writes them.
  A code-block's rows span many pages that other workers' blocks share,
  and first touches in that order cost Windows several times as much: at
  twenty threads the workers spent about 16 ms each in the block stage
  instead of 5. The 2048x2048 RGB HT images decode in 21.6 ms (lossless,
  was 28.1) and 25.3 ms (9/7, was 33.0) at twenty threads, 28.4 ms
  (lossless, was 34.7) at four; Part 1 streams, where Tier-1 dominates,
  change little. A unit test checks that the touches keep every byte.
- On one thread the planes are faulted in run by run too, serially: the
  same first touches in block order cost more. The lossless HT image's
  block stage at one thread takes 51.9 ms (was 56.6).

### Faster Decoder Synthesis (0.3.0 line)

- The reversible 5/3 synthesis computes each line and each column strip
  straight from its low and high halves in two sweeps: the even samples
  into scratch, then the odd ones, every pair written into place (a pair
  never overwrites a high-pass sample still to be read). It used to
  interleave the halves first and lift in place, five sweeps for a column
  strip and four with shuffles for a line. Output is unchanged (6,000
  random planes, every entry point, origins, reductions, and thread counts
  compared with the old code); one 2048x2048 plane takes 3.0 ms instead of
  7.0. The lossless HT image's synthesis at one thread takes 12 ms (was
  25); Part 1 lossless decodes gain the same.
- The 9/7 column synthesis of an even-origin band does the same: the
  scaled halves go into scratch, the four lifting steps run there with the
  neighbours and the operation order of the old in-place steps, and the
  last one writes the rows back interleaved, instead of eight sweeps over
  the plane's strided rows. Bit-identical (5,000 random planes, f32
  compared bit for bit); one 2048x2048 plane takes 4.8 ms instead of 9.3,
  and the lossy HT image's synthesis stage at one thread 30 ms (was 44).
- The inverse ICT into 8- or 16-bit samples rounds and clamps eight
  samples at a time: `@round` (half away from zero) as truncation plus a
  step where the dropped fraction is at least a half, NaN to 0, the same
  results as the scalar clamp (unit test over 20,000 vectors including
  halves, infinities, and NaN). At one thread it takes 5.9 ms instead of
  18.3 on the 2048x2048 RGB image.
- The 9/7 row synthesis scales the halves on their way into scratch and
  lets the last lifting step write the line back interleaved (two copies,
  two scalings, and the interleave pass fewer); bit-identical, one
  2048x2048 plane 4.0 ms instead of 4.7.
- The 8-bit RGB tail's finest 9/7 level, which runs in 32-row bands with
  four rows of context on either side, transforms each row straight from
  the plane into its window with the vertical scaling folded into the last
  lifting step, instead of copying, transforming, and scaling it in three
  passes. Bit-identical (20,000 random bands compared); that stage of the
  lossy HT image takes 20.5 ms at one thread (was 22.7).
- An in-place 9/7 plane without ROI is dequantized block by block right
  after Tier-1 writes each block, while its samples are in the cache,
  instead of in a pass over the whole plane afterwards: on one thread, and
  on several when every block of the component is HT (Part 1 blocks keep
  Tier-1 the bottleneck there, and the extra work in it cost about 3% at
  twenty threads). Output unchanged; the lossy HT image decodes in 93 ms
  at one thread (was 95) and 23.6 ms at twenty (was 24.7).
- On one thread the 8-bit RGB 9/7 tail synthesizes whole planes and then
  runs the ICT, instead of the finest level in row bands, whose four rows
  of context on either side add a quarter to that level's work; the bands
  stay for several threads. Output unchanged; inverse DWT and ICT of the
  lossy HT image together 21.8 ms at one thread (was 24.7).
- A 9/7 decode on one thread dequantizes in the coefficient planes as the
  threaded decode does, instead of allocating, faulting in, and clearing a
  second set of f32 planes; the finest level and the inverse ICT then run
  in row bands. The lossy HT image decodes in 95 ms at one thread (was
  105 with the two changes above); output unchanged.
- The threaded 5/3 decode hands a later plane's inverse transform to the
  worker that completes it only while that serial transform (timed on
  plane 0) fits in the pool's estimated remaining Tier-1 time, as the 9/7
  decode already did; otherwise the plane joins the parallel transform
  after the pool. At twenty threads one worker no longer transforms
  plane 1 after the others have drained the pool: the lossless HT image
  decodes in 20.8 ms (was 22.2).

### Faster HT Block Decoding (0.3.0 line)

- The HT block decoder removes the MagSgn and VLC stuffing of a cleanup
  segment in one pass (four bytes at a time where no byte can carry a
  stuffing bit), so the quad loop reads its bits without refills: one load
  per quad pair for the CxtVLC and U-VLC codes, one per quad for its MagSgn
  values when they fit 56 bits, and a read past either stream is caught
  once per pair, the padding behind the bits keeping the reads in bounds.
  Both U-VLC prefixes of a pair come from one table lookup, every quad
  writes all four of its samples and its share of the line below (the
  block and the lines are no longer cleared first), and the per-sample
  checks moved to the quad. The 2048x2048 RGB lossless HT image decodes in
  110 ms at one thread (was 124; Tier-1 64 ms, was 80) and 34 ms at twenty
  (was 37). Decoded samples are unchanged; a new unit test checks the
  unstuffed bits against a bit-by-bit reading of random byte strings.
- Second step: the unstuffing takes seven bytes at a time and checks the
  T.814 7.1.1 byte pairs as it goes, replacing a separate scan of the whole
  segment; lossless blocks (cleanup plane 0) skip the scaling of their
  magnitudes; magnitudes and exponents come from the MagSgn value without
  a multiplication; and one line of exponents (0 for an insignificant
  sample) replaces the two lines of significance and exponents, a quad's
  context and exponent bound reading its four neighbours in one load.
  One thread: Tier-1 58 ms (was 64), the whole decode 103 ms (was 110).

### Decoder Fixes (0.3.0 line)

- A stream in which every component overrides COD's decomposition levels
  with a COC and its quantization with a QCC decodes again. z2000's encoder
  (like Kakadu) sizes the default QCD for COD's levels; the decoder checked
  that QCD, which no component uses, against component 0's levels and
  rejected the stream as invalid. It now accepts a default QCD that is well
  formed for either (ISO A.6.5: QCC replaces QCD for its component).
  `--component 0:levels=2` on a one-component image, or the same override
  on every component of an RGB one, failed to decode before; Kakadu
  decoded both.

### Faster HT Rate Targets (0.3.0 line)

- A rate-targeted HT block is first coded at cleanup plane 0 only, with an
  estimate of the cleanup pass at every other plane from its bit-length
  histogram (bytes scaled to the lossless pass, the error of the samples
  left insignificant exactly and of the others as uniform). One slope
  threshold over a tile's estimates at the final rate picks a plane per
  block, and only the sets of that plane and the two beside it are coded
  exactly, on all threads, before the grid-wide allocation picks among
  them; the estimate's plane is within one of the full search's for nearly
  every block. The SigProp and MagRef coders take their bits from flags a
  vector pass sets, with the distortions, and MagRef packs a stripe
  column's bits from a table; a single tile over the whole image gets the
  threaded RCT and 5/3, and the lossless packets the allocation replaces
  are no longer built. `--ht --rates 8` on the 2048x2048 RGB image: 342 ms
  at one thread, 74 at twenty (was 689 and 133), at the same quality and
  size. The wide encoder still codes every set.

### HT Rate Targets (0.3.0 line)

- `--rates` now works with `--ht`. Each block offers an HT set at every
  cleanup plane from 0 to its top bit-plane, with its SigProp and MagRef
  passes and the distortion each pass leaves; one slope threshold picks a
  set and its passes per block for the final rate, and the earlier layers
  take passes of that set (SINGLEHT, the refinement segment kept whole in
  one layer). The ratios are of the lossless or fully quantized HT payload,
  as for Part 1, but the final rate is met too, so `--ht --rates 8` writes
  an eighth. At equal sizes the 2048x2048 RGB image decodes within 0.1 to
  0.4 dB of Kakadu's `Cmodes=HT -rate` with the 5/3 transform and at or
  above it with the 9/7; Kakadu and Grok decode the streams exactly as
  z2000 does. Coding every set makes the encode about 10x a lossless one.
- The HT encoder writes SigProp and MagRef passes (T.814 7.4, 7.5), a
  SigProp stream ending in 0xFF padded with a zero byte so that the
  refinement segment keeps the codeword segment rules.
- One tile of the multi-tile encoder codes its blocks on all threads, which
  only the single-tile planar path and HT rate targets use.

### 9/7 Quality Setting (0.3.0 line)

- `--qstep STEP` sets the 9/7 base step relative to the sample range, as
  Kakadu's `Qstep` does: each band's step is STEP over its 9/7 synthesis
  norm, written in the QCD (both styles). The default, 1/2^depth, keeps the
  step sizes of before byte for byte. It is the quality setting of lossy
  HT: on the 2048x2048 RGB image, `--ht --qstep` 0.004, 0.01, 0.02, and
  0.05 give 8.07, 5.53, 3.35, and 0.67 MB at 52.2, 44.5, 38.2, and 27.6 dB,
  within 0.3% of Kakadu's sizes at the same `Qstep` and as sharp. Steps the
  QCD cannot signal, a step without the 9/7 transform, and a non-positive
  one are refused.

### Lossy HT Encoding (0.3.0 line)

- `--ht` now also takes the 9/7 transform: each quantized band is coded
  whole in one HT cleanup pass, so the quantization alone sets the quality.
  The CAP marker declares HTIRV (Ccap15 bit 5) and the smallest MAGB bound
  covering every band's M_b at its decomposition level (T.814 8.7.3).
  Kakadu, OpenJPEG, and z2000 decode the output exactly as the Part 1
  stream of the same quantization; `--rates` stays Part 1 only. An HT
  block whose magnitudes would exceed its band's M_b is refused rather than
  signalled wrongly.
- The raster commands' `--transform 9-7` now defaults to scalar-expounded
  step sizes and, for colour input, the ICT, which before had to be given
  with `--qstyle` and `--mct` (the command failed without them).

### Faster JP2 Wrapping (0.3.0 line)

- Wrapping a codestream in JP2 or JPH checks each packet body for SOP and
  EPH markers a 32-byte vector at a time instead of stopping at every 0xFF
  byte: wrapping the 10 MB HT codestream of the 2048x2048 RGB image takes
  0.6 ms instead of 2.1 ms, the Part 1 one about 0.35 ms instead of 0.8. A
  test checks the scan against the byte-by-byte one on random packets.

### Faster HT Block Coding (0.3.0 line)

- The HT encoder's MagSgn and VLC writers store a whole 64-bit word per
  call and stuff byte by byte only where a completed byte needs it; a quad
  row's MagSgn bits are packed after its codewords, a quad pair per word in
  vector lanes; each quad's CxtVLC table index comes precomputed with the
  row's other quad data; and the next quad row's samples are prefetched.
  Single-threaded block coding of the 2048x2048 RGB image drops from 55 to
  29 ms (total 90 -> 65 ms), and at twenty threads the whole encode takes
  25 ms (was 27), level with Kakadu on this host. Output is byte-identical
  (332 encodes compared).

### Faster Forward 5/3 And HT Quad Rows (0.3.0 line)

- The forward 5/3 transform's vertical step lifts each column strip in one
  pass instead of four, and the horizontal step lifts the split even and
  odd halves of a row instead of interleaved samples, then packing and
  copying them; single-threaded DWT of the 2048x2048 RGB image drops from
  28 to 12 ms, which the Part 1 encoder shares (total 554 -> 535 ms).
- The HT encoder computes each quad row's significance, exponent bounds,
  residuals, implicit-bit patterns, and above-line context sixteen quads
  at a time, unrolls the quad pair, and stores MagSgn bits four bytes at a
  time when no 0xFF can occur: single-threaded HT encoding takes 90 ms in
  all (131 before, 206 at the first HT encoder) and 28 ms at twenty
  threads. Output is byte-identical (284 encodes compared).

### Faster HT Encoding (0.3.0 line)

- The HT block encoder writes its three byte-streams into buffers sized for
  the block, gathers a quad pair's VLC and MagSgn bits into one word each,
  and analyses each quad row's two sample lines up front in vectors; the
  tile pipeline keeps one block scratch per tile. Single-threaded block
  coding of the 2048x2048 RGB image went from 155 to 81 ms (total 206 ->
  132 ms), and at twenty threads from 17.9 to 11.3 ms (total 35.9 -> 29.4
  ms); Part 1 on a tile grid gains about 4% from the shared scratch. Output
  is byte-identical (130 encodes compared); `docs/benchmarks.md` has the
  record. The encoder's round-trip test now covers 32-bit coefficients too.

### Lossless HT Encoding (0.3.0 line)

- `--ht` (`LosslessOptions.high_throughput`) codes every code-block with the
  HT block coder of T.814 instead of the Part 1 MQ coder: one HT cleanup
  pass at bit-plane 0, so each block is lossless with no refinement passes,
  and the packet header signals `M_b - 1` missing bit-planes for it.
  `ht.Encoder` runs the cleanup decoding procedures backward: quad
  significance, exponents E_n, kappa_q and u_q, CxtVLC codewords chosen per
  context, significance, and implicit-top-bit pattern for the fewest bits
  (each eps_k bit saves a MagSgn bit), U-VLC pairs with the initial-row MEL
  symbol, and the MagSgn, MEL, and VLC streams with their stuffing rules,
  the MEL and VLC tails sharing a byte as OpenJPH writes them, and Scup in
  the last twelve bits. The main header gets Rsiz bit 14 and a CAP with
  Pcap bit 17 and Ccap15 HTONLY, SINGLEHT, HOMOGENEOUS, HTREV, and the
  smallest MAGB set covering the deepest band's M_b (B = 12 for 8-bit RGB
  with the RCT, as Kakadu writes); COD/COC style bytes carry bit 6. A JP2
  file around an HT codestream is branded `jph ` (T.814 D.5).
- Every writer takes it: the RGB, gray, and planar raster encoders on one
  tile or a grid, in every progression order, with POC, PPM/PPT, SOP/EPH,
  tile-part divisions, untargeted layers, and the vertically causal style;
  and the wide native encoder (`zraw-to-j2k --ht`) up to 38 bits, including
  its componentwise path with per-component COC. Rate targets (no truncation
  points in one cleanup pass), 9/7, ROI, and the other Part 1 mode flags are
  `UnsupportedPayload` for now; the sampled encoder refuses HT.
- Evidence: a randomized unit test codes blocks from 1x1 to 1024x4 with
  magnitudes up to 2^37 and decodes them back exactly through `ht.Decoder`;
  the encode tables are checked to cover every quad the encoder meets.
  Kakadu 8.4.1, Grok 20.4.19, OpenJPEG 2.5.4, and z2000 decode z2000's HT
  JPH files to the source image exactly: 2048x2048 RGB and 33 option and
  input combinations (12-bit gray, 12- and 16-bit RGB, RGBA, 1-bit, tiles
  down to 37x29, layers, LRCP/CPRL/PCRL, precincts, PPM, levels 0 and 7,
  blocks of 8 and 16; OpenJPEG's RGBA TIFF differs alike for Part 1). All 23
  T.803 profile-0/1 layouts (signed, subsampled, origins, many components)
  coded through `zraw-to-j2k --ht` decode exactly in z2000 and give the same
  Kakadu PGX planes as the Part 1 coding, also on 64x64 tiles with two
  layers in PCRL. The 2048x2048 RGB file is 10,078,575 bytes against
  Kakadu's 10,075,594 for `Cmodes=HT` and 6,220,934 for z2000's Part 1.
- Speed (ReleaseFast, that image): one thread encodes in about 210 ms with
  HT against 560 ms Part 1 (Kakadu: about 150 ms HT, 730 ms Part 1 for the
  whole process), and twenty threads in 38 ms against 68 ms.

### Mixed HT And Part 1 Code-Blocks Decode (0.3.0 line)

- A tile-component whose SPcod/SPcoc sets bits 6 and 7 (T.814 Table A.4)
  may hold HT and Part 1 code-blocks side by side; each block's coder is
  told from its first non-empty codeword segment: an HT block signals Lblock
  above 3 and a leading zero length bit (A.4), anything else is a Part 1
  block. Tier-2 makes that call inside the speculative read that already
  separates placeholder passes from the cleanup pass, completing a Part 1
  block's wider length field from the bits that follow; from then on the
  block follows the Part 1 rules and decodes through the MQ decoder with the
  tile-component's RESET, CAUSAL, ER-TERM, and SEGMARK flags (its BYPASS and
  TERMALL bits are reserved, `UnsupportedPayload`). The JP2/JPH wrapper
  audit accepts the same style bytes.
- Evidence: the three MIXED WG1 streams decode. `ds0_hm_06_b18` and
  `ds0_hm_15_b8` give exactly what their T.803 originals give (34 and 8
  Part 1 blocks) and pass those references; `ds0_hm_06_b11` is B-limited
  (its `stats.txt` compares only component 0) and matches Kakadu 8.4.1 and
  Grok 20.4.19 as the HT streams of that set do. A committed Kakadu fixture
  (`kdu_transcode Smodes_required=HT|HTMIX` of an ROI stream, 32 Part 1
  blocks) decodes losslessly to its source texture, and its one-layer
  decode matches Grok's; a unit test covers each classification rule. All
  40 WG1 HT codestreams now decode; the corpus has 188 passes and 23
  expected fail-closed cases with the optional root.

### Faster HT Block Decoding (0.3.0 line)

- The HT cleanup pass now decodes straight into the component plane
  (`ht.Decoder.decodeInto`), interleaves MagSgn decoding with the VLC
  decoding of each quad pair (the three bit-streams are independent),
  takes quad contexts and exponent predictors from the neighbouring quads'
  significance patterns and two guard-padded line buffers, and writes only
  significant samples into a block cleared up front; the padded scratch
  planes, the final validation scan, and the copy into the plane are gone.
  The MagSgn and VLC readers take four bytes at a time when no stuffing bit
  can fall among them, and the U-VLC prefix comes from one look-ahead.
  Refinement passes keep their byte-per-sample state, now built only for
  blocks that have them.
- Decoded samples unchanged (all HT and JPH corpus entries). On the
  2048x2048 RGB lossless Kakadu HT encode (`decode-temp-jp2` to TIFF,
  i5-14500, 11 interleaved rounds): one thread 207.6 -> 138.3 ms, block
  decoding 141 -> 75 ms (`--timings`), against Kakadu 8.4.1's 67.6 ms for
  the whole decode; twenty threads 62.1 -> 60.7 ms against Kakadu's 45.0,
  where the stages around Tier-1 dominate.

### JPH Files Decode (0.3.0 line)

- JPH files (ITU-T T.814 Annex D: brand `jph `, an HTJ2K codestream) are
  accepted wherever JP2 files are: `decode-temp-jp2`, the `z2000 x.jph
  y.tif` shorthand and `*.jph .tif` batches, and the JP2 parsing API
  (`Info.high_throughput`). A JPH file must carry a Part 15 codestream and
  a JP2 file a Part 1 one (D.5); the wrapper audit accepts CPF and the HT
  code-block style bits when the CAP declares Part 15. The JPH colour
  methods are read: METH 3 (any ICC) when its profile describes grey or
  RGB data, preserved like a restricted ICC profile, and METH 5 (H.273
  code points) when they name sRGB/sGrey (BT.709 primaries, sRGB transfer,
  identity matrix, full range) or sYCC (BT.601 matrix). Other code points,
  other ICC data spaces, and a file without a colour box whose UnkC leaves
  the colour space unspecified (D.2) fail closed as `UnsupportedColorSpace`.
- Evidence: 16 of the 20 WG1 JPH conformance files render, and the
  renderings of `file1`, `file4` to `file8` are identical to Kakadu
  8.4.1's and Grok 20.4.19's (`file9`'s palette to Kakadu's; Kakadu writes
  only Y and Grok raw YCbCr for the sYCC 4:2:0 `file3`, so z2000's
  existing sYCC conversion is not cross-checked there). `file2`'s channel
  definition maps components to other colours, which the JP2 path does not
  render for JP2 either (`UnsupportedProfile`); `file10` has five
  components, no colour box, and application-defined channels
  (`UnsupportedColorSpace`), though its codestream decodes exactly as its
  published references. The 20 files join the corpus as optional entries
  and a Kakadu JPH file as a committed one; a unit test builds JPH files
  around the committed HT codestream for each colour rule.

### HTJ2K Codestreams Decode (0.3.0 line)

- Raw HTJ2K (ITU-T T.814 | ISO/IEC 15444-15) codestreams now decode on
  every native path when each tile-component is all HT or all Part 1
  code-blocks (HTONLY, HTDECLARED) and each HT code-block has one HT set
  (SINGLEHT). `ht.zig` is the HT block decoder of T.814 clause 7: the
  MagSgn, MEL, VLC, SigProp, and MagRef bit-stream readers with their
  stuffing rules, the quad-pair cleanup pass with the two CxtVLC tables of
  Annex C (resolved into 7-bit look-ups at compile time), U-VLC residuals,
  exponent predictors, and the SigProp and MagRef passes, vertically causal
  context included. Its coefficients follow the Part 1 decoder's layout and
  midpoint reconstruction, so dequantization, ROI, the inverse DWT,
  resolution reduction, regions, layer limits, and threading are shared.
- Tier-2 splits each HT contribution into codeword segments around the HT
  sets (T.814 B.2, B.3) and folds them across quality layers into one
  cleanup and one refinement segment. Placeholder passes, which Kakadu's
  transcodes of multi-layer Part 1 streams put in the earlier layers, are
  read the way WG1's guideline and the FFmpeg decoder read them: the
  segment the cleanup pass would end is read first, a zero length means
  placeholders only, and the rest of their wider length field must be zero.
- Evidence: all 37 non-MIXED WG1 HT conformance codestreams decode. The 23
  lossless transcodes give exactly what z2000 gives for their T.803
  originals and pass those originals' references; the 14 B-limited ones
  are exact against Kakadu 8.4.1 and Grok 20.4.19 for the 5/3 streams and
  within one LSB for the 9/7 ones (`ds0_ht_06` component 0 repeats z2000's
  `p0_06` ROI reconstruction, which both references also differ from).
  The codestreams of all 20 WG1 JPH files decode exactly as Kakadu decodes
  them, and `file10_b12` exactly as its published `reference_jph` images.
  Two new Kakadu fixtures (a three-layer lossless transcode with placeholder
  passes, and a B = 8 transcode with HT SigProp and MagRef passes and
  vertically causal context) are exact against Kakadu and Grok, and their
  layer-limited decodes against Grok. The corpus has the 40 WG1 HT streams
  as optional entries and the three Kakadu HT fixtures as committed ones:
  167 passes, 22 expected fail-closed cases, no mismatch with the optional
  root, 107/19/63 skipped without it.
- Still closed: MIXED tile-components (`UnsupportedPayload`; the three
  `ds0_hm` streams), HT code-blocks with more than one HT set (MULTIHT),
  the JPH file format, and HT encoding.

### HTJ2K Signalling Is Parsed And Checked (0.3.0 line)

- The main header of an HTJ2K codestream is now read in full before it is
  refused as `UnsupportedPayload`: the Ccap15 word of the Part 15 CAP
  (`profile_signaling.HighThroughput`: block coder set, MULTIHT, RGN, HTIRV,
  magnitude bound B), the CPF marker (once, after CAP and PRF, before every
  other marker), and the HT bits 6 and 7 of the COD and COC code-block
  style. Malformed signalling is `InvalidCodestream`: an HT style bit
  without a Part 15 CAP, CPF without one, a Part 1 tile-component in an
  HTONLY stream, mixed coders in an HTDECLARED one, an HT tile-component
  after the 9/7 when Ccap15 bit 5 says HTREV, RGN when bit 12 forbids it or
  with SPrgn above 37 (T.814 A.3 to A.6). Reserved Ccap15 values and HT
  style bits, MIXED tile-components, and Part 15 next to other
  capabilities are `UnsupportedPayload`. 37 of the 40 WG1 HT codestreams
  now pass all of it and stop only at the missing HT block decoder; the
  three MIXED ones stop at their style byte. A table of 15 synthetic
  headers covers each rule.

## 0.2.0 — 2026-12-07

The code of `0.2.0-rc.7` with the change below, released from the
`release/0.2` branch; `docs/releases/v0.2.0.md` summarises the release
candidates. Every entry above this one belongs to the 0.3.0 line.

### HTJ2K Codestreams Fail Closed As Unsupported

- A raw codestream whose CAP declares ISO/IEC 15444-15 (HTJ2K) is now
  rejected with `UnsupportedPayload` at the CAP. It used to fail as
  `InvalidCodestream` at the first Part 15 syntax Part 1 does not define:
  the CPF marker of the WG1 HT conformance streams, or the HT bit of the
  code-block style in Kakadu's. All 40 WG1 HT codestreams now report
  `UnsupportedPayload` from `j2k-to-pgx` and `j2k-to-zraw`; JPH files were
  already refused as an unsupported profile. A 434-byte Kakadu 8.4.1
  `Cmodes=HT` RGB fixture joins the unit tests and the Part 1 corpus as an
  expected unsupported entry, and a synthetic CAP plus CPF header joins the
  profile signalling test. HTJ2K support is planned for the 0.3.0 line
  (`roadmap.md`, section 6).

## 0.2.0-rc.7 — 2026-10-27

### Threaded Reduced Decodes No Longer Fail The Coverage Check

- Fixed: every resolution-reduced decode on more than one thread failed with
  `InvalidCodestream` once a component plane was tall enough to be checked
  in more than one row band (in `v0.2.0-rc.5` and `rc.6`; reported with a
  2761x3870 Grok 9/7 RGB JP2 at `--reduce 1` to `5`). The block coverage
  check (`validateStrictCoverageInBands`) checks each band's share of the
  rows a reduced decode needs; a band that started below them produced a
  reversed row range, an integer overflow in safe builds and a spurious
  failure in ReleaseFast. Such a band now only marks its blocks, which
  still catches overlaps. Decoded samples are unchanged for every input
  that decoded before; the reported file now decodes identically on 1, 2,
  4, and 20 threads at every reduction. A unit test compares 2-, 4- and
  8-thread reduced decodes of a 96x256 plane and RGB image with 1-thread.

### Coarser Forward 5/3 Levels Inside The Tier-1 Phase

- On more than three threads a lossless encode transforms only the first
  5/3 level before Tier-1. The first level's detail blocks, three quarters
  of the image and final already, are coded first, while the first workers
  of the Tier-1 phase each take one component's remaining levels on their
  own thread (`wavelet_int.forward53LevelsFrom`); a block of a coarser band
  waits for all three. Those levels touch only the first level's low-pass
  quarter, which no first-level detail block reads. A unit test compares
  the levels done this way with `forward53Parallel`.
- Codestreams byte-identical. Against `7dede1f`, lossless `--bypass`,
  `--timings` medians: t20 59.1 -> 58.4 ms (31 runs; DWT 5.3 -> 3.8 ms,
  block coding 41.9 -> 42.7 ms), t16 74.8 -> 74.4, t12 73.7 -> 72.9, t8
  90.5 -> 89.8, t4 137.4 -> 137.0 ms (21 runs).
- Measured before it: the Tier-1 phase per-symbol cost is already below
  Kakadu 8.4.1's (z2000 encodes faster on one thread), so the t20 gap is
  the stages around Tier-1, about 18 ms not overlapped against Kakadu's
  about 9 ms by the same t1/t20 split; process start and teardown take
  16.5 ms outside `main` against 12.5 ms for an empty run. Tried and dropped
  the same day: a sign-magnitude block copy for the encoder's bitplane tests
  (lossless t1 +0.5%, lossy +3.0%).

## 0.2.0-rc.6 — 2026-10-26

### BYPASS Bits Written Without A Branch

- The encoder's raw (BYPASS) bit writer sets each bit with a shift of the
  bit's value instead of branching on it; BYPASS significance and
  refinement bits are close to random.
- Codestreams byte-identical. Against `7c0ac10`, lossless `--bypass`:
  t1 508.1 -> 483.0 ms (-4.9%, 11 interleaved rounds); t20 60.5 -> 60.3 ms
  (21 `--timings` runs).
- Tried and dropped the same day: computing the RCT inside the first
  forward 5/3 level, in row bands that write the planes once. RCT and DWT
  went from 7.1 to 6.8 ms at t20, but the Tier-1 stage grew by 0.7 ms (t20)
  to 4 ms (t3), so the encode was no faster.

### ISO MQ Encoder Codes A Contiguous Copy Of The Block

- The ISO MQ block encoder copies the block's coefficients into scratch
  with its rows back to back before the passes, which read every
  coefficient once per pass and bitplane: in the plane each of a 64x64
  block's rows lies on a page of its own. An earlier contiguous copy was
  slower (before the MQ and significance-pass changes made the passes
  cheaper); now it pays for lossless blocks and is neutral for lossy ones.
- Codestreams byte-identical. Against `973374c`, t1 wall time, quiet host:
  lossless `--bypass` 519.0 -> 498.3 ms (-4.0%, 9 rounds), lossless
  without BYPASS 562.2 -> 543.2 ms (-3.4%, 11 rounds), lossy two-layer
  495.0 -> 498.0 ms (+0.6%, within noise); t20 lossless 62.2 -> 61.2 ms
  (21 `--timings` runs).

### MQ Decoder Without Branches On The Decision

- The ISO MQ decoder's `readUnchecked`, which every Tier-1 decode pass
  uses, decodes without branching on the decision: the MPS or LPS side
  comes from one compare, C and A from selects, the decision from the
  side and the conditional exchange, the context's next state is stored
  into a discarded slot when the context stays (as the encoder does since
  `f882c74`), and A doubles in one shift; only a refill of the buffered
  code bits branches. `readProfiled` keeps the branchy form for its
  per-transition counters and decodes the same decisions.
- Decoded samples identical (lossless and lossy at t1, t2, t3, t20;
  region and layer-limited decodes; 34-bit wide stream); codestreams
  unchanged. Against `f882c74` on a quiet host, 9 interleaved rounds:
  lossless decode t1 544.1 -> 455.3 ms (-16.3%), t8 108.4 -> 98.7 ms
  (-8.9%); lossy t1 542.5 -> 472.1 ms (-13.0%), t8 107.6 -> 94.4 ms
  (-12.3%). At t20 (21 `--timings` runs) the decode is unchanged within
  noise (lossless 58.4 -> 58.8 ms, lossy 63.7 -> 62.5 ms): with
  hyper-threads sharing cores, the branch-free decode's extra work offsets
  the saved mispredictions there.

### MQ Encoder Without The Renormalization Branch

- The MQ encoder's `write` no longer branches on whether a decision
  renormalizes. The context's next state is stored on every decision,
  into a discarded slot when the context stays, and A shifts by its
  leading-zero count (zero when it stays); only a byte boundary inside the
  shift branches. The renormalization branch was close to random for the
  refinement contexts, and unlike the earlier always-store variant the
  context itself is still rewritten only when it moves, so consecutive
  decisions of a context do not wait on each other's stores.
- Codestreams byte-identical. Against `471d743` on a quiet host: lossless
  t1 encode 679.6 -> 577.8 ms (-15.0%), with `--bypass` 619.3 -> 520.2 ms
  (-16.0%), 9 interleaved rounds; lossy two-layer t1 615.3 -> 503.0 ms
  (5 `--timings` runs); t20 (21 runs) lossless `--bypass` 68.3 -> 63.0 ms,
  lossy 72.1 -> 65.5 ms.
- Tried and dropped the same day: the refinement pass keeping its
  `refinement_later` context in a local (+6.5% at t1) and the cleanup pass
  skipping all-significant columns by bitmap (within 1%, its four-flag
  column screen already covers them).

### Decoder Significance Pass Skips Significant Samples By Bitmap

- The decoder's significance propagation passes (MQ, non-causal; and
  BYPASS raw, any style) visit only the columns and rows of a stripe
  range that hold samples not yet significant, as the encoder's do since
  `ed95eb6`; the encoder and decoder share the mask helpers
  (`openStripeRows`, `openStripeColumns`, `openColumnRows`). Earlier
  per-column candidate masks in the decoder, which computed neighbourhood
  candidates, were slower; skipping by the significance words alone is
  not.
- Decoded samples identical (lossless and lossy at t1, t2, t3, t20;
  region and layer-limited decodes; 34-bit wide stream); codestreams
  unchanged. Against `ed95eb6` on a quiet host: lossless t1 decode
  578.9 -> 535.1 ms (-7.6%), lossy t1 563.1 -> 546.9 ms (-2.9%), 9
  interleaved rounds; t20 (21 `--timings` runs) lossless 61.3 -> 57.9 ms,
  lossy 64.8 -> 60.4 ms.
- Tried and dropped for the encoder's refinement pass: visiting only the
  samples significant before the bitplane, from a snapshot of the
  significance words. With most samples refined, the bit iteration cost
  more than the skipped tests (lossless t1 +2.4%).

### Significance Pass Skips Significant Samples By Bitmap

- The encoder's significance propagation pass (the common, non-causal
  form, with MQ or BYPASS coding) no longer tests every sample of a
  stripe range with significance nearby: it takes the stripe rows'
  significance words once per 64-column range, visits only the columns
  that still hold an insignificant sample and, in each, only those rows.
  On the lossless benchmark 40.4 of the 55.5 million samples the pass
  examined were already significant. A column's significance bits change
  only when its own samples are coded, so the masks stay exact and the
  coded symbols, their order and contexts are unchanged.
- Codestreams byte-identical. Against `5c20253` on a quiet host:
  lossless t1 660.9 -> 611.0 ms with `--bypass` (-7.5%), 735.8 -> 669.4 ms
  without (-9.0%), 11 interleaved rounds; at t20 (21 `--timings` runs)
  lossless 71.8 -> 66.9 ms, lossy two-layer 74.1 -> 71.8 ms; lossy t1
  635.9 -> 603.5 ms (5 runs).

### Encoder Tier-1 On The Shared Pool

- The encoder's block-parallel Tier-1 (one job per worker pulling blocks,
  heaviest first) runs on the shared worker pool when it is free, whose
  threads are already running, instead of starting and joining its own
  threads for every encode.
- Codestreams byte-identical. Against `4efc8df`, lossless (`--bypass`),
  `--timings` medians on a quiet host: t20 77.8 -> 75.8 ms (block coding
  59.5 -> 56.7 ms, 31 runs), t8 124.0 -> 122.8 ms (21 runs).

### Forward 9/7 On Up To Sixteen Workers

- The forward 9/7 driver (`wavelet.forward97Parallel`) takes up to sixteen
  workers as the forward 5/3 one does; the inverse 9/7 keeps eight.
- Codestreams byte-identical. Against `b50f854`, lossy two-layer t20, 21
  `--timings` runs: DWT and quantization 9.5 -> 8.0 ms, total 80.7 ->
  78.5 ms.

### Forward 5/3 On Up To Sixteen Workers

- The forward 5/3 driver (`wavelet_int.forward53Parallel`) may split its
  phases over up to sixteen workers; the inverse driver keeps its cap of
  eight, which the decode measurements still support. The encode's
  forward transform runs over the whole image on the shared pool's
  threads, with no per-phase thread start.
- Codestreams byte-identical, decodes unchanged. Against `200305b`,
  lossless (`--bypass`) t20, 21 `--timings` runs: DWT 7.0 -> 5.4 ms, total
  78.2 -> 76.3 ms; t8 unchanged (eight workers either way).

### Input Files Read In Ranges On The Pool

- `tiff-to-jp2` and `decode-temp-jp2` read their input with
  `file_read.readWholeFile`: one buffer of the file's size, and a file of
  4 MB or more read in eight positional ranges on the shared pool (whose
  threads already start while the file is opened), which spreads the copy
  out of the page cache and the buffer's page faults over several threads.
  A unit test reads a file above the threshold, one below it, and checks
  the size limit.
- Output byte-identical. Against `909a58e`, t20, 21 and 15 `--timings`
  runs: JP2 read of the lossless decode 2.32 -> 1.92 ms, TIFF read of the
  lossless encode 4.8 -> 4.0 ms. An exact-size single read alone changed
  nothing.

### Rate Probe Builds Packet Headers Only

- The probe packet stream of a rate-targeted multi-layer encode, which
  only measures each layer's packet header bytes, now builds the headers
  alone: it no longer copies (and reserves room for) every block's
  codewords.
- Codestreams byte-identical (the final layer split depends on the probe's
  header lengths, so any difference would show). Against `2dec45e`, lossy
  two-layer t20, 21 `--timings` runs: block coding stage 59.4 -> 56.5 ms,
  total 83.1 -> 78.1 ms.

### PCRD Hulls Built Once Per Encode

- A rate-targeted multi-layer encode allocates passes twice over the same
  blocks (a probe allocation measures the packet headers, then the final
  one charges them against the targets). Both now run over one set of
  convex hulls and sorted slope thresholds (`rate_alloc.PcrdHulls`,
  `allocatePcrdPassesWithHulls`) instead of building and sorting them each
  time. A unit test compares allocations over shared hulls with separate
  ones.
- Codestreams byte-identical. Against `af93a13`, lossy two-layer t20, 21
  `--timings` runs: block coding stage 59.0 -> 57.7 ms, total 80.3 ->
  78.4 ms.

### Encoder Coefficient Planes Released In The Background

- On several threads the single-tile encoder takes its coefficient planes
  from the thread-safe page-level allocator and releases them on a
  background thread (`worker_pool.deinitInBackground`), as the decoder
  does: unmapping the 48 MB of a 2048x2048 RGB encode that many workers
  touched took about 1.8 ms at the end of the encode.
- Codestreams byte-identical. Against `aea5067`, lossless (`--bypass`)
  t20, 15 `--timings` runs: total 75.0 -> 74.1 ms.

### Encoder Packet Stream Built Into A Reserved Buffer

- After Tier-1 the encoder builds every packet (header and the blocks'
  codewords) into one buffer on one thread. It now reserves room for all
  the blocks' codewords and a header allowance up front instead of
  growing the buffer packet by packet, which copied the 6 MB of packets
  again on every regrowth. The rate-allocation probe stream of a
  multi-layer lossy encode benefits the same way.
- Codestreams byte-identical. Against `40039a0`, t20, 15 `--timings` runs:
  lossless 84.7 -> 78.7 ms, lossy 89.1 -> 82.5 ms (block coding stage
  64.3 -> 58.8 and 67.0 -> 60.0 ms; the packet stream alone about 5.6 ->
  2.5 ms).

### Single-Tile Codestream Assembled Into A Reserved Buffer

- The single-tile codestream assembler reserves the exact size of its
  tile-parts (the sum of their Psot values and EOC) once the main header,
  TLM, and PPM are written, so appending the packets no longer regrows the
  buffer, and its final `toOwnedSlice` no longer shrinks it, each copying
  the packets again.
- Codestreams byte-identical. Against `a790391`, lossless t20, 15
  `--timings` runs: markers/write SOD 3.7 -> 1.0 ms, total 88.6 -> 84.7 ms.

### JP2 Written Without A Copy Of The Codestream

- An RGB `tiff-to-jp2` (and the other raster inputs that reach the same
  encoder) without EXIF, XMP, or IPTC metadata writes the JP2 boxes before
  the codestream (`jp2.wrapRgbCodestreamHeader`) and then the codestream
  itself, instead of copying the codestream into a wrapped file buffer
  first. With metadata, and for grayscale and alpha inputs, the file is
  still assembled in memory. A unit test pins the header bytes followed by
  the codestream to `wrapRgbCodestream`'s file.
- Output files byte-identical. Against `9ceeb56`, lossless t20, 15
  `--timings` runs: JP2 wrap 1.7 -> 0.6 ms (the remaining time is the
  codestream check), total 88.9 -> 87.5 ms.

### TIFF Input Converted On All Threads

- `tiff-to-jp2` starts the shared workers while the input file is read,
  as `decode-temp-jp2` does, and an uncompressed 8- or 16-bit raster of at
  least 2^20 samples is converted to 16-bit samples in equal sample ranges
  on up to eight of them once every strip has been checked
  (`tiff.parsePageThreaded`); the ranges may cross strip boundaries. A
  unit test compares the threaded conversion with the serial one for 8-
  and 16-bit, little- and big-endian, 37-row strips.
- Codestreams byte-identical. Against `9cc8dbf`, lossless t20, 15
  `--timings` runs: TIFF read 7.3 -> 5.0 ms (file read about 3.8 ms, the
  conversion 3.7 -> about 1.5 ms); wall time on the loaded host within
  noise (61 rounds, median -0.9%).

### MQ Encoder Context Store Only On Renormalization

- With the encoder's registers held in machine registers (`noalias`
  passes), storing a context on every decision became the bottleneck: each
  decision of a context waited for the previous one's store. `write` now
  stores the context, as before `6af8264`, only when the decision
  renormalizes; the interval selection stays branch-free.
- Codestreams byte-identical. Against `cdb611e`: lossless t1 encode
  804.7 -> 773.0 ms (-3.9%), lossy t1 697.3 -> 678.5 ms (-2.7%), 9 rounds;
  at t20 (15 `--timings` runs) lossless 94.0 -> 90.4 ms, lossy 95.4 ->
  92.5 ms.

### Lossy Encode Front End On All Threads

- On several threads the irreversible encoder's forward ICT runs in pixel
  bands on the shared pool (`color.forwardIctThreaded`; it was one
  thread), and after the joint forward 9/7 the deadzone quantization runs
  in row ranges of every plane on up to `--threads` threads (it ran one
  job per plane, three threads) and writes each integer over the float it
  comes from, so the 48 MB of integer planes of a 2048x2048 RGB encode are
  no longer allocated and faulted in. The forward RCT's bands run on the
  shared pool as well when it is free. A unit test compares the threaded
  ICT with the single-thread one over odd sizes and thread counts.
- Encoded codestreams are byte-identical (the encode profile matrix at t1
  and t20) and decodes unchanged. Against `6af8264`, 15 `--timings` runs:
  lossy t20 114.0 -> 97.9 ms (ICT 7.7 -> 2.6 ms, transform and
  quantization 19.4 -> 10.5 ms), lossy t8 153.8 -> 138.1 ms (9 runs),
  lossless t20 96.5 -> 95.6 ms (RCT 2.8 -> 2.6 ms). One thread takes the
  per-plane path and is unchanged.

### MQ Encoder Without Symbol Branches

- The ISO MQ encoder's `write` codes a decision without branching on it:
  the conditional exchange picks the upper or lower sub-interval with
  selects, the context moves on (copied as one word) and A doubles up to
  0x8000 by a leading-zero count, and only a byte boundary inside that
  shift branches. Refinement decisions are close to random, so the old
  MPS/LPS branch mispredicted on a large share of the 40 million
  refinement symbols of the lossless benchmark.
- The Tier-1 encoder's significance, refinement and cleanup passes take
  the MQ encoder as a `noalias` pointer (nothing else in them reaches it),
  so its registers stay in machine registers across the flag and
  coefficient stores instead of being reloaded for every symbol.
- Encoded codestreams are byte-identical (lossless, lossy with two rate
  layers, four layers, BYPASS, TERMALL, ERTERM with RESET, vertically
  causal with segmentation symbols, 512x512 tiles with 32x32 blocks; t1
  and t20). Against `c558dc5`: lossless encode t1 923.7 -> 822.6 ms
  (-10.9%), lossy t1 825.4 -> 712.6 ms (-13.7%), 9 rounds each; at t20
  (15 `--timings` runs) lossless 106.6 -> 97.1 ms (block coding
  77.9 -> 69.6 ms), lossy 142.9 -> 133.5 ms.

### 9/7 Driver On The Shared Pool

- `forward97Parallel` and `inverse97Parallel` run each lifting phase on the
  shared worker pool when it is free, as the 5/3 driver does since rc.5,
  and spawn threads of their own (once per transform) only when it is busy;
  that takes the per-transform thread start and join off the encoder's
  forward transform and the lossy decode's coarser levels. A unit test runs
  both drivers from inside a pool task (so on their own threads) against
  the serial transform.
- Output is byte-identical (lossless and lossy decode at t1, t2, t3, t20;
  region and layer-limited decodes; 34-bit wide stream; the lossy encode at
  t20). Against `14cb5dd`, lossy stream, 15 interleaved `--timings` runs:
  inverse DWT 3.45 -> 3.02 ms at t20, 2.21 -> 1.52 ms at t8, 1.74 ->
  1.61 ms at t4; decode total 105.7 -> 103.5 ms at t8. Wall time on a
  loaded host (41 rounds): lossy decode t20 83.4 -> 80.3 ms; lossy encode
  t20 within noise.

### Irreversible RGB Tail In Row Bands

- An irreversible 8-bit RGB decode on several threads now finishes like
  the reversible one: after the Tier-1 pool, the planes it left are
  dequantized in place and run through all but the finest inverse 9/7
  level, then, in row bands on the pool, each band's finest level
  (`wavelet.inverse97FinestRows`) and inverse ICT
  (`color.inverseIctBandInto8`) go straight into the TIFF raster instead of
  a full-plane finest level followed by a full-plane colour pass. A band
  repeats the horizontal pass of the four rows of context its lifting
  steps read on either side and keeps the in-place transform's arithmetic,
  order, origin parity, and edge extension, so the samples are identical;
  a unit test compares the banded finest level and ICT with the full-plane
  passes over odd sizes, odd and even origins, level counts, and band
  heights. The reversible and irreversible band passes share one driver
  (`writeStrictRgb8Bands`).
- Output is byte-identical (lossless and lossy at t1, t2, t3, t20; region
  and layer-limited decodes; 34-bit wide stream). Against `fe6fa96` at
  t20, lossy stream (15 `--timings` runs): inverse DWT 8.50 -> 3.42 ms,
  inverse MCT (now the banded finest level and ICT) 2.31 -> 4.20 ms, so
  the tail 10.77 -> 7.61 ms; wall 81.6 -> 79.3 ms at t20 and
  119.2 -> 117.6 ms at t8 (31 interleaved rounds). One thread is unchanged
  (it does not take the overlapped path).

### Single-Row 9/7 Levels On Several Threads

- The threaded 9/7 driver (`forward97Parallel`, `inverse97Parallel`) now
  runs every column band of a level that is one row high. Such a level has
  no vector pass, and only the last band ran its columns, so with an odd
  vertical origin (where the one-sample rule doubles or halves the sample)
  the columns of the other bands were left unscaled and the threaded
  transform differed from the serial one. It takes a level at least 64
  samples wide and one row high at an odd origin, which none of the test
  streams has; the parallel-versus-serial 9/7 test now covers it
  (130x1 and 130x2 at the odd origins).

## 0.2.0-rc.5 — 2026-10-26

### Reversible RGB Tail In Row Bands

- After the Tier-1 pool, a reversible 8-bit RGB decode now runs the
  coarser inverse 5/3 levels of the planes the pool left, then, in row
  bands on the pool, their finest level and the inverse RCT straight into
  the TIFF raster: a band reads its coefficient rows once instead of a
  full-plane finest level followed by a full-plane colour pass. The bands
  repeat the horizontal pass of their edge rows and keep the in-place
  transform's arithmetic and order, so the samples are identical; a unit
  test compares the banded finest level with the in-place transform over
  odd sizes, level counts, and band heights.
- The 5/3 driver's phases run on the shared worker pool when it is free
  (its own threads only otherwise), which takes the per-transform thread
  start and join off the coarse levels, and `worker_pool.run` now wakes at
  most `threads - 1` pool threads.
- Output is byte-identical (lossless and lossy at t1, t2, t3, t20; region
  and layer-limited decodes; 34-bit wide stream). Against `1528bab` at
  t20, common lossless stream: inverse DWT 2.97 -> 1.04 ms, inverse RCT
  (now the banded finest level and RCT) 1.04 -> 1.81 ms, so the tail
  4.0 -> 2.85 ms (13 `--timings` runs); wall 81.8 -> 80.9 ms (31 rounds).

### Irreversible Planes Dequantized In Place

- A full irreversible decode on several threads no longer allocates f32
  planes beside the integer coefficient planes: the reconstruction borrows
  the coefficient planes and dequantizes each one in place (the in-pool
  finisher for the planes it takes, the parallel tail for the rest), block
  by block so that each block's midpoint rule still reads its integers
  before they are overwritten. That saves 48 MB at 2048x2048 RGB and the
  page faults of filling it.
- Output is byte-identical (lossless and lossy at t1, t2, t3, t20; region
  and layer-limited decodes; 34-bit wide stream). Against `1322e63`, lossy
  profile at t20: decode total 68.9 -> 67.4 ms and wall 86.2 -> 85.2 ms
  (31 interleaved rounds); the tail's dequantization of two planes drops
  from about 2.5 ms.

### Smaller Walk Block Records

- The header walk's per-block records carried the same 112-entry segment
  table as the catalog blocks used to; the lengths are now a list in the
  walk's arena (the assembly's, or a chunked walk's run arena), so a record
  shrinks from about 1 KB to under 200 bytes and the block tables are
  quicker to initialize, fill, and read.
- Output is byte-identical (lossless and lossy at t1, t2, t3, t20; region
  and layer-limited decodes; 34-bit wide stream). Against `e9188e8` at
  t20: header walk 0.87 -> 0.75 ms lossless and 0.93 -> 0.72 ms lossy,
  packet catalog 1.68 -> 1.39 ms and 2.05 -> 1.79 ms (11 `--timings`
  runs).

### Smaller Block Catalog, Coverage Checked In Row Bands

- A catalog block carried a table of the largest possible number of
  codeword segment lengths (112 entries, about 1 KB a block); the lengths
  now live in one pool per component and each block holds a slice of it.
  The catalog fill copies about a tenth of the bytes, in block ranges on
  the pool instead of one job per component.
- The coverage check before Tier-1 runs in row bands across all planes,
  each band with a small bitmap on the stack; a fresh 512 KB bitmap per
  plane cost more in page faults and unmapping than the marking itself.
  The blocks' own fields are still checked first, in block order.
- Output is byte-identical (lossless and lossy at t1, t2, t3, t20; region
  and layer-limited decodes; 34-bit wide stream). Against `dce43ba` at
  t20: catalog fill 0.28 -> 0.15 ms lossless and 0.65 -> 0.41 ms lossy (11
  `--timings` runs); coverage checks 0.4-0.6 -> 0.2-0.3 ms (timeline). The
  stages before the Tier-1 pool now take about 2.0 ms lossless (3.6-4.0 ms
  before this series) and 2.4 ms lossy (over 5 ms).

### Multi-Layer Packet Headers Walked In Runs

- The chunked packet-header walk now covers multi-layer streams whose
  precincts are never revisited (RPCL and the like): runs start only at a
  layer-0 packet, so a precinct's layers stay in one run, and EPH is no
  longer required (a single-layer payload is contiguous in the input either
  way). A multi-layer block records its contributions as segments of the
  packet bytes, and the catalog fill gathers them into place once; the walk
  used to copy them into per-block lists first and the fill copied them
  again.
- Output is byte-identical (lossless and lossy at t1, t2, t3, t20; region
  and layer-limited decodes; 34-bit wide stream); the one- against
  eight-thread mutation test now also runs a two-layer stream without EPH.
  Against `f548d81` on the lossy profile at t20: header walk 1.90 -> 0.93
  ms, packet catalog 3.76 -> 2.42 ms (11 `--timings` runs); wall 82.7 ->
  81.9 ms (21 rounds).

### Packet Catalog Before Tier-1 On All Workers

- The shared pool no longer refuses tasks while it is still starting its
  threads: a task runs on the threads already started, and each thread
  joins only tasks that counted it. Before, the packet scan and header
  walk of a large decode found the pool busy with its own start-up and ran
  on one thread or on freshly spawned ones. JP2-to-TIFF now starts the pool
  before reading the input file.
- The packet scan checks the PLT-delimited packets of each tile-part
  (frames, SOP numbers, EPH position) in byte-balanced chunks on the pool;
  the first failing packet in order still decides the error.
- A single-layer full decode with EPH walks its packet headers in runs of
  consecutive packets per component instead of one component per worker,
  and its block payloads stay in the input (offsets into the borrowed
  packet bytes) rather than being copied into per-component buffers. The
  per-component block tables are initialized in parallel ranges.
- Output is byte-identical (lossless and lossy at t1, t2, t3, t20; region
  and layer-limited decodes; 34-bit wide stream); a mutation test compares
  one-thread and eight-thread decodes byte by byte and error by error.
  Against `58e16ac` at t20 on the common lossless stream: scan 0.98 -> 0.44
  ms, header walk 1.67 -> 0.87 ms, packet catalog 3.05 -> 1.70 ms (11
  `--timings` runs); wall 80.7 -> 77.9 ms (21 rounds). t6, t1, and the
  multi-layer lossy profile are unchanged.

### JP2 Tile-Part Audit Beside The Decode

- The JP2 wrapper's validation ends with a walk of every tile-part's
  markers and packet frames, 0.9 ms on the 6.6 MB common stream, done on
  one thread before the decode started although the strict decoder checks
  the same tile-parts itself. JP2-to-TIFF now runs that walk on a helper
  thread beside the decode (`jp2.parseInfoDeferringTilePartAudit`) and
  takes its verdict before any output is written and before a decode error
  is reported, so every malformed file fails exactly as before (a mutation
  test compares both orders byte by byte); one thread keeps it inline.
- Output is byte-identical (lossless and lossy at t1, t2, t3, t20; region
  and layer-limited decodes; 34-bit wide stream). Against `a425ecd` at t20:
  JP2 parse 0.93 -> 0.04 ms, decode total 68.1 -> 66.2 ms (11 `--timings`
  runs); wall 82.5 -> 80.9 ms (21 rounds).

### Decode Intermediates Released In The Background

- A t20 decode spent 3-4 ms on one thread freeing its 48 MB of coefficient
  planes after the colour transform (unmapping pages that twenty workers
  had touched), and the 9/7 path about 1.5 ms more for its reconstruction
  planes. On several threads both now come from the thread-safe page-level
  allocator and are released on a short-lived detached thread
  (`worker_pool.deinitInBackground`) while the output is written; one
  thread keeps the caller's allocator and frees in place.
- Output is byte-identical (lossless and lossy at t1, t2, t3, t20; region
  and layer-limited decodes; 34-bit wide stream). Against `b9a0c2a`, 15
  rounds: lossless 84.5 -> 81.1 ms at t20 and 147.1 -> 145.3 ms at t6
  (six P-cores); lossy 88.3 -> 85.3 ms at t20, unchanged at t6.

### Per-Core-Type Measurement Tools

- `tools/win_affinity_run.zig` runs a command confined to a processor mask
  through a job object; a plain process affinity mask lets a program that
  sets its own thread affinities, such as Kakadu's multi-threaded decode,
  run outside it (86% of its cycles on P-cores in an "E-core only" run).
- `tools/win_pmc_record.ps1` (elevated) records per-thread hardware
  counters for z2000 and Kakadu under several masks, and
  `tools/win_pmc_summary.py` summarizes them without elevation.
- The corrected comparison (`benchmarks.md`) withdraws the earlier
  hyper-threading and E-core deficit: z2000 is 1.01x Kakadu on one P-core,
  1.06x on one E-core, and 1.13-1.18x on six or more threads, where the
  difference is the work around Tier-1 rather than Tier-1 throughput.

### Pre-Tier-1 Stages Split By Component

- What runs between reading the packets and starting Tier-1 now uses the
  idle workers, one component per job: the packet-header walk of a
  single-layer stream (each component keeps its own precinct state, blocks,
  and payload buffer, and its packets in catalog order; the first failing
  packet in catalog order still decides the error), the catalog build's
  block fill and multi-layer payload copy, and each plane's coverage check
  and clearing (temporary bitmaps from the thread-safe page allocator, the
  caller's allocator used only on its own thread; errors in plane order).
  Interleaving packet parsing with Tier-1 itself was set aside: the stream's
  RPCL order delivers the finest resolution's blocks, three quarters of the
  work, last.
- Output is byte-identical (lossless and lossy at t1, t2, t3, t20; region
  decodes; 34-bit wide stream). Against `db938ca` at t20: header walk 2.58
  -> 1.62 ms lossless, catalog finalize 1.34 -> 0.74 ms lossy; decode 87.5
  -> 85.0 ms lossless and 89.9 -> 89.4 ms lossy (15 rounds).
- Multi-layer streams walk their headers by component too: the precinct
  state that persists across layers is shared by the workers, each
  touching only its component's slots, with its groups allocated from the
  thread-safe page allocator. Lossy profile against `67e833a`: header walk
  3.62 -> 2.21 ms, decode 87.6 -> 86.3 ms at t20; output byte-identical
  (lossy t1, t2, t3, t20, layer-limited; lossless; 34-bit wide).

### Shared Worker Pool

- Every parallel decode stage spawned its own threads (about 50 us each on
  Windows): the Tier-1 pool, inverse colour conversion, threaded
  dequantization, and TIFF serialization. `worker_pool.zig` keeps one set
  of threads for the process: `prepare` starts them on a helper thread,
  so JP2-to-TIFF has them ready while it is still parsing the file, and
  `run` hands a task's indices to them and the caller, with idle threads
  asleep on a futex. A task returns only after every pool thread has
  acknowledged it, so none carries into the next; a task submitted while
  the pool is busy (a nested or concurrent call) is refused and the
  caller falls back to its own threads, as do the barrier-synchronized DWT
  pools, which keep their own threads. New tests check that every index
  runs exactly once across repeated tasks and thread counts and that a
  nested submission is refused without deadlock; the test binary passes
  on Windows and on Linux (WSL).
- Output is byte-identical (lossless and lossy at t2, t3, t8, t20; 34-bit
  wide stream). Interleaved A/B on the i5-14500 against `fd783db`: decode
  86.5 -> 84.9 ms lossless and 91.7 -> 88.8 ms lossy at t20.

### Adaptive Placement Of The In-Pool 9/7 Job

- At high thread counts plane 1's serial dequantize-plus-9/7 job (about
  19 ms) outlasted the pool, keeping one worker busy after the rest had
  drained it. Finishers now first decide whether to take a plane
  (`StrictComponentFinisher.accepts`): plane 0 always runs in the pool and
  is timed, and plane 1 runs there only while that time fits the pool's
  estimated remaining Tier-1 time (elapsed time scaled by the share of
  blocks still to hand out); otherwise it joins plane 2 in the tail,
  where both are dequantized on several threads and go through one
  parallel inverse 9/7. The reversible finisher takes every plane as
  before. Only scheduling depends on the timing, never the samples.
- Output is byte-identical (lossy at t1, t2, t3, t4, t8, t20 and
  layer-limited; lossless at t2 to t20; 34-bit wide stream). Interleaved
  A/B on the lossy profile against `53117f3`: t20 92.7 -> 90.7 ms, t4
  184.8 -> 182.0 ms, t8 123.4 -> 124.6 ms (noise). Always deferring plane 1
  helped t20 by 3.1% but cost t4 and t8 3%.

### 8-Bit RGB Decoded Straight Into The TIFF Buffer

- JP2-to-TIFF of an 8-bit RGB image built 16-bit interleaved samples
  (25 MB for the benchmark image) and then serialized them into a second,
  8-bit file buffer. A decode may now be handed a `codestream.Rgb8Raster`:
  where it applies (single tile, full resolution, uncropped, RCT or ICT)
  the inverse colour transform writes 8-bit samples straight into one
  buffer with room for the TIFF header before them and the ICC profile
  after (`color.inverse{Rct,RctSaturated,Ict}ThreadedInto8`, generic over
  the output sample type), and `tiff.writeRgb8Raster` fills in the header
  and profile and writes it. Everywhere else the decode returns 16-bit
  samples as before. A new test pins `writeRgb8Raster` against `writeRgb`
  with and without an ICC profile.
- Output is byte-identical (lossless and lossy at t1, t2, t20; region and
  layer-limited decodes). Interleaved A/B on the i5-14500 against
  `34abe84`: decode 89.2 -> 85.2 ms lossless and 96.6 -> 90.9 ms lossy at
  t20. The irreversible path without overlap (one thread) takes the
  raster as well (lossy t1 581.3 -> 576.5 ms).

### Threaded Dequantization In The 9/7 Tail

- The plane the irreversible pool leaves to the end was cleared (a fresh
  16 MB plane, so mostly page faults) and dequantized on one thread before
  its parallel inverse 9/7: 2.5 + 2.0 ms of a 8.5 ms tail at t20. Both now
  run split by rows over up to eight workers; each clears its rows and
  dequantizes every band's part of them, and bands are disjoint, so every
  sample ends as before.
- Output is byte-identical (lossy 9/7 at t2, t3, t8, t20, layer-limited
  and region decodes; lossless; 34-bit wide). `--timings` against
  `9eca3df`: inverse DWT stage 8.51 -> 5.52 ms on the lossy profile at
  t20; interleaved A/B: decode 99.1 -> 94.2 ms. A 9/7 worker cap of 12 or
  16 instead of 8 changed the tail by under 2%.

### Arena-Backed Block Payloads For Multi-Layer Streams

- A multi-layer stream assembles each block's payload in its own list,
  grown once per contribution through the general allocator. Those lists
  now come from an arena owned by the component assembly and released with
  it; single-layer streams keep their reserved component buffer.
- Output is byte-identical (lossy 9/7 at t1 and t20 and layer-limited,
  lossless profile, 34-bit wide stream); the Debug test allocator reports
  no leaks. `--timings` against `599a4ee` on the two-layer lossy profile:
  packet-header stage 5.12 -> 3.54 ms; interleaved A/B: decode 100.9 ->
  97.5 ms at t20.

### Inverse Colour Worker Caps Per Transform

- Inverse colour conversion was capped at four workers, tuned on an 8C/16T
  host. The integer RCT paths now use up to eight and the float ICT and
  level-shift paths up to sixteen: the RCT is memory-bound and peaks at
  eight on the i5-14500, while the float paths keep gaining.
- Output is byte-identical (lossless and lossy profiles at t2, t8, t20).
  `--timings` against `9062bc0`: inverse MCT 2.06 -> 1.68 ms (lossless),
  5.28 -> 3.19 ms (lossy) at t20; interleaved A/B: decode 90.3 -> 88.5 ms
  lossless and 103.3 -> 100.1 ms lossy at t20.

### Inverse 9/7 Overlapped With Tier-1

- The irreversible three-component path at full resolution on two or more
  threads overlaps dequantization and the inverse 9/7 the same way as the
  reversible path: `IrreversibleReconstruction` holds the band steps,
  float planes, and per-component jobs before the block pool starts, the
  worker completing plane 0 or 1 runs that plane's job
  (`StrictInverse97Finisher`), and plane 2 is dequantized and transformed
  on all DWT workers afterwards (`wavelet.inverse97ParallelPlane`, which
  the existing parallel-versus-serial test already pins byte for byte).
  Finishers now receive the plane index.
- Band dequantization runs eight lanes at a time with the scalar rule's
  f64 arithmetic in every lane, so its output is bit-identical.
- Output is byte-identical (lossy 9/7 at t1, t2, t3, t4, t8, t20; region
  and layer-limited lossy decodes; the lossless profile; 34-bit wide
  stream). Interleaved A/B on the i5-14500 against `8288bd7` (a 4.8 MB
  two-layer ICT stream of the benchmark image): decode 108.9 -> 104.4 ms
  at t20, 145.1 -> 139.3 ms at t8, 594.2 -> 582.4 ms at t1. Running the
  in-pool 9/7 on 4 or 8 threads, or finishing only plane 0 in the pool,
  were slower.

### Inverse 5/3 Overlapped With Tier-1

- Reversible three-component decode at full resolution on two or more
  threads no longer waits for every block before the inverse DWT. The
  block pool now runs plane by plane (heaviest blocks first within each),
  counts each plane's blocks down, and the worker that writes a plane's
  last block undoes its ROI shift and runs that plane's serial inverse 5/3
  while the others decode the next plane (`StrictComponentFinisher`,
  `StrictInverse53Finisher`). The last plane, which completes when the pool
  drains, runs on all DWT workers afterwards
  (`wavelet_int.inverse53ParallelPlane`; the parallel driver skips empty
  planes). Each plane's transform starts only after all its blocks are
  written and is the same function as before, so the output does not
  depend on timing.
- Output is byte-identical (lossless profile at t1, t2, t3, t4, t8, t20;
  region and layer-limited decodes; lossy 9/7; 34-bit wide stream).
  Interleaved A/B on the i5-14500 against `821fcbf`: decode 91.3 -> 86.9 ms
  at t20 and 133.3 -> 123.7 ms at t8; t2 and t4 unchanged within noise.

### Linear RPCL Block Index

- `buildRpclBlockIndex` asked `t2.collectRpclCodeBlockIndexes` for every
  precinct, which scanned every code-block and re-derived its band's
  resolution and precinct rectangle each time: about 465k intersection
  tests for the 2048x2048 profile, the bulk of the 2 ms geometry setup in
  every decode. Blocks are now grouped by resolution and their rectangles
  computed once, each band's precinct rectangle once per precinct, and a
  precinct tests only its own resolution's blocks. A new test checks the
  index against the per-precinct scan for even, offset, odd-sized, and
  single-precinct geometries.
- Output is byte-identical (lossless profile both ways, lossy 9/7, 34-bit
  wide stream both ways). `--timings` on the i5-14500 against `61a6fef`:
  packet-header stage 4.30 -> 2.51 ms; interleaved A/B: t20 decode 93.6 ->
  91.4 ms, encode unchanged within noise.

### Threaded TIFF Raster Serialization

- `tiff.writeRgbThreaded` serializes the raster on up to eight workers
  over whole rows (below about a million samples it stays serial), and
  JP2-to-TIFF passes its thread count. As with `writeRgb`, the file is
  written only after every row has passed its range check; a new test pins
  identical files for one and eight workers at 8 and 16 bits, and that an
  out-of-range sample in the last worker's rows writes nothing.
- Interleaved `--timings` on the i5-14500 against `a0f8a86`: TIFF write
  7.33 -> 5.86 ms at t20; the rest of it is the file write itself.

### One Block Pool For All Components

- Multi-thread block decode ran one pool per component, three after one
  another for RGB, each spawning its workers and ending on its slowest
  one. The three-component reversible path and the irreversible path now
  prepare every plane first (bands, coverage, clearing) and run one pool
  over all components' blocks, heaviest first
  (`fillStrictComponentsCoefficientsFromBlockCatalog`). Other decode paths
  keep a pool per component.
- Output is byte-identical (lossless profile at t1, t2, and t20; a lossy
  9/7 stream at t1 and t20; region decodes; 34-bit wide stream).
  Interleaved A/B on the i5-14500 against `61c690d`: block phase 58.7 ->
  52.4 ms and common-stream decode 97.9 -> 93.0 ms at t20.

### Shorter Serial Stages In JP2 Decode

- Single-layer component payloads were appended packet by packet into
  buffers that regrew as they filled; the buffers now reserve their upper
  bound (the component's packet lengths) first. The packet-header stage
  falls from 8.0 to 4.2 ms on the common stream.
- JP2-to-TIFF validated the whole file three times: once for its info,
  again inside `extractCodestream`, and again inside `extractIccProfile`.
  `jp2.extractParsedCodestream` and `jp2.extractParsedIccProfile` take the
  already accepted file and its `Info` (codestream box 1.66 -> 0.88 ms, ICC
  0.95 -> 0.01 ms).
- A plane with zero-length blocks was cleared whole before the workers
  started; once coverage has been checked, only those blocks' rectangles
  are cleared. Reduced-resolution and region-pruned decodes still clear the
  whole plane.
- Output is byte-identical (lossless profile at t1 and t20, region decodes
  at t1 and t20, 34-bit wide stream). Interleaved A/B on the i5-14500
  against `d2f9fa8`: common-stream decode 101.6 -> 97.6 ms at t20 (Kakadu
  8.4.1 67.5 ms, Grok 20.4.19 114.4 ms); t1 unchanged within noise.

### Bit-Per-Sample Coverage Check In Serial Block Decode

- The single-thread block decode tracked coverage in a byte per sample:
  every block's rows were checked and marked, and the whole plane was
  scanned at the end. It now runs the parallel path's check: one bit per
  sample, set from the block rectangles before decoding (every retained
  sample in exactly one block, none outside the plane), after which
  decoded blocks are copied without per-sample bookkeeping. Zero-length
  and region-pruned blocks count toward coverage exactly as before.
- Output is byte-identical (lossless profile, region decode, 34-bit wide
  stream at t1). Interleaved A/B on the i5-14500 against `86cb099`:
  common-stream decode 621.8 -> 599.0 ms at t1.

### Wider Column Strips In The 5/3 Transform

- The integer 5/3 column passes (forward and inverse, serial and banded
  parallel) lifted eight columns at a time down the full height, so each
  row's 64-byte cache line was half used and fetched again for the next
  strip. They now lift strips four vectors (32 columns) wide, then
  one-vector strips, then scalar columns for the remainder. Each column is
  transformed exactly as before.
- Output is byte-identical (lossless profile both ways at t1 and t20,
  34-bit wide stream), and the i64-versus-i32 transform test now covers
  shapes that cross all three strip widths in both directions.
- Interleaved A/B on the i5-14500 against `4575cb6` (`benchmarks.md`):
  inverse DWT stage 32.1 -> 23.3 ms at t1; decode 630.9 -> 612.7 ms at t1
  and 111.6 -> 104.2 ms at t20; encode 802.9 -> 790.0 ms at t1 and
  120.0 -> 115.8 ms at t20.

### Cheaper Cleanup Pass And MQ Renormalization

- The cleanup pass reads each stripe column's four flag words once: they
  decide run mode and skip a column whose samples are all significant or
  already visited, and the per-sample loop indexes from the column base.
  The encoder's cleanup pass skips such columns the same way.
- The MQ decoder keeps C.3's C register in the top half of a 64-bit
  register with the following code bytes buffered below it: RENORMD is one
  shift instead of a bit-count loop with a CT test per step, and BYTEIN
  runs in batches once fewer bits are left than a shift needs. The byte
  sequence and every decision are unchanged.
- Output is byte-identical (lossless profile both ways, `--timings`
  profiled decode, 34-bit wide stream). Interleaved A/B on the i5-14500
  against `44e754f` (`benchmarks.md`): common-stream decode 694.9 ->
  636.5 ms at t1 (Grok 20.4.19 617.4 ms) and 112.6 -> 109.4 ms at t20
  (Grok 117.2 ms); encode 847.7 -> 821.6 ms at t1 (Grok 790.9 ms) and
  121.7 -> 119.8 ms at t20 (Grok 137.4 ms).

### Faster Single-Thread T1 Decode

- MQ contexts fold their MPS into the state index (2 * state + MPS, 94
  precomputed contexts with Table C.2's MPS switch applied), so every
  coder transition, in the decoder and the encoder, copies one 8-byte
  context instead of reading a state row and updating five fields behind a
  switch branch.
- A sample that becomes significant updates its neighbors' flag words with
  one unaligned four-lane OR per neighbor row instead of nine to thirteen
  single-word updates (`nbfMarkSignificantRows`). The decode and encode
  scratches carry two words of slack after the padded block for it, and a
  compile-time check keeps other callers on the per-word version.
- Output is unchanged: decoded samples and written streams are
  byte-identical on the maintained lossless profile and on the 34-bit wide
  stream. Interleaved A/B on the i5-14500 (`benchmarks.md`): common-stream
  lossless decode 781.6 -> 691.9 ms at t1 (-11.5%; Grok 20.4.19 621.0 ms)
  and 114.2 -> 111.1 ms at t20 (Grok 20.4.19 115.7 ms); lossless encode
  886.4 -> 849.2 ms at t1.
- `tools/win_sample_profile.zig` is a sampling profiler for Windows that
  needs no administrator rights; it attributes samples to inlined functions
  and source lines through DbgHelp.

### Faster Wide (Above 29-Bit) Encode And Decode

- The wide i64 encoder coded every code-block on one thread, built and freed
  a symbol scratch per block, and with rates generated each block's symbols a
  second time for the pass distortions. Blocks of a tile now run on the
  encoder's threads (`PacketScaffoldOptions.threads`; tile and
  tile-component workers share the budget), each worker reuses one
  `BlockScratch`, and the distortions come from the symbols just coded
  (`ebcot.passDistortionsFromView`, `ebcot.encodeBlockViewSegmentIsoMq`).
- The wide 5/3 forward and inverse transforms split each row and column pass
  over the threads (`forward53WideOriginThreaded`,
  `inverse53WideReducedOriginThreaded`), with columns lifted in batches of
  eight; integer lifting, so the coefficients never depend on the thread
  count, and the inverse still checks every lifting result.
- Output bytes are unchanged: the 34-bit three-component 2000x1500 stream
  and its two-layer rate-controlled variant are byte-identical to the
  previous build at t20, a new test pins identical bytes on one and eight
  block workers (RCT, bypass, two layers with a rate), and decode is exact.
- Interleaved A/B on the Intel Core i5-14500 (`benchmarks.md`): that
  lossless encode drops from 8.81 s to 0.57 s at t20 and from 8.28 s to
  4.52 s at t1, the two-layer `--rates 20,5` encode from 12.36 s to 0.64 s,
  and its decode from 415 to 366 ms at t20.

### Irreversible 9/7 At Every Precision

- The native decoder refused 9/7 components above 24 bits, because f32
  synthesis no longer lands such samples on their nearest integer. They now
  decode in f64: the T1 coefficients go through i64 (any band may exceed 31
  bitplanes), dequantization uses the same steps and midpoint rule, the
  inverse 9/7 runs in f64 (`wavelet.inverse97ReducedOriginF64`, scalar, with
  the f32 kernels' lifting order, boundary rules, and origins), and three
  components under ICT are transformed in f64 as well. Up to 24 bits the f32
  path is unchanged.
- Scalar QCD steps accept Mb up to the Part 1 ceiling of 37 and an exponent
  of zero (E.1 allows 0..31); the i32 decode paths still refuse blocks
  deeper than 31 bitplanes.
- Evidence: the f64 transform inverts its forward transform to below one
  LSB at 38 bits and tracks the f32 synthesis; Kakadu 8.4.1 28- and 30-bit
  irreversible streams decode within 115 and 423 of kdu_expand's own output
  (Kakadu synthesizes in single precision; OpenJPEG 2.5.4 differs from it
  by up to 3136 and 12800); a signed 12-bit Kakadu 9/7 stream and an 8-bit
  five-component ICT tile grid relabelled by 16 and 20 bits decode, at full
  and reduced resolution, to 2^k times their f32 decode within its
  rounding. OpenJPEG 2.5.4 writes invalid QCD exponents for such
  precisions, which z2000 refuses (`reference_tools.md`).

## 0.2.0-rc.4 — 2026-10-24

### Quality Layers End At Decodable Pass Truncation Lengths

- Every quality layer that ended on a pass boundary of a continuous
  codeword misdecoded the end of that pass. The encoders recorded each
  pass's `cumulative_bytes` as the bytes the MQ coder had emitted so far,
  which leaves out the decisions still in its C register; z2000, Kakadu
  8.4.1, OpenJPEG 2.5.4, and Grok 20.4.12 all reconstructed the same wrong
  samples, so it was a property of the streams. Only the final layer
  (always the whole codeword) and segment ends of BYPASS/TERMALL blocks
  were exact.
- Each pass boundary now records its truncation length, computed exactly
  when the codeword is finished (`mq_iso.truncationLength`, Taubman &
  Marcellin 12.3.2): the shortest prefix whose one-padded value (a decoder
  reads past the end as 0xFF) lies above the low end of the pass's final
  interval and at most at its high end. The low end matters because a 0xFF
  followed by a byte carrying into its stuffed bit (`0xFF 0x85`) is worth
  more than the 0xFF's padding. No length ends on 0xFF. Across random code
  blocks the length is 0 to 2 bytes past the emitted count (avg. ~1.3).
  The legacy MQ backend gets a safe length (written, pending, and register
  bits); raw BYPASS passes count their partial byte. The direct, symbol,
  wide, and BYPASS encoders share `resolveSegmentPassEnds`, so rate
  control, PCRD slopes, and layer byte budgets all use the same lengths.
- The Maxshift ROI first layer drops its five-byte margin past the pass
  boundary and uses the exact length.
- Every layered stream with a continuous codeword changes bytes. The PCRD
  corpus pin moves from 657/1329/2639/5355 to 667/1333/2645/5355 bytes, and
  its layer prefixes measure 18.70/20.70/23.42/26.92 dB instead of
  15.43/19.70/22.23/26.35 dB, 0.79/0.70/0.46/0.42 dB above OpenJPEG at the
  same bytes (they trailed by 1.60/0.31/0.65/0.15 dB;
  `tools/pcrd_psnr_ladder.ps1`).
- Evidence: a test encodes 45 random blocks in four styles (plain, RESET,
  causal+SEGMARK, ERTERM) through the direct, symbol, and legacy coders and
  checks at every pass boundary (over 3000) that the prefix decodes the
  passes before it exactly as the whole codeword does, that one byte less
  does not (ISO coders), that the direct and symbol coders record the same
  pass table, and that no prefix ends on 0xFF. Before the change 4792 of
  4836 ISO boundaries in that sweep misdecoded. On 1024x768 photographs,
  every intermediate layer of 5/3 streams (five even layers, rate targets,
  causal+SEGMARK, 256x256 tiles in LRCP with L tile-parts) now decodes
  identically in z2000, Kakadu, OpenJPEG, and Grok and matches an oracle
  decode that takes each block's passes from the layer but its bytes from
  the whole codeword; before, layer 1 of the five-layer RGB stream differed
  in 649297 samples (up to 110 levels), and z2000 refused layers 1-3 of the
  causal+SEGMARK stream outright (a misdecoded segmentation symbol). On 9/7
  streams (even layers, rate targets, RESET+ERTERM) z2000 matches the
  oracle exactly and each other decoder differs from it only by its own
  rounding, at most 1 level as for the full stream, where layer 1 was off
  by up to 88 levels in every decoder. BYPASS streams with even layers are
  byte-identical to before (their layers end at terminated segments) and
  decode identically in all four decoders.

### Wide Encoder: Rate-Targeted Layers

- `LosslessOptions.rates` / `zraw-to-j2k --rates R1,R2,...` now work on the
  wide encoder, for 1 to 38 bits and every component layout: layer k
  carries about 1/Rk of the lossless size and the last layer is lossless.
  The wide tile builder keeps each block's per-pass distortion reductions
  weighted by the squared 5/3 band norm (`ebcot.passDistortions` is now
  generic over i32 and i64), and the tile pipeline's global PCRD
  (`applyGridPcrdTargets`) sets every block's layers with one slope
  threshold over all blocks of all tiles and, on the componentwise path,
  all components, before the packets are merged. With a ROI, PCRD orders
  the layers; the upshifted region's large distortion reductions still put
  it first.
- Evidence: at 8 and 16 bits, with two rate targets and three layers, the
  wide encoder writes the gray and planar RGBA encoders' bytes on one tile,
  on a tile grid on four threads, and on LRCP with L parts and BYPASS, and
  the RGB encoder's bytes on the grids (its one-tile writer also charges
  measured packet-header bytes); 34-bit RCT and tiled streams, a general
  layout with 12-, 20-, 31-, and 5-bit components, and that layout with a
  ROI decode closer with every layer and exactly at the last, with the same
  bytes on one and four threads. Kakadu 8.4.1 decodes layers 1 to 3 of
  16- and 24-bit rate-targeted streams exactly as z2000 does, and every
  decoder that supports the precision decodes the full streams exactly.

### Wide Encoder: Maxshift ROI And Tile-Parts On Any Layout

- `LosslessOptions.roi_regions` and `zraw-to-j2k --roi [C:]X,Y,W,H` encode
  Maxshift regions of interest (Annex H): the componentwise path now runs in
  two stages, transforming every tile-component first so that each ROI
  component's upshift s can follow its largest background magnitude across
  all tiles, then shifting the marked coefficients and coding. RGN marks
  each ROI component in the main header. The mask is the rectangle's band
  position at every level widened by three, which covers the 5/3 synthesis
  support. s is one bit above the background, because OpenJPEG 2.5.4 and
  Grok 20.4.12 misplace the Maxshift threshold by a bit (the smallest s
  decodes exactly in Kakadu and z2000 only); bands needing more than 37
  bitplanes with the shift are refused.
- With several layers the first layer of every block ends just past the
  passes of its bitplanes at or above s, rounded up to the next terminated
  segment for BYPASS, and for a continuous codeword five bytes past the
  pass boundary (an MQ coder's emitted count leaves its last decisions in
  its registers) and never on 0xFF. The region then decodes exactly from
  the first layer: z2000 and Kakadu agree on every sample, for three
  regions and continuous, BYPASS, RESET, and causal/segmentation styles.
- The componentwise path takes `--tile-parts R|L|C`: each tile's merged
  packet sequence is cut into runs of one resolution, layer, or component,
  written with per-part TLM entries, PPM groups, PPT, PLT, and a tile POC in
  the first part (`writeSampledTilePartsCodestream`). Without divisions the
  sampled writers' bytes are unchanged (checked against the hashes of the
  sampled encoder before this work).
- Evidence: a test checks the RGN component lists, exact round trips with
  ROI on one or all components, tiles, LRCP with L parts and BYPASS, that
  every sample inside the region decodes exactly from layer 1 while the
  background does not, and the refusals (region outside the image, unknown
  component, 30-bit background beyond 37 bitplanes, other encoders);
  another walks the tile-parts (TPsot counting to TNsot, Psot chaining to
  EOC) for R, L with PPM, C with PPT and SOP/EPH, and R on a grid, and
  refuses P. Kakadu decodes every ROI and tile-part combination tried
  exactly; Grok matches the full-resolution components; OpenJPEG does too
  except for ROI with BYPASS, which it misdecodes even on Kakadu's own
  stream (documented in `reference_tools.md`).

### Wide Encoder: Per-Component Coding (COC)

- `LosslessOptions.component_coding` and `zraw-to-j2k --component
  C:levels=N/block=WxH/precincts=[w,h].../STYLE` give single components
  their own decomposition levels (0 to 32), code-block size, precincts, and
  code-block style (BYPASS, RESET, TERMALL, causal, ERTERM, segmentation
  symbols). The wide encoder's componentwise path codes each component with
  its own coding and writes a main-header COC for every component whose
  coding differs from COD, plus a QCC wherever the precision or the band
  count differs from QCD's; above 256 components both take two-byte
  selectors. Progression and POC resolution ranges reach the deepest
  component. Every other encoder refuses a non-empty list.
- Evidence: a test checks the exact COC and QCC component lists (an
  override equal to COD writes none), exact round trips through one-tile,
  tiled LRCP on four threads, CPRL with PPM, and PCRL with SOP/EPH, the
  same bytes on one and four threads, a reduced decode, two-byte selectors
  on 260 components including a component with no decomposition, and the
  refusals (missing or repeated component, oversized block, TERMALL across
  layers, the gray and sampled encoders). Kakadu 8.4.1 decodes exactly
  every tried combination: levels from 0 to 6, mixed block sizes, per-
  component precincts and styles, RCT with overridden extra components,
  20 and 300 components (z2000 and OpenJPEG for 300), tiles, LRCP, CPRL,
  PPM, and POC. OpenJPEG matches every full-resolution component, as
  before.

### Wide Encoder: Any Part 1 Component Layout

- `zraw-to-j2k` / `encodeNativeLosslessWithOptions` encode any component
  layout a ZRAW can hold: up to 16384 components, each with its own
  precision (1 to 38 bits), signedness, and XRsiz/YRsiz, on a reference grid
  with an origin, with CRG registration written as a CRG marker. Until now
  it took one to four full-resolution components of one precision at the
  origin, which still take the unchanged uniform path.
- The new componentwise path codes every (tile, component) pair on its own,
  in parallel, and merges each tile's packets into the sampled B.12 order of
  the sampled planar encoder, whose merge
  (`mergeSampledComponentPacketStreams`) and writers now work over any
  component count and take a prebuilt main header. Every progression order
  is available without POC (as its one-record schedule), with POC up to 256
  components, TLM, PPM, PPT, SOP/EPH, layers, styles, and RCT over three
  components on one grid with one precision. QCC carries each other
  precision, with two-byte selectors above 256 components.
- The native decoder now accepts RCT when the other components differ in
  precision or sampling (it transforms components 0..2 only), and the
  header check enforces what G.1 asks of the transformed three: one grid and
  one bit depth. A strict SIZ corruption test that changes the precision of
  one RCT component keeps failing closed.
- Evidence: at 8 and 16 bits the componentwise path writes the sampled
  encoder's bytes for 4:2:0-style layouts on one tile, tile grids, a
  shifted origin with PPM, PPT with SOP/EPH, and POC without TLM; the
  sampled encoder's own bytes are unchanged on 14 option sets. Round trips
  cover 1-, 12-, 23-, 31-, and 38-bit components with mixed sampling and
  signedness at two origins, RCT plus subsampled 5- and 33-bit components,
  CRG registration, and 300 components of every precision, with identical
  bytes on one and four threads; RCT over unequal precisions, POC over 300
  components, and a tile without samples of a subsampled component are
  refused. Kakadu 8.4.1 decodes every layout up to 32 bits exactly
  (including 20 components and CRG); OpenJPEG 2.5.4 matches every
  full-resolution component (it upsamples subsampled ones and converts three
  components with subsampled chroma from sYCC); Grok 20.4.12 matches the
  layouts it writes as PGX.

### POC Tile-Part Divisions As Key Runs

- `R`, `L`, and `C` tile-parts now work under any POC schedule. Each part is
  a run of the tile's composed sequence over which the resolution, layer,
  or component stays the same (ISO B.11: tile-parts are consecutive packet
  runs). `kdu_compress ORGtparts=R` cuts the same way: its committed
  `kakadu-poc-resolution-tileparts` has 9 runs per tile. Before, the writer
  refused any schedule that was not grouped by the division's index, and it
  also required a COD order matching the division (RPCL for `R`, LRCP for
  `L`, CPRL for `C`) although a POC overrides COD. Every record stays in the
  main header or `TPsot=0`, which B.12.3 allows (Figure B.15a).
- Single-tile POC requests with a division now go through the multi-tile
  writer (a one-tile grid) instead of being refused. A single-tile planar or
  wide POC request no longer silently drops `R` parts when the COD order is
  not RPCL. `P` parts are unchanged: they still need the canonical PCRL
  position sequence. A tile with more than 255 runs is refused
  (`UnsupportedPayload`), since `TPsot` is one byte.
- Evidence:
  - A new test covers `R` and `C` under an all-LRCP POC and `L` under an
    all-RPCL POC, on one tile and on four tiles, with main- and tile-header
    POC. It pins the part counts (6, 18, and one per packet per tile) and
    exact decode, and it failed on the previous commit.
  - The earlier refusal cases in the POC writer test now round-trip.
  - The 32 previously supported contiguous cases (RGB, gray, RGBA; 32x32 and
    40x24 tiles; `R`/`L`/`C`; main and tile POC) give byte-identical
    streams.
  - Live 96x80 RGB, gray, and RGBA output on 1, 9, and 12 tiles with two
    layers decodes exactly through z2000, OpenJPEG 2.5.4, and Grok 20.4.12
    (54 streams). Kakadu 8.4.1 is exact on every main-header-POC stream, and
    exact on the tile-header ones once their PLT is removed; with PLT it
    refuses them. That is the known `kdu_expand` PLT-path defect.
  - The wide encoder writes the same divisions, and its output round-trips
    to byte-equal ZRAW.

### POC Semantics Checked Against ISO/IEC 15444-1 A.6.6

- The multipart POC model had been derived from what Kakadu, OpenJPEG, and
  Grok produce and accept. It is now checked against the standard text
  (ITU-T T.800 08/2002, A.6.6, B.11, B.12.2, B.12.3). Several parts match:
  - tile-parts are consecutive runs of one sequence;
  - records from later tile-part headers append;
  - packets already sent are skipped;
  - every packet must be covered.
- Three rules did not match and are now enforced:
  - A tile's own POC **replaces** the main-header POC (`Tile-part POC > Main
    POC > Tile-part COD > Main COD`). z2000 had appended the tile records
    after the main ones, so a main POC that covered the tile hid the tile's
    order, and such streams failed as `InvalidCodestream`. One helper,
    `effectivePocRecords`, now serves the common-grid, sampled, and
    multi-tile sequences.
  - At most one POC marker segment per header, in the strict readers and the
    JP2 wrapper audit.
  - A tile that uses POC carries one in its first tile-part header; a POC
    that first appears in a later tile-part is rejected.
- Evidence: two tests failed on the previous commit and pass now.
  - Main plus tile POC on single- and multi-tile grids decodes exactly.
  - Duplicate POC (main and tile-part header) and a late first POC on single-
    and multi-tile `R` parts are rejected; the same POC moved to the first
    tile-part decodes.
  - Kakadu 8.4.1 and Grok 20.4.12 decode the main-plus-tile construction
    exactly; OpenJPEG 2.5.4 follows the main POC and misdecodes it.
  - All three references accept the duplicate and late-POC streams, which
    z2000 now rejects as A.6.6 requires.
  - The corpus still reports 104 decode passes and no mismatch.
- Still open: A.6.6 also requires each progression volume to be declared in
  a tile-part header before its first packet; that order is not yet
  checked.

### Single-Tile POC In A Later Tile-Part Header

- Single-tile strict decode built its packet schedule from the first
  tile-part's POC only and dropped the records of later parts, so a stream
  with one POC per tile-part (Kakadu's two `Porder:T0` instances, first part
  `TNsot=0`) failed as an incomplete schedule (`InvalidCodestream`). Records
  from every tile-part header now append in stream order
  (`readStrictSingleTilePocRecords`), as ISO/IEC 15444-1 A.6.6 makes a later
  part's POC continue the tile's progression and as the multi-tile path
  already did.
- Evidence: `kakadu-poc-later-tilepart-singletile` (resolution 0 in RPCL in
  the first part, the rest in LRCP in the second) and its `ORGgen_plt=yes`
  twin are the untiled form of `kakadu-poc-later-tilepart` and decode to its
  raster, with one and eight threads; a test pinning that failed on the
  previous commit. OpenJPEG 2.5.4 and Grok 20.4.12 decode both exactly;
  `kdu_expand` decodes the PLT-less one and refuses its own PLT one, the
  defect described below. The 37x23 two-layer streams from the diagnosis
  (two `Porder:T0` instances, with and without PLT) now decode exactly too.
  The corpus reports 104 decode passes and no mismatch.

### Kakadu Tile-Header POC Refusal Diagnosed

- The `kdu_expand` refusal of tile-header POC with two layers ("Illegal
  inclusion tag tree") is a Kakadu 8.4.1 defect in its PLT path, not a z2000
  packet-order error. `kdu_expand` misdecodes its own `kdu_compress` output
  with a tile-specific `Porder`, `Clayers=2`, and `ORGgen_plt=yes` (exit 0,
  every pixel wrong) whenever the COD order puts the layer innermost (RPCL,
  PCRL, CPRL) and the tile POC does not (LRCP, RLCP); the same streams are
  exact without PLT, with the POC in the main header, or with one layer, and
  OpenJPEG 2.5.4, Grok 20.4.12, and z2000 decode all of them exactly.
- z2000's 37x23 16-bit `--tile 16,10 --poc "0,0,2,2,3,rpcl;2,0,2,6,3,lrcp"
  --layers 2 --poc-location tile` stream decodes exactly in Kakadu once its
  PLT and TLM are removed, with no packet changed; its PLT lengths equal the
  SOP-delimited packets in all nine tiles, and the packet counts per tile
  equal Kakadu's for the same `Porder`. The earlier "tile-header POC with `R`
  parts and PLT" refusal reproduces with the same dependence: z2000
  `--tile-parts R --poc-location tile` on 96x80 with 32x32 tiles is exact in
  Kakadu with one layer, and with two gets "Unexpected change in coding
  parameters or packet sequencing" (exact without PLT); Kakadu's own two
  `Porder:T0` instances (one POC per tile-part) with two layers and PLT get
  the same error.
  `docs/reference_tools.md` records the trigger grid and the ISO/IEC
  15444-1 A.6.6, A.7.3, B.10.4, and B.12 reading.
- Found along the way: z2000 rejected a single-tile Kakadu stream with two
  `Porder:T0` instances, which OpenJPEG, Grok, and `kdu_expand` without PLT
  decode exactly (fixed above).

### Wide Encoder: Tile Grids, RCT, And Every Progression

- `zraw-to-j2k` / `encodeNativeLosslessWithOptions` now take tile grids
  (`--tile`), RCT over the first three components (`--mct rct`), every
  progression order, POC in the main or tile header, R/L/C/P tile-parts,
  TLM, PPM, and PPT, from 1 to 38 bits. It routes requests like the planar
  encoder: one RPCL tile without POC or packed headers stays on the
  single-tile writer, everything else goes to the multi-tile writer.
- The multi-tile writer of the main encoder is now one function,
  `assembleMultiTileArtifactsCodestream`, fed by per-tile artifacts and a
  `MultiTileMainHeader` (SIZ with signedness, COD, and QCD by depth or the
  wide signalling); the main encoder's bytes are unchanged on 13 tested
  option sets (tiles, every division, PPM, PPT, POC in both headers, 9/7
  with ICT, rates). Wide tiles are built on `options.threads` workers;
  `buildWideTileRpclEncodeArtifacts` reorders its packets into the
  requested progression.
- A 2000x1500 three-component 34-bit image encodes in 1.9 s on 512x512
  tiles with 20 threads instead of 11.7 s on one tile; with RCT the stream
  shrinks from 18.0 MB to 7.6 MB. Every result decodes exactly.
- Evidence: at 8 and 16 bits the wide encoder writes byte for byte the RGB
  encoder's stream (RCT), the planar encoder's RGBA stream (RCT), and the
  gray encoder's stream on tile grids with default parts, LRCP with `L`
  parts and SOP, PCRL with `P` parts and BYPASS, PPM with EPH, PPT without
  TLM, POC on 13x7 tiles, and one tile in RPCL and CPRL (the RGB encoder
  writes one CPRL tile with its own single-tile writer, so that case is
  compared for RGBA and gray only); tile grids round-trip with RCT from 17 to
  37 bits and without MCT at 38; RCT on two components is refused.
  `tools/wide_encode_interop.py` with tiles and RCT decodes exactly through
  Kakadu up to 24 bits, OpenJPEG up to 30, Grok at 16, and z2000 to 38,
  across every progression, division, PPM, PPT, POC, and style combination
  tried. Kakadu refuses POC in a tile header with two layers, as it does for
  the same stream from the RGB encoder (a known Kakadu refusal); OpenJPEG,
  Grok, and z2000 decode it exactly.
- With RCT the colour differences carry one more bit, so the bound up to
  which every band keeps two guard bits is 33 bits instead of 34; above it,
  images whose coefficients outgrow 37 bitplanes are refused, as before.

### Block-Parallel Wide Decode

- Wide (i64) components now decode their code blocks on the block-parallel
  scheduler like i32 components: the job and worker are generic over the
  coefficient type (`StrictBlockDecodeJobFor(i32 | i64)`), and the
  single-thread restriction of the previous slice is gone.
- A 2000x1500 three-component signed 34-bit stream decodes in about 0.44 to
  0.59 s with 20 threads instead of 2.2 s, exactly; one thread and the i32
  path are unchanged within run-to-run noise.
- Evidence: an internal test decodes a 34-bit component with four threads,
  requires four block workers (`DecodeTimings.block_worker_jobs`, zero on the
  previous build) and coefficients beyond the i32 range, and equality with
  the serial decode; the 29- to 38-bit codec test runs with one and four
  threads.

### Wide Native Decoder: Every Part 1 Precision, 1 To 38 Bits

- `decodeLosslessNative` and `j2k-to-zraw` decode reversible components of
  30 to 38 bits, and any reversible component whose bands need more than 31
  magnitude bitplanes, up to the Part 1 QCD ceiling of 37 (Mb = G + epsilon
  - 1 with G <= 7, epsilon <= 31). Until now the native path stopped at 29
  bits. None of the codecs we test reach this range: OpenJPEG 2.5.4 decodes
  up to 30 bits, Kakadu 8.4.1 up to 28 (not lossless there), and Grok
  20.4.12 up to 16.
- The T1 decoder is generic over its coefficient type
  (`ebcot.DecodeBlockScratchFor(i32 | i64)`, aliases `DecodeBlockScratch` and
  `WideDecodeBlockScratch`); every entry point refuses more bitplanes than
  the type holds, so the i32 paths now fail a deeper block closed
  (`EbcotError.InvalidBlock`) instead of relying on the header check. The
  i32 instantiation, its SIMD paths, and the block-parallel scheduler are
  unchanged; timing of a 3000x2000 three-component 16-bit native decode is
  within run-to-run noise of the previous build.
- The native decoder chooses the carrier per component
  (`nativeComponentNeedsWidePlane`): i64 for a reversible component above 29
  bits or with any block Mb above 31, through the checked
  `wavelet_int.inverse53WideReducedOrigin`, RCT in i64 when any of its three
  components is wide, and (in this slice) single-threaded block decode.
  Single- and multi-tile, reduced resolution, regions, and layers all apply.
- `ebcot.max_block_segments` grows from 64 to 109 (3 * 37 - 2), the most
  terminated segments a 37-bitplane block can carry under TERMALL; BYPASS at
  37 bitplanes needs 67. QCD exponents and ROI-shifted Mb are accepted up to
  37 instead of 31.
- The wide encoder (`zraw-to-j2k`) now accepts 1 to 38 bits
  (`max_wide_encode_precision`). Any image up to 34 bits fits; from 35 bits a
  band can need more than 37 bitplanes (opposite extremes side by side), and
  such an image is refused, never truncated.
- Evidence: a T1 unit test decodes random 37-bitplane blocks through
  `WideDecodeBlockScratch` exactly in continuous, BYPASS, TERMALL, and
  BYPASS+TERMALL styles while the i32 scratch refuses them; a codec test
  round-trips 29 to 38 bits (signed and unsigned, one to four components,
  layers, BYPASS, TERMALL, causal, segmentation symbols, RESET, SOP/EPH,
  block sizes, one and four threads) and checks that a 38-bit checkerboard
  of extremes is refused; the Kakadu 20-bit and 29-bit four-tile fixtures
  relabelled as 30 bits decode to identical samples at full and reduced
  resolution on the wide path; a 16-bit stream whose QCD is pushed to
  Mb 32..34 fails closed on the u16 path. `tools/wide_encode_interop.py`
  confirms z2000 exact for 1 to 37 bits on noisy content and 38 bits on
  smooth content, `--reduce 1` equal to OpenJPEG for 29 and 30 bits, and
  `--region` equal to the cropped full decode at 30, 34, and 37 bits.

### Wide Native Encoder (Signed And 17- To 28-Bit Samples)

- `zraw-to-j2k` and `codestream.encodeNativeLosslessWithOptions` encode
  canonical ZRAW / `NativeSamplePlanes` reversibly: one to four components of
  one precision from 1 to 28 bits, signed or unsigned, one tile, no MCT,
  RPCL, every code-block style, layers, SOP/EPH. Until now every encoder took
  unsigned samples of at most 16 bits.
- It runs on i64 coefficients end to end, the first step toward the Part 1
  ceiling of 38 bits that no available codec reaches: a scalar i64 5/3
  (`wavelet_int.forward53WideOrigin`, plus the matching checked inverse), the
  T1 symbol generator made generic over its coefficient type
  (`ebcot.encodeCodeBlockSegmentIsoMqWideWithStyle`, up to 37 magnitude
  bitplanes), and QCD with raised guard bits where an exponent would not fit
  (`WideReversibleQuantization`). The i32 hot paths are unchanged.
- Evidence: unit tests require the i64 T1 output to equal both i32 encoders
  byte for byte, the i64 5/3 to equal the i32 transform, and 38-bit samples
  to round-trip through it; a one-component unsigned 8/16-bit stream equals
  the gray encoder's bytes, and 1- to 28-bit streams round-trip through the
  z2000 decoder. `tools/wide_encode_interop.py` decodes the output with
  Kakadu 8.4.1 (exact for 1 to 24 bits; at 28 bits Kakadu is not lossless on
  its own streams either), OpenJPEG 2.5.4 (exact for 1 to 28 bits, and for 29
  bits before the cap), and Grok 20.4.12 (exact, which supports up to 16 bits),
  for signed and unsigned inputs, one and three components, and the bypass,
  TERMALL, causal, segmentation-symbol, EPH, layer, and block-size options.
- Precisions from 29 bits were refused at first: their HH bands need more
  than 31 magnitude bitplanes, which the strict decoder did not read yet (see
  the wide native decoder above).

### Main-Header Component Coding On Multi-Tile Streams

- Native decode accepted main-header COC/QCC that give components different
  levels, blocks, precincts, or transforms only on single-tile streams. The
  multi-tile path already decodes every component of every tile with its own
  effective coding (tile headers could override it), so the restriction is
  gone for the native profile; the legacy planar and RGB paths keep theirs.
- A COC may now signal its own precincts when COD signals none, or the
  reverse; Scoc bit 0 is per component (ISO/IEC 15444-1 A.6.2) and used to be
  required to match COD.
- Kakadu multi-tile streams decode exactly (reversible) or within one LSB
  (9/7) at full resolution and reduction 1 under all five progression
  orders, with RCT, ICT, component sampling, odd image and tile origins with
  PLT and SOP/EPH, and PPM from `kdu_makeppm`; tile and region selection
  equal crops of the full decode. Four of them are committed and fail on the
  previous code.

### Native ICT

- The native decoder (`decodeLosslessNative`, `j2k-to-pgx`, `j2k-to-zraw`)
  now applies ICT. COD signals only that a component transform is used; with
  9/7 on components 0..2 it is ICT. Their synthesis stays in f32 until the
  inverse ICT has run, with the constants and rounding of the interleaved RGB
  path, and every other component passes through. Components 0..2 must share
  precision and signedness.
- Native ICT output equals the interleaved decode sample for sample on T.803
  `p1_02`, `p1_05`, and `p1_06` (1.7 million samples) and on two committed
  12-bit streams; a unit test pins the latter. It reaches layouts the
  interleaved path does not take: five components on tiles, at full
  resolution and reduction 1, and 12- and 16-bit RGB, all within one LSB of
  Kakadu. `kakadu-five-component-ict-tiles` is committed and fails on the
  previous code.

### Component-Local Coding With Component Sampling

- Native single-tile decode accepted component-local COC/QCC only when no
  component was subsampled. Native planes already keep component-local
  precinct and block geometry on each sampled grid, so the restriction is
  gone.
- T.803 `p1_07` (a 4x1-sampled component and a COC with its own precincts)
  now matches its class-1 references, Kakadu, and OpenJPEG exactly, so all
  seven T.803 profile-1 streams pass. A Kakadu stream with the same
  combination is committed, decodes losslessly, and fails on the previous
  code.

### Tile Coding Overrides In Every Progression Order

- Tile-header COD/COC/QCD/QCC overrides on multi-tile streams were accepted
  under RPCL only. Each tile builds its own packet plan and sequence from its
  effective coding, so the restriction protected nothing; it is gone (tile
  POC or MCT combined with an override stays unsupported).
- T.803 `p1_04` (64 tiles, a QCD in every tile header, LRCP) now decodes:
  within one LSB of Kakadu and OpenJPEG over all 1024x1024 samples, within
  one LSB of its class-0 full-resolution crop, and exact at reduction 3. Its
  class-1 reference is 253 from all three decoders alike and is not pinned.
- Kakadu streams with tile QCD under LRCP and tile COD (levels 3/2/1) under
  all five orders decode exactly or within one LSB; the LRCP QCD and PCRL
  COD variants are committed and fail on the previous code.

### JP2 Accepts QCC For Some Components

- The JP2 wrapper audit required a QCC for every component or for none,
  unless the file used variable bit depth, and rejected anything else as
  `UnsupportedProfile`. QCC changes no packet structure that the audit
  checks, and strict decode already decides whether the effective
  quantization is supported, so the wrapper now bounds-checks each QCC and
  leaves that decision to the decoder. Ordinary Kakadu JP2 files with
  `Qstep:Cn` and T.803 `p1_02` wrapped as JP2 now convert to TIFF;
  reversible streams with partial or divergent QCC still fail closed in
  strict decode. COC uniformity stays in the audit, because COC can change
  the packet structure.
- `kakadu-partial-qcc-ict` pins this through the JP2 path, within the
  Kakadu-to-OpenJPEG spread, and fails on the previous code.

### Trailing Empty Packets Under PPT

- Without PLT, a tile-part with carried PPT headers stopped reading headers
  once its body was consumed, because headers may describe packets that a
  later part holds. The tile's last part (known from `TNsot`) owns every
  remaining header, however, and empty packets at the end of a tile have no
  body to stop on, so their headers were left over and the stream failed as
  `InvalidCodestream`. That last part now reads them all, on single- and
  multi-tile paths. With `TNsot` 0 the old stop still applies.
- T.803 `p1_02` (19 LRCP layers, PPT without PLT) now decodes, as close to its
  class-1 reference as Kakadu and OpenJPEG (peak 2). A test repacks two
  committed Kakadu streams whose last layers are empty into PLT-less PPT and
  requires the same output as the inline originals; it fails on the previous
  code. The test helper gained a PLT-less PPT mode.

### PCRL/CPRL Precinct Positions On Unaligned Tiles; T.803 Profile 1

- Position-major orders (PCRL, CPRL) placed each precinct at its absolute
  start on the reference grid. A precinct that starts before its tile, as
  happens whenever a tile origin is not a multiple of the precinct size at
  some resolution, belongs at the tile origin (ISO B.12.1.4), so packets were
  misassigned: decode failed or, without SOP/EPH, could reconstruct wrong
  samples. `packet_plan.packetPosition` now clamps to the tile origin, as the
  sampled-component path already did. The z2000 encoder does not emit
  explicit precincts on multi-tile grids, so its output was not affected.
- `kakadu-pcrl-unaligned-tiles` (PCRL, 16x16 precincts, image origin (17,12),
  37x37 tiles from (8,2)) matches `kdu_expand` exactly and fails on the
  previous code.
- The corpus now runs the T.803 profile-1 streams. `p1_01` (exact), `p1_03`
  (within one LSB), `p1_06`, and `p1_05` pass; `p1_05` needed the PCRL fix,
  and is within one LSB of Kakadu and OpenJPEG while all three decoders are
  7 to 15 from its class-1 reference. `p1_04` (tile-part layout) and `p1_07`
  (two components, one sampled 4x1) remain fail-closed; `p1_02` followed in
  the next change.

## 0.2.0-rc.3 — 2026-10-22

### Clamping Policy For Truncated Reversible Streams

- Decision: a decode is exact, and an out-of-range sample is reported as
  malformed (`SampleOutOfRange`), only when it is reversible, at full
  resolution with every layer, and every code block provably carries all
  coding passes of its encoded bitplanes. Every other decode is lossy and
  clamps to the component range, as Kakadu and OpenJPEG do. Before this, the
  exact/lossy split looked only at the decode options, so a reversible
  stream whose encoder truncated its layers was rejected.
- That rejected ordinary files: Kakadu `Creversible=yes -rate N` and
  OpenJPEG's default reversible output with `-r N` both failed JP2-to-TIFF
  and native decode. Single- and multi-tile RGB, gray, 16-bit, multi-layer,
  and OpenJPEG variants now match `kdu_expand` exactly. Three committed
  fixtures (Kakadu and OpenJPEG RGB JP2, a Kakadu gray codestream) pin this
  and fail on the previous code; corrupt complete streams such as
  `grok-roi-shift-below-bitplanes` still fail as `SampleOutOfRange`.
- T.803 `p0_14` already passed at full resolution with its class-1
  references, since its blocks are complete; nothing in the conformance set
  needed clamping on an exact decode.

### T.803 p0_05: Mixed Transforms And Shallow QCD Users

- A main QCD may now serve components with different level counts: it is
  sized by the deepest component it serves, and a shallower one uses its
  leading bands, which are listed from the lowest resolution up. Components
  served by one QCD must still share a transform. A unit test pins this on
  the committed Kakadu stream with one QCC removed.
- The native decoder synthesizes each component with the transform its COC
  selects, so single-tile streams that mix 5/3 and 9/7 components decode
  natively; RCT still requires 5/3 on components 0..2.
- T.803 `p0_05` (four components, two subsampled 2x2, 9/7 on three and 5/3
  on one, levels 6/3/6/6, QCD serving a 3-level and a 6-level component)
  now decodes. Every component is within one LSB of Kakadu 8.4.1 and
  OpenJPEG 2.5.4 at full resolution and reduction 3, the 5/3 component
  equals both, and component 0 is 3 of the allowed 54 from its class-0
  reference. `kakadu-mixed-transform-levels` (two 9/7 components with three
  and two levels, one 5/3) pins native mixed transforms in the default
  corpus and fails on the previous code. All 16 T.803 profile-0 streams now
  pass; with `Z2000_PART4_ROOT` the corpus reports 103 passes, 19 expected
  rejections, and no mismatch.
- Found while building that fixture: a reversible component whose layers an
  encoder truncated (`kdu_compress -rate`) can reconstruct slightly out of
  range, which strict full-resolution native decode reports as
  `SampleOutOfRange` rather than clamping. That policy is unchanged here.

### T.803 p0_13: 257 Components And Native RCT

- The native decoder now accepts the Part 1 maximum of 16384 components
  (Csiz) instead of 256, and `NativeSampleLimits.max_components` defaults to
  it; the sample and pixel totals stay bounded as before. Above 256
  components COC, QCC, and RGN read their two-byte component selector
  (`splitComponentSelector`); POC already did.
- The native path applies RCT to components 0..2 when COD signals a
  component transform on a reversible stream, for any component count from
  three up, on single- and multi-tile streams and at reduced resolution. The
  three components are reconstructed first and must share one grid; the
  others pass through. ICT stays closed on this path.
- T.803 `p0_13` (one pixel, 257 components, RCT, a component COC/QCC, RGN,
  and POC) now decodes; all 257 components equal OpenJPEG 2.5.4 and Kakadu
  8.4.1, and components 0 to 3 equal the class-1 references. The class-0
  reference holds 1, which is component 1 in all three decoders, so it is not
  pinned to component 0. Two committed Kakadu streams fail on the previous
  code: 260 components with RCT and a two-byte-selector COC/QCC, lossless in
  all 260 components, and five components with RCT on 16x16 tiles, lossless
  and equal to Kakadu at reduction 1. 15 of the 16 T.803 profile-0 streams
  pass; `p0_05` remains.

### Multipart POC Under RLCP

- A POC schedule over multiple tile-parts was accepted under every main
  progression except RLCP. The composed sequence does not depend on which
  order the POC overrides, and the coverage check that the tile-parts
  together hold that sequence is the same for all five, so the exclusion is
  gone.
- T.803 `p0_07` (256 tiles of three signed 12-bit components, main order
  RLCP, a POC in both tile-parts of tile 0) now decodes bit-exactly against
  Kakadu 8.4.1 and OpenJPEG 2.5.4 in all three components, and exactly
  against its class-0 reference. `kakadu-rlcp-poc-tileparts`, a Kakadu
  stream with main order RLCP, a two-record POC, and 28 resolution
  tile-parts, pins the case losslessly in the default corpus and fails on
  the previous code. 14 of the 16 T.803 profile-0 streams pass.

### T.803 p0_08 And p0_15

- Main-header QCD is now sized by the components it actually serves, those
  without a QCC, using their effective COC or COD level count. It used to
  take component 0's levels whenever every component had a COC, so
  T.803 `p0_08` (component levels 6/7/8, QCD serving only the 7-level one)
  failed as `InvalidCodestream`. Components served by one QCD but coded
  with different level counts or transforms fail closed as unsupported.
- With divergent component coding, the header's quantization summary now
  follows the deepest component, which sets the header level count. It used
  to keep QCD's band count, so an ordinary Kakadu 8.4.1 stream whose COD
  level count is below one component's COC failed as `InvalidCodestream`;
  `kakadu-qcd-shallow-component` pins that stream losslessly against its
  source planes, and fails on the previous code.
- `p0_08` now decodes bit-exactly against Kakadu 8.4.1 in all three
  components at full resolution and at reduction 5, and within its T.803
  class-0 bounds (peak 5 of 7, MSE 2.61 of 6.72). `p0_15`, which the `Rsiz`
  gate had masked, matches both class-0 references exactly. With
  `Z2000_PART4_ROOT` the corpus reports 96 passes, 22 expected rejections,
  and no mismatch; 13 of the 16 T.803 profile-0 streams pass.

### Part 1 Profiles Decode Again

- Fixed a regression from the CAP/PRF gate (July 2026): it rejected every
  stream with a nonzero `Rsiz`, so Profile 0 and Profile 1 streams, and
  digital cinema, broadcast, and IMF streams, failed with
  `UnsupportedPayload` even though these profiles only restrict Part 1
  syntax. Eight official T.803 streams that had passed before (`p0_01`,
  `p0_02`, `p0_03`, `p0_04`, `p0_06`, `p0_10`, `p0_11`, `p0_12`) were
  affected. `v0.2.0-rc.2` shipped with it, because the T.803 streams are
  optional corpus assets and that release was not run with them.
- `profile_signaling.restrictsPart1` now accepts the Part 1 profile numbers
  of ISO/IEC 15444-1 Table A.10: 0 to 7 (unrestricted, Profile 0/1, 2K/4K
  and scalable digital cinema, long-term storage), broadcast `0x01xx` to
  `0x03xx` with main level 0 to 11, and IMF `0x04xx` to `0x09xx` with
  sublevel 0 to 9 and main level 0 to 11. Whether a stream keeps within its
  declared profile is not checked. Part 2 (bit 15), CAP, PRF, and reserved
  numbers still fail closed, in raw codestreams and in JP2.
- The default corpus now carries four committed streams with profile
  declarations: Kakadu Profile 1 gray and broadcast RGB, and OpenJPEG IMF
  2K reversible and 2K cinema RGB. The two reversible ones equal their
  encoder input exactly, and the two irreversible ones are within one LSB of
  Kakadu. Against the previous gate all four fail, so the plain corpus run
  catches this regression now. With `Z2000_PART4_ROOT` the corpus reports 89
  passes, 24 expected rejections, and no mismatch.
- `tools/release_local.ps1` runs the corpus with `--require-optional` when
  `Z2000_PART4_ROOT` is set, and warns when it is not.

### Local Release Script

- `tools/release_local.ps1` turns the hand-run `v0.2.0-rc.2` assembly into
  one command: precondition checks (tag form, `VERSION`, committed notes,
  clean and pushed HEAD, Zig 0.17, Docker), native tests and corpus, the
  Linux x86-64 and RISC-V ReleaseFast suites in a Docker Linux container,
  release builds with version checks for both CLI names, an identical-output
  conversion on every platform, a checked macOS archive from a hosted run or
  a file, workflow-identical packaging, and `SHA256SUMS`; `-CreateDraft`
  then tags, pushes, and creates a draft release. `docs/versioning.md`
  describes it.
- `zig build test-bin` builds and installs the unit-test executable without
  running it, so a foreign target's suite can run elsewhere.
- Tried end to end on a local trial tag: the full run (native gates, both
  Linux suites, all builds, a cross-built stand-in for the macOS archive)
  produced four archives and a checked `SHA256SUMS`, and a macOS archive for
  another version, a missing macOS choice, and `-AllowUnpushed` with
  `-CreateDraft` were each refused.

## 0.2.0-rc.2 — 2026-10-05

### Zig 0.17

- z2000 now builds with Zig 0.17.0, and the release workflows install it
  (checksums from ziglang.org's release index, whose 0.16.0 entries match
  the previous pins). 0.17 split the build into a cached configure phase
  and a make phase, removed array repetition (`**`), renamed the enum
  type-information fields and optimize-mode tags, and deprecated the enum
  cast builtins; docs/toolchain_notes.md lists each change and its fix.
  The build script declares its read of `VERSION` and poisons the
  configure cache when it asks Git for the revision, so the embedded
  version stays current.
- Debug and ReleaseFast tests (607 each) and the Part 1 corpus pass. The
  x86_64-linux-musl, riscv64-linux-musl, and aarch64-macos cross-builds
  succeed, and a release-style build embeds the expected version. Outputs
  of 0.16 and 0.17 builds are byte-identical on every conversion compared,
  and timings are within 2%.
- Zig 0.17.0 fixed the `std.compress.flate` overrun recorded in the
  toolchain notes; the reproduction and a sweep of every truncation now
  end in errors. The guard in `zlib_inflate.zig` stays for now.

### Batch Output Names Compared Ignoring Case

- The batch plan compared output names exactly, so `Scan.tif` and
  `scan.tiff`, which can sit side by side, were planned to `Scan.jp2` and
  `scan.jp2`: one file on Windows and macOS, so one conversion overwrote the
  other. Input matching already ignored case; the page-collision check from
  the previous entry did too.
- One `OutputNames` set in `batch.zig` now serves the glob plan, the
  shell-expanded plan, and the page check, all ignoring ASCII case. On a
  case-sensitive file system this refuses a few batches that would have
  been safe, which is the side to err on.
- A test plans `Scan.tif` with `scan.tiff` and expects `OutputCollision`;
  it fails on the previous commit. Through the CLI the batch stops with
  nothing written.
- The refusal now names both inputs and the shared output, in the same
  words as the multi-page check (`batch: 'Scan.tif' and 'scan.tiff' would
  both write 'scan.jp2'; nothing was converted`), instead of "multiple
  inputs map to the same target extension". `buildPlanReporting` and
  `buildExplicitPlanReporting` fill a `PlanCollision`; `buildPlan` and
  `buildExplicitPlan` keep their signatures. Tests check the names for the
  shell-expanded and the glob plan.

### Batch Refuses Colliding Page Outputs

- Splitting multi-page TIFFs could make two outputs of one batch share a
  name: a two-page `scan.tif` writes `scan-p001.jp2`, as does a separate
  `scan-p001.tif`, and the later conversion overwrote the earlier one. The
  plan's collision check sees one output per input and could not catch it.
- Before converting anything, a TIFF batch without `--page` now counts
  every input's pages with `tiff.filePageCount`, which reads only the
  header and the IFDs (positional reads, not the whole file), and
  `batch.findPageOutputCollision` checks the full set of output names,
  ignoring ASCII case as Windows and macOS file systems do. A collision
  stops the batch with both inputs named and nothing written; an input
  whose pages cannot be read stops it the same way, where before the
  batch stopped at that file after converting the ones before it.
- The IFD walk is shared: `pageOffsets` and `filePageCount` run the same
  code over bytes in memory or a file, so loops and out-of-file pointers
  fail closed in both.
- Tests cover a collision across case, one-page inputs keeping their plan
  names, doubly suffixed names from a multi-page input named like a page,
  and the file-based page count with a looping and a truncated chain.
  Measured through the CLI on glob and shell-expanded batches.

### Multi-Page TIFF Input

- `tiff-to-jp2` read the first IFD and ignored the rest, so a multi-page
  TIFF lost every page after the first without a word, although the README
  said multi-page input failed closed.
- `tiff.pageOffsets` walks the whole IFD chain and lists the full-resolution
  pages; IFDs marked as reduced-resolution copies (NewSubfileType bit 0,
  SubfileType 2) or transparency masks (bit 2) are skipped, as viewers skip
  them. A chain that loops or points outside the file fails closed rather
  than losing the pages after the break; this now also applies to one-page
  files whose next-IFD pointer is corrupt.
- A JP2 holds one image, so a multi-page TIFF is written as one JP2 per
  page, `out-p001.jp2`, `out-p002.jp2`, ... (more digits past 999 pages),
  and `--page N` writes only that page to the output. One-page TIFFs, the
  library `parse`, and batch naming for them are unchanged; batch
  conversion splits multi-page inputs the same way. `tiff-info` reports the
  page count.
- Measured: ImageMagick 3-page (RGB of two sizes, gray) and 2-page
  big-endian Zip files, a 12-page Pillow LZW file mixing RGB, gray, and
  RGBA, and an ImageMagick pyramid TIFF (whose levels ImageMagick marks as
  pages, so all three are written) convert page by page losslessly.
- Tests cover the page offsets and contents of a Pillow 3-page fixture,
  `parse` still reading the first IFD, reduced-resolution IFDs under both
  tags, a chain looping to the first or second IFD or pointing past the
  file, and the output names. 1000 mutated multi-page TIFFs through
  `tiff-to-jp2` and `tiff-info` on a safety-checked build all end in an
  error or a conversion (387 of them multi-page).

### JPEG-Compressed TIFF Input

- Compression 7 (TIFF Technical Note 2) was refused. Each strip or tile is
  an abbreviated JPEG stream; its tables come from the JPEGTables tag or
  the stream itself. `jpeg.decodeTiffChunk` parses the tables, then one
  baseline frame and scan (restart intervals included, application
  segments skipped), and writes 8-bit samples into the chunk raster; the
  existing chunk path places them, so strips, padded tiles, and edge
  strips all work.
- Photometric decides the colour, since libtiff writes no JFIF or Adobe
  marker: gray, RGB stored unconverted at full resolution (what ImageMagick
  and Pillow write), or YCbCr, converted to RGB with the JFIF equations and
  the same fancy upsampling the standalone JPEG reader uses.
  YCbCrSubSampling (default 2,2) must match the JPEG frame; a non-default
  YCbCrCoefficients or ReferenceBlackWhite fails closed, as do YCbCr
  without JPEG, alpha, depths other than 8, JPEG per component plane,
  old-style JPEG (6), and progressive, arithmetic, lossless, or 12-bit
  JPEG. The JPEG is decoded (it is lossy at the source) and the decoded
  pixels are then encoded as requested; a JPEG TIFF gives no lossless path
  back to the scanner's data.
- Measured against libtiff and libjpeg (ImageMagick decode): ImageMagick
  RGB in strips and tiles, gray, Pillow RGB, gray, and YCbCr 1x1, and five
  libjpeg-built YCbCr files (2x2 and 2x1 strips, 2x2 tiles with
  ReferenceBlackWhite, 1x1 tiles, restart intervals) are within 1 LSB for
  gray and RGB and within 3 LSB for YCbCr, mean at most 0.21 LSB, the
  bounds the standalone JPEG reader already had. `jpeg-to-jp2` output is
  byte-identical after sharing its colour loop. A 24 MP RGB JPEG TIFF reads
  in 768 ms, 11.6% of the conversion.
- `tools/make_tiff_jpeg_ycbcr.py` builds subsampled YCbCr JPEG TIFFs from
  libjpeg's chunks, because neither ImageMagick nor Pillow writes them
  correctly (docs/reference_tools.md). Fixtures: ImageMagick RGB tiles,
  Pillow gray, and two built YCbCr files (2x2 strips; 2x1 tiles with
  ReferenceBlackWhite). Tests cover the tolerance against libtiff, a
  subsampling tag that disagrees with the frame, studio-range
  ReferenceBlackWhite, missing JPEGTables, a truncated tile, YCbCr with LZW,
  and old-style JPEG. 2000 mutated JPEG TIFFs on a safety-checked build all
  end in an error.

### Separate-Plane TIFF Input

- PlanarConfiguration 2, where every component has its own strips or tiles,
  was refused as `UnsupportedPlanarConfiguration`. Each plane now goes
  through the chunk decoder with one sample per pixel, so Predictor 2
  differences within the plane, and its samples are interleaved into place.
  The chunk count must be the per-plane grid times the component count;
  one-component images read the same either way.
- Measured end to end: ImageMagick `-interlace plane` output, uncompressed,
  LZW, Zip, and PackBits, for 8-bit RGB and RGBA, 16-bit big-endian RGB in
  nine-row strips, 12-bit RGB, and 8-bit RGB in 64x48 tiles, plus tifffile
  16-bit Deflate with prediction, RGBA tiles, and big-endian 8-bit RGB, are
  lossless (23 files). A 72 MB planar LZW image reads in about 425 ms
  against 340 ms chunky, 6.5% of the conversion.
- Fixtures: tifffile 16-bit big-endian RGB, Deflate with Predictor 2 in
  nine strips (oracle: the array tifffile wrote, which libtiff reads the
  same), and ImageMagick RGBA LZW in 24 padded 16x16 tiles (libtiff
  oracle). The tiled fixture read as chunky must fail on its tile count.
  1200 mutated separate-plane TIFFs on a safety-checked build all end in an
  error.

### Tiled TIFF Input

- A tiled TIFF (TileWidth, TileLength, TileOffsets, TileByteCounts) has no
  strips, so `tiff-to-jp2` refused it as `MissingRequiredTag`. Large
  archival and scanner TIFFs are often tiled.
- Strips and tiles now share one chunk decoder: each chunk is decompressed
  on its own, the predictor is reversed over its rows, and its samples are
  placed in the image. A tile always holds its full size, padded past the
  right and bottom edges, and the padding is dropped; packed depths are
  unpacked per tile row, so a 1-bit 16x16 tile at the edge works like any
  other. Strips still decode straight into place, and uncompressed strips
  keep their previous path; LZW strip reading of a 72 MB image is as fast
  as before, and the output is byte-identical.
- The tile count must match the grid the tile size implies, strip and tile
  tags together are refused, and an uncompressed tile must hold the whole
  padded tile. A tile is allocated before its data is read, so its area may
  not exceed 2048x2048 or the image area, whichever is larger; a few header
  bytes can no longer ask for gigabytes.
- Measured end to end (TIFF -> JP2 -> strict decode -> compare): ImageMagick
  tiles of 16x16 to 512x512 over a 301x203 image, uncompressed, LZW, Zip,
  and PackBits, 8-bit RGB and RGBA, 16-bit RGB in both byte orders, 12- and
  1-bit gray, with and without Predictor 2, and tifffile rectangular tiles
  (Deflate with and without prediction, big-endian 16-bit) are lossless,
  27 files in all. The same image stored in LZW strips and in 256x256 LZW
  tiles gives a byte-identical JP2.
- Three fixtures: 16-bit big-endian RGB LZW with prediction in a 3x3 grid of
  16x16 tiles over 45x37 (libtiff oracle), 1-bit uncompressed 16x16 tiles
  over 37x21 (libtiff, confirmed by tifffile), and tifffile RGBA Deflate
  with prediction in 32x16 tiles (oracle: the array tifffile wrote). Tests
  cover a tile size that disagrees with the tile count, a zero tile length,
  an oversized tile, a short uncompressed tile, strip and tile tags
  together, and a missing TileByteCounts. 1400 mutated tiled TIFFs on a
  safety-checked build all end in an error.

### Toolchain Notes

- `docs/toolchain_notes.md` records the Zig 0.16.0 flate overrun that
  `zlib_inflate.zig` works around: symptom per build mode (Debug and
  ReleaseSafe panic, ReleaseFast dies with an access violation), the
  mis-signed check in `tossBitsShort`, where it reached z2000, the
  workaround, and how to tell when it can go.
  `tools/zig_flate_truncation_repro.zig` reproduces it with an 11-byte
  stream and `std` alone, ready to attach to an upstream report.

### Truncated zlib Streams No Longer Crash PNG Input

- Zig 0.16's `std.compress.flate.Decompress` steps past the end of its
  input on a truncated stream: `tossBitsShort` checks
  `bufferedLen() * 8 + consumed_bits < n` where the consumed bits should be
  subtracted. A PNG whose IDAT was cut short but carried a valid CRC made
  `png-to-jp2` panic in safe builds and read past the input buffer in
  ReleaseFast; truncating a 1423-byte zlib stream reproduces it through
  `std` alone. The PNG truncation sweep never reached it, because
  cutting the file breaks a chunk CRC before inflate runs.
- `zlib_inflate.zig` feeds the decompressor through a reader that supplies
  zeros after the real input, so no toss can leave the buffer, and rejects
  any stream that consumed a single bit of that tail. Decoding stops within
  the requested output plus one byte, so the zero tail cannot run away.
  PNG and TIFF Deflate use it. PNG read time on a 24 MP image is unchanged
  and the output is byte-identical.
- A new test cuts a 1458-byte IDAT (a Python-zlib PNG) at every length and
  a Pillow Deflate TIFF strip at every length; on the previous commit the
  PNG half panics with an integer overflow inside `std`.

### LZW, Deflate, And PackBits TIFF Input

- `tiff-to-jp2` read only uncompressed strips, so the LZW and Deflate TIFFs
  that scanners, Photoshop, and libtiff commonly write were refused as
  `UnsupportedCompression`.
- `tiff_compression.zig` decodes LZW (TIFF 6.0 section 13: MSB-first 9..12
  bit codes, early width change, Clear/EOI, KwKwK), Deflate under both
  codes 8 and 32946, and PackBits, one strip at a time into a raster laid
  out as uncompressed data, then reverses Predictor 2 (horizontal
  differencing, 8- and 16-bit samples in either byte order). RowsPerStrip is
  now read, and a compressed image's strip count must match it. Predictor
  applies only to LZW and Deflate, as in libtiff. A strip that decodes
  short, runs past its rows, or is malformed is `InvalidCompressedData`;
  Predictor 2 on packed depths and Predictor 3 are refused, as are JPEG,
  CCITT, and other schemes. Uncompressed input takes the same path as
  before.
- Measured end to end (TIFF -> JP2 -> strict decode -> compare): ImageMagick
  LZW, Zip, and PackBits for 8-bit RGB, gray, and RGBA, 16-bit RGB in both
  byte orders, with and without Predictor 2 and with one to all rows per
  strip, and 12- and 1-bit gray; Pillow LZW, Deflate (8 and 32946), and
  PackBits for RGB, RGBA, and gray; tifffile 16-bit Deflate with and
  without prediction in both byte orders. All 47 are lossless. LZW reading
  of a 72 MB RGB image takes 317 ms, about 5% of the conversion.
- Five fixtures carry libtiff's own decompression as the oracle: 16-bit
  big-endian RGB LZW with prediction (18 KB raw, so the table resets),
  8-bit RGBA Deflate with prediction, 1-bit PackBits, 12-bit LZW, and
  Pillow 8-bit Deflate, which the test also reads under code 32946. Tests
  cover truncated and corrupted LZW, Deflate, and PackBits strips,
  RowsPerStrip mismatches, the refused predictors, the TIFF 6.0 PackBits
  example, an LZW KwKwK stream, and 16-bit prediction wrap-around. 3100
  mutated TIFF and PNG files on a safety-checked build all end in an error
  (the first campaign found the flate defect above).
- `.gitattributes` now marks `*.raw`, `*.tif`, `*.png`, and `*.jp2` binary.
  Git already detected every committed fixture as binary, but a raw oracle
  without control bytes would otherwise be open to line-ending conversion
  under `core.autocrlf`.

### PNG Grayscale Keeps Its Native 1, 2, Or 4 Bits

- `png-to-jp2` widened 1-, 2-, and 4-bit grayscale to 8 bits, so a bilevel
  PNG became an 8-bit JP2 holding 0 and 255: the signalled precision and
  the stored samples no longer matched the source. With every precision
  1..16 now encodable, grayscale keeps its own depth, and a `tRNS` alpha
  plane has the same precision (0 or the maximum). Palette images still
  expand into their 8-bit `PLTE` entries, and 8/16-bit input is unchanged.
- Four ImageMagick fixtures (1-bit ramp, 2-bit ramp covering all four
  values, 4-bit, and 4-bit with a `tRNS` gray) join the pixel-oracle test,
  whose oracles are ImageMagick's 16-bit reading divided back exactly to the
  native precision; the existing 2-bit oracle was rebased the same way. A
  new test encodes each to JP2 and checks BPC and a lossless decode.
- Measured through `png-to-jp2` on one tile and on 4x3 tiles in LRCP with
  two layers: every fixture is lossless at its native depth through z2000,
  Kakadu 8.4.1, OpenJPEG 2.5.4, and Grok 20.4.12 (Grok's PNG writer scales
  4-bit alpha images by shifting; its TIFF output is exact).

### Formatting

- `zig fmt` over four files that had drifted (whitespace only).

### Every Unsigned Precision From 1 To 16 Bits In TIFF And The Encoder

- `tiff-to-jp2` refused any TIFF whose BitsPerSample was not 8 or 16 with
  `UnsupportedBitsPerSample`, so 10-, 12-, and 14-bit scans, and bilevel
  images, could not be converted at all, although `decode-temp-jp2` already
  writes those depths. The encoders and the JP2 wrappers had the same 8/16
  gate; the level shift, bit-plane counts, and quantization already followed
  the precision.
- The TIFF reader now unpacks depths 1..16 MSB-first with every row padded
  to a byte boundary, the libtiff layout the TIFF writer already produced,
  for gray, gray+alpha, RGB, and RGBA, in either byte order and across
  strips. FillOrder 2 (bits reversed within each byte) fails closed at every
  depth; it was silently ignored before. WhiteIsZero inverts against the
  precision's own maximum rather than 255 or 65535.
- The RGB, planar, and multi-tile encoders and the JP2 wrappers take every
  uniform precision 1..16. Because a sample above the declared precision
  would now overflow silently, the RGB and planar encoders reject it up
  front; 8-bit encodes of a 24 MP image are byte-identical, and the added scan
  is within run-to-run timing noise.
- Measured on ImageMagick 7.1.2 TIFFs (67x43; 12-, 10-, and 1-bit gray,
  12-bit RGB, RGBA, and gray+alpha; big-endian and multi-strip 12-bit):
  reversible single-tile and 19x23-tile LRCP three-layer output is lossless
  through z2000, Kakadu 8.4.1, OpenJPEG 2.5.4, and Grok 20.4.12 (TIFF output
  compared at native depth). 9/7 on 32x32 tiles is within 1 to 2 LSB of the
  source, and the four decoders agree to within one LSB. 12-bit WhiteIsZero
  input reconstructs the same pixels as Kakadu's own TIFF reader.
- A committed ImageMagick fixture (`imagemagick-tiff-rgb12-msb-strips`,
  12-bit RGB, big-endian, rows of 22.5 bytes, four strips) is checked
  against the planes kdu_compress reads from it. Tests cover packed
  writer/reader roundtrips for depths 1, 2, 4, 5, 10, 12, 14, and 15 in all
  four layouts, FillOrder 2 refusal, lossless encode at 1, 5, 10, and 12 bits
  for one to four components on one tile and on a grid, 12-bit 9/7, the JP2
  BPC, and the out-of-range refusal.

### Planar 9/7, And Every Layout On A Single Planar Tile

- Grayscale, gray+alpha, and RGBA could be encoded only with reversible 5/3,
  and a single planar tile only in RPCL without POC or packed headers, so
  `--transform 9-7`, `--progression LRCP`, `--poc`, or `--ppm` on a gray or
  RGBA TIFF were refused. Lossy grayscale JP2 was not reachable at all.
- A planar 9/7 front end (`forwardIrreversiblePlanarRegion`) level-shifts
  each plane into floats, optionally applies the RGB ICT to the colour planes
  of RGBA, and runs the origin-aware 9/7 transform and deadzone quantization
  per plane. The multi-tile planar encoder uses it for 9/7 tiles.
- Single-tile planar requests outside the dedicated single-tile writer's
  envelope now go through the multi-tile machinery with a one-tile grid; a
  request that writer does carry still uses it, so its output is unchanged.
  A single tile in another progression order is written as one part, as
  single-tile RGB is.
- Measured against Kakadu 8.4.1, OpenJPEG 2.5.4 (PNG output), and Grok
  20.4.12. 9/7: grayscale single-tile, on 32x32 and 19x23 tiles, and with
  rates; 16-bit grayscale; gray+alpha; RGBA with ICT (single tile and tiled)
  and without MCT. Every plane is within one LSB of Kakadu; OpenJPEG differs
  from z2000 on 0 to 22 samples at 8 bits, and at 16 bits it differs from
  Kakadu itself on 477 samples by up to 2 LSB while z2000 is within 1 LSB of
  Kakadu on all but 9. Reversible single tiles in LRCP, CPRL, PCRL, RLCP with
  SOP/EPH, with main- and tile-header POC, PPT, and PPM are lossless through
  all four decoders; the RLCP SOP/EPH case is what exposed the EPH writer
  defect fixed in the previous entry.
- A unit test covers 9/7 on one, two, and four components (ICT and not),
  single-tile and tiled, and reversible single tiles in LRCP and PCRL, and
  checks COD's progression, MCT, and transform bytes. It fails on the
  previous commit.

### EPH Written After The Packet Header, And Checked There

- The multi-tile writer for one tile-part per tile (`--tile-parts none`, and
  every multi-tile layout that uses it) put each EPH marker after the packet
  body instead of right after the packet header (ISO A.8.2). Every such
  stream with EPH was broken for other decoders: Kakadu 8.4.1 stops with
  "Expected to find EPH marker following packet header", OpenJPEG 2.5.4
  fails, and Grok 20.4.12 decodes wrong pixels. The `R`, `L`, `C`, and `P`
  division writers were already correct, which is why earlier SOP/EPH
  sweeps, all on `R` parts, passed. The tile pipeline's own framing check
  expected the same wrong position, so it confirmed the defect instead of
  catching it.
- z2000's decoder accepted those streams: on PLT-delimited packets it found
  the EPH anywhere inside the packet and cut it out. A copied packet now
  remembers the header length the EPH position implies, and the T2 header
  walk must end exactly there; the split (borrowed) views were already
  checked this way.
- Found by a single-tile planar sweep (RLCP with SOP and EPH, routed through
  the multi-tile machinery). After the fix, all five progression orders with
  SOP, EPH, and both are lossless through z2000, Kakadu, OpenJPEG, and Grok,
  and the Kakadu, OpenJPEG, and Grok SOP/EPH streams from earlier sweeps
  still decode. The pre-fix stream is committed as the fail-closed entry
  `z2000-eph-after-body`; two tests that had pinned the old framing now check
  header, EPH, body.

### PNGs From ImageMagick Are Accepted

- A sweep of encoder options over non-RGB inputs turned up an input defect
  first: `png-to-jp2` refused essentially every RGB or RGBA PNG that
  ImageMagick writes, with `UnsupportedColorProfile`. ImageMagick puts a
  `cHRM` chunk into each one, and the reader refused any `cHRM` or `gAMA` so
  that it would never convert colour silently. The committed PNG fixtures
  had been generated without those chunks, which is why nothing caught it.
- `cHRM` and `gAMA` carrying exactly the values the PNG specification gives
  for sRGB (ImageMagick's `cHRM` is precisely those; gamma 45455) now read as
  sRGB, which is what an unlabelled PNG is taken to be anyway. Other values
  are accepted only under an `sRGB` chunk, which the specification says
  overrides them; without one they still fail closed. Ordering (before
  `PLTE` and `IDAT`), length, and duplicates are checked. `iCCP` and `cICP`
  are unchanged.
- New fixture `imagemagick-png-rgb8-chrm` straight from ImageMagick's
  defaults (`cHRM`, `bKGD`, `tIME`, `tEXt`); the unit test decodes it exactly
  and pins the non-sRGB, `sRGB`-override, gamma, and duplicate cases. It fails
  on the previous commit. A 96x80 RGB and an RGBA PNG from ImageMagick now
  round-trip through `png-to-jp2` and `decode-temp-jp2` exactly.
- A third fuzz campaign after the recent encoder and header changes (seed 3,
  30 mutations per fixture, 3060 runs) found nothing.

### Multi-Tile BYPASS Without TERMALL

- The last refusal from the encoder option matrix. Multi-tile encode
  rejected `--bypass` unless `--terminate-all` was set as well, although the
  block coder and the T2 segment counting already supported BYPASS alone and
  single-tile encode used it. The blocker was the tile pipeline's packet
  self-check: it read every explicit codeword segment as a TERMALL segment
  and rejected the multi-pass raw and MQ segments BYPASS produces (ISO D.6).
- The check now tells the two models apart per block: several single-pass
  segments mean TERMALL, a multi-pass segment means BYPASS, a block with a
  single one-pass segment segments the same way under both and does not
  vote, and blocks that disagree are malformed. The encoder gate is gone.
- Measured on a 96x80 source against Kakadu 8.4.1, OpenJPEG 2.5.4, and Grok
  20.4.12: BYPASS on 32x32 and 19x23 tiles with one and three layers, rate
  targets, `L` and `C` divisions, RESET+ERTERM, CAUSAL+SEGMARK, PPT, POC,
  no MCT, grayscale, RGBA, and TERMALL decodes losslessly through all four.
  One- and two-layer prefixes equal Kakadu's sample for sample; OpenJPEG
  differs only on the 19x23 two-layer prefix, by its known truncating
  rounding of a lone odd-origin coefficient. 9/7 with BYPASS is within one
  LSB of Kakadu and 0 to 21 samples from OpenJPEG, prefixes included.
- The envelope test's BYPASS case became a round-trip test with and without
  RESET+ERTERM that also decodes a one-layer prefix; it fails on the
  previous commit.

### Multi-Tile RGB Without MCT

- Multi-tile RGB required RCT for 5/3 and ICT for 9/7, so `--mct none` with
  `--tile` was refused. The tile pipeline's built-in RGB stage gains a
  level-shift-only variant (`forwardLevelShiftedTile`, selected by
  `PacketScaffoldOptions.rgb_transform`), and the irreversible front end
  already handled `mct = none`, so 9/7 needed only the gate.
- Measured on a 96x80 RGB source against Kakadu 8.4.1, OpenJPEG 2.5.4, and
  Grok 20.4.12: reversible without MCT on 32x32 and 19x23 tiles with every
  division, TLM, SOP/EPH, PPT, POC, rates, and the full style set is lossless
  through all of them. 9/7 without MCT on 32x32 and 19x23 tiles, with and
  without rates, is within one LSB of Kakadu and 4 to 19 samples of 7680
  from OpenJPEG.
- The test that pinned the refusal now checks the round trip for three
  progression orders and 9/7, and that COD signals no MCT; it fails on the
  previous commit.

### Multi-Tile Gray, Gray+Alpha, And RGBA Encode

- The planar encoder (grayscale, gray+alpha, and RGBA TIFFs, PNGs, and the
  like) was single-tile only, so `tiff-to-jp2 --tile` refused every non-RGB
  source. The sampled encoder could write a multi-tile grayscale stream, but
  only RPCL without tile-part divisions, styles, or rate targets, and no
  RGBA at all.
- Multi-tile planar requests now go through the same tile pipeline as
  multi-tile RGB: a planar tile front end cuts each tile from the source
  planes and runs the level shift (or RCT over the colour planes of RGBA)
  and the origin-aware 5/3 transform, shared with single-tile planar encode
  as `tile_pipeline.forwardPlanarTile`. Every multi-tile option applies:
  the five progression orders with their `R`/`L`/`C`/`P` divisions, TLM,
  SOP/EPH, PPT, PPM, main- and tile-header POC, the resilience styles, and
  global rate targets. Uniform 8- or 16-bit depth is required (one QCD
  serves every component). RGB without MCT stays outside the envelope.
- The component count is threaded through SIZ, the POC writers and
  validators, the POC packet reorder, and the `C`/`P` divisions, all of
  which assumed three. RGBA POC was the layout that exposed it: a POC
  record ending at component 4 failed validation against three. Gray and
  gray+alpha POC streams decoded exactly even with the three-component
  reorder, so no wrong output was observed, but the index is now computed
  for the real component count.
- Measured on 96x80 sources against Kakadu 8.4.1, OpenJPEG 2.5.4 (through
  PNG output, since its TIFF writer drops `ExtraSamples` on any alpha
  image), and Grok 20.4.12: 8-bit gray, gray+alpha, and RGBA with RCT are
  lossless through all of them on 32x32 and 19x23 tiles with every
  division, TLM, SOP/EPH, PPT, POC (main and tile header, with `C` and `P`
  parts), rates, and the full style set; RGBA on 5x7 and gray on 3x3 tiles,
  RGBA without MCT, and 16-bit gray and RGBA on 32x32 tiles are lossless as
  well. Exceptions are the known ones: Grok on multi-tile PPM, and
  Kakadu on tile-header POC with `R` parts and PLT, which it refuses for
  RGB as well.
- `codestream.validateLosslessRequest` now holds the option checks the RGB
  and planar encoders share. A unit test covers one, two, and four
  components, four-component POC with `C` parts, and fails on the previous
  commit.

### Multi-Tile TLM Spans Several Segments

- The item the previous entry left open. Both multi-tile TLM writers (the
  one for `R`/`L`/`C`/`P` divisions and the one for single-part tiles)
  emitted exactly one TLM segment; one refused more than 256 tile-parts and
  the other more than 10921. Small tiles, which the previous change made
  encodable, needed `--no-tlm`.
- Both now split the entries over as many segments as they need, 10921 per
  segment (a 16-bit `Ltlm` over six-byte entries) with `Ztlm` numbering them,
  up to the 256 segments ISO A.7.1 allows. The pipeline's own TLM parser
  already read several segments.
- Measured: 480, 2208, 6000, and 14400 `R` tile-parts and 19200 single-part
  tiles (two segments, 10921 + 8279 entries) decode losslessly through z2000,
  Kakadu 8.4.1, OpenJPEG 2.5.4, and Grok 20.4.12. A unit test encodes 12000
  one-sample tiles and checks two segments numbered 0 and 1, and the odd-tile
  test runs with TLM again. On the previous commit the CLI refuses both
  shapes: 8x8 tiles with `R` parts as `UnsupportedPayload`, 19200
  single-part tiles as `InvalidPacket`.

### Encoder Accepts Odd And Tiny Tiles

- The multi-tile encoder refused any tile that could not carry the global
  decomposition count on its own (`canDecompose53Region`): a 19x23 grid over
  a 96x80 image failed even at one level, because the one-sample column at
  x = 95 has an empty low-pass band, and so did any tile smaller than
  2^levels. The decoder had dropped that rule long ago.
- The forward transforms (integer 5/3, float 5/3 and 9/7, and the parallel
  9/7) now descend every requested level, mirroring the inverse: an empty
  region is a no-op, and a one-sample span at an odd origin becomes a single
  high-pass coefficient 2X (ISO F.4.8.2), which the float path used to leave
  alone. Origin-anchored callers keep reporting the depth that changed
  something, so every existing single-tile stream is byte-identical (checked
  on a 24x24-tile 9/7 encode, old against new).
- `R` tile-part divisions give a tile one part per resolution that has
  packets; an empty part could carry no PLT. TNsot counts what the tile has.
- Measured on a 96x80 RGB source. 19x23 tiles with `R` (plus TLM), `C`/CPRL,
  `P`/PCRL, and `L`/LRCP divisions, SOP/EPH, PPT, PPM, and rate-targeted
  layers are lossless through z2000, Kakadu 8.4.1, OpenJPEG 2.5.4, and Grok
  20.4.12 (Grok's known multi-tile PPM failure aside). 47x33, 5x7, 3x3, 2x2,
  1x5, and 1x1 grids at two to five levels are lossless through z2000,
  Kakadu, and OpenJPEG. The 9/7 variants (19x23, 47x33, 5x7, 3x3) are within
  one LSB of Kakadu and 6 to 15 samples of 7680 from OpenJPEG.
- Two tests that pinned the old refusal now pin the round trip, and the test
  oracle for the 9/7 kernels follows the same ISO descent. Tiny grids still
  needed `--no-tlm` past 256 tile-parts; see the next entry.

### Encoder Matrix Re-Decoded Through All Three References

- Documentation only. 24 `tiff-to-jp2` layouts on a 96x80 RGB source
  (untiled, 32x32 and 24x24 tiles, every progression order with its
  matching or no tile-part division, TLM, SOP/EPH, PPT, PPM with and without
  SOP/EPH, main- and tile-header POC, the full resilience style set, two
  explicit precinct sets, 16x16 blocks, zero levels, rate-targeted layers,
  16-bit, ISO-MQ) decode pixel-exactly through Kakadu 8.4.1 and OpenJPEG
  2.5.4. Grok 20.4.12 is exact on 22 of them; the two multi-tile PPM
  layouts it gets wrong (75 percent of samples) or, with SOP/EPH on a 3x3
  grid, never finishes. Grok 20.3.6 returns wrong pixels on the same files
  and on Kakadu's `kdu_makeppm` fixtures. Recorded in `reference_tools.md`;
  the older claim that Grok 20.3.6 was exact on a 16-tile PPM smoke is
  flagged as not reproduced.
- Four requests were refused by the encoder, all inside its documented
  envelope rather than new: 19x23 tiles at any level count
  (`canDecompose53Region`, the encoder-side rule the decoder dropped),
  BYPASS on a multi-tile grid, no MCT on a multi-tile grid, and grayscale or
  RGBA on a multi-tile grid (the planar encoder is single-tile). One CLI
  reminder: the multi-tile default is `--tile-parts R`, which only RPCL may
  carry, so another progression order needs `--tile-parts none` or its own
  division.

### Tile Grids Beyond Isot's Reach Are Refused

- A first fuzz campaign over the committed fixtures: `tools/fuzz_fixtures.py`
  applies bit flips, truncation, zeroed runs, and byte insertion to every
  committed JP2 and raw codestream and runs the CLI decoders on each mutant
  (seed 1, 20 mutations per file, 102 fixtures, 2039 runs). A clean error is
  the expected outcome; a panic, a crash, or a hang is a finding.
- One finding. A 20-bit fixture with `Xsiz` flipped to 2^31 + 16 and `Ysiz`
  to 2^30 + 16 over 16x16 tiles describes a 2^53-tile grid, and the metadata
  reader walked it: a `u32` tile index compared against the `u64` tile count
  never got there, and `j2k-to-zraw` ran until killed. `Isot` is sixteen
  bits (ISO A.4.2), so no codestream can address more than 65535 tiles;
  `tile_grid.Grid.init` now refuses a larger grid, which keeps every
  per-tile walk finite. The mutant fails in under a second with
  `InvalidCodestream`. The unit test fails on the previous commit.
- Everything else held: 2038 mutants returned an error or decoded, none
  panicked. The script is committed so later seeds can be run as a gate; a
  second campaign after the fix (seed 2, 40 mutations per file, 4080 runs)
  found nothing.

### Grok's Under-Shifted ROI Pinned As Fail-Closed

- A sweep of 21 Grok 20.4.12-produced layouts through `decode-temp-jp2`
  matched Kakadu and Grok exactly on every reversible file and within one
  LSB on the lossy ones. The one miss was `-R c=0,U=6`: an ROI shift below
  the background's bit-plane count, which Kakadu refuses to write and which
  no decoder reconstructs consistently. With RCT the complete decode fails
  closed in the inverse RCT; without MCT z2000 equals Kakadu exactly.
  Committed as the fail-closed entry `grok-roi-shift-below-bitplanes` and
  recorded in `reference_tools.md`.

### Grok 20.4.12 Re-Measured

- Documentation only. The Grok findings in `reference_tools.md` were
  re-measured on the same files with Grok 20.4.12: the dense LRCP-to-RPCL
  POC misdecode and the collapsed-resolution misdecode are fixed (the latter
  was recorded as "does not decode"; 20.3.6 in fact exits 0 with wrong
  pixels), tiled 9/7 reconstruction improves from 29 LSB to one or two but
  still differs from Kakadu on nearly half the samples, and the refusal of
  JP2-wrapped subsampled sRGB and the subsampled POC raster disagreement are
  unchanged. Committed fixtures keep their 20.3.6 provenance.

### Gray+Alpha JP2s From Kakadu Decode

- The queue item from the previous entry, now fixed. `kdu_compress` writes
  a gray+alpha JP2 with `cdef` entries (0, colour, Asoc 0) and (1, opacity,
  Asoc 0). The reader required a colour channel's association to be its own
  index plus one and rejected the file as an unsupported profile at every
  depth. ISO I.5.3.6 permits Asoc 0, "the whole image", for a colour channel,
  and with a single colour channel it says the same thing.
- The reader now accepts Asoc 0 for the colour channel of a gray+alpha
  layout only; RGB(A) colour channels still have to name their colour, since
  three channels all "associated with the whole image" would be ambiguous.
- Kakadu gray+alpha JP2s at 8 and 12 bits, with associated and unassociated
  alpha, decode pixel identical to `kdu_expand`. `kakadu-12bit-gray-alpha-tiles`
  is a new corpus entry with Kakadu PGX at full resolution and reduction 1;
  the unit test fails on the previous commit.

### JP2 Reader And TIFF Writer Take Depths Between 8 And 16 Bits

- A sweep of less common `kdu_compress` and `opj_compress` settings (derived
  quantization, guard bits, zero levels, 4x4 blocks, twelve layers, tile-part
  and TLM combinations, 16-bit lossy) decoded everything within one LSB. The
  one miss was a 12-bit grayscale JP2, which `decode-temp-jp2` refused as an
  unsupported colour space: the JP2 reader took only 8- and 16-bit components,
  although the codestream decoder handles 1..16 and the same bytes decoded raw.
  Twelve- and ten-bit grayscale is common scanner and medical output.
- The reader now accepts any uniform `ihdr` depth of 1..16 bits for the
  grayscale, RGB, gray+alpha, and RGBA layouts. Mixed `BPCC` depths stay at
  8/16, as does the sYCC conversion.
- The TIFF writers (whole-image and streaming, gray, RGB, and alpha) write
  depths other than 8 and 16 as packed samples: `BitsPerSample` = N,
  MSB-first, each row padded to a byte boundary, which is what libtiff and
  `kdu_expand` produce. Samples past the depth's range fail closed.
- Measured against Kakadu 8.4.1 TIFFs: 12-bit gray (single tile and eight
  layers), 10-bit gray tiles, 12-bit RGB with RCT, and 12-bit RGBA are pixel
  identical; 12-bit lossy gray and RGB are within one LSB at 12 bits; a tile
  selection and a two-layer prefix are exact. OpenJPEG 2.5.4 decodes the
  reversible files identically.
- Four corpus entries carry Kakadu PGX at full resolution and reduction 1:
  `kakadu-12bit-gray`, `kakadu-10bit-gray-tiles`, `kakadu-12bit-rgb-rct-tiles`
  (exact), and `kakadu-12bit-gray-97-tiles` (one LSB). A unit test pins the
  packed row layout byte for byte and the reader's 10-bit metadata; both fail
  on the previous commit.
- Found and recorded, not fixed: Kakadu's gray+alpha JP2s fail at any depth,
  not because of the depth but because `kdu_compress` writes the single
  colour channel's `cdef` association as 0 (the whole image) where the reader
  requires 1. ISO I.5.3.6 allows 0 there. Queued as 5e.

### Irreversible ROI Components Use The Per-Block Midpoint Rule

- The queue item from the previous entry, now fixed. Components with an ROI
  Maxshift were excluded from the per-block midpoint rule on the assumption
  that the shift reshapes which bitplane a coefficient's bits land in. It
  does, but the exclusion meant every ROI coefficient took the dequantizer's
  `+ 0.5` on top of the midpoint T1 had already placed, the same double count
  the rule was introduced to remove. The Kakadu ICT ROI stream reconstructed
  2 LSB from both references.
- ROI components now use the same per-block rule. For background coefficients
  it is exact as before. For ROI coefficients the shift-down (ISO E.3.3)
  floors away T1's midpoint whenever the block stopped at or below the shift
  plane, so "remove" leaves them at the bottom of their interval, which is
  OpenJPEG's reconstruction too; above the shift plane T1's midpoint survives
  the shift as an integer and the removal is exact.
- Measured on that stream: z2000 is now within one LSB of both references,
  differing from Kakadu on 2500 of 7680 samples (Kakadu and OpenJPEG differ
  on 2497) and from OpenJPEG on 144. `kakadu-roi-ict-tiles` is a new corpus
  entry bounded against Kakadu PGX at full resolution and reduction 1; the
  unit test fails on the previous commit.

### JP2 Audit Accepts RGN

- The wrapper audit refused every `RGN` marker as an unsupported profile,
  in the main header and in tile-part headers alike, although RGN is legal
  in both (ISO A.6.3) and the codestream decoder already applied the
  Maxshift. Any ROI JP2 from OpenJPEG or Kakadu failed `decode-temp-jp2`
  while the same codestream decoded raw. Found by a `decode-temp-jp2` sweep
  over common `opj_compress` layouts, where it was one of two misses.
- The audit now validates the segment (length, component index, Maxshift
  style) where the other main-header segments are validated, and again in
  the first tile-part header next to POC.
- Two corpus entries, both exact against Kakadu PGX at full resolution and
  reduction 1: `kakadu-roi-gray-tiles` (main-header RGN, shift 12) and
  `openjpeg-roi-rct-tiles` (RCT, RGN on component 0, shift 5), and OpenJPEG
  decodes both files identically. Four more Kakadu ROI JP2s (RCT with two
  layers, RGBA at an odd origin, and ICT at `-rate 2`) decode; the reversible
  ones are exact. The unit test mutates the RGN fields and fails on the
  previous commit.
- Recorded, not fixed: the irreversible ICT ROI stream reconstructs 2 LSB
  from both Kakadu and OpenJPEG, which agree with each other within one.
  PSNR against the source is 26.31 dB for all three. Queued below the
  empty-resolution work.

### OpenJPEG's Overlapping POC Pinned As Fail-Closed

- The sweep's other miss was not ours. `opj_compress` given two overlapping
  POC volumes (layer 0 of everything in LRCP, then everything in RPCL) writes
  25 packets per tile instead of 27: ISO B.12 skips packets an earlier volume
  already sent, and OpenJPEG skips two more. Re-encoding with `-SOP` counts
  225 markers where 9 tiles need 243. `kdu_expand` and `opj_decompress` decode
  the file silently; z2000 rejects each tile as incomplete, which is the
  existing truncation rule doing its job.
- Committed as the fail-closed entry `openjpeg-poc-overlap-missing-packets`.
  Non-overlapping schedules from the same command decode exactly through all
  three decoders, as does a Kakadu two-volume schedule.

### Irreversible RGBA Decodes

- `kdu_compress -rate` on an RGBA TIFF writes ICT over the colour channels
  and an independent alpha plane. Three gates rejected that file in turn: the
  JP2 COD audit (four components with MCT only for the reversible transform),
  the metadata profile (the same rule), and the planar decode paths (MCT with
  9/7 only in pre-ICT codestream-component mode). It was the last RGBA layout
  from the `decode-temp-jp2` sweep still failing closed.
- The irreversible planar decoder now takes an `apply_ict` flag. For the
  four-component layout in output-component mode it inverts the ICT over
  components 0..2 through a new planar `color.inverseIctIntoPlanes`, with the
  rounding and clamping of the interleaved inverse, and level-shifts alpha on
  its own. Single- and multi-tile grids and reduced decode go through the
  same path. Codestream-component mode still returns pre-ICT planes.
- `kakadu-rgba-ict-tiles` (13x11 tiles, three rate-allocated layers) is a
  new corpus entry bounded against Kakadu 8.4.1 PGX planes at full resolution
  and reduction 1, one LSB peak. The spread is the usual lossy one: z2000
  differs from Kakadu on 143/89/158/60 of 1920 samples per plane, Kakadu
  differs from OpenJPEG 2.5.4 on 143/87/157/60, and z2000 differs from
  OpenJPEG on 2/2/1/0. The unit test fails on the previous commit.
- Swept on a 96x80 RGBA stream at `-rate 3,6,12`: all five progression orders
  over 19x23 tiles at image origin (5,3), a single tile, `R` tile-parts, one-
  and two-layer prefixes, a region, and a tile selection all decode within one
  LSB of `kdu_expand`. There z2000 sits with OpenJPEG rather than Kakadu: on
  the LRCP stream Kakadu and OpenJPEG differ on 2362 of 7680 colour samples
  and z2000 differs from OpenJPEG on 11, with alpha identical.

### Reduced Decode Of Reversible RGBA

- The planar profile check refused resolution reduction for any MCT layout
  other than sampled three-component RCT, so reversible RGBA with RCT (the
  previous entry's layout) could be decoded only at full resolution. Nothing
  downstream needed the restriction: the reduced planes already went through
  the saturating RGBA inverse RCT. The check now admits reversible
  four-component RCT.
- `kakadu-rgba-rct-tiles` gained Kakadu PGX planes at reductions 1 and 2,
  all exact. The 96x80 odd-origin RGBA stream over 19x23 tiles is also exact
  against `kdu_expand -reduce 1` and `-reduce 2`, alpha included.

### Tiled RGBA Decodes Through The Planar Path

- `kdu_compress` applies RCT to the colour channels of an RGBA TIFF by default
  and leaves alpha independent. The planar decoder accepted that layout only
  on a single tile, so any tiled RGBA JP2 from Kakadu failed
  `decode-temp-jp2` with `UnsupportedPayload`. It was the one failure in a
  sweep of thirteen common `kdu_compress` JP2 layouts (RGB with and without
  YCC, reversible and irreversible, 16-bit, precincts, tile-parts, all
  `Cmodes`, SOP/EPH, grayscale).
- Multi-tile planar decode now admits reversible four-component RCT and
  inverts each tile on its own.
- A second, older defect surfaced on the same streams: a quality-layer prefix
  of RGBA failed with `SampleOutOfRange` on any tiling, because the RGBA
  inverse RCT did not saturate partial reconstructions the way the RGB one
  does. It now clamps whenever the decode is partial.
- Measured against Kakadu 8.4.1 on 48x40 and 96x80 RGBA: all five progression
  orders over 19x23 tiles at image origin (5,3), `R` tile-parts, one and two
  layer prefixes, a tile selection, and a region are exact, alpha included.
- `kakadu-rgba-rct-tiles` (13x11 tiles, three layers) is a new corpus entry
  with exact Kakadu PGX planes. The unit test also pins the one-layer prefix
  against Kakadu's single-threaded decode, and fails on the previous commit.
- Still closed, and queued: irreversible RGBA (ICT plus alpha) and reduced
  RGBA decode.

### Truncated Odd-Origin 5/3 Lines No Longer Crash

- A one-sample 5/3 line at an odd origin holds a single high-pass
  coefficient, reconstructed as Y/2 (ISO F.3.7). The decoder divided exactly,
  because a complete stream always carries an even value there. A
  quality-layer prefix does not. On such a tile grid, `--layers N` below the
  full count hit a Debug-build panic in the planar path (undefined behaviour in
  release builds) and made the native path reject the stream with
  `CoefficientOverflow`.
- Both paths now floor the halving. The rounding is not arbitrary: Kakadu
  8.4.1 floors and OpenJPEG 2.5.4 truncates toward zero, and that one choice
  accounts for *all* of the difference between the two references on the new
  fixture (24 samples at two layers, 94 at three). With floor, z2000 matches
  Kakadu's single-threaded output exactly; with truncation it matched
  OpenJPEG exactly.
- `kakadu-odd-origin-layers` (48x40 grayscale on 19x23 tiles at image origin
  (5,3), four layers) carries Kakadu PGX references at two and three layers.
  The unit test fails on the previous commit.
- Found while sweeping `decode-temp-jp2`: a layer-limited decode of a tiled
  RGBA stream crashed first, and a three-component no-MCT stream on the same
  grid crashed the same way. `kdu_expand` itself segfaulted intermittently on those streams unless
  run single-threaded, now noted in `reference_tools.md`.

### Planar Multi-Tile Decode In Every Progression Order

- The planar decoder rejected every multi-tile no-MCT stream that was not
  RPCL, at any resolution. That included the simplest foreign input there is:
  a tiled grayscale JP2 straight out of `kdu_compress`, whose default
  progression is LRCP, failed `decode-temp-jp2` with `UnsupportedPayload`.
  The native decoder (`j2k-to-pgx`, `j2k-to-zraw`) already decoded the same
  streams.
- The restriction was stale. The multi-tile catalog reader normalizes every
  tile to RPCL order before reconstruction, whatever the progression order or
  POC schedule, so the planar path only had to stop refusing. Two gates were
  removed: one in the shared planar profile check, one in the multi-tile sink.
  Sampled RCT, which already bypassed both, is unchanged.
- Measured before committing: 17 Kakadu streams (reversible and irreversible
  96x80 no-MCT in all five orders over 19x23 tiles at a shifted origin,
  components subsampled by {2,2} and {2,1} in all five orders, a two-record POC
  schedule, and `L` tile-parts) decode through the planar API identically to
  the native decoder, sample for sample, at reductions 0, 1, and 2. Two
  reversible Kakadu LRCP JP2s (grayscale and three-component) now decode
  through `decode-temp-jp2` to TIFFs equal to their sources.
- Two corpus entries pin the change with Kakadu PGX references at full
  resolution and reduction 1, both exact: `kakadu-tiled-gray-lrcp` (a JP2) and
  `kakadu-subsampled-cprl` (three components sampled {1,1}, {2,2}, {2,1} at
  image origin (3,1)). Both fail with `UnsupportedPayload` on the previous
  commit. A unit test also checks planar against native on two committed LRCP
  fixtures, one reversible and one irreversible.

### Reduced Decode Skips Tiles With No Samples Left

- The gap recorded in the previous entry, now fixed. A stream whose tile grid
  leaves a one-sample edge column was rejected by every multi-tile decode path
  (native, RCT, ICT) as soon as two DWT levels were discarded. That column's
  tiles have nothing left at that resolution, and coefficient reconstruction
  refused an empty span deep inside `fillStrictComponentCoefficientsFromBlockCatalog`.
- `StrictTileDecodeWindow` now carries the reduction. A tile whose reference
  rectangle shrinks to nothing is treated like an unselected tile: every
  header is still validated, but it is never decoded. The decoded-tile count
  reported through `DecodeTimings` follows the same rule, and a selection that
  keeps no tile at all is still rejected.
- Verified against OpenJPEG 2.5.4 at reductions 0 to 3 on a 96x80 stream:
  reversible no-MCT and RCT are exact, and irreversible no-MCT and ICT are
  within one LSB (at most 21 of 23,040 samples differ).
- A correction to the previous entry's queue note, which said Kakadu 8.4.1
  decodes these streams. It does not: `kdu_expand` exits 127 with empty output
  at `-reduce 2` and `-reduce 3`. That claim had not been checked; it came from
  an earlier probe that never tested the exit status. The committed references
  are therefore OpenJPEG's.
- Why the first reproduction attempts did not fail: Kakadu's `Sorigin` and
  `Stiles` are `{y,x}`, not `{x,y}`. The failing stream's one-sample column only
  appeared with the axes read that way. The committed fixture,
  `kakadu-reduced-edge-column` (plus an RCT twin with an OpenJPEG RGB
  reference), fails on the previous commit at reductions 2 and 3 and passes
  now.

### Native Decode Of Irreversible 9/7

- A bit-depth sweep found that the raw-codestream commands could not decode any
  irreversible stream at all. `j2k-to-pgx` and `j2k-to-zraw` go through the
  native decoder, which accepted only reversible 5/3, so even a single
  grayscale 9/7 plane was rejected as an unsupported payload. The only way to
  decode irreversible data was the JP2-to-TIFF path or the planar library API.
- The native decoder now has an irreversible path. A shared helper runs the
  inverse DWT for one component: the checked integer 5/3 as before, or
  dequantization (with the per-block midpoint rule) followed by the float 9/7
  synthesis, rounded and clamped to the component range. Single-tile and
  multi-tile native decode both use it, including at reduced resolution and
  with per-tile COD/QCD overrides. Components wider than 24 bits stay
  unsupported, because f32 synthesis carries only 24 significant bits.
- Sweep results against `kdu_expand`, one component at a time from Kakadu raw
  input: all 24 reversible streams (depths 1..16, signed and unsigned) are
  lossless-exact, and all 24 irreversible ones are within one LSB. A
  three-component 96x80 stream is within one LSB at full resolution and
  reductions 1 and 2, untiled and on a 32x32 grid; on 23x19 tiles at image
  origin (5,3) it is within one LSB at reductions 0 and 1, and reduction 2
  hits the pre-existing gap below.
- Two fixtures carry PGX references from Kakadu 8.4.1: a signed 12-bit plane at
  full resolution and reduction 1, and a three-component 13x11-tile stream at
  image origin (5,3) with three rate-allocated layers. Kakadu, OpenJPEG 2.5.4,
  and z2000 agree on the second one exactly.
- Found and recorded, not fixed: resolution reduction rejects a stream in which
  an edge tile collapses to an empty *reduced* region (`reducedGridLength`).
  This happens with reversible and irreversible streams alike and predates this
  change. It belongs with the empty-resolution work.
- A harness pitfall worth knowing: OpenJPEG 2.5.4 misreads signed PGX *input*
  (`PG ML -8 ...` came back as signed 7-bit, `-4` as unsigned 13-bit). Its
  output is fine, but signed sources for sweeps have to come through Kakadu's
  raw input instead.

### Irreversible Midpoint Offset Counted Once

- The 2-3 LSB drift on small irreversible 9/7 tiles, recorded last round as
  "precision in the mirrored boundary terms", was a real reconstruction defect,
  and that earlier diagnosis was wrong. It is corrected here.
- How it was ruled out: the float synthesis was compared against an
  independent implementation of ISO F.3.7/F.3.8 with periodic symmetric
  extension, for every span length 1..10 in 1D and every tile shape up to 17x17
  in 2D, at both origin parities. The largest difference was 4e-4, so the
  wavelet was exact and the error had to come from the coefficients.
- The cause: T1 already reconstructs a coefficient last decoded at bitplane
  p >= 1 at the midpoint of its interval, `m * 2^p + 2^(p-1)`. At bitplane zero
  that half step is fractional, so dequantization adds it as `+ 0.5` — but it
  added it to *every* non-zero coefficient, counting the offset twice for any
  code block whose coding passes stop before the end of bitplane zero. On the
  3x2-tile stream that exposed it, 1586 of 1826 blocks stop early. The error is
  proportional to the quantization step, which is why `Qstep=0.0005` hid it and
  default steps did not, and ICT amplifies it in the blue channel.
- The fix derives, from each block's last coding pass, which coefficients
  actually reached bitplane zero. After refinement or cleanup at plane zero,
  every non-zero coefficient did. After significance propagation at plane zero,
  only the newly significant ones did, and those have magnitude exactly one.
  If the block stopped at a higher plane, none did. The offset is removed where
  it was not earned. Components with ROI maxshift keep the uniform rule.
- Effect, measured against the references: every cell of the 49-stream
  tile-size map is now within one LSB (the worst was 3). On the stream that
  exposed it, z2000 differs from OpenJPEG 2.5.4 on 3 of 3072 samples, down from
  613. Existing independent fixtures moved closer too. The Grok-encoded 9/7
  fixture now decodes byte-identically to OpenJPEG (411 differences before).
  The truncated OpenJPEG fixture differs from OpenJPEG on 7 samples (101
  before). The Kakadu one-guard-bit fixture differs on 9 (300 before). Their
  pinned hashes and error bounds were updated and tightened.
- Committed: `kakadu-97-small-tiles-ict` with OpenJPEG's decode as a reference
  raster. Its test asserts a peak difference of one LSB against that raster.

### TLM Past 4096 Tile-Parts

- The last fixed bound left in the JP2 container audit after tile counts were
  lifted. `TLM` entries scale with tile-parts, not tiles, and Kakadu pads each
  tile to a fixed `TNsot`: 1024 one-pixel tiles with five resolution parts
  already carry 5120 entries, which the audit held in a fixed 4096-entry array
  and refused as an unsupported profile. The strict codestream reader never had
  that bound — the same codestream decodes unwrapped.
- The entries are now collected into allocated lists. Every `Psot` is still
  reconciled against its `TLM` entry: flipping one bit of the last `Ptlm` in the
  5120-part fixture is rejected.
- Committed fixture: `kakadu-tlm-5120-tileparts` (1024 tiles x 5 parts, one
  TLM segment). A 15360-part `R|C` variant with two TLM segments also decodes.
  Kakadu 8.4.1 and OpenJPEG 2.5.4 reproduce the raster exactly.
- With this, the container audit has no fixed-capacity per-tile or per-part
  state left; its bounds are what `SOT` and `TLM` themselves can express.

### Tile Counts Past 256

- The JP2 container audit kept its per-tile state in fixed 256-entry arrays and
  rejected any larger grid outright, so a 32x32 image on a 1x1 tile grid — 1024
  tiles — was refused as an unsupported profile even though the strict
  codestream reader decoded the same bytes unwrapped.
- `parseInfo` and `extractCodestream` now take an allocator, threaded down to
  the tile-part sequence audit, which allocates its per-tile state. The wrapper
  bounds tile counts the same way `SOT` does, at 65535. This is a breaking
  change to two public functions; every other JP2 entry point already took an
  allocator.
- The tile-shape sweep that found this now decodes all 120 of its streams, up
  from 108: the twelve rejections were all the 1x1 grid. A 1024-tile fixture is
  committed and pins the raster; the geometry checks are unchanged, and a zero
  tile dimension is still rejected.
- One bound remains and is deliberate: a stream that also carries `TLM` is
  still limited to `max_tlm_entries` (4096) tile-parts, which is the tighter
  constraint only for very large grids.

### Tile-Shape Sweep: Two Gaps Recorded

- A 120-stream sweep over tile shapes from 1x1 to 13x13, crossed with image
  origin 0 and (3,7), both transforms, and one to three decomposition levels,
  plus a 49-stream height-by-width map of irreversible 9/7. 95 of the 120 are
  exact or within one LSB. The two misses are recorded rather than fixed,
  because one of them is a design choice and the other is a precision question
  rather than a defect.
- **The JP2 container audit caps tile counts at 256**, so a 32x32 image tiled
  1x1 (1024 tiles) is refused as an unsupported profile. The strict codestream
  reader has no such bound — the same stream as a raw codestream decodes
  cleanly, so only the wrapper is in the way. Lifting it means choosing between
  threading an allocator through `parseInfo`/`extractCodestream` (clean, about
  300 call sites in tests), raising the fixed bound, or skipping the deep
  tile-part audit above the bound and letting the strict reader carry it.
- **Irreversible 9/7 drifts to 2-3 LSB when both tile dimensions are small**,
  where Kakadu 8.4.1 and OpenJPEG 2.5.4 hold to one LSB against each other. The
  difference is diffuse, not structural: on a 2x3 tiling, 5 samples of 3072
  exceed one LSB (four at 2, one at 3), while 664 differ by exactly one against
  Kakadu where the two references differ on 163. Long spans in either axis are
  unaffected, so this is precision in the mirrored boundary terms rather than a
  wrong rule.
- Both are written up in [`reference_tools.md`](reference_tools.md) under a new
  "Known Divergences From The References" section, so they are not rediscovered
  as new findings later.

### Irreversible 9/7 Short And Collapsed Spans

- Two defects in the float synthesis, found while extending the empty-resolution
  work to 9/7 and both larger than that work: they need no tile-grid origin
  offset at all. `Stiles={32,3}` on an ordinary grid puts every tile that starts
  at an odd column into both cases at two decomposition levels, and Kakadu
  8.4.1 decodes those streams fine.
  1. **The descent stopped at a collapse**, exactly as the reversible path used
     to, rejecting the stream with `InvalidDimensions`. It now descends every
     signalled level and treats an empty region as a no-op (ISO F.3.8).
  2. **A one-sample span at an odd origin was passed through unchanged**
     instead of halved. That lone sample is a high-pass coefficient, and ISO
     F.3.7 gives it `X(i0) = Y(i0)/2`; the reversible path already did this.
- The second one was caught by measurement, not by the first fix landing:
  relaxing the descent alone made the streams decode with a peak error of 81
  LSB against Kakadu, where Kakadu and OpenJPEG agree to within one. Committing
  that would have traded a clean rejection for silently wrong pixels. With both
  fixes the whole 27-stream tile-width/level sweep is within one LSB.
- Two fixtures are committed, both lossy, so their hashes pin z2000's own
  deterministic output and their oracles record the measured spread: on the
  narrow-tile stream z2000 differs from Kakadu on 198 of 3072 samples and from
  OpenJPEG on 9, while Kakadu and OpenJPEG differ from each other on 198 — all
  at one LSB.

### Reference Tool Behaviour Collected In One Place

- Observations about Kakadu, OpenJPEG, and Grok had accumulated one sentence at
  a time through this changelog, where they are hard to find when a later sweep
  hits the same wall. [`reference_tools.md`](reference_tools.md) collects them:
  what the producers cannot emit, the legal layout choices they differ on, the
  defects and self-inconsistencies recorded rather than worked around, the
  measured lossy reconstruction spread, and every sweep run with what it found.
  The changelog stays the chronological record; the new file is the lookup
  table, and the documentation update rule now names it.
- One new measurement while assembling it: a fourteen-stream sweep over the
  collapsing tile-grid geometry crossed with reversible/irreversible, MCT/no
  MCT, two to four decomposition levels, and subsampling. Every reversible
  variant decodes, including subsampled and four levels; every **irreversible
  9/7** variant fails with `InvalidDimensions`, so the float synthesis still
  needs the descent change the 5/3 path received. That replaces an "untested"
  note in the queue with a measured one.

### Empty Resolutions Decode

- Last of the five layers: the decode geometry gate no longer requires every
  tile to survive `levels` decompositions with a non-empty region. Only a
  degenerate tile rectangle is malformed. `canDecompose53Region` stays as the
  encoder-side rule, where z2000 simply chooses not to emit such tiles.
- The stream that started this work — a 32x32 image at reference-grid origin
  (3,5) whose tile grid starts at (1,2), leaving a two-pixel-wide edge column
  whose lowest resolution is empty in one axis — now decodes to the lossless
  source raster, identically at one and eight threads, and its corpus entry
  moves from `fail_closed` to `decode_pass`. A fifteen-stream sweep over image
  origin, tile-grid origin, and zero to two decomposition levels decodes
  exactly; a 108-part `R|L|C` variant of the same geometry does too.
- Emptiness had to be carried consistently by four things that all index by
  level: the subband list keeps its empty bands, the packet plan gives the
  resolution no precincts and no packets, the component plan stops demanding
  precincts of it, and the inverse 5/3 descends through it as a no-op. T2
  packet-header parsing and tag trees needed nothing — measurement, not
  assumption, put the remaining work in the wavelet rather than in T2.
- The malformed case is still pinned: pushing the tile-grid origin past the
  image origin, so the first tile column contains nothing, is rejected.

### Inverse 5/3 Descends Every Signalled Level

- Layer four of five in dependency order, and the last one before the gate.
  The origin-aware inverse 5/3 descent stopped as soon as a low-pass span
  collapsed, and rejected a zero-size span outright. ISO F.3.8 makes 2D_SR a
  no-op on an empty region, and the band list and packet plan already carry
  those levels, so stopping short left all three disagreeing about level
  indices.
- Both the plain and the range-checked variants now descend every signalled
  level and skip an empty region rather than failing on it. Tests pin the
  descent arithmetic for the corner tile at each reduction — 2x3 at (33,34),
  1x2 at (17,17), and the collapsed 0x1 — and keep rejecting a reduction past
  the signalled level count.
- With the geometry gate opened locally, the whole stream now decodes to the
  lossless source raster. That gate is layer five and lands next.

### Component Plans Accept Empty Resolutions

- Layer three of five, and a small one: `StrictComponentPacketPlans` and
  `validateComponentPacketTopology` both required every resolution to have
  precincts. An empty resolution has none by construction, so the requirement
  now applies only to non-empty ones.
- Its own effect is invisible while the geometry gate of layer one still
  rejects these streams, so it was verified by opening that gate locally: with
  layers two through four in place the failure moves past this check *and past
  T2 packet-header parsing altogether*, landing in the inverse 5/3 synthesis.
  Tag trees and packet headers already cope with zero-block bands, which makes
  the remaining layer narrower than the queue entry assumed.

### Empty Resolutions Carry No Precincts

- Layer two of five. `packet_plan.rpclTileRegion` rejected a resolution whose
  region is empty in either axis; ISO B.6 gives such a resolution no precincts
  and therefore no packets. It now records a zero-size resolution with zero
  precincts and zero packets, and `validateResolution` accepts exactly that
  shape rather than assuming every resolution is non-empty.
- A tile that is empty outright is still malformed — only a collapsed
  *resolution* of a non-empty tile is legal.
- Tests pin the corner-tile plan directly: three resolutions, the lowest with
  no packets, six packets in total, and both position-ordered progressions
  agreeing on that total so no ordering emits a phantom packet for the empty
  resolution.

### Empty Subbands Stay In The Band List

- First of the five layers behind empty resolutions, taken bottom-up so each
  one is verifiable on its own; the geometry gate that rejects these streams
  opens last.
- `subband.makeBandsForRegion` used to stop decomposing as soon as a region
  collapsed in one axis, and `appendBand` dropped any empty band. Both were
  silent: a truncated list makes `dwtLevelsFromBands`, which is
  `(len - 1) / 3`, report fewer levels than the codestream signals, and a
  dropped band shifts every later band onto the wrong `QCD`/`QCC` entry.
- The list is now always `1 + 3 * levels` bands. ISO B.5 defines a collapsed
  decomposition's subbands as empty spans rather than as absent, so band
  position maps directly onto the quantization band order and onto the
  resolutions the codestream declares. Code-block partitioning already yields
  nothing for a zero-size band, so no consumer changed.
- Tests pin the geometry directly: the two-pixel-wide corner tile that started
  this work resolves to an empty level-2 LL, 1x1 HL and HH, an empty LH, and
  the level-1 bands over the 2x3 region; and a region already collapsed to one
  sample keeps decomposing into empty detail bands. The full suite and corpus
  are unchanged by the switch.

### Tile-Grid Origins Pinned, Empty Resolutions Scoped

- Tile grids anchored away from the reference-grid origin decode; that was
  never the problem. A committed pair differs only in where the tile grid
  starts: anchored at the image origin it decodes to the source raster,
  anchored elsewhere it cuts a two-pixel-wide edge column whose lowest
  resolution is empty in one axis at two decomposition levels. The same
  geometry decodes at zero and one level, so the trigger is precisely the
  collapse, not the origin.
- That second stream stays fail-closed and is committed as such, with the
  boundary recorded rather than described: Kakadu 8.4.1 and OpenJPEG 2.5.4
  decode it, Grok 20.3.6 does not, and empty resolutions and subbands are legal
  under ISO B.5/B.6.
- Carrying empty spans was explored far enough to size it honestly, and the
  work is layered rather than local. Relaxing the decode geometry guard moves
  the failure into the packet plan; teaching `rpclTileRegion` that an empty
  resolution has no precincts and no packets moves it into the per-component
  plan check; relaxing that moves it into T2 packet-header parsing. The reason
  it lands there is that `subband.appendBand` drops empty bands from the list
  entirely, which silently shifts every later band's index — so band lists have
  to keep empty entries and every consumer (quantization lookup, nominal
  bitplanes, code-block enumeration, tag trees, synthesis) has to skip them
  deliberately. That exploration is not in this commit; the queue entry now
  names the five layers instead of the symptom.

### Arithmetic Bypass Across Quality Layers And Truncated Blocks

- Two independent defects in the same feature, both found by the tile-part
  sweep and both making `Cmodes=BYPASS` unusable outside one narrow
  configuration.
- **Segments spanning quality layers.** With BYPASS and no RESTART a terminated
  codeword segment covers two or three coding passes (ISO D.6), so it can
  straddle a layer boundary. ISO B.10.7 then has the packet signal one partial
  length per contribution rather than one length per terminated segment, and
  the T1 bypass decoder wants the latter — so anything above `Clayers=1` failed
  with `InvalidBlock`. Those partial lengths are now folded back together while
  the block is assembled, with the piece count checked against the termination
  pattern rather than trusted.
- **Truncated blocks.** Both bypass decoders required a block to carry *every*
  coding pass. Rate allocation truncates blocks to a prefix, so every
  irreversible bypass stream was rejected outright, RESTART or not. Only an
  overlong pass count is malformed now; the segmentation is computed from the
  passes actually present.
- Together these cover `Cmodes=BYPASS` at 1, 2, 4, 6, and 8 layers, reversible
  and irreversible, tiled and untiled, from Kakadu 8.4.1, OpenJPEG 2.5.4
  (`-M 1`), and Grok 20.3.6 — plus the whole `Cmodes` matrix crossed with
  tile-part divisions. Three fixtures are committed.
- The lossy fixture is pinned on z2000's own deterministic output, with the
  reference spread measured rather than asserted: z2000 differs from Kakadu on
  209 of 3072 samples and from OpenJPEG on 3, while Kakadu and OpenJPEG differ
  from each other on 211 — all at a peak error of one LSB.
- Why this was invisible: the pinned all-six-style-bits fixture sets RESTART,
  which terminates every coding pass and so never produces a multi-pass
  segment, and it is lossless, so no block is truncated.

### Tile-Part Division Sweep

- A systematic sweep over Kakadu's tile-part machinery: every `ORGtparts`
  value and combination (`R`, `L`, `C`, `R|L`, `R|C`, `L|C`, `R|L|C`) against
  all five progression orders, on a single tile and on a 2x2 grid, with and
  without `ORGgen_tlm`, then every combined-division stream repacked three ways
  (`kdu_makeppm`, `kdu_makeppm -ppt`, `kdu_maketlm`). 160 streams; 159 decode
  to the same raster. `ORGtparts=P` is not a Kakadu option at all — only `R`,
  `L`, and `C` are — so position tile-parts stay covered by z2000's own writer.
- The one rejection was a genuine gate. The single-tile PLT path accepted only
  two divisions — exactly one part, or exactly one part per resolution — and
  rejected everything else as an unsupported payload, while the multi-tile
  reader had already generalized to plain packet accounting. It now accepts any
  division whose per-part PLT counts land exactly on the tile's packet plan.
- A fourth producer disagreement, and the first Kakadu-versus-Kakadu one:
  `kdu_compress ORGgen_plt=yes ORGtparts=R|L|C` on a single tile writes 27
  tile-parts whose PLTs each sum exactly to their own SOD body, and Kakadu's
  own `kdu_expand` refuses to read it back, reporting that it ran out of packet
  length information. OpenJPEG 2.5.4, Grok 20.3.6, and z2000 all reconstruct
  the raster. It is committed as a decode entry with that oracle recorded.
- A second sweep over precincts, image and tile-grid origins, `Cmodes`, and POC
  crossed with the same divisions found two further gaps, recorded in the queue
  rather than fixed here:
  - **Arithmetic bypass with more than one quality layer** fails with
    `InvalidBlock`. `Cmodes=BYPASS` alone decodes at `Clayers=1` and fails at
    `Clayers=2`; adding `RESTART` makes every layer count decode, because each
    coding pass is then its own terminated segment. The T1 bypass decoder
    requires one signalled length per terminated codeword segment, but a
    segment that spans a layer boundary is signalled as one partial length per
    packet (ISO B.10.7), so the counts disagree. The previously pinned
    all-six-style-bits fixture includes `RESTART`, which is why this was not
    visible.
  - **A tile-grid origin offset that produces a narrow edge tile** is rejected
    by the reversible 5/3 decomposition guard: `Sorigin={3,5}
    Stile_origin={1,2}` with 16x16 tiles leaves a two-pixel-wide tile column
    that cannot be decomposed at two levels. Kakadu and OpenJPEG decode it;
    Grok fails on it too.

### Single-Tile Multipart Streams

- `kdu_compress ORGtparts=R` on a single tile writes three resolution
  tile-parts and leaves `TNsot` zero until the last one, which ISO A.4.2 defines
  as "not signalled in this part". The single-tile audit and the single-tile
  reader both required a count in every part, so **no single-tile multipart
  Kakadu stream was accepted at all** — a rule the multi-tile paths beside them
  had already dropped. Both now accept a deferred count and still reconcile any
  count that is signalled against the parts present and against the other
  parts' values.
- The tile-level PPT carry now also covers the single-tile catalog, in both its
  PLT-driven and PLT-less branches.
- Three fixtures are committed: the inline SOP/EPH baseline and its PPM and PPT
  repacks, all decoding to one raster that Kakadu 8.4.1, OpenJPEG 2.5.4, and
  Grok 20.3.6 agree on. The malformed case that pinned "unknown tile-part count"
  as unsupported is replaced by one that pins a signalled count contradicting a
  later part.

### General Multipart Packed Headers With A POC Schedule

- Thirty-six tile-parts across four tiles under a two-record POC schedule now
  decode in all three packet-header placements. Inline and PPM already worked;
  PPT did not.
- `kdu_makeppm -ppt` writes **four PPT segments for thirty-six tile-parts** —
  one in each tile's first part holding that whole tile's packed headers, and
  nothing in the eight parts that follow. The reader treated each part's PPT as
  covering only that part and ran off the end of the first part's body. A tile's
  PPT segments are now consumed as one byte stream across the tile's parts, each
  part stopping when its own SOD body runs out, with the stream required to be
  exhausted exactly when the tile ends. That subsumes the per-part layout, where
  a part's own PPT is exhausted by its own packets. PPM is unchanged: its `Nppm`
  group boundaries are explicit and are not carried.
- The headers are decoded rather than skipped — flipping one bit anywhere in the
  first tile's PPT payload is rejected; the test pins one such flip, and every
  single-bit flip over the first twenty payload bytes was rejected when the
  boundary was probed.
- Three fixtures are committed with their commands: the inline SOP/EPH baseline
  and its PPM and PPT repacks. All three decode to one raster that Kakadu 8.4.1,
  OpenJPEG 2.5.4, and Grok 20.3.6 agree on.
- Found while probing the same boundary: single-tile streams that leave `TNsot`
  zero until the last tile-part are rejected by the container audit, which is
  narrower than the multi-tile audit beside it (ISO A.4.2 permits the deferred
  count). `kdu_compress ORGtparts=R` on a single tile produces exactly that, so
  no single-tile multipart stream from Kakadu is currently accepted. Recorded in
  the queue rather than fixed here.

### Tile-Level PLT Accepted Alongside Per-Tile-Part PLT

- Grok with `-u R --plt` writes **one PLT in each tile's first tile-part listing
  the whole tile's packet lengths**, and none in the later parts; OpenJPEG and
  Kakadu write one PLT per tile-part covering only that part. Both layouts now
  decode. A PLT whose lengths sum past its own SOD body is split at the body
  boundary and the remainder carried to the tile's later parts, which must then
  carry no PLT of their own; the carry has to be exhausted exactly when the tile
  ends.
- Per-tile-part packet accounting is preserved either way, so nothing is traded
  away for the acceptance: every part is still framed packet-by-packet against
  the bytes actually present, and a length that does not add up is still
  rejected — the test grows one carried length by a byte and pins the rejection
  in both the JP2 audit and the strict reader. Splits that a zero-length entry
  would make ambiguous are rejected rather than guessed.
- `grok-tile-level-plt` moves from `fail_closed` to `decode_pass`; it decodes to
  the same raster as its PLT-less twin, which Kakadu 8.4.1, OpenJPEG 2.5.4, and
  Grok 20.3.6 all agree on.

### Producer-Diversity Sweep

- The foreign corpus is almost entirely Kakadu, so this sweep encoded the same
  raster with OpenJPEG 2.5.4 and Grok 20.3.6 across tile-part divisions
  (`R`/`L`/`C`), PLT, TLM, POC, and SOP/EPH. Every OpenJPEG variant and every
  Grok variant decodes and matches. Two are committed as the corpus's first
  non-Kakadu, non-CMYK decode entries.
- One of them needed the tile-level PLT work above; the sweep is what found it.
  This is the same pattern as the POC and PPT gates before it: independently
  emitted streams reveal rules that were narrow only because nothing but our own
  output had ever tested them.
- Neither OpenJPEG nor Grok can emit `PLM` — both offer only PLT and TLM — so
  the independently emitted PLM debt is blocked by tooling rather than by this
  project.

### PLT-Less PPT And Packed-Header Plus TLM

- `kdu_makeppm -ppt` writes per-tile-part PPT segments and strips PLT. The JP2
  audit rejected that outright as an unsupported profile, even though the strict
  reader already walks PLT-less packed headers — the same situation the audit
  explicitly allows for PLT-less inline and PPM parts. That one rule is removed;
  the raw-codestream path needed no change at all, which is how the gap was
  identified.
- Running `kdu_maketlm` over a packed stream produces the packed-header plus TLM
  combination that the docs had listed as fail-closed. It already decoded for
  PPM and now decodes for PPT as well.
- Three fixtures are committed with their commands: PLT-less PPT, PPM+TLM, and
  PPT+TLM, none carrying PLT. Each reconstructs the inline source's raster byte
  for byte at 1 and 8 threads, and the tests pin the absent PLT together with
  the expected packed-header and TLM marker mix.
- One existing malformed case changes error class rather than outcome.
  Re-labelling PLT bytes as PPT is still rejected, but now as
  `InvalidCodestream` — the remaining PLT accounting no longer frames the
  packets it claims to — instead of `UnsupportedProfile`, because a PLT-less PPT
  tile-part is a supported profile. The test records that distinction.

### Subsampled Multipart POC Decode

- The previous slice opened general multipart POC for common-grid components
  only; subsampled components with multiple tile-parts under a POC still failed
  closed behind their own guard. That guard is removed, and the same
  consecutive-slice model covers them without further change — the sampled
  packet scheduler already composed the sequence correctly.
- Two committed Kakadu raw codestreams pin it: 4:2:0 components under a
  two-record main-header POC, once with one tile-part per tile and once split
  into 36 resolution tile-parts. Both reconstruct the three committed source
  PGM planes sample for sample at 1 and 8 threads, so the oracle is the encoder
  input rather than another decoder's opinion. Kakadu 8.4.1 reconstructs the
  same planes; OpenJPEG 2.5.4 and Grok 20.3.6 produce output identical to their
  own decode of the one-part variant.
- Recorded reference-tool behaviour: Grok 20.3.6 refuses any **JP2-wrapped**
  subsampled stream whose `colr` box declares sRGB, including the
  already-committed 4:2:0 fixtures, on the grounds that sRGB mandates uniform
  sampling. These fixtures are therefore committed as raw codestreams so all
  three references can read them.
- The same empirical-evidence caveat applies as for the common-grid case: the
  semantics were derived from those decoders, not from ISO/IEC 15444-1 A.6.6.

### General Multipart POC Decode

- A POC composes one packet sequence per tile, and tile-parts only cut that
  sequence into consecutive runs. Decode previously required those cuts to
  align with a resolution, layer, component, or position grouping, through four
  progression-specific validators. That was a conservative shape assertion, not
  a functional requirement: the catalog reader already joins a tile's parts
  sequentially and rejects a non-consecutive first-packet index.
- Those validators are replaced by the invariant that actually holds,
  `validatePocTilePartCoverage`: the tile's parts together account for the
  composed sequence exactly. Per-part counts still come from PLT, PPM, or the
  deferred header walk. The four now-unused decode-side validators are removed;
  the encoder keeps its own, which assert the divisions it emits.
- POC is also accepted in any tile-part header rather than only the first, which
  Part 1 permits. Records from later parts append to the tile's schedule, and
  the coverage model then cuts it by tile-part.
- This covers common-grid components; subsampled components with multiple
  tile-parts under a POC still fail closed.
- Three independently produced Kakadu streams that previously failed closed now
  decode: 36 resolution tile-parts under a main-header POC, 28 layer tile-parts
  under one, and a tile whose second tile-part header carries its own POC. All
  three reconstruct the schedule-free fixture's raster byte for byte, at 1 and 8
  threads. Kakadu 8.4.1, OpenJPEG 2.5.4, and Grok 20.3.6 independently agree on
  that raster, so three decoders corroborate the schedule; a wrong packet order
  would not land near it. Their corpus entries move from fail-closed to
  decode-pass, taking the runner to 37 decode-pass entries.
- **Evidence caveat:** this was derived empirically against those decoders, not
  read out of ISO/IEC 15444-1. The consecutive-slice and append semantics match
  what three independent implementations produce and consume; they have not been
  checked against the standard's text for A.6.6.

### Pinned General Multipart POC Boundary

- Three independently produced Kakadu streams now pin where multipart POC
  stops: 36 resolution tile-parts under a main-header POC, 28 layer tile-parts
  under one, and a tile whose two tile-parts each carry their own POC so the
  second sits in a `TPsot=1` header. All three are committed as fail-closed
  corpus entries with their `kdu_compress` commands, so the boundary rests on
  real streams instead of prose.
- Investigating them found the boundary is deliberate and layered rather than
  an accidentally closed door. Opening the JP2 audit's tile-part POC placement
  check only moves the rejection to a second gate in the strict reader, and
  opening that moves it to `validatePocResolutionTilePartSequence` /
  `validatePocLayerTilePartSequence`, which are where the bounded one-part-per-
  tile schedule is actually enforced. Implementing the profile means deciding
  how a POC in a later tile-part continues the tile's packet sequence under
  ISO A.6.6, not removing checks.
- Worth recording for anyone probing this next: `jp2-info` accepts the two
  main-header POC multipart streams because it only summarizes the container
  and main header. Full decode rejects them. Container acceptance is not
  evidence that a profile decodes.

### Independently Emitted PPM+POC

- `kdu_compress Porder=...` writes a two-record main-header POC and
  `kdu_makeppm` then packs that stream's tile-part headers, so both the schedule
  and the packed framing come from Kakadu rather than from a repack by this test
  suite. That was the last packed-header combination resting only on
  deterministic self-repacks.
- The packed stream retains its POC marker and decodes identically to its inline
  source at 1 and 8 threads. It also reconstructs the same image as the
  schedule-free packed fixture, which is the property a progression change must
  have: POC reorders packets and nothing else.
- `kakadu-poc-sop-eph-multitile-inline.jp2` and
  `kakadu-native-ppm-poc-multitile.jp2` are committed with their commands; the
  corpus runner confirms both share the native hash of every other lossless
  fixture built from the same source raster.

### Independently Emitted PPM, And A kdu_makeppm Defect

- `kdu_makeppm` packs the tile-part packet headers of a SOP/EPH stream into a
  main-header PPM segment. Run on a four-tile Kakadu source it produced one
  segment with four `Nppm` groups, `Zppm = 0`, and SOP/EPH stripped. Every
  earlier multi-tile PPM case was a deterministic repack by this test suite, so
  this is the first multi-tile PPM framing an independent implementation wrote.
  It decodes identically to its inline source at 1 and 8 threads, and the corpus
  runner confirms both streams share one native hash.
- Recorded rather than worked around: **given a source carrying PLT,
  `kdu_makeppm` 8.4.1 removes the PLT segments but does not shrink each
  tile-part's `Psot`**, so every part overstates its length by exactly the bytes
  it dropped — 34 per part in the reproduced case. z2000 rejects that stream,
  which is correct; the JP2 tile-part sequence audit reconciles `Psot` before a
  codestream is handed out. The defective stream is committed as a fail-closed
  corpus entry so the behaviour stays pinned.
- Three fixtures are committed with their commands:
  `kakadu-sop-eph-multitile-inline.jp2`, `kakadu-native-ppm-multitile.jp2`, and
  `kakadu-makeppm-stale-psot.jp2`.

### Independently Emitted Alternate-Width TLM

- Kakadu ships `kdu_maketlm`, which writes a TLM into an existing codestream
  and picks the entry widths itself. Running it on the committed 4:2:0
  multi-tile fixture produced a stream with `ST=1`/`SP=0` — a one-byte tile
  index with two-byte lengths, which is not the layout z2000 emits. The source
  carries no TLM at all, so the marker is genuinely added rather than rewritten.
- That closes the TLM width sub-slice. Every earlier alternate-width case was
  produced by the test suite rewriting an existing marker over independent
  Kakadu packet bytes, which evidenced the parser but not that any other
  implementation writes those widths.
- `kakadu-native-tlm-st1.jp2` is committed with its `kdu_maketlm` command in the
  corpus manifest. Its decoded native hash is identical to the source fixture's,
  which is the property a length marker must have. Tests pin the `Stlm` widths,
  plane equality with the untouched source at 1 and 8 threads, and fail-closed
  handling of a corrupted entry length.

### Reachable Multi-Tile Uniform-Sampling Encode

- `encodeLosslessSampledPlanarWithOptions` rejected every all-1 sampling layout
  on the grounds that it "is just the planar profile". That premise only holds
  for one tile: `encodeLosslessPlanarWithOptions` is single-tile only, so a
  multi-tile layout on a common grid had no encoder at all and could not be
  produced. The guard now applies only to single-tile input, which keeps one
  spelling per layout while making the multi-tile one reachable.
- That closes the last evidence debt in the streaming item. A 61x47 stream over
  a 3x3 tile grid now exists for one and two components: it round-trips exactly
  at 1 and 8 threads, `decodeLosslessPlanarBandsToSink` splits it into three
  real tile-row bands at full resolution and reduction 1, and the conversion
  dispatch streams it end to end. Grayscale banded decode previously rode on the
  shared per-tile path without a stream of its own shape.
- Independent evidence: Kakadu 8.4.1 `kdu_expand` reconstructs the
  one-component multi-tile stream exactly, sample for sample against the source
  plane. The two-component case is covered by z2000 round-trip only; OpenJPEG
  and Grok were not available in this environment.

### Testable Conversion Dispatch

- The JP2-to-TIFF conversion moved out of `main.zig` into `src/convert.zig`.
  `convert.jp2ToTiff` takes already-read bytes, an output path, decode options,
  and the sRGB flag, and returns the output geometry, phase timings, and whether
  the conversion streamed. The command layer keeps argument parsing, file
  reading, and reporting. `src/clock.zig` holds the monotonic timer both now
  need, instead of duplicating the platform-specific implementation.
- That makes the CLI branches directly testable. A new gate builds one JP2 per
  bounded layout — grayscale, gray+alpha, RGBA, and palette through the library
  wrappers, subsampled RGB from the committed Kakadu 4:2:0 multi-tile fixture
  because no z2000 wrapper produces a subsampled container — and drives the real
  dispatch across full, reduced, and region-selected options at 1 and 8 threads,
  reparsing each written file and checking its shape and image family.
- `Result.streamed` exists so that gate can assert what its name claims. Without
  it a layout that silently fell back to the whole-raster path would still have
  passed.
- The extraction is behaviour-neutral: 84 CLI comparisons across committed and
  freshly encoded fixtures, with and without `--threads` and `--timings`,
  produce byte-identical TIFF against a binary built from the previous commit.

### Streaming Palette-Expanded Conversion

- `jp2.Palette.expandSamples` factors the per-index lookup out of
  `Palette.expand`, so whole-image expansion and a band-at-a-time expansion
  reject the same out-of-range index against the same table.
- `decode-temp-jp2` expands a palette stream band by band into
  `tiff.RgbBandWriter` through a `PaletteRgbBandSink` adapter. The palette table
  is a container concern, so the adapter lives above the TIFF layer rather than
  inside it, and output precision is the palette's rather than the index
  component's. This was the last conversion layout that still buffered its whole
  raster and output file; every bounded JP2-to-TIFF conversion now streams.
- The in-tree gate builds a palette JP2 through `jp2.wrapPaletteCodestream` and
  compares the streamed file with a whole-raster `Palette.expand` plus
  `writeRgb` of the same decode across full, reduced, and region-selected
  options at 1 and 8 threads. An out-of-range index and its in-range neighbour
  pin that the guard is on the index alone.
- The CLI branch itself has no committed fixture, because no z2000 encoder
  emits a palette JP2 — PNG palette input is expanded to RGBA before encoding.
  It was verified for this change by generating a palette JP2 through the
  library and comparing `decode-temp-jp2` output against a binary built from the
  previous commit, with and without `--threads`, `--region`, and
  `--tile-index`; committing such a fixture is recorded in the queue.

### Streaming Gray+Alpha And RGBA Conversion

- Added `tiff.AlphaBandWriter` and `tiff.AlphaBandSink`, the alpha counterparts
  of the RGB and grayscale pairs. `AlphaLayout` is shared with `writeAlpha` the
  same way the other layouts are shared, so buffered and streaming output cannot
  diverge. A two-component image packs BitsPerSample inline while a
  four-component image places the array after the directory; both keep every
  offset derivable from the declared geometry, which is what lets the raster be
  streamed.
- `decode-temp-jp2` now streams two- and four-component conversions through that
  pair, so only palette-expanded output still buffers its whole raster and file.
- Byte-identity is pinned in-tree for the writer against `writeAlpha` across
  gray+alpha and RGBA, both precisions, both alpha modes, and with and without
  ICC, and for the conversion against a whole-raster `writeAlpha` of the same
  decode across full, reduced, and region-selected options at 1 and 8 threads.
  CLI output was additionally compared against a binary built from the previous
  commit over 27 fixtures including gray+alpha and RGBA sources.

### Multi-Tile Reversible No-MCT Planar Decode

- The bounded planar surface now accepts multi-tile reversible no-MCT RPCL
  streams whether or not their components are subsampled. Previously uniform
  sampling was rejected unless the stream was irreversible 9/7 or carried an
  actual tile transform override, which forced such streams through the
  interleaved RGB decoder and left one-component multi-tile input undecodable.
  The per-tile machinery was already generic; only the profile gate was narrow.
- Fixed a real gap the gate had been masking: the planar reconstruction used
  the header decomposition count instead of `componentLevelsForHeader`, so a
  component-local COC level count was ignored in block reconstruction and in
  both the full and reduced inverse 5/3. The native path already used the
  effective count. `checkStrictPlanarProfile` now also rejects a resolution
  reduction past a component's own COC level count, matching
  `checkStrictNativeProfile`.
- Two committed four-tile Kakadu fixtures pin the result. `kakadu-tile-cod-qcd-override`
  replaces tile 1's COD/QCD with NL=1/8x8 and a four-band table;
  `kakadu-tile-coc-qcc-override` replaces tile 1 component 1 through COC/QCC.
  Their native decode is already exact against Kakadu PGX references, so it is
  the oracle: planar output must match it sample for sample. Both fixtures pass
  at full resolution and reduction 1, with identical one/eight-thread output,
  and `decodeLosslessPlanarBandsToSink` now splits them into two real tile-row
  bands that reassemble to the whole-image decode.
- This is what makes banded grayscale more than one band in principle. No
  one-component multi-tile fixture is committed and no z2000 encoder emits that
  layout, so the grayscale case rides on the shared path rather than on its own
  evidence; the queue records that.
- Conversion output is unchanged: every committed and freshly encoded JP2
  fixture — 28 in total — decodes to a byte-identical TIFF through a binary
  built from the previous commit.

### Banded Planar Decode And Streaming Grayscale Conversion

- Added `decodeLosslessPlanarBandsToSink` / `...Profiled`, the row-oriented
  counterpart of `decodeLosslessPlanarToSink` for consumers such as a
  strip-oriented image writer that cannot place a tile. A band spans the full
  requested width and one complete SIZ tile row and is decoded through the
  unchanged whole-image planar path with the band as its `reference_region`, so
  a band is exactly the corresponding crop of a full decode. Output stays on the
  native component grids, so a subsampled component's window is its own ceil-div
  intersection of the band and can be shorter than the band; unlike the
  upsampled contract nothing is replicated, so there is no source widening and
  no tile is reconstructed twice.
- `UpsampledBandSinkInfo` and `UpsampledBandSinkRegion` are renamed to
  `BandSinkInfo` and `BandSinkRegion`, since both banded entry points now use
  them. The library is pre-release, so no alias is kept.
- Added `tiff.GrayBandWriter` and `tiff.GrayBandSink`, the single-channel
  counterparts of the RGB pair. `GrayLayout` is shared with `writeGray` the same
  way `RgbLayout` is shared with `writeRgb`, so buffered and streaming output
  cannot diverge.
- `decode-temp-jp2` streams a one-component conversion through that pair. Note
  the honest limit: a multi-tile reversible no-MCT grayscale stream is not a
  supported decode profile today, so such an image resolves to a single band and
  the win there is that the output file is no longer buffered, not that the
  raster is. Multi-band grayscale becomes real when that profile is supported.
- Byte-identity is pinned in-tree for the writer against `writeGray` over both
  precisions, both photometric senses, and with and without ICC, and for the
  conversion against a whole-raster `writeGray` of the same decode across full,
  reduced, tile-selected, and region-selected options at 1 and 8 threads. The
  banded decode itself is pinned against the whole-image planar decode on the
  4:2:0 twelve-tile fixture, where chroma windows really are half as tall as
  their band. CLI output was additionally compared against a binary built from
  the previous commit over three grayscale sources with and without selectors,
  plus the RGB 4:2:0 fixtures to confirm the earlier path is unchanged.

### Streaming Subsampled JP2-To-TIFF Conversion

- Added `tiff.RgbBandWriter`, a streaming chunky RGB TIFF writer. Every offset
  in the bounded RGB layout follows from dimensions, precision, and ICC length
  alone, so the header, IFD, and BitsPerSample array are emitted up front and
  complete rows are appended as they arrive; the ICC profile is appended last.
  `RgbLayout` and `serializeRasterLe` are shared with `writeRgb`, so the two
  writers cannot produce different bytes. Fail-closed on a partial row, more
  rows than declared, fewer rows at `finish`, and samples the declared precision
  cannot carry.
- Added `tiff.RgbBandSink`, which converts each upsampled reference-grid band
  into interleaved RGB rows and appends them. The band types are taken as
  `anytype`, so this stays a TIFF-layer concern and `tiff.zig` gains no
  dependency on the codestream layer. `color.interleaveRgbSamples` is now shared
  with `color.interleaveRgb`, so both reject the same out-of-range samples.
- `decode-temp-jp2` uses that pair for the one layout where both the upsampled
  raster and the whole TIFF file would otherwise be held in memory: a
  subsampled three-component JP2 with no palette, no sYCC conversion, and no
  `--convert-to-srgb`. Peak memory for that conversion is now one tile-row band
  instead of the complete image plus the complete file. Every other layout keeps
  the existing whole-raster path unchanged.
- Output is byte-identical to the previous conversion. The in-tree gate compares
  the streamed file with a whole-raster `interleaveRgb` + `writeRgb` of the same
  decode across full, reduced, tile-selected, and region-selected options with
  and without an ICC profile, at 1 and 8 threads. The committed Kakadu 4:2:0
  fixtures were additionally compared against a binary built from the previous
  commit: multitile, PLT-less, multi-precinct, and distinct-tile-origin streams,
  plus `--region` and `--tile-index`, all produced identical bytes.

### Band-Oriented Upsampled Output Sink

- `decodeLosslessPlanarUpsampledToSink` / `...Profiled` add
  `BandSinkInfo` and `BandSinkRegion`. Unlike the three tile
  sinks this contract is **banded**, not tiled, and that is forced by the
  arithmetic rather than chosen for convenience: nearest-neighbour replication
  reads the component sample at `floor(reference/XRsiz)`, which for a subsampled
  component sits one sample outside a tile's own ceil-div window. A per-tile
  contract would have to invent that neighbouring sample — and the existing
  edge clamp would silently substitute the tile's first sample, so every
  internal tile boundary of a 4:2:0 image would differ from a full decode.
- A band spans the full requested width and one complete SIZ tile row, so it
  can widen its source window exactly the way a whole-image decode does. Each
  band is produced by the unchanged whole-image upsampling path with the band as
  its `reference_region`, so a band is by construction the corresponding crop of
  a full upsampled decode. Bands are emitted top to bottom, are disjoint, and
  cover the reported window exactly; `bands_total` is exactly the number of
  `writeBand` calls.
- Peak output memory is one band rather than the complete upsampled raster,
  which on this path is the largest allocation because replication expands every
  component onto the reference grid. The trade-off is decode work: the source
  widening reaches one reference row into the tile row above, so on a subsampled
  multi-row grid that tile row is reconstructed again for the next band. Region
  pruning keeps its T1 share small, but its T2 walk and inverse DWT run in full.
- The 4:2:0 twelve-tile stream at a nonzero image origin pins the bands against
  the whole-image upsampled decode over full, reduced, tile-selected, and
  region-selected combinations at 1 and 8 threads, with a reassembling sink
  counting writes per output sample. A tracking allocator pins the reduced peak,
  a rejecting sink pins error propagation, selector validation is pinned
  identical across both shapes, and a single-tile stream reports one band.

### Tile-Oriented Native Output Sink

- `decodeLosslessNativeToSink` completes the tile-sink contract across the three
  bounded decode output shapes, with `NativeTileSinkInfo`,
  `NativeTileSinkRegion`, `NativeTileSinkComponent`, and the newly exported
  `NativeComponentLayout`. Each emitted component window carries the
  component's own precision, signedness, sampling step, and CRG registration,
  so signed and mixed-precision layouts survive the split unchanged.
- The multi-tile native loop no longer allocates the complete planes;
  `decodeLosslessNativeWithOptions` is now one sink over that loop through
  `AssemblingNativeTileSink`. The profile gate moved into
  `checkStrictNativeProfile` and the single-tile body into
  `decodeStrictSingleTileNative`, so both output shapes accept exactly the same
  codestreams and honour the same `NativeSampleLimits`.
- Unlike the planar and RGB paths, native decode converts `i32` coefficients
  into level-shifted, range-checked `i64` samples as it writes them out, so a
  streaming sink needs that conversion materialized per tile rather than written
  straight into a whole-image plane. `NativeTileWindows` holds those tile-sized
  buffers, which costs the whole-plane path one extra tile-sized copy per
  component and keeps peak memory scaling with one tile. That conversion is
  also where the declared sample range is enforced, so every emitted window
  carries the guarantee `validateSamples` gives the whole-plane shape.
- The same 4:2:0 twelve-tile stream at a nonzero image origin pins the contract
  against the whole-plane decode over full, reduced, tile-selected, and
  region-selected combinations at 1 and 8 threads, with a reassembling sink
  counting writes per output sample and checking that per-component metadata is
  preserved. A tracking allocator pins the reduced peak, a rejecting sink pins
  error propagation, and selector plus `max_components` limit validation is
  pinned identical across both shapes.

### Tile-Oriented Interleaved RGB Output Sink

- `decodeLosslessTemporaryToSink` / `decodeLosslessTemporaryToSinkProfiled`
  extend the tile-sink contract to the interleaved RGB path with
  `RgbTileSinkInfo` and `RgbTileSinkRegion`. The RGB profile is fixed at three
  components on a common grid, so a region carries one borrowed strided span of
  three interleaved samples per pixel instead of per-component windows.
- The multi-tile RGB loop no longer allocates the whole raster;
  `decodeLosslessTemporaryWithOptions` is now one sink over that loop through
  `AssemblingRgbTileSink`, matching what the planar path already does.
- Acceptance is identical between both output shapes. The profile gate moved
  into `checkStrictRgbProfile`, the single-tile body into
  `decodeStrictSingleTileImageMeasured`, and the private BP8 COM sidecar
  shortcut into `legacyTemporaryRgbImage`, which both entry points call in the
  same order. A single-tile stream and a sidecar stream have one tile by
  definition, so they decode once and are reported as a single region rather
  than becoming a second, narrower profile; the sidecar region takes its
  absolute origin from SIZ when the stream has one.
- A six-tile 96x64 stream pins the contract against the whole-raster decode
  over full, reduced, tile-selected, and region-selected combinations at 1 and
  8 threads, with a reassembling sink counting writes per output pixel. A
  tracking allocator pins the sink path's peak allocation strictly below the
  whole-raster path, a rejecting sink pins error propagation, and the selector
  validation is pinned identical across both shapes.

### Tile-Oriented Planar Output Sink

- Added `decodeLosslessPlanarToSink` / `decodeLosslessPlanarToSinkProfiled`
  with `TileSinkInfo`, `TileSinkComponentLayout`, `TileSinkRegion`, and
  `TileSinkComponent`. A sink receives the complete output geometry once
  through `begin` and then one `writeTile` call per non-empty selected tile, in
  codestream tile order, in absolute reduced reference- and component-grid
  coordinates. Sample slices borrow tile-local memory with an explicit stride,
  so no copy happens inside the decoder.
- The multi-tile planar loop no longer allocates the whole raster itself. The
  legacy `decodeLosslessPlanarWithOptions` shape is now one sink among others:
  `AssemblingPlanarTileSink` allocates the complete planes from `begin` and
  copies each window into place, which is byte-for-byte what the loop did
  before. Peak decoder allocation on the sink path is therefore one tile plus
  whatever the sink retains.
- The contract is total across tile layouts: a single-tile stream reports one
  region covering the requested window, so callers do not branch on the tile
  grid. The planar profile gate and the single-tile decode body moved into
  `checkStrictPlanarProfile` and `decodeStrictSingleTilePlanarMeasured` so the
  whole-raster and sink entry points accept exactly the same codestreams.
- Both selectors and resolution reduction pass through unchanged. Subsampling
  and reduction may collapse a component window, or a whole reduced tile
  window, to zero; an empty component window is emitted as a legal no-op and a
  collapsed tile is skipped, so `tiles_selected` is exactly the number of
  `writeTile` calls.
- A 4:2:0 twelve-tile stream at a nonzero image origin pins the contract
  against the whole-raster decode over full, reduced, tile-selected, and
  region-selected combinations at 1 and 8 threads. A reassembling sink counts
  writes per output sample, so one comparison proves the regions are exact,
  disjoint, and complete. A tracking allocator pins the sink path's peak
  allocation strictly below the whole-raster path, and a rejecting sink pins
  that a callback error aborts the decode and propagates unchanged.
- Incremental codestream input is unchanged: the stream is still read whole,
  and a large single tile still runs a full inverse DWT.

### Reduced Upsampling And Selected Sampled sYCC Conversion

- `decodeLosslessPlanarUpsampled*` now accepts `resolution_reduction`, alone or
  combined with a tile/region selector. Reduction commutes with the component
  ceil-div, so a reduced component grid is still the ceil-div of the reduced
  reference grid and replication runs unchanged in reduced coordinates; the
  source-window widening is scaled by the reduction factor. A reduction above
  COD/NL still fails closed.
- The bounded sampled sYCC display conversion accepts `--tile-index` and
  `--region` instead of failing closed when chroma is subsampled. Chroma phase
  follows the absolute image origin, so `codestream.chromaAlignedSelection`
  resolves the selector to a window whose origin is aligned down to a chroma
  boundary — clamped to the image origin, where the real edge phase already
  applies — and `cropConvertedChromaAlignedSelection` cuts the requested
  rectangle out after conversion.
- A 4:2:0 twelve-tile stream at a nonzero image origin pins both: the reduced
  upsampling sweep covers every chroma phase and all twelve tile indexes at
  reduction 0 and 1, and the sYCC sweep compares four requested origins and all
  twelve tiles against crops of a full conversion. Removing either the
  reduction-scaled widening or the chroma alignment fails those sweeps.

### Selected Reference-Grid Upsampling

- `decodeLosslessPlanarUpsampled*` now accepts `DecodeOptions.tile_index` and
  `reference_region` instead of failing closed. A selected tile resolves to its
  clipped reference rectangle, so both selectors share one output path, and the
  result is exactly the corresponding crop of a full upsampled decode.
- Nearest-neighbour replication reads the component sample at
  `floor(reference/XRsiz)`, which can sit one sample outside a selected
  rectangle's own ceil-div component intersection. The native decode therefore
  covers a source window widened by `XRsiz-1`/`YRsiz-1` and clamped to the
  image, while replication stays anchored to absolute reference coordinates.
  Positions before the first available component sample clamp to it exactly as
  they do for a complete image.
- A 4:2:0 twelve-tile stream at a nonzero image origin pins every chroma phase:
  sixteen requested origins, all twelve tile indexes, whole-image equivalence
  with the default decode, and rejected combined, out-of-range, out-of-image,
  and reduced selectors. Dropping the source-window widening fails that sweep.
  Reduced upsampling remains an explicit later boundary.

### Region-Pruned Packet Assembly

- Packet assembly now derives the same per-resolution region windows the block
  catalog uses, so a pruned code block's payload is never appended to its
  component-owned buffer. A selected `DecodeOptions.reference_region` therefore
  bounds materialized payload as well as T1 work.
- The window derivation moved into one shared `StrictRegionBandWindows` used by
  both assembly and catalog restriction, so the two can only agree; a
  disagreement would leave a required block without payload and fail closed.
  Catalog compaction now evaluates retained resolutions and region pruning
  through a single predicate and reports the pruned bytes as discarded.
- Single-tile RGB and sampled planar regressions pin
  `packet_catalog_payload_bytes_materialized` strictly below the matching full
  decode at full and reduced resolution, with unchanged exact output.

### Intra-Tile Reference-Region Block Pruning

- A selected `DecodeOptions.reference_region` now prunes code blocks inside
  every decoded tile on the bounded single- and multi-tile RGB, planar, and
  reversible native paths. Required coefficient windows are derived one
  resolution at a time from the component-local intersection, mirroring the
  subband recursion, so subsampling and nonzero origins keep their absolute
  phase.
- Pruned blocks keep their geometry, lengths, and segmentation for the catalog
  audit and coverage validation but never reach T1; their coefficients stay
  zero, which is exact because the inverse DWT is linear with finite synthesis
  support. `DecodeTimings.t1_skipped_blocks` and `t1_skipped_payload_bytes`
  report the pruned share. Payload materialization is unchanged, so this is a
  decode-work reduction rather than a peak-memory one.
- Region decode now saturates intermediate samples to the declared range like
  the resolution and quality-layer selectors, because coefficients outside the
  requested window are deliberately incomplete. Only the returned window is
  guaranteed exact.
- The retained window uses a conservative synthesis margin of eight samples per
  resolution, at least twice the 9/7 reach. An offset sweep decodes every
  origin inside one code-block period, at full and reduced resolution, over
  reversible 5/3 and irreversible ICT/9-7 streams and compares each result with
  the corresponding crop of a full decode; a smaller margin fails that sweep.

### Single-Tile Reference-Region Decode

- `DecodeOptions.reference_region` now also applies to bounded single-tile
  streams on the interleaved RGB, component-local planar, and reversible native
  paths. The rectangle is validated by the same shared selector: non-empty,
  contained in the SIZ image area, mutually exclusive with `tile_index`, and
  fail-closed when it reduces to an empty window. `--region X,Y,W,H` therefore
  works for single- and multi-tile input alike.
- Only the requested reduced window is returned. Native planes keep their
  absolute component origins, and each component crop uses its own ceil-div
  intersection, so nonzero image origins and subsampling phase survive. The one
  tile is still entropy-decoded and synthesized completely, so this narrows the
  returned output rather than peak working memory; intra-tile precinct and
  code-block pruning remains open G4 work.
- Exact full-decode crop oracles cover an RGB single tile with and without
  resolution reduction, a 4:2:0 sampled stream at a nonzero image origin
  through planar and native output, whole-image region equivalence with the
  default decode, 1/8-worker determinism, and rejected empty, out-of-image,
  reduction-emptied, and combined tile/region selectors. A Kakadu signed 8-bit
  stream decodes byte-identically to the crop of its full PGX output through
  the CLI.

### Bounded Reference-Region Decode

- Added `DecodeOptions.reference_region` with absolute SIZ
  `x0,y0,width,height` coordinates for the bounded multi-tile RGB, planar, and
  reversible native paths. The non-empty contained rectangle is mutually
  exclusive with `tile_index`; the CLI exposes it as `--region X,Y,W,H`.
- Output allocation is limited to the requested reduced rectangle. Only
  intersecting tiles retain block bodies or enter T1/DWT/MCT, while every
  skipped tile-part and stateful T2 header remains fail-closed validated.
  Absolute component intersections preserve nonzero origins and subsampling
  phase.
- Exact full-decode crop oracles cover a four-of-six-tile RGB region, a
  nine-of-twelve-tile sampled/nonzero-origin region, resolution reduction,
  native component layouts, 1/8-worker determinism, invalid/overflowing
  rectangles, mutually exclusive selectors, and corruption in a skipped tile.
  Single-tile region cropping and intra-tile code-block pruning remain G4 work.

### Bounded Tile-Selective Decode

- Added `DecodeOptions.tile_index` for row-major SIZ tile selection across the
  bounded strict multi-tile RGB, planar, and native paths. Selected output is a
  clipped tile crop rather than a full raster with empty regions; sampled native
  planes preserve absolute component origins. Single-tile index zero is valid
  and out-of-range indexes fail closed.
- The complete tile-part layout and every tile's stateful T2 headers remain
  validated. Only the selected tile retains block bodies or enters T1/DWT/MCT,
  with `tiles_total`, `tiles_decoded`, and `tiles_skipped` profile counters.
  Exact full-decode crop oracles cover edge tiles, nonzero origins, subsampling,
  combined resolution reduction, corruption in a skipped tile-part, and 1/8
  worker determinism. Decode CLI commands expose `--tile-index N`.

### Quality-Layer-Selective Decode

- Added `DecodeOptions.quality_layer_limit` to the strict single- and multi-tile
  planar, gray, native, and interleaved decode paths. Zero retains all signalled
  layers; a positive value reconstructs that leading prefix, and values above
  COD/Layers fail closed. Partial reconstruction saturates to the declared
  sample range and bypasses the legacy temporary sidecar path. Decode CLI
  commands expose the same limit as `--layers N`.
- Layer selection reuses the stateful strict packet catalog. All later packet
  headers and payload spans remain validated, while their bodies are not
  appended to block assemblies or T1-decoded. Profile counters expose the
  materialized/discarded split; rate-targeted single- and multi-tile tests pin
  full-layer equivalence, monotone refinement, late truncation rejection, and
  1/8-thread determinism.

### Sampled PPM And POC Composition

- Removed the bounded sampled `PPM` + `POC` fail-closed boundary for single-
  and multi-tile one-part-per-tile streams. Main- and first-tile-header POC
  schedules now supply exact packet identity while each codestream-order tile-
  part consumes its checked `Nppm` header group and `Psot`-bounded bodies.
- The sampled writer emits deterministic PPM+POC for all five progression
  orders, including tile-header POC and SOP/EPH framing. Strict packet catalogs
  and decoded planes match inline Kakadu POC sources after structural PPM
  repacking; truncated groups, corrupt headers, and incomplete schedules still
  fail closed. General multipart POC and packed-header/TLM combinations remain
  open.

### Complete Part 1 TLM Width Matrix

- Added a shared allocation-free TLM parser for raw codestream and JP2 paths.
  All six legal `ST=0/1/2` and `SP=0/1` layouts now decode 16-/32-bit tile-part
  lengths and absent/8-/16-bit tile indexes, including implicit index
  continuation across ordered `Ztlm` segments. Reserved ST values, 255/65535
  explicit tile indexes, lengths below the 14-byte SOT/SOD minimum, partial
  entries, and bad segment indexes fail closed.
- Corrected raw `ST=0` handling: entries now receive implicit indexes from the
  concatenated TLM position instead of all being assigned tile 0. The SOT walk
  enforces the required one-part-per-tile raster order. All six layouts are
  raw/JP2 exact on a live one-part-per-tile stream; four explicit layouts
  preserve the independent Kakadu 24-part packet/T1 payload pixel-exactly,
  while an illegal implicit rewrite of that multipart source is rejected.

### CAP, PRF, And Rsiz Profile Gate

- Added a shared raw-codestream/JP2 main-header profile state machine for the
  strictly ordered SIZ, optional CAP, optional PRF prefix. CAP now checks its
  32-bit `Pcap` population against the exact number of 16-bit `Ccap` words;
  PRF checks a nonempty even-length little-word sequence with a nonzero final
  word. Duplicate, late, reversed, truncated, and non-canonical declarations
  fail as malformed.
- Retained unrestricted Part 1 `Rsiz == 0` as the only decoded profile.
  `Rsiz` bit 14 now requires CAP, PRF is rejected for `Rsiz` 0..4094, and all
  structurally consistent nonzero profiles/extensions fail closed as
  unsupported in both raw and JP2 paths. No external extension capability is
  claimed by syntax recognition alone.

### PLM Packet-Length Decode

- Added ordered main-header PLM collection with checked `Nplm` tile-part
  groups, continued groups across marker segments, complete `Iplm` varints,
  and bounded length arithmetic. PLM now feeds the shared single-/multi-tile
  packet catalog for inline and packed headers, is reconciled with `Psot` and
  decoded packet bodies, and must exactly match any coexisting PLT.
- Structurally PLM-framed single- and multi-tile Kakadu streams preserve their
  foreign packet/T1 bytes and decode pixel-exactly. Segment, group, payload,
  PLM+PLT mismatch, raw-codestream, and JP2-wrapper regressions fail closed.
  PLM emission remains open roadmap work.

### EBCOT Robustness

- Made the shared symbol/direct block-statistics pass reject `minInt(i32)` as
  an unsupported 32-bitplane coefficient before scalar or SIMD signed
  magnitude formation. Scalar-tail and full-vector regressions pin identical
  `InvalidBlock` behavior while retaining the current 31-magnitude-bitplane
  `i32` T1 boundary and the single-pass hot path.

### Generic Native Sample Foundation

- Added checked Part 1 CRG X/Y registration metadata to each native component
  layout. Canonical ZRAW now writes a flag-gated 32-byte component record with
  both values while retaining backward-compatible reads of the original
  flag-zero 28-byte records.
- Added an independent Kakadu signed 7/13/23-bit fixture with 1x1, 2x1, and
  2x2 component sampling across four tiles. Native full/reduction-1 decode
  matches all six PGX references exactly, is deterministic at one/eight
  threads, and round-trips the divergent grids through canonical ZRAW. Mixed-
  precision multi-tile metadata is enabled only for the bounded native
  reversible 5/3 no-MCT profile; legacy paths remain fail-closed.
- Added a caller-limited raw-codestream SIZ inspector and dynamic `i64` native
  carrier for arbitrary bounded component counts, component-local geometry,
  signedness, and every Part 1 precision from 1 through 38 bits. Reference
  pixels and aggregate native samples are checked before allocation.
- Added range validation and big-/little-endian PGX diagnostic serialization
  for components that fit the format's 8/16/32-bit storage widths. Mixed
  five-component 1/8/12/20/38-bit, signed-SIZ, invalid-range, reserved-
  precision, and resource-limit regressions leave the legacy `u16` decoder
  unchanged and fail-closed for unsupported payload breadth.
- Added direct raw `.j2k`/`.j2c` to PGX CLI dispatch through the native
  reversible decoder. Explicit `j2k-to-pgx`, extension shorthand, and
  non-recursive batch forms select one component plus optional resolution
  reduction, thread count, T1 backend, and `ML`/`LM` byte order. End-to-end
  outputs match the committed Kakadu full/reduced PGX references exactly.
- Added canonical all-component ZRAW diagnostic serialization and bounded
  parsing. It retains 1..38-bit precision, signedness, origins, sampling steps,
  and native dimensions using checked big-endian component-major payloads;
  malformed metadata, noncanonical values, truncation, trailing bytes, and
  resource-limit violations fail closed. Explicit `j2k-to-zraw`, extension
  shorthand, and non-recursive batch CLI forms share reduction/thread/T1
  controls with native raw-codestream decode.
- Added `decodeLosslessNative` for bounded single- and multi-tile reversible
  5/3, no-MCT signed/unsigned 1..29-bit payloads. Full and requested lower DWT
  resolutions use packet pruning plus partial 5/3 synthesis and retain reduced
  native-grid metadata; multi-tile output assembles by absolute component
  coordinates. Independent Kakadu 8.4.1 single- and four-tile signed 8-bit
  streams match kdu_expand PGX exactly at reduction 0 and 1, are deterministic
  at 1/8 threads, reject reductions above COD/NL, and remain fail-closed through
  legacy planar/gray APIs.
- Added an independent Kakadu signed 20-bit codestream with exact full- and
  reduction-1 PGX references, extrema/zero checks, 1/8-thread determinism, and
  a separately pinned wider boundary. The legacy planar surface remains limited
  to unsigned 8/16-bit payloads.
- Added an independent three-component Kakadu signed 8/16/20-bit stream. All
  six full/reduction-1 PGX references match exactly, per-component extrema are
  preserved, 1/8-thread output is deterministic, and caller/legacy boundaries
  remain fail-closed.
- Added an independent mixed signed 5/12/19-bit Kakadu stream. All six full-
  and reduction-1 PGX references match exactly, including sub-byte and each
  component's extrema; 1/8-thread output is deterministic. Together with the
  wider boundary fixture this pins lower/intermediate widths, while the legacy
  unsigned 8/16-bit API remains fail-closed.
- Added an independent Kakadu signed 29-bit four-tile codestream with exact
  full/reduction-1 PGX references, extrema checks, and 1/8-thread determinism.
  This reaches the 31-magnitude-bitplane T1/HH limit of the current `i32`
  carrier. Native full/reduced inverse 5/3 lifting now forms sums in `i64` and
  checks every `i32` store; malformed overflow and 30-bit payloads fail closed.
- Raised only the bounded strict/native no-MCT component capacity from four to
  16 while preserving the legacy colour/JP2/TIFF ceiling. A five-component,
  four-tile Kakadu signed stream matches ten full/reduction-1 PGX references
  exactly; caller limits below five and legacy planar decode fail closed.
- Replaced the strict component assembly set and public packet block catalog's
  fixed component arrays with allocator-owned, exact-length slices. A direct
  19-component storage/ownership regression and the existing one-/five-
  component decode gates pin allocation, deallocation, and the removal of
  inactive catalog padding slots; end-to-end decode breadth remains bounded at
  16 until the remaining migration slices land.
- Dynamized component packet plans, the deduplicated geometry set and its
  component-index map, plus `RpclBlockIndex` cells. Per-call ownership now uses
  the caller allocator across single- and multi-tile planning; a second direct
  19-component regression pins aggregate packet counts and index capacity.
- Replaced the strict metadata header's five fixed component tables and the
  parser's COC/QCC seen-state arrays with exact-length allocator-owned slices.
  Metadata parsing is now independently bounded at 256 components, every
  public metadata consumer releases ownership explicitly, and a 19-component
  truncated-header regression pins both acceptance past the legacy boundary
  and error-path cleanup.
- Dynamized persistent precinct-group component slots and the packet-assembly
  block-count scratch table. Nested tag-tree/lblock state is released before
  each exact-length per-component slot slice and its outer table; a direct
  19-component regression materializes state on the last component and pins
  allocator cleanup.
- Removed the obsolete 16-component gates from strict main-header indexing and
  reduced block-catalog validation. A committed Kakadu 19-component signed
  8-bit, four-tile reversible codestream now decodes exactly at full and
  reduction-1 resolution through the caller-limited native API; all nineteen
  planes match, a caller limit of 18 fails before payload allocation, and the
  four-component legacy API remains closed.
- Replaced the parallel component-job runner's fixed thread handles and the
  generic irreversible decode path's component bands, quantization deltas,
  jobs, bit depths, and output-layout scratch with exact-length allocator-owned
  slices. Multi-tile and reference-grid layout scratch follows the same
  ownership model, and a direct 19-job regression pins execution beyond the
  former 16-slot bound. The legacy four-component colour output contract is
  unchanged.

### Part 1 Corpus Gate

- Added bounded main-header CRG parsing with exact per-component cardinality,
  duplicate/malformed/misplacement rejection, native-layout exposure, and
  ZRAW preservation. Official T.803 `p0_03` now matches the published upper-
  left 128x128 full-resolution crop and complete reduction-1 signed 4-bit PGX
  exactly; the reduced native 5/3 path saturates reconstructed samples to the
  declared component range. POC wire endpoints are normalized to the actual
  layer/resolution/component domain, and fully overriding COC/QCC state keeps
  otherwise irrelevant COD/QCD defaults from rejecting legal streams.
- Added an unscored broad Part 1 readiness matrix, separate from the completed
  bounded 100/100 scorecards, with explicit parser/decode/encode/malformed/
  independent-interop status.
- Added a machine-readable provenance, licence, input-checksum, capability,
  and expected-result manifest plus `zig build part1-corpus`. The runner uses
  the selected production planar, generic-native, or interleaved RGB strict
  decoder, validates
  JP2 metadata before extraction, canonicalizes both paths to one native hash,
  and distinguishes decode pass, expected
  fail-closed, unexpected acceptance, native-raster mismatch, and skipped
  optional local assets.
- Expanded the seed to twenty-seven foreign-encoded fixtures: sampled Kakadu
  multi-tile/POC/origin and sampled multi-tile no-MCT 9/7, Grok CMYK, Kakadu
  signed 8-bit single-/multi-tile, signed 20-bit, mixed signed 5/12/19-bit plus
  8/16/20-bit, and independently sampled signed 7/13/23-bit
  native decode, all-six-bit T1, uniform
  COC/QCC, divergent ICT/9-7 QCC, reversible component-local 3/2/1-level COC,
  divergent component-local code-block geometry/T1 style, reversible tile-local
  COD/QCD and COC/QCC including resolution-part inheritance, irreversible
  tile/component QCD/QCC, mixed component-local 5/3/9/7 transforms,
  component-local B.7 block clamping, tile-local mixed 5/3/9/7 transforms,
  and padded multipart TLM. Fifteen
  input-hash-verified mutations pin invalid/divergent COC, QCC and TLM plus
  unsupported signed-SIZ fail-closed behavior.
- Added a Kakadu 8.4.1 sampled multi-tile no-MCT 9/7 PLT-less fixture. Its
  unchanged foreign packet bodies now pass inline, PPT, and PPM full/reduced
  decode, packed-marker corruption, and 1/8-thread determinism gates. PPT/PPM
  are explicitly recorded as structural repacks rather than foreign encoder
  output.
- Added PGX reference-list comparison and a reproducible local setup for the
  official WG1 T.803 corpus pinned at commit `f6b9ede0`. The oracle supports
  component/reduction selectors, signed or unsigned 1..31-bit ML/LM samples,
  exact peak limits, independent MSE limits, and explicit output- versus
  codestream-component reference space. All 16 optional profile-0 inputs and
  18 class-0 references are checksummed; eleven cases now pass their references
  and five retain expected fail-closed boundaries. The full 60-entry gate
  reports 40 decode passes, 20 expected fail-closed cases, no
  mismatch, and no skip when optional assets are required.
- Added strict Part 1 B.7 effective code-block clamping per resolution and
  subband. A directly emitted Kakadu stream advertises a component-local
  nominal 64x8 block against 32x32 precincts; catalog and tag-tree geometry
  both use 32-wide LL and 16-wide detail partitions, and all six
  full/reduction-1 PGX references match exactly. A COC-only mutation retains
  mismatched packet bodies and now fails as `InvalidCodestream`; encoder-side
  clamping was added in the later thirteenth G2 slice below.
- Added bounded component-local code-block geometry and T1 style for the
  single-tile reversible no-MCT native profile. A Kakadu stream combines
  4x4/default, 8x8/RESET, and 4x16/CAUSAL+SEGMARK components and matches six
  full/reduction-1 PGX references exactly at one and eight threads. Reserved
  style bits are malformed; inconsistent COC geometry versus already encoded
  packet bodies stays fail-closed and is pinned by the corpus manifest.
- Added bounded first-tile-part `COD/QCD` overrides for reversible no-MCT
  multi-tile decode. A Kakadu four-tile stream replaces main NL=2/4x4 and its
  seven-band QCD on tile 1 with NL=1/8x8 and a four-band QCD; all six
  full/reduction-1 PGX references match exactly and one/eight-thread output is
  identical. The corpus patch schema can select repeated marker occurrences,
  and a second-COD transform change without matching 9/7 quantization remains
  fail-closed.
- Added bounded component-specific first-tile-part `COC/QCC` overrides to the
  same reversible no-MCT multi-tile profile. A second Kakadu four-tile stream
  changes only tile 1 component 1 from inherited NL=2/4x4/seven bands to
  NL=1/8x8/four bands. Tile-local packet planning, T2/T1 state, reduced catalog
  compaction, and inverse 5/3 synthesis consume the effective component table;
  all six Kakadu PGX references match exactly, 1/8-thread output agrees, and
  excessive reduction, divergent transform, and reserved QCC style fail
  closed.
- Extended the tile-component override profile across PLT-backed RPCL
  resolution parts. A Kakadu stream supplies three non-empty and three empty
  padding parts per tile; the first-part COC/QCC state, packet cursor, and T2
  state persist until tile completion. Full/reduction-1 PGX remains exact and
  1/8-thread deterministic. The corpus patch schema now addresses SOT, and a
  repeated-`TPsot` mutation fails before continuation state is reused.
- Extended that bounded COC/QCC profile through packed packet headers. Two
  independent Kakadu PLT-less sources retain the foreign T1 bodies while the
  test repacker moves only T2 headers into multipart PPT+PLT or one-part-per-
  tile PPM. Both layouts match all six existing full/reduction-1 PGX references
  exactly, remain deterministic at one/eight threads, and reject truncated
  PPT/PPM segments. The structural packed framing is not presented as Kakadu
  encoder output; packed TLM/POC remains closed.
- Generalized the same deferred-count state machine to PLT-less multipart PPM
  without POC. Each part consumes exactly one checked `Nppm` group and its
  `Psot`-bounded body; the joined tile must consume its complete effective
  packet plan. A 12-part structural PPM repack preserves the Kakadu COC/QCC
  source's T1 bodies and matches all six full/reduction-1 PGX references at
  one/eight threads; malformed PPM framing fails closed. The packed framing is
  test-produced and is not claimed as independent Kakadu PPM output.
- Added bounded tile/component-local scalar-expounded quantization for the
  multi-tile no-MCT 9/7 planar path. A Kakadu stream layers tile 1 Qstep 0.01
  over main Qstep 1/256 and component 1 Qstep 0.02 over that tile value. Six
  full/reduction-1 PGX references stay within peak 1 and measured MSE 0.125,
  one/eight-thread output agrees, and a manifested reserved-`Sqcc` mutation
  fails before packet reconstruction.
- Added bounded component-local transform selection for single-tile no-MCT
  RPCL decode. A Kakadu stream keeps components 0 and 2 on reversible 5/3
  while component 1 selects irreversible 9/7 plus scalar-expounded Qstep 0.01
  through COC/QCC. Reversible PGX output is exact; the 9/7 plane stays within
  peak 1 and MSE 0.03125 full/0.0625 reduced, with one/eight-thread agreement.
  A manifested QCC reassignment to a reversible component fails closed before
  packet reconstruction.
- Removed the equal-geometry restriction from that bounded mixed-transform
  profile. A second Kakadu stream keeps components 0 and 2 on reversible
  NL=3/4x4/32x32 precincts while component 1 combines irreversible 9/7,
  NL=2, 8x8 blocks, 16x16 precincts, and its own seven-band QCC. Per-component
  packet planning, reduction compaction, T1 geometry, and inverse DWT match all
  six full/reduction-1 PGX references exactly at one and eight threads. A
  paired QCC reassignment fails before packet reconstruction.
- Added bounded tile-local transform selection for multi-tile no-MCT RPCL
  decode. A directly emitted Kakadu four-tile stream keeps the main COD/QCD
  reversible but replaces tile 1 through tile-header COD/QCD with irreversible
  9/7 and scalar-expounded Qstep 0.01. Each tile reconstructs through its
  effective integer or float inverse DWT before absolute-grid assembly; all
  six full/reduction-1 PGX references stay within peak 1 and measured MSE
  0.0049, with one/eight-thread agreement. Reverting only the tile COD
  transform while retaining its irreversible QCD fails before packet
  reconstruction. At that checkpoint the gate contained 58 entries.
- Added a directly emitted Kakadu four-tile no-MCT stream that combines every
  supported coding/quantization override level. Main COD/QCD select reversible
  5/3, tile 1 COD/QCD replace them with irreversible 9/7 and
  scalar-expounded Qstep 0.01, then tile 1 component 1 COC/QCC return that
  component to reversible 5/3 with no quantization. All six full/reduction-1
  PGX references pass at one and eight threads. Reassigning the reversible QCC
  to an irreversible component fails before packet reconstruction. At that
  checkpoint the corpus contained 60 entries: 38 decode passes and 22 expected
  fail-closed cases.
- Added encoder-side Part 1 B.7 effective code-block clamping across bounded
  lossless RGB, planar, sampled, and multi-tile front ends. A shared T2 helper
  supplies per-subband dimensions to block construction and tag-tree
  locations while COD retains the nominal size. Single-/multi-tile and sampled
  tests are exact, one/eight-thread output is deterministic, and OpenJPEG,
  Grok, and Kakadu reproduce a live nominal-64x64/precinct-64x64 JP2 exactly.
- Accepted the Part 1-legal QCD-before-COD main-header order by retaining QCD
  until COD supplies the transform and decomposition context. Official T.803
  `p0_01` moved from `InvalidCodestream` to an exact PGX pass, with a committed
  marker-order regression test.
- Accepted complete uniform COC overrides for decomposition, code-block
  geometry/style, transform, and precinct metadata before QCD validation, and
  accepted reserved segment-less main-header marker codes `FF30..FF3F` across
  strict, compatibility-COM, and JP2 preflight scans. Official T.803 `p0_02`
  now matches its class-0 PGX exactly, covering six LRCP layers, no-PLT inline
  packets, SOP/EPH, TERMALL+ERTERM+SEGMARK, component sampling, and a uniform
  COC that replaces the default 9/7 COD with the effective reversible 5/3
  style.
- Accepted strict-decode edge clipping when a zero-origin image fits wholly
  inside one precinct band span even though its nominal code-block dimension
  is larger. The later B.7 slice above generalizes strict decode to per-band
  effective block dimensions. Official
  T.803 `p0_11` now matches its 128x1 class-0 PGX exactly, covering NL=0,
  LRCP, inline PLT-less EPH, reversible 5/3, and SEGMARK on a 64x1 clipped
  block inside a 128x2 precinct.
- Added bounded component-specific scalar-expounded QCC decode for three
  unsigned, equally sampled ICT/9-7 components. Effective QCC exponents drive
  T1 nominal bitplanes and each component's QCC mantissas drive dequantization;
  reduced pre-ICT codestream-component output is now available through the
  existing conformance API. Official T.803 `p0_04` passes its reduction-3
  class-0 oracle at peak 30/33 and MSE 48.57/55.8. Divergent QCC remains
  fail-closed outside this bounded profile.
- Added an independent Kakadu ICT/9-7 fixture whose components 1 and 2 carry
  genuinely different scalar-expounded QCC tables while component 0 inherits
  QCD. All six full/reduction-1 PGX references stay within peak 2/MSE 0.098,
  one/eight-thread output is identical, and a paired reserved-`Sqcc` mutation
  fails with `InvalidCodestream` before T1 allocation.
- Added bounded component-local COC decomposition and precinct geometry for
  reversible single-tile no-MCT decode. A Kakadu stream with effective levels
  3/2/1 and matching QCD/QCC tables reconstructs all components exactly at
  full resolution and reduction 1; packet scheduling, T1 geometry, catalog
  compaction, and inverse 5/3 use the local level count. Duplicate COC,
  reduction above the minimum component level, and divergent transforms fail
  closed while common block geometry/style remains the profile boundary.
- Accepted the Part 1-legal zero value for QCD guard bits and derived band
  bitplane counts without unsigned underflow. A pixel-exact rewrite test covers
  `G=0`; at that checkpoint official T.803 `p0_10` reached the deliberate
  subsampled-MCT boundary instead of being misclassified as malformed. The
  later sampled-RCT/multipart slice below promotes it to a reference pass.
- Added the first production reduced-resolution decode slice through
  `DecodeOptions.resolution_reduction`. Bounded single-tile reversible 5/3
  no-MCT planar, grayscale, and interleaved decoders now stop inverse synthesis
  before discarded detail levels, compact the correct odd-sized grid, and
  saturate reduced samples to component precision. The corpus runner applies
  each PGX reference's reduction selector directly. Invalid reductions and,
  at this first checkpoint, reduced MCT/9-7/multi-tile profiles remained
  fail-closed; the no-MCT 9/7 extension is recorded below.
- Made reduced decode selective before T1 entropy reconstruction. The complete
  packet-header catalog is still validated, but code-blocks belonging only to
  discarded detail levels are skipped in sequential and parallel workers.
  `DecodeTimings` reports skipped blocks and payload bytes; full-resolution
  decode must report zero.
- Compacted the reduced-resolution working packet-block catalog after complete
  packet-header and payload-length validation. Discarded blocks retain their
  geometry, segment lengths, and cumulative byte counts for audit, while only
  selected subband payloads remain resident for T1 reconstruction.
  `DecodeTimings` reports retained and discarded catalog bytes, and regression
  coverage proves their sum equals the full-resolution payload. Packet
  assembly now receives the resolution selection directly: discarded payload
  spans are still length/range validated and consumed, but are never appended
  to component-owned buffers. A materialized-byte counter is pinned equal to
  retained bytes for reduced decode. The normalized input packet catalog still
  owned a full packet-stream copy at that checkpoint.
- Added an internal zero-copy packet catalog for the common single-tile inline
  profile. Entries carry absolute validated spans into the caller-owned
  codestream, while the public catalog stays owned. If packed
  headers appear after borrowed entries, those entries are materialized and
  remapped before parsing continues. Decode timings report borrowed and
  materialized input bytes; regressions pin zero materialization for one- and
  three-layer inline reduced decode.
- Extended that zero-copy view through SOP/EPH framing. SOP length and sequence
  are validated before the borrowed start advances past the marker; EPH entries
  carry distinct header/body spans, and T2 must consume both exactly. A
  pixel-exact reduced regression pins zero packet-byte materialization for
  SOP+EPH.
- Extended the scatter/gather view through PPT and PPM. Packed T2 headers are
  copied into a compact auxiliary header buffer because their marker segments
  are temporary/fragmented, but SOD bodies remain absolute borrowed spans and
  no full normalized packet stream is built. Reduced SOP+EPH regressions for
  both PPT and PPM require nonzero header materialization, nonzero borrowed
  bodies, exact header/body consumption, and pixel-identical output.
- Extended reduced-resolution synthesis to bounded single-tile irreversible
  9/7 with MCT disabled. Discarded detail bands are neither T1-decoded nor
  dequantized; the float inverse DWT stops at the requested level, compacts the
  odd-origin-aware grid, then applies nearest-integer rounding and declared-
  precision saturation. Sequential and parallel output is deterministic.
- Corrected the single-tile irreversible `mct=none` encode/decode semantics:
  components now receive only the DC level shift instead of silently applying
  ICT while signalling no transform. A full-resolution quality bound and a
  selective-decode regression pin the corrected stream behavior.
- Extended single-tile reduced reconstruction through both Part 1 RGB
  component transforms: reversible RCT/5/3 and irreversible ICT/9/7 now run on
  the compact reconstructed planes. RCT output saturates only after inverse
  colour transformation so legal chroma differences are not clipped early;
  ICT shares the float path's nearest-integer reconstruction. Sequential and
  parallel results are exact, and cross-path no-MCT comparisons carry bounded
  difference gates. Sampled, multi-tile, and native-planar 9/7 reduction remain
  fail-closed.
- Promoted the already component-local reversible machinery into an explicit
  sampled reduced-resolution profile. Single-tile no-MCT 5/3 now has an exact
  independent partial-synthesis oracle for unequal native plane dimensions,
  4:2:0 sampling, odd image bounds, and nonzero image/tile-partition origins.
  Inline, PPT, and PPM streams retain the same reduced samples; all headers are
  validated while discarded subbands remain absent from T1 reconstruction and
  component-owned payload buffers. Sampled colour transforms and multi-tile
  reduction remain closed.
- Added direct common-grid multi-tile reduced reconstruction for interleaved
  RGB. Resolution selection now enters each tile's packet assembly and block
  catalog; retained tile coefficients undergo only the requested inverse DWT
  levels, then reduced tiles are copied by ceil-dividing their absolute SIZ
  boundaries. A 17x17-partitioned 3x3 RCT/5-3 grid matches a manual per-tile
  oracle exactly, while multi-tile ICT/9-7 scalar-expounded and scalar-derived
  streams pin dimensions, skipped T1 work, and cross-thread determinism.
  Sampled multi-tile reduction remained closed at that checkpoint.
- Extended native sampled reversible reduction across multiple tiles. Every
  tile-component now applies packet selection, T1 skipping, origin-aware
  partial 5/3 synthesis, and reduced-grid assembly in its own `XRsiz/YRsiz`
  coordinate system. An odd-origin 12-tile 4:2:0 regression matches an
  independent per-tile partial-synthesis oracle and pins inline, PPT, PPM,
  SOP/EPH, and cross-thread equivalence.
- Added native-planar output for bounded single-tile irreversible 9/7 with MCT
  disabled. Scalar-expounded and scalar-derived streams now dequantize and
  synthesize each component directly from the strict block catalog, including
  resolution reduction and T1 detail skipping. Full and reduced planar samples
  match the established interleaved no-MCT decoder exactly across thread
  counts.
- Extended that native-planar no-MCT 9/7 path across sampled multi-tile RPCL
  streams. Each tile-component now performs selective dequantization and
  partial synthesis on its own sampled grid before reduced absolute assembly.
  A committed Kakadu 8.4.1 four-tile PLT fixture and six full/reduction-1 PGX
  references pin all components at peak error <= 1 and MSE <= 0.12, discarded
  T1 work, and exact 1/8-thread determinism.
- Added a conformance decode boundary for codestream image components before
  inverse RCT/ICT, while preserving normal output-component behavior. The PGX
  runner reports observed peak/MSE on failure and uses the explicit reference
  space. Official T.803 `p0_09` passes reduced 9/7 within peak 1/MSE 0.02 and
  `p0_14` passes reduced reversible saturation exactly.
- Implemented open-ended inline PLT-less multipart packet accounting. Stage B
  records deferred counts at exact `Psot` spans; Stage C resumes each tile's
  T2 state across interleaved parts, derives packet boundaries from headers,
  accepts `TNsot == 0` and empty parts, then checks the complete tile plan.
  A committed split-stream/corruption regression and official sampled-RCT
  `p0_10` cover the path; `p0_10` passes its class-0 bound at peak 3 and MSE
  0.459717.
- Fixed coefficient-plane error cleanup so ownership transfers once into
  `RctPlanes`; downstream decode errors no longer double-free the same planes.

### General-Purpose Part 1 Planning

- Extended the roadmap and active queue from the completed bounded profiles to
  a decode-first, evidence-gated general JPEG 2000 Part 1 and JP2 codec plan.
  The new phases cover a broad capability/corpus matrix, generic native sample
  semantics, component/tile overrides, remaining Part 1 markers and packet
  schedules, selective streaming decode, general encode, JP2 breadth, and a
  Part 4-backed 1.0 hardening gate. JPX/Part 2 and HTJ2K/Part 15 remain
  explicitly separate programs.
- Reconciled the bounded scorecards with the separate G0-G7 roadmap after the
  twelfth G2 slice. The bounded broad scorecard remains 100/100 only inside its
  declared profiles; an equal-phase planning estimate now places the general
  program at about 52% (+/- 8 points) and the decode-first G0-G4 foundation at
  about 59%. README, API, release policy, optimization status, corpus totals,
  and active/remaining boundaries now use the same definitions.
- Re-estimated after the thirteenth G2 encoder-clamping slice: G2 advances from
  75% to 80%, the equal-phase G0-G7 estimate rounds to about 53%, and the
  decode-first G0-G4 foundation reaches about 60%. The uncertainty remains
  +/- 8 points.

### Comparative Performance Checkpoint

- Recorded a reproducible i5-14500 t1/t20 checkpoint across z2000, Grok
  20.3.6, OpenJPEG 2.5.4, and Kakadu 8.4.1 for lossless and lossy profiles.
  Lossless output and cross-decode remained pixel-exact; common-stream decode
  confirms the next optimization target is T1/decode pipeline efficiency.
- Rebased the active optimization queue on that checkpoint: first attribute
  codec versus output cost, then target the serial T1/MQ path and measured
  pipeline idle time. Encode work is deprioritized while z2000 already beats
  Grok at t20; lossy codec rankings now require rate-distortion matching.
- Added portable Kakadu discovery to the POSIX harness and recorded a
  pixel-exact Kakadu 8.4.1 Linux x86-64 checkpoint against a native z2000 build
  on Debian/WSL2 tmpfs. The universal macOS package was subsequently measured
  on an Apple M4 in the first native four-codec macOS run; that battery-powered
  record is trend evidence, while the i5-14500 checkpoint remains the active
  Windows/x86 optimization baseline.
- Fixed the POSIX lossless benchmark's `z2000 t1` commands to pass
  `--threads 1` explicitly instead of inheriting the all-thread default.
  The reference encoders now also request MCT and PLT explicitly, matching the
  maintained Windows lossless profile.

## 0.2.0-rc.1 — 2026-07-16

### Documentation And Release Reconciliation

- Reconciled README, roadmap, active queue, API, ISO coverage, and CLI help
  with the completed sampled-layout and bounded JPEG metadata work.
- Moved the preferred prerelease procedure from hosted Actions to locally
  tested archives and selected `v0.2.0-rc.1` for the new formats and public
  CLI/API breadth since `v0.1.0-rc.1`.

### Release Readiness

- Prepared the manual release workflow for the next candidate, added native
  ReleaseFast test gates alongside Debug, and verified both installed CLI names
  report the exact provenance-bearing release version.
- Workflow-produced release archives now contain both `z2000` and the
  documented short `z2k` alias on every platform.

### Bounded EXIF, XMP, And IPTC Preservation

- Added checked JP2 UUID carriers for standalone-TIFF EXIF, UTF-8 XML XMP,
  and complete IPTC-IIM datasets. Writers use the deployed canonical UUIDs;
  readers also recognize the established alternate EXIF and IPTC UUIDs.
- Added byte-preserving `attachMetadata`/`extractMetadata` APIs. Managed UUID
  collisions, duplicate families, malformed TIFF/XML/IIM payloads, and box
  truncation fail closed while the original codestream remains unchanged.
- Added a first source adapter for bounded baseline JPEG: standard Exif and XMP
  APP1 payloads plus one Photoshop APP13 IPTC resource survive JPEG -> JP2
  exactly. Extended XMP, ICC APP2, arbitrary Photoshop resources, and JP2 ->
  TIFF metadata restoration remain closed.

### Bounded Normalized-Linear OpenEXR Input Adapter

- Added an isolated OpenEXR v2 parser for one single-part, uncompressed
  scanline image with exact full-resolution HALF B/G/R channels, matching
  windows, checked offset/chunk coverage, and explicit chromaticities.
- Finite linear `[0,1]` HALF samples map to the unsigned 16-bit carrier. A
  Bradford-adapted PCSXYZ D50 matrix is emitted as a restricted linear ICC
  profile; negative/HDR values and implicit tonemapping remain closed.
- Added `exr-to-jp2`, `.exr` shorthand and unquoted batch dispatch,
  truncation/single-bit mutation gates, and an ImageMagick-authored raster
  interop fixture. Grok reproduces the stored linear raster exactly and
  OpenJPEG's ICC output matches explicit z2000 sRGB conversion within the
  bounded 16-bit tolerance.

### Bounded LinearRaw DNG Input Adapter

- Added checked classic-TIFF selection of exactly one IFD0/direct-SubIFD
  `LinearRaw` raster: uncompressed chunky unsigned RGB, 8/16-bit uniform
  channels, strips, and orientation 1.
- Added optional SHORT linearization and scalar/per-channel black/white
  normalization. The one-calibration `ForwardMatrix1`/`AsShotNeutral` path
  generates a restricted ICC v4 matrix/identity-TRC profile instead of
  silently treating camera-native linear samples as sRGB.
- Added `dng-to-jp2`, `.dng` shorthand and unquoted batch dispatch plus
  synthetic normalization/profile, malformed-strip, CFA rejection, and full
  prefix-truncation/single-bit-mutation gates. Grok reproduces the stored
  linear raster exactly; OpenJPEG's automatic ICC conversion agrees with
  z2000's explicit sRGB path within two 16-bit sample values. Compression,
  tiles, CFA/demosaicing, crops/opcodes, multiple calibrations, and
  EXIF/XMP/IPTC remain fail-closed.

### Bounded Baseline JPEG Input Adapter

- Added an independent 8-bit SOF0 decoder for one complete interleaved Huffman
  scan: checked DQT/DHT/SOF0/DRI/SOS marker state, byte-stuffed entropy input,
  DC prediction, AC run decoding, dequantization, reference IDCT, and restart
  sequence validation.
- Added grayscale and JFIF YCbCr 4:4:4/4:2:2/4:2:0 output with centered chroma
  interpolation and fixed YCbCr-to-RGB conversion. ImageMagick oracle maxima
  are 1/2/3/2 sample values for gray/444/422/420; mean error stays below one.
- Added `jpeg-to-jp2`, `.jpg`/`.jpeg` shorthand and unquoted batch dispatch,
  truncation/mutation/semantic malformed gates, five independent fixtures,
  and a reproducible interop matrix. OpenJPEG and Grok reproduce z2000's
  reversible JP2 raster exactly. Progressive, arithmetic/lossless, CMYK/YCCK,
  multi-scan, and metadata outside the bounded preservation profile stay
  fail-closed.

### Bounded PNG Input Adapter

- Added isolated non-interlaced PNG input for every standard color type and
  legal 1/2/4/8/16-bit depth. Critical chunk ordering, unknown critical chunks,
  CRCs, palette/transparency bounds, exact zlib output/checksum, and filters
  None/Sub/Up/Average/Paeth are checked before sample expansion.
- `PLTE` and all three legal `tRNS` forms map onto existing grayscale, RGB,
  gray+alpha, and RGBA carriers. Packed inputs expand to 8 bits; 8/16-bit
  samples remain exact and PNG alpha stays unassociated.
- Added `png-to-jp2`, shorthand and unquoted batch dispatch, truncation and
  single-bit mutation sweeps, ten independent ImageMagick PNG/raw fixtures,
  pixel-exact roundtrips for the full fixture matrix, and OpenJPEG/Grok `AE=0`
  decode gates for 8/16-bit RGB. Adam7, APNG, and unmapped color profiles stay
  fail-closed.

### Bounded BMP Input Adapter

- Added isolated Windows BMP input for the 14-byte file header plus 40-byte
  `BITMAPINFOHEADER`, `BI_RGB`, one plane, and 24/32-bit BGR pixels. Both
  bottom-up and top-down row order and DWORD padding are decoded into owned
  8-bit RGB samples; the reserved 32-bit byte is deliberately not alpha.
- Added `bmp-to-jp2`, extension-inferred `z2k input.bmp output.jp2`, and
  unquoted non-recursive `z2k *.bmp .jp2` batch dispatch through the existing
  encode path and options.
- Header/raster sizes and arithmetic fail closed. Focused malformed, full
  truncation, and single-bit mutation sweeps accompany an independent
  ImageMagick BMP3/raw oracle and a pixel-exact BMP -> JP2 -> TIFF live gate.

### Extended Colour-Space Signalling And Preservation

- Added explicit JP2 metadata for CMYK (EnumCS 12), default-parameter CIELab
  (14), e-sRGB (20), and e-sYCC (24). `ColorSpace` reports their semantics and
  `wrapPlanarColorCodestream` emits full-resolution native-plane wrappers.
- Added plane-exact 8-bit encode/wrap/parse/decode roundtrips for all four
  spaces and a sampled odd-origin e-sYCC regression using an independent
  Kakadu codestream. An independent Grok 20.3.4 EnumCS 12 fixture additionally
  matches every native CMYK sample from its ImageMagick source. The colour
  boundary never mutates native samples.
- Kept conversion fail-closed: `decode-temp-jp2` rejects these spaces rather
  than treating three components as RGB or CMYK's fourth component as alpha.
  CIELab EP parameters are not yet interpreted; only the standardized default
  encoding with no EP fields is accepted.

### Unaligned-Origin Sampled sYCC

- Extended direct unsigned 8/16-bit sYCC 4:2:2 and 4:2:0 conversion to odd
  image origins. Missing leading chroma positions use code zero, and 4:2:0
  preserves OpenJPEG's two-row left-edge phase; native decoded planes remain
  unchanged.
- Added a Kakadu 8.4.1 native 4:2:0 codestream with `XOsiz=5`, `YOsiz=3`; only
  its container colour-space enum is relabelled to sYCC. All 3,072 converted
  samples match an embedded OpenJPEG 2.5.4 reference TIFF, for single- and
  multi-tile decode, with focused 8/16-bit synthetic edge tests.
- Live `z2k` output matches the OpenJPEG reference with ImageMagick `AE=0`.
  Grok 20.3.4 retains this fixture as YCbCr rather than providing a converted
  RGB reference, so that producer/decoder caveat stays explicit.

### Non-Recursive Batch Conversion

- Added native shorthand batch dispatch for `z2k *.tif .jp2 [options]` and the
  reverse `z2k *.jp2 .tif [options]`. Quotes are not part of the syntax:
  z2000 expands intact `*`/`?` patterns itself and also accepts the explicit
  input list produced by shells such as Bash. Internal matching is ASCII
  case-insensitive and limited to filenames in one concrete directory.
- Batch planning is deterministic and happens before conversion. It rejects an
  empty match, wildcard directory segments, invalid target extensions, and
  output-name collisions. Per-file conversion reuses the ordinary command
  path and options; existing targets retain single-file overwrite behavior.
- Added focused matcher/planner tests plus a live multi-file TIFF-to-JP2 smoke.

### ICC Matrix/TRC RGB Conversion Boundary

- Added `src/icc.zig`, a bounded ICC v2/v4 RGB matrix/TRC parser and converter
  for unsigned 8/16-bit `RgbImage` samples. It accepts PCSXYZ input, display,
  and colour-space profiles with `rXYZ`/`gXYZ`/`bXYZ` plus `curveType` or
  `parametricCurveType` TRCs, converts through D50 PCSXYZ to sRGB, clips at the
  explicit tool boundary, and rejects malformed, LUT, non-RGB, and non-PCSXYZ
  profiles.
- Added opt-in `decode-temp-jp2 --convert-to-srgb`. Default JP2-to-TIFF
  behavior still preserves restricted ICC bytes and samples unchanged; the new
  flag requires a full-resolution three-component restricted-ICC JP2 and emits
  converted sRGB samples without copying the source profile to the TIFF.
- Embedded official eciRGB v2 ICC v2/v4 and CC0 Adobe RGB (1998)-compatible
  ICC v2/v4 fixtures. Their 8/16-bit conversion vectors match independent
  ImageMagick 7.1.2 / LittleCMS relative-colorimetric reference rasters within
  the documented quantization tolerance; fixture licenses and hashes are kept
  beside the profiles.

### Sampled sYCC Conversion Boundary

- Added direct unsigned 8/16-bit sYCC 4:2:2 and 4:2:0 native-plane conversion
  for chroma-grid-aligned image origins. The converter validates Cb/Cr geometry
  and avoids materializing three full-resolution intermediate planes.
- Embedded 7x5 Kakadu 8.4.1 sYCC fixtures with odd right/bottom dimensions;
  every converted RGB sample matches both OpenJPEG 2.5.4 and Grok 20.3.5.
  Unaligned image origins remain explicitly fail-closed.
- Exposed independent SIZ image and tile-partition origins through `jp2.Info`,
  added native planar decode profiling, and taught `jp2-info` to report origins.

### sYCC 4:4:4 Conversion Boundary

- Added explicit JP2 colour-space metadata for grayscale, sRGB, enumerated
  sYCC, and restricted ICC selection. `jp2-info` now reports the selected
  interpretation instead of leaving three-component samples ambiguous.
- Added checked unsigned 8/16-bit sYCC 4:4:4 to sRGB conversion at the
  JP2-to-TIFF boundary. Native codestream planes remain unchanged, and sampled
  sYCC conversion stays fail-closed pending a registration/interpolation gate.
- Embedded a Kakadu 8.4.1 sYCC fixture whose converted raster matches OpenJPEG
  2.5.4, plus clipping, precision, layout, and malformed chroma-sampling tests.

### Sampled Tile-Partition Origins

- Added explicit sampled-planar SIZ image and tile-partition origins through
  `LosslessOptions`. Component dimensions, tile cropping, packet geometry, DWT
  parity, strict multi-tile context, and JP2 tile counts now retain the two
  coordinate origins independently; other encode entry points stay fail-closed.
- Added malformed-grid gates plus an odd clipped 3x3 4:2:0 roundtrip with exact
  strict packet audit and 1/8-thread determinism.
- Embedded an independent Kakadu 8.4.1 fixture with `Sorigin={3,5}` and
  `Stile_origin={0,1}`. z2000 reconstructs its native planes exactly, while
  Kakadu reconstructs matching z2000 output byte-for-byte.

### Sampled Reordered POC

- Added one reference-grid scheduler for LRCP, RLCP, RPCL, PCRL, and CPRL over
  unequal component precinct grids. Sampled POC composition uses a stable
  component-local packet identity, rejects incomplete schedules, and drives
  both encode merge and strict decode without duplicating T1 payloads.
- Added main- and first-tile-part-header POC emission for single- and
  multi-tile sampled output, including `Psot`/TLM accounting, PPT, SOP/EPH,
  all five progression orders, odd 3x3 tile grids, and 1/8-thread determinism.
  PPM+POC remained fail-closed at this stage.
- Strict T2 now detects non-contiguous precinct revisits. Canonical streams keep
  the existing one-active-precinct fast path; reordered schedules preserve
  inclusion tag-tree, zero-bitplane tag-tree, and block state per precinct.
- Live single- and multi-tile 4:2:0 output for all five orders is accepted by
  OpenJPEG 2.5.4, Grok 20.3.6, and Kakadu 8.4.1. Kakadu reconstructs every
  native plane pixel-exactly. OpenJPEG and Grok both report success but their
  upsampled sampled+POC rasters disagree, recorded as an interop caveat rather
  than claimed pixel agreement.

### Sampled Multi-Tile Packet Layouts

- Generalized the planar tile front end to accept explicit component-grid tile
  coordinates and run reversible 5/3 with absolute-origin parity. The original
  single-tile entry point delegates to the same implementation.
- Added sampled multi-tile encode with one tile-part per reference tile. Every
  tile derives component-local bounds, DWT origins, precinct plans, T2 state,
  and output packet order from the absolute SIZ grid; one and three untargeted
  layers roundtrip native planes on aligned and odd-boundary grids.
- Reused the single-tile framing helpers for inline PLT/PLT-less, tile-local
  PPT with body-length PLT, and one checked PPM group per codestream-order tile
  part without PLT. Layout selection reuses each tile's merged RPCL stream and
  does not rebuild DWT, T1, or T2 artifacts.
- The full SOP/EPH matrix, malformed PPT/PPM lengths, tile-local SOP sequence,
  and 1/8-thread determinism are covered. Live odd-boundary 3x3, three-layer
  4:2:0 streams in all four layouts decode through OpenJPEG 2.5.4 and Grok
  20.3.6 to identical component rasters; Kakadu 8.4.1 reproduces all native
  planes pixel-exactly. Mixed precision, sampled MCT, and sampled 9/7 remain
  fail-closed.
- Extended `readStrictPacketCatalog` to aggregate the same validated tile-local
  sampled catalogs used by strict pixel decode. The layout matrix now requires
  identical packet identities, normalized offsets/lengths, and packet bytes
  across inline PLT/PLT-less, PPT, PPM, and every SOP/EPH combination.

### Sampled Encode Packet Layouts

- Added `LosslessOptions.plt`, defaulting to true, and opened PLT-less output
  for the bounded sampled single-tile encoder. `Psot` and optional TLM account
  for the shorter tile-part while strict decode derives packet spans from T2
  headers.
- Reused the common packed-header helpers to emit sampled PPT with body-length
  PLT and sampled main-header PPM without redundant PLT. Inline, PLT-less,
  PPT, and PPM now cover every SOP/EPH combination and one or more untargeted
  layers without a second packet-state model.
- The layout matrix reconstructs identical strict packet payloads, native
  planes, and byte-identical 1/8-thread output. Live three-layer 4:2:0 streams
  decoded through OpenJPEG 2.5.4 and Grok 20.3.6 with identical component
  outputs across layouts; Kakadu 8.4.1 returned all native planes pixel-exactly.

### Planning Sync After PRs #150-#157

- Reconciled the active documentation with the sampled-component campaign:
  PRs #150-#153 completed bounded sampled inline/PPT/PPM strict decode with
  SOP/EPH coverage, while PRs #154-#155 added single-tile sampled reversible
  encode with one or more untargeted quality layers.
- Recorded PRs #156-#157 as the current 5/3 performance baseline: an eight
  worker DWT cap followed by a persistent phase pool, both with byte-identical
  lossless output.
- Made `next_steps.md` the single active feature queue and archived the older
  overlapping feature plan. The next ISO slice is sampled encode packet-layout
  breadth, followed by sampled multi-tile encode and remaining origin/POC
  geometry.

### Performance

- Ported the 9/7 driver's persistent barrier thread pool to the reversible 5/3
  DWT (`wavelet_int.zig`), so both drivers share one design and the 5/3 phase
  no longer spawns fresh threads for each of its ten per-transform phases. The
  pool spawns `worker_count - 1` workers once and releases them per phase via a
  generation counter; the caller runs the final band. Band splits are
  unchanged, so lossless codestreams and decoded pixels stay byte-identical.
  Kept for a clean 2.8% lossless encode t16 improvement (inverse DWT stage
  ~27% faster) with no regression on decode or t1. See the second 2026-07-15
  `benchmarks.md` record.
- Capped the reversible 5/3 DWT phase at eight workers (`wavelet_int.zig`
  `max_dwt_workers` 32 -> 8), matching the 9/7 driver. The memory-bound DWT
  bands stop scaling past the eight physical cores on the x86 benchmark host,
  so the uncapped setting let the lossless inverse DWT regress at the full
  16-thread setting (17.3 ms) relative to eight threads (12.8 ms). Capping
  restored t16 to t8 and improved lossless decode t16 by 7.8% and encode t16 by
  6.1% with byte-identical codestreams and decoded pixels; T1 still receives
  the full caller thread count. See the 2026-07-15 `benchmarks.md` record.
- Removed `src/tmp_sl.zig`, an unreferenced hex-dump scaffold accidentally
  committed with the sampled quality-layer work.

### Sampled Reversible Encode (Single-Tile RPCL)

- New `codestream.encodeLosslessSampledPlanarWithOptions`: a planar no-MCT
  writer for 1..4 unsigned 8/16-bit components with explicit per-component
  dimensions and XRsiz/YRsiz subsampling. It encodes each component
  independently through the single-component scaffold at its own dimensions,
  then merges the per-component packet streams into the canonical sampled
  RPCL order (`packet_plan.sampledRpclPackets`); SIZ emits per-component
  XRsiz/YRsiz and a dedicated single-tile-part inline+PLT assembler carries
  the merged stream. Single-tile, inline headers, reversible 5/3, one or
  more untargeted quality layers (the merge indexes each component's stream
  at resolution offset + precinct * layers + layer).
- Verified: z2000 strict decode reproduces every native component plane
  across 2-, 3-, and 4-component 4:2:0/4:2:2/mixed layouts and 1/2/3 quality
  layers; the encoded
  stream decodes byte-identically to the trusted Kakadu 4:2:0 fixture
  through both z2000 (in-suite equivalence) and OpenJPEG 2.5.4 / Grok 20.3.6
  (out-of-band per-component PGX); cross-thread output is deterministic; and
  MCT, irreversible 9/7, non-RPCL orders, multi-layer, all-1 sampling, and
  dimension mismatches fail closed.
- This also supplies the independent-producer interop evidence the sampled
  packed-header decode work (PPT/PPM/SOP-EPH) was missing: our sampled
  encoder and Kakadu produce streams the reference decoders agree on.

### Sampled SOP/EPH Placement Coverage

- The strict decoder already handled SOP body frames and EPH header
  terminators on subsampled streams in all three header layouts; this
  slice proves it. The test repacker can now inject SOP/EPH while
  repacking (advertising the bits in COD Scod): inline layouts frame each
  packet as [SOP] header [EPH] body, packed layouts keep [SOP] body in the
  tile part with EPH terminating each packed header, and PLT entries under
  PPT count the SOP frame into the body length.
- Coverage matrix: single-tile and shifted-origin four-tile 4:2:0 fixtures
  x {inline, PPT, PPM} x {SOP+EPH, SOP-only, EPH-only} all decode
  plane-exact against the unframed originals, and a corrupted SOP sequence
  number fails closed in every placement.

### Sampled PPM Decode

- Subsampled streams now accept main-header PPM packed headers: the strict
  metadata gate and the per-tile-part reader drop their sampled PPM terms,
  and the sampled multi-tile driver forwards the collected PPM groups into
  the per-tile catalog reader. At this stage PPM combined with progression-
  order changes stayed fail-closed (an explicit guard mirrored the non-sampled
  rule).
- The test repacker gained a `.ppm` placement mode: packet headers move
  into main-header PPM markers with one group per tile-part (via the
  encoder's own `ppm.buildMarkerPayloads` framing) and the tile-parts stay
  PLT-less, mirroring the encoder's PPM layout.
- Four 4:2:0 Kakadu fixtures (single- and four-tile, aligned and shifted
  origin) repack into PPM form and must decode plane-exact against their
  inline originals with matching audit counts; truncated PPM payloads and,
  at this stage, PPM+POC combinations failed closed.

### Sampled Multi-Tile PPT Decode

- The multi-tile per-tile-part reader now accepts PPT packed headers on
  subsampled streams: its packed-header branch already consumed the sampled
  sequence through the per-tile component-local stateful precinct groups, so
  the sampled+PPT term leaves that gate as well. Sampled PPM (and external
  packed headers generally) stay fail-closed.
- `collectStrictInlinePacketSpans` handles multi-tile streams: it walks the
  Stage B tile-part spans in stream order with lazily built per-tile
  sequences and stateful groups, reporting the same header/body spans and
  tile-part frames as the single-tile walk.
- The test repacker additionally emits a PLT carrying the packed-header
  body lengths, keeping Stage B span accounting on its PLT-backed path; the
  three four-tile 4:2:0 Kakadu fixtures (aligned, shifted origin, shifted
  origin with POC) repack into per-tile-part PPT form and must decode
  plane-exact against the inline originals with matching audit counts,
  failing closed on truncated packed headers.

### Sampled Single-Tile PPT Decode

- The strict single-tile reader now accepts PPT packed headers on subsampled
  streams: the packed-header branch already walked the canonical sampled
  RPCL sequence through the component-local stateful precinct groups, so the
  sampled+PPT rejection is removed for the single-tile path. Multi-tile
  sampled PPT and PPM (sampled or not beyond the existing envelope) stay
  fail-closed.
- New `collectStrictInlinePacketSpans` diagnostic reports per-packet
  header/body byte spans and tile-part frames for strict inline-header
  PLT-less single-tile streams (SOP/EPH-free); it is the splitting oracle
  the tests use to repack inline fixtures into PPT form for layouts the
  encoder cannot produce yet.
- Tests repack all four single-tile 4:2:0 Kakadu fixtures (multi-precinct,
  shifted origin, main-header POC, tile-header POC) into PPT and require
  plane-exact decode against the inline originals, matching audit counts,
  and fail-closed/differing behavior for corrupted or truncated packed
  headers. The repacked fixtures prove structure; an independent producer
  fixture remains the open interop evidence per the queue.

### Documentation Plan Consolidation

- Made `roadmap.md` the strategic source and `next_steps.md` the only ordered
  implementation queue. Added `docs/README.md` to describe document ownership
  and update rules.
- Replaced the checkpoint-heavy active optimization plan and scaffold-era
  architecture with concise current documents. Preserved the full architecture,
  optimization, SIMD, multi-tile, roadmap, and next-steps histories under
  `docs/archive/`.
- Clarified throughout that 100/100 applies to the explicitly bounded
  scorecards and is not a claim of complete JPEG2000 Part 1 or JPX coverage.

### Reference-Grid Sampled Output (F3b Slice 9)

- Added `decodeLosslessPlanarUpsampled` and its options/profiled variants.
  They expand native component planes by nearest-neighbour replication anchored
  to absolute SIZ `XOsiz/YOsiz` and `XRsiz/YRsiz`, without silently applying a
  colour transform.
- Added checked RGB interleaving for three equal-precision full-resolution
  planes. `decode-temp-jp2` now converts bounded sampled sRGB JP2 input to TIFF
  through that explicit boundary while preserving the native-plane API.
- Pinned zero-origin, shifted-origin, multi-tile, PLT-less, and canonical-POC
  cases against the existing independent Kakadu fixtures. Sampled packed
  headers, reordered POC, and sampled encode remain fail-closed.

### Canonical Sampled RPCL POC Decode (F3b Slice 8)

- Added sampled-component POC schedule validation over the canonical
  reference-grid RPCL sequence. Main-header and first-tile-part-header records
  may overlap, but their first visits must preserve packet-for-packet RPCL
  order and cover the complete stream.
- Added independent Kakadu 4:2:0 POC fixtures for main- and tile-header marker
  placement, PLT and PLT-less packet spans, and shifted-origin four-tile decode.
- Non-RPCL or reordered sampled schedules fail as `UnsupportedPayload`;
  incomplete schedules fail as `InvalidCodestream`. Packed sampled packet
  headers remain fail-closed pending an independent generator.

### Shifted-Origin Multi-Tile Subsampling Decode (F3b Slice 7)

- Carried SIZ `XOsiz/YOsiz` through strict metadata and rebuilt multi-tile
  grids from the original absolute reference coordinates instead of silently
  normalizing them to zero.
- Made sampled-plane and RGB tile assembly translate absolute tile/component
  rectangles back to image-local output coordinates while retaining absolute
  origins for packet planning and inverse 5/3 lifting.
- Added PLT-backed and PLT-less Kakadu 4:2:0 four-tile fixtures at
  `XOsiz/YOsiz=5/3`. Both audit 102 packets and 198 blocks and reconstruct the
  native 32x32/16x16/16x16 planes pixel-exactly. Distinct tile-partition
  origins remain fail-closed.

### Multi-Tile Component Subsampling Decode (F3b Slice 6)

- Extended the bounded RPCL/no-MCT/reversible-5/3 planar decoder across real
  tile grids. Each tile now derives aggregate packet counts from its sampled
  component plans and preserves independent inclusion, zero-bitplane, and
  `numlenbits` state while PLT-backed or open-ended inline packets are read.
- Corrected sampled RPCL ordering at non-top-left tile boundaries by clamping
  precinct reference positions to the tile origin before component ordering.
- Added independent Kakadu 4:2:0 four-tile fixtures with and without PLT. Both
  audit 36 packets and 86 blocks and reconstruct the native 32x32/16x16/16x16
  planes pixel-exactly. Packed headers, POC, shifted multi-tile origins, and
  subsampled encode remain fail-closed.

### Origin-Aware Subsampling Decode (F3b Slice 5)

- Single-tile strict metadata now builds packet plans from the actual SIZ tile
  rectangle instead of normalizing `XOsiz/YOsiz` to zero.
- Relaxed JP2 validation for matching nonzero image/tile origins while keeping
  a distinct tile-partition origin fail-closed.
- Added PLT-backed and PLT-less Kakadu 4:2:0 fixtures at `XOsiz/YOsiz=5/3`.
  Their clipped 3x3/5x5 precinct grids audit 60 packets and 139 blocks and
  reconstruct all 32x32/16x16/16x16 samples exactly.

### Component-Local PLT-Less T2 State (F3b Slice 4)

- Reworked the strict open-ended packet reader to own separate precinct-state
  slots over each component's sampled geometry instead of sharing the
  component-zero block index.
- Inclusion and zero-bitplane tag trees plus `numlenbits` now persist correctly
  while PLT-less packet spans are derived from unequal component precinct
  grids.
- Added a second independent Kakadu 32x32/16x16/16x16 4:2:0 fixture without
  PLT. Both PLT-backed and PLT-less streams audit 30 packets and 85 blocks and
  reconstruct every native-plane sample exactly.

### Reference-Grid Subsampling Packets (F3b Slice 3)

- Added an RPCL sequence builder that projects component-local precincts by
  `XRsiz/YRsiz` onto the image reference grid and merges unequal grids in ISO
  resolution-position-component-layer order.
- Strict metadata now derives aggregate per-resolution packet counts from all
  component plans, and strict T2/T1 reconstruction consumes those local
  precinct indexes without a shared-grid scan.
- Added a checked-in Kakadu 32x32/16x16/16x16 4:2:0 JP2 with 8x8 precincts and
  a pixel-exact 30-packet decode gate. SIZ/PLT topology mismatches fail as
  `InvalidCodestream`; PLT-less state followed in Slice 4 and nonzero origins
  in Slice 5, while packed-header, POC, and multi-tile profiles remain
  fail-closed.

### Component-Local Subsampling Decode (F3b Slice 2)

- Added component-local sampled bounds, subbands, code-block partitions, RPCL
  selectors, strict block-catalog dimensions, and origin-aware inverse 5/3
  reconstruction for bounded subsampled streams.
- Extended `SamplePlanes` with per-component dimensions and a checked
  variable-layout allocator. The planar decoder now returns native-size planes
  instead of silently upsampling chroma.
- Promoted the embedded Kakadu 4:2:0 fixture from metadata-only rejection to a
  pixel-exact 8x8/4x4/4x4 strict T2/T1/DWT roundtrip. Unequal multi-precinct
  component grids followed in F3b Slice 3.

### Component-Subsampling Metadata Audit (F3b Slice 1)

- Added per-component SIZ `XRsiz/YRsiz` metadata to `jp2.Info` and exposed it
  through `componentSampling`; `jp2-info` prints non-unit sampling layouts.
- JP2 parsing accepts bounded nonzero sampling factors while normal writer
  wrappers retain unit-sampling validation. Pixel reconstruction followed in
  F3b Slice 2.
- Added an embedded Kakadu 8x8 4:2:0 JP2 fixture (`1x1,2x2,2x2`) plus zero
  sampling corruption and wrapper rejection gates.

### Mixed-Precision Strict Encode (F3a Slice 3)

- Extended the bounded planar encoder to unsigned mixed 8/16-bit components
  on the single-tile RPCL, reversible 5/3, no-MCT path. Component-local DC
  shifts and packet-scaffold Mb values now follow each SIZ precision.
- Added component-specific SIZ output, QCD inheritance from component zero,
  and QCC emission for differing components. The JP2 writer now emits
  variable-BPC `ihdr` plus `BPCC` through `wrapPlanarCodestream`.
- Added an 8/16/8 codestream/JP2 roundtrip with exact marker checks. A live
  64x64 output decoded pixel-exactly through OpenJPEG 2.5.4, Grok 20.3.6, and
  Kakadu 8.4.1 (all nine PGX component comparisons had zero mismatches).

### Mixed-Precision Strict Decode (F3a Slice 2)

- Carried unsigned 8/16-bit component precision and per-component QCD/QCC
  metadata through the strict codestream header, packet geometry, and T1
  nominal-bitplane reconstruction.
- Added per-plane inverse DC shifts and a mixed-precision `SamplePlanes`
  carrier for bounded single-tile RPCL, reversible 5/3, no-MCT decode.
- Added a pixel-exact embedded Kakadu 8/16/8 QCC fixture plus malformed-QCC
  and unsupported-MCT gates. The legacy RGB/TIFF API and mixed-precision
  encode remain fail-closed.

### Mixed-Precision BPCC Metadata Audit (F3a Slice 1)

- Extended `jp2.Info` with fixed per-component bit-depth metadata. Uniform
  files retain the existing `bits_per_component` value; mixed BPCC files use
  zero there and expose their unsigned 8/16-bit values through
  `component_bit_depths` and `componentBitDepth`.
- JP2 parsing now accepts bounded mixed 8/16-bit BPCC layouts only when every
  descriptor agrees with the matching codestream SIZ component. Signed,
  unsupported, missing, duplicate, or mismatched descriptors fail closed.
- `jp2-info` reports mixed component depths explicitly. Pixel reconstruction
  followed in F3a Slice 2.

### RGB-Triplet RCT With Independent Alpha (F2 Slice 3)

- Extended the bounded four-component reversible path so COD MCT=1 applies
  RCT only to RGB planes 0..2; the final alpha plane is independently DC
  level-shifted, wavelet transformed, packetized, and reconstructed.
- The strict planar reader and JP2 validator now accept this reversible RGBA
  profile while gray+alpha MCT, RGBA ICT, and irreversible four-component MCT
  remain fail-closed. Explicit no-MCT RGBA remains supported.
- `tiff-to-jp2` now selects RCT by default for RGBA and no MCT for gray+alpha.
  Added 8/16-bit transform and codestream roundtrips, COD MCT marker checks,
  JP2 `cdef` validation, and an RCT-backed TIFF/ICC alpha roundtrip.
- A live 32x32 RCT+alpha JP2 is accepted by OpenJPEG 2.5.4, Grok 20.3.6,
  and Kakadu 8.4.1. Grok/Kakadu TIFF output is pixel-exact and preserves
  unassociated alpha; OpenJPEG again proves codestream acceptance but omits
  TIFF ExtraSamples tag 338.

### TIFF ExtraSamples Alpha Conversion (F2 Slice 2)

- Added a shared `color.AlphaMode` plus `tiff.AlphaImage` for chunky 8/16-bit
  gray+alpha and RGBA. The strict TIFF reader/writer accepts exactly one final
  ExtraSamples value 1 (associated) or 2 (unassociated), preserves ICC bytes,
  and rejects unspecified, malformed, or multiple auxiliary samples.
- Connected `tiff-to-jp2` and strict JP2-to-TIFF decode to the 2/4-component
  reversible no-MCT planar path. WhiteIsZero normalization changes only the
  grayscale plane; alpha samples are never silently premultiplied or
  unpremultiplied. At this intermediate slice explicit RCT/ICT remained
  fail-closed; reversible RGBA RCT lands in slice 3 above.
- Added 8-bit gray+alpha and 16-bit RGBA TIFF roundtrips, malformed
  ExtraSamples coverage, and a complete TIFF RGBA -> JP2 -> strict decode ->
  TIFF regression preserving pixels, alpha mode, and ICC payload bytes.
- Live 32x32 RGBA output is accepted by OpenJPEG 2.5.4, Grok 20.3.6, and
  Kakadu 8.4.1. Grok/Kakadu TIFF outputs preserve unassociated alpha and are
  pixel-exact against the source. OpenJPEG decodes the JP2 but its TIFF writer
  omits ExtraSamples tag 338, so that leg is recorded as codestream acceptance
  rather than a semantic TIFF roundtrip.

### Bounded JP2 Alpha Channel Definitions (F2 Slice 1)

- Added `jp2.AlphaMode` and `wrapPlanarAlphaCodestream` for gray+alpha and
  RGBA wrappers over the existing 2/4-component no-MCT planar codestreams.
  The final plane is signalled as unassociated opacity (`cdef` Typ 1) or
  associated/premultiplied opacity (Typ 2), with whole-image association 0;
  pixels are never silently premultiplied or unpremultiplied.
- The strict JP2 reader now accepts 2/4-component layouts only when a complete
  identity-color-plus-alpha `cdef` is present, exposes the alpha mode through
  `Info`, and rejects missing, duplicate, mistyped, or reassociated entries.
  COC/QCC validation storage now follows the four-component bound.
- Added local gray+alpha/RGBA wrapper-to-strict-planar roundtrips and malformed
  `cdef` coverage. TIFF ExtraSamples is connected by F2 slice 2 above;
  RGB-triplet-only MCT was still fail-closed at this first slice and lands in
  slice 3 above.

### Bounded Planar Component Layouts (F1c) And Grayscale Unification

- New codestream-level surface for 1..4-component no-MCT layouts:
  `color.SamplePlanes` carries one unsigned 8/16-bit plane per component,
  `encodeLosslessPlanarWithOptions` encodes single-tile reversible 5/3 RPCL
  streams with SIZ Csiz = plane count (quality layers and rates included),
  and `decodeLosslessPlanar`/`decodeLosslessPlanarWithOptions` strict-decode
  them back to planes. At this F1 milestone non-3-component streams were
  MCT-free; the bounded RGBA RCT extension lands in F2 slice 3 above.
  Csiz > 4 stays fail-closed.
- The strict metadata/catalog/assembly machinery was already component-count
  generic; the {1,3} guards widened to the bounded envelope
  (`max_codestream_components = 4`) and the [3]-sized catalog arrays grew
  accordingly. Multi-tile remains 3-component only.
- The grayscale encoder, decoder, and tile builder are now thin one-plane
  delegates of the planar path (completing the F1 stage-b plumbing
  deletion); grayscale and RGB outputs verified byte-identical to the
  pre-change binary.
- Interop: 64x48 2- and 4-component streams decode pixel-exactly through
  OpenJPEG 2.5.4 and Grok 20.3.6 (12/12 per-component PGX legs).
- Documentation pass: README (status/rc1, features, supported boundary,
  docs index gained the SIMD plan), docs/api.md (planar API, z2k/shorthand
  CLI examples), and the now-archived feature plan (F1 marked complete, F2
  next) are
  reconciled with the current state.

### z2k Alias And All-Threads Default

- The build installs the CLI twice: as `z2000` and as the short alias
  `z2k` (a portable copy of the same artifact). Every command and option
  behaves identically under both names.
- The encode and decode commands now default to all logical CPU threads
  instead of one; `--threads N` limits the workers and `--threads 0` still
  means all. The resolution happens at the CLI boundary only — the library
  defaults (`LosslessOptions.threads`/`DecodeOptions.threads` = 1) are
  unchanged, and output streams are thread-count invariant (covered by the
  existing cross-thread determinism gates), so encoded bytes do not change.
- README examples use the alias and drop the now-redundant `--threads 0`.

### CLI Shorthand Conversion Syntax

- Conversions no longer need a subcommand: `z2000 input.tif output.jp2`
  routes to the TIFF encoder and `z2000 input.jp2 output.tif` to the strict
  JP2 decoder, inferred from the two leading path extensions
  (case-insensitive `.tif`/`.tiff`/`.jp2`; options follow as before).
  Explicit subcommand names are matched first and keep working, and
  unrecognized extension pairs still print usage and fail.
- README command examples now call the built binary directly with the
  shorthand syntax instead of `zig build run --` invocations, and the usage
  text documents both shorthand forms.

### CLI: --threads 0 Selects All Logical CPUs

- The README has documented `--threads 0` as "use all logical CPU threads",
  but the CLI passed the zero straight into the codec layers, which
  correctly require an explicit nonzero worker count - so the documented
  conversion examples failed with InvalidCodestream. The zero is now
  resolved to the logical CPU count at the CLI boundary (encode and decode
  commands alike), and every README example runs verbatim; the rate-layered
  conversion example was verified through to a lossless roundtrip.

### Shared Single-Tile Codestream Assembly (F1 Stage B, First Slice)

- The RGB and grayscale encoders now share one component-count-generic
  `assembleSingleTileCodestream`: main header (SIZ/COD/QCD, optional POC,
  sidecar comments, TLM, PPM), the tile-part loop (SOT, tile-header POC,
  PLT/PPT, SOD, packet bodies), and EOC live in a single assembler driven
  by a `SingleTileAssemblyInput` view over the packet stream. The grayscale
  encoder's duplicated ~90-line assembly is gone; branches its gate rejects
  (POC/PPM/PPT) simply never fire.
- Byte-identical output verified against the pre-change binary across ten
  profiles: lossless archival, 9/7 lossy, three-layer LRCP, PPM, PPT,
  BYPASS+TERMALL, CPRL, 512x512 multi-tile, and grayscale with and without
  quality layers. Full suite green in Debug and ReleaseFast.
- The tile-part Psot length now uses a checked u32 cast in the shared
  assembler (previously the RGB path used an unchecked cast; oversized
  tile-parts now fail closed as ImageTooLarge).

### Component-Generic Plane Carrier (F1 Stage A)

- `color.RctPlanes` and `color.IctPlanes` are now instances of a shared
  generic `ComponentPlanesOf(Sample)` carrier holding `planes: [][]Sample`
  (bounded by `color.max_components = 4`) instead of fixed `y`/`cb`/`cr`
  fields. All call sites across the color, codestream, and tile-pipeline
  layers index components generically; the tile decode scaffold now sizes
  its carrier by the actual component count instead of allocating empty
  cb/cr planes for grayscale.
- Behavior is unchanged by construction and verified: six encode profiles
  (lossless archival, 9/7 lossy, 512x512 multi-tile, three-layer LRCP,
  BYPASS+TERMALL, 10-thread) plus grayscale encode and lossy/lossless decode
  are byte-identical to the pre-change binary, the full suite is green in
  Debug and ReleaseFast, and the maintained t10 metrics are perf-neutral
  (within +/-1.2%, inside the no-regression tolerance).
- The refactor also removes a latent double-free: the legacy sidecar decode
  path declared `errdefer` frees for planes whose ownership had already
  moved into the carrier that a `defer deinit` also released; ownership now
  transfers exactly once. This is the enabling slice for alpha, mixed
  precision, and CMYK layouts (archived feature-plan F1).

### Release Candidate Infrastructure

- Added a portable static `riscv64-linux-musl` release archive and a full
  QEMU-backed RISC-V test gate. The release binary does not require RVV.
- Made the Linux x86-64 release target explicitly use musl rather than the
  hosted runner's native libc while retaining native Linux tests.
- Added explicit SemVer prerelease labels for release builds, producing
  versions such as `0.1.0-rc.1+build.404.gabcdef12` while preserving the
  existing development and final-release forms.
- Added a manual-only GitHub release workflow with separate dry-run and publish
  modes. Commits and tag pushes cannot create releases. Publication requires
  an existing tag that matches the tested revision exactly.
- Added native Windows x86-64, Linux x86-64 musl, and macOS arm64 release
  packages, SHA-256 checksums, pinned Zig 0.16.0 downloads, and release notes
  that distinguish the engineering scorecard from formal certification.

### Parallel Inverse Color Transform

- Added SIMD-aligned band scheduling for inverse RCT and ICT in strict RGB
  decode. Large images use at most four workers; small images remain serial,
  spawn failures fall back safely, and RCT range errors propagate after joins.
- Preserved the fused three-component dequantize plus inverse 9/7 DWT path and
  handed the full requested thread count only to the following inverse ICT.
  Serial/parallel tests cover odd dimensions, SIMD tails, 8/16-bit data,
  overprovisioned thread counts, and worker-side range failures.
- On the Ryzen 5700X, the 30-run lossy t16 gate improved from
  148.2 +/- 5.1 to 136.5 +/- 4.1 ms (-7.9%); lossless and both t1 metrics had
  no credible regression. ReleaseFast lossless/lossy TIFF hashes match the
  baseline exactly.

### Persistent Parallel 9/7 Forward DWT

- Added a multi-plane 9/7 row/column band scheduler with private worker
  scratch and one persistent eight-worker pool per transform. The sequential
  level cascade and per-sample floating-point operation order are unchanged.
- Promoted the scheduler only into single-tile irreversible encode; multi-tile
  keeps tile-level scheduling, and decode keeps fused dequantize+inverse-DWT
  component jobs. A symmetric inverse kernel is standalone and oracle-tested,
  but its hot-path integration was rejected after regressing t16 decode by
  4.9%.
- The Ryzen 5700X interleaved gate improved lossy t16 encode from
  161.1 +/- 4.5 to 152.8 +/- 4.1 ms (-5.2%, 16 runs). t1 encode and both
  decode metrics had no credible regression. Streams remained byte-identical
  across baseline/candidate and t1/t16 (4,798,568 bytes, SHA-256
  `7597eb209f70f3dc36717c08b4e0029f4c65895758f549a029a1f0612fd9c9ee`).
- Added exact serial/parallel 9/7 oracle coverage for minimal, one-dimensional,
  odd, origin-shifted, SIMD-tail, and overprovisioned-worker geometries, plus
  end-to-end irreversible encode/decode thread determinism.

### S6 RISC-V Functional Gate, Feature Plan, And Remaining-Levers Assessment

- Closed the SIMD plan's S6 RISC-V gate: the full 360-test suite passed on
  `riscv64/alpine` under Docker Desktop's qemu binfmt emulation
  (`riscv64-linux-musl -Dcpu=baseline_rv64+v`, ReleaseFast, built via
  `zig test --test-no-exec`), proving the portable `@Vector` code —
  including the new 32-lane 9/7 lifting blocks — is functionally correct
  with RVV enabled. Functional gate only; no performance claims per the
  ISA policy. With S0-S4, S6 done and S3 closed, the SIMD plan's routine
  execution is complete; only the S5 research campaign remains as a
  deliberate decision.
- Added the feature plan, now archived as
  `docs/archive/feature-plan-2026-07-15.md`: the staged post-Part 1 breadth plan —
  F1 component-generic core (the enabling N-plane refactor), F2 alpha,
  F3 mixed precision/subsampling, F4 colourspace breadth (sYCC/CMYK,
  signalling-first), F5 format front ends (BMP -> PNG -> JPEG -> linear
  DNG -> OpenEXR), F6 EXIF/IPTC/XMP preservation — with dependencies,
  sizes, verification requirements, and explicit non-goals.
- Added optimization-plan Checkpoint #6: the honest remaining-levers
  assessment after the micro-optimization space measured out — parallel
  decode efficiency (t16 gap 2.1x vs Kakadu against 1.5x at t1) and the
  fused dequantize-into-inverse-DWT angle rank ahead of the S5 T1 SWAR
  research; the corrected pass profile shows lossy encode's largest pass
  is MQ refinement.

### Lossy Encode Timing Split And S6 Compile Gates

- Fixed the `--timings` phase attribution on the irreversible encode path:
  the whole ICT + 9/7 DWT + quantization front end used to account to the
  MCT row with an empty DWT row (the profile that drives optimization
  decisions reported "MCT 108.7 ms, DWT 0.000 ms"). The measured front end
  now splits ICT into the colour row and the fused per-plane DWT +
  quantization jobs into the wavelet row (post-fix on the 32-lane build:
  MCT 7.2 ms, DWT 62.5 ms). Output streams are bit-identical; the reversible
  path's accounting is unchanged.
- S6 compile half recorded: the `riscv64-linux-musl -Dcpu=baseline_rv64+v`
  exe build and the AVX-512 `x86_64_v4` build (16 i32 lanes, 32-lane f32
  blocks lowering to 2 zmm per lift step) both succeed at ReleaseFast. This
  was the compile-only checkpoint; the qemu run half was completed later and
  is recorded in the S6 close-out above.

### S3 Lane Audit Close-Out (9/7 Lifting Block Width 32)

- Closed the SIMD plan's S3 lane audit on the Ryzen 5700X. The 9/7 lifting
  block width (`simd.f32_block_lanes`) moves 16 -> 32 after an interleaved
  four-variant hyperfine A/B on the lossy profile: encode t1 -6.0%
  (836.3 -> 786.5 ms), decode t1 -4.3% on the 20-run confirmation
  (758.8 -> 726.2 ms), encode/decode t16 -4.9%/-5.1%, lossless unchanged,
  and all variants produced bit-identical streams. The 8-lane variant
  regressed both directions and narrowing `ict_lanes` to 4 stayed below the
  3% gate; both were reverted per the keep rule. A generated-code spot check
  (`-mcpu=native -femit-asm` probe root) confirmed the lifting lowers to
  256-bit AVX2 (`vmulps`/`vaddps` on ymm, scalar ops only in boundary
  tails) with no FMA contraction — intentional, since FMA would change f32
  rounding and break stream bit-exactness. A fresh four-codec ledger record
  at `66807d7` (lossless + lossy, t1/t16) is in `docs/benchmarks.md`;
  follow-up: re-run the block-width A/B on the M4 before assuming the NEON
  win.

### Encode T1 Pass Profiling

- Extended single-thread encode `--timings` with separate MQ significance,
  refinement, cleanup/RLC, RAW significance, and RAW refinement pass totals,
  including pass and symbol counts. A focused EBCOT test checks that the
  profile accounts for every emitted pass and symbol.
- On the Ryzen 7 5700X 2048x2048 lossless corpus, MQ significance is the
  largest encode pass group at 244.5 ms, followed by cleanup/RLC at 202.7 ms
  and MQ refinement at 166.6 ms. Cleanup remains the most expensive MQ group
  per symbol.
- Reverted two byte-exact candidates below the 3% keep rule: reusing an
  already-loaded cleanup coefficient for sign coding improved t1 encode by
  1.1%, while avoiding a duplicate full-width row-mask scan improved encode
  by 1.3% and decode by 1.9%. The next candidate should reduce per-symbol MQ
  significance work rather than add more stripe-level gating.
- A second measured series also stayed below the keep rule and was reverted:
  CLZ-batched MQ encode renormalization was neutral, removing a write-only
  context state byte improved encode by 1.2%, explicit four-row significance
  unrolling was neutral, and a one-claim-per-RGB-block worker queue was neutral
  in its 30-run confirmation. The optimization plan records the full numbers
  and now reserves further O3 work for a different context/column data layout.

### ISO MQ Decode Branch Layout

- Reordered the ISO MQ decoder around the arithmetic-code `c_high >= Qe`
  partition, sharing the MPS-side code before splitting fast and renormalizing
  transitions. The profiled reader mirrors the unchecked hot path exactly.
- Ryzen 7 5700X A/B measurements improved lossless t1 decode by 3.1% and
  lossy t1 decode by 3.9%; pooled t16 measurements were approximately 1%
  faster but scheduler-noisy. Decoded lossless and lossy TIFFs remained
  byte-identical.
- Reverted an immutable full-context transition-table candidate after it
  improved decode by only 0.7%, below the optimization keep rule.
- Added a focused four-codec 5/3 lossless benchmark record. z2000 now beats
  Grok encode at t16 but remains behind at t1 and on decode; profiling assigns
  88.2% of lossless encode to T1 and only 8.9% to 5/3 DWT.
- Kept the existing AVX2 8-lane i32 policy after it beat a forced 4-lane build
  by 7.9% encode t1, 3.5% encode t16, and 2.7% decode t1. Two MQ encoder
  layout/inlining candidates were byte-exact but reverted below the keep rule.

### Direct PCRD Distortion Capture And Lossy Benchmark Gate

- The direct ISO-MQ T1 encoder can now collect exact per-pass coefficient
  distortion while emitting the real significance, refinement, and cleanup
  passes. Rate-targeted single- and multi-tile encode reuse that metadata
  instead of rerunning the symbol reference coder for every block; TERMALL and
  legacy/style paths retain the conservative fallback.
- Added an exact oracle regression across default, BYPASS, vertical-causal,
  segmentation-symbol, and non-LL band styles. Pass distortions, pass metadata,
  and output bytes must all match the previous path.
- Extended both comparative harnesses with an optional two-layer ICT/9/7
  profile and aligned the Windows lossless marker, tile-part, BYPASS, and thread
  flags across z2000, Grok, OpenJPEG, and Kakadu.
- On Ryzen 7 5700X (warmup 2, 8 runs), z2000 lossy encode fell from
  2256/367 ms to 809/159 ms at t1/t16 (-64.1/-56.6%), with byte-identical
  output. Lossless performance was unchanged. Full tables are recorded in
  `docs/benchmarks.md`.

### Parallel 9/7 Component Pipeline

- The irreversible encode pipeline (per-component 9/7 DWT + deadzone
  quantization) and its decode mirror (dequantization + inverse 9/7 DWT) now
  run the three components as parallel jobs on the existing component-job
  infrastructure, exactly like the 5/3 path. Per-plane arithmetic is
  untouched, so streams and decodes stay byte-identical; single-thread runs
  keep the serial order. Multi-tile keeps this stage serial inside its
  already-parallel tile workers.
- Measured on M4 (hyperfine, warmup 2, 8 runs): lossy encode t10 -23.1%,
  lossy decode t10 -23.9% on top of the S1 kernels; t1 and the lossless
  archival profile are unchanged. Cumulative with S1, the lossy t10 profile
  is ~44-46% faster than the pre-campaign baseline.

### Vectorized 9/7 Wavelet (SIMD Plan S1)

- The irreversible 9/7 DWT now lifts on the line split into contiguous
  even/odd halves (16-lane blocks) instead of gathering interleaved samples
  into 2-lane vectors, and the vertical pass processes 16-column bands with
  wide row-vector lifts instead of per-column strided gathers. Horizontal
  line copies are gone. Results are bit-identical to the previous
  implementation (proven by a scalar-reference matrix test across 16x16
  dimensions, 4 origins, 3 levels, plus byte-identical 2048x2048 lossy and
  lossless streams).
- Measured on M4 (hyperfine, warmup 2, 8 runs, keep rule >=3% with
  non-overlapping +/-sigma): lossy encode t1 -11.6%, t10 -28.1%; lossy
  decode t1 -13.2%, t10 -28.9%. The lossless archival profile is unchanged.
- The follow-up S2 candidate (vectorized quantize/dequantize band loops)
  measured -1.0% to -2.1% and was reverted per the keep rule; numbers are
  recorded in the archived SIMD-plan progress log.

### Reproducible Comparative Benchmark Ledger

- Added `docs/benchmarks.md` as an append-only record of comparative runs,
  including commit and application version, date, machine and OS, power state,
  tool versions, input checksum, exact codec profile, thread count, statistics,
  output sizes, and correctness validation.
- Made `tools/bench_compare.sh` compare explicit one-thread and equal-N-thread
  configurations for z2000, Grok, and OpenJPEG. Grok is pinned to CPU execution;
  optional `BENCH_RESULTS_DIR` exports Hyperfine JSON for all benchmark groups.
- Recorded the 2026-07-13 Apple M4 baseline against Grok 20.3.6 and OpenJPEG
  2.5.4, including native-output and common-z2000-stream decode measurements.

### Conservative Application Versioning

- Established `0.1.0` as the first pre-1.0 application/API line in the
  root `VERSION` file; this is intentionally separate from internal `.z2000`
  payload versions and JPEG2000 syntax/profile signaling.
- Build provenance is generated as valid SemVer. Development binaries report
  `0.1.0-dev.BUILD+gCOMMIT[.dirty]`; release-mode binaries report
  `0.1.0+build.BUILD.gCOMMIT[.dirty]`. The build number is the reachable Git
  commit count and the revision is an eight-character SHA.
- Added `z2000 --version`/`-V`, typed runtime version constants, source-archive
  fallback `0.1.0-dev.0+gunknown`, and deterministic `-Dbuild-number`,
  `-Dgit-sha`, and `-Dgit-dirty` overrides for CI/package builds.
- Documented the pre-1.0 increment policy, release tags, full-history
  requirement, dirty-worktree meaning, and the gate for eventually declaring
  1.0.0.

### Bounded JP2 Palette Vertical And 100/100 Scorecard

- Added `jp2.Palette`, `wrapPaletteCodestream`, and `extractPalette` for a
  deliberately bounded Part 1 layout: one unsigned 8/16-bit index component,
  three uniform unsigned 8/16-bit RGB `pclr` columns, explicit identity `cmap`,
  sRGB `colr`, and optional identity RGB `cdef`.
- `Palette.expand` uses checked dimensions, allocation sizes, palette indices,
  and interleaved RGB output. Missing mappings, malformed lengths, duplicate or
  nonidentity columns, signed/mixed palettes, ICC-first palette colour, alpha,
  and indices outside the table fail closed.
- `decode-temp-jp2` now decodes the one-component codestream through the shared
  grayscale ISO-MQ path and expands supported palette output to RGB TIFF;
  `jp2-info` reports codestream and output component counts separately.
- The local 8/16-bit fixture matrix covers emit, parse, extract, strict decode,
  expansion, `cdef`, truncation, bad `cmap`, and out-of-range indices. A live
  macOS fixture decoded through OpenJPEG 2.5.4 and Grok 20.3.6 to RGBA pixels
  identical to z2000 (`tiffcmp` exit 0 for both).
- This closes the final containers/metadata point and moves the engineering
  scorecard from **99/100 to 100/100**. The score remains an implementation
  estimate, not formal ISO certification; alpha, mixed component precision,
  general N-component layouts, broader colour spaces, and JPX remain explicit
  future breadth.

### Gain-Normalized Irreversible PCRD

- Corrected irreversible PCRD weighting to remove the ISO subband gain before
  applying the 9/7 synthesis norm, matching OpenJPEG's Tier-1 distortion
  model and the measured z2000 inverse basis norms (`HL / 2`, `HH / 4`).
- On the profile-matched 256x256 ladder, z2000 layer PSNR improves by
  0.26/0.38/0.36/1.44 dB. The OpenJPEG deficit is now
  1.60/0.31/0.65/0.15 dB (0.68 dB average versus 1.31 dB before); exact PLT
  prefixes and thread determinism are pinned in-tree. The benchmark now gives
  OpenJPEG matching levels, order, code-blocks, and precincts.
- Lossy encode/decode moves from 14/15 to 15/15 and the full Part 1 estimate
  moves from 98/100 to 99/100. Extreme-low-rate tuning remains useful but is no
  longer treated as a missing codec capability.

### Grayscale JP2 Encode And Strict Decode

- Added a real one-component coefficient, ISO-MQ T1, T2 packet, and codestream
  path for unsigned 8/16-bit grayscale. The bounded profile is single-tile,
  reversible 5/3, no-MCT, RPCL, in-band packet headers, PLT, optional
  TLM/SOP/EPH, and either one tile-part or resolution-ordered `R` tile-parts.
- Generalized packet scaffolds, encoded catalogs, packet ordering, and
  validation from fixed RGB components to checked one- or three-component
  operation while preserving the existing RGB defaults. A local artifact
  oracle roundtrips both bit depths exactly through MQ and inverse 5/3.
- `tiff-to-jp2` now dispatches grayscale TIFF input, normalizes WhiteIsZero,
  preserves optional ICC metadata, and chooses no MCT unless the user supplied
  an explicit profile. OpenJPEG 2.5.4 and Grok 20.3.6 decode generated 8/16-bit
  files pixel-exactly.
- Generalized strict SIZ metadata, RPCL indexes, packet sequences, active
  assemblies, block catalogs, and PLT-less reader state to one or three active
  components. `decodeLosslessGray*` reconstructs single-tile reversible
  grayscale through the block-level T1 scheduler and inverse 5/3;
  `decode-temp-jp2` dispatches grayscale JP2 back to TIFF with ICC preservation.
  z2000 decodes 8/16-bit output from OpenJPEG 2.5.4 and Grok 20.3.6
  pixel-exactly, completing bidirectional live interop and moving the full Part
  1 estimate from 97/100 to 98/100.

### Grayscale JP2 Metadata Foundation

- Added the second component-generic foundation slice. `wrapGrayCodestream`
  writes checked one-component `ihdr` metadata with enumerated grayscale
  `colr` (17) or restricted ICC, while `parseInfo` accepts matching unsigned
  8/16-bit grayscale codestream metadata. Identity grayscale `cdef` is accepted;
  mismatched color spaces, MCT, component indexes, and WhiteIsZero direct wraps
  fail closed. SIZ writing and packet planning now have component-count-generic
  internal cores without changing the RGB call path or ISO score (97/100).
  Live metadata smokes accept grayscale JP2 output from OpenJPEG and Grok.

### Grayscale TIFF Foundation

- Added owned `GrayImage` storage and a tagged `DecodedImage` TIFF surface.
  One shared checked parser now handles uncompressed chunky RGB plus 8/16-bit
  BlackIsZero and WhiteIsZero grayscale strips while preserving optional ICC
  bytes; strict RGB/gray adapters reject the opposite photometric profile.
- Added a grayscale TIFF writer with checked raster sizing, SIMD-covered 8-bit
  narrowing, 16-bit little-endian output, polarity preservation, and optional
  ICC storage. `tiff-info` reports either RGB or grayscale metadata. Focused
  roundtrip and malformed-tag tests established the input boundary later used
  by the one-component encode path. ISO score remained 97/100 at this stage.

### Packed Packet Boundary Markers

- Extended both `--ppt` and `--ppm` through every SOP/EPH combination on the
  bounded RPCL profile. ISO placement is explicit: SOP remains in SOD before
  each packet body and counts toward PLT, `Psot`, and TLM; EPH follows the T2
  header in the packed PPM/PPT stream. The shared strict reader validates
  marker presence, `Nsop`, EPH placement, and packed/body lengths before
  rebuilding its internal unframed header+body packet bytes. JP2 structural
  validation now admits the same bounded profiles.
- Added single- and multi-tile roundtrips for SOP-only, EPH-only, and combined
  framing, including PLT-less PPM, zero-body PPT packets, threaded determinism,
  malformed `Nsop`/EPH rejection, and wrapper acceptance. ReleaseFast macOS
  smokes over the 1024x1024 RGB fixture decode pixel-exactly through z2000,
  OpenJPEG 2.5.4, and Grok 20.3.6. The formerly open 16-tile/48-part two-layer
  PPM Grok gate also passes in the current tree. T2 completeness is now 10/10;
  the full Part 1 estimate moves from 96/100 to 97/100.

### POC Scheduling Foundation

- Added a standalone POC parser and packet scheduler. It handles Part 1's
  one- or two-byte component indices, validates resolution/component/layer
  bounds and progression values, applies overlapping records in order while
  skipping already-sequenced packets, and requires complete packet coverage.
  Tests use the exact two-record payload emitted by Kakadu for an LRCP first
  layer followed by RPCL and cover malformed and incomplete schedules.
- Connected main-header POC to the single-tile strict reader. The main-header
  index owns parsed records, the packet catalog walks their composed stream
  order, and downstream reconstruction receives the entries reordered to its
  internal RPCL grouping. A generated Kakadu LRCP-layer-0 then RPCL JP2 decodes
  pixel-exactly against `kdu_expand`; a self-contained CI test covers valid and
  malformed POC through raw decode, packet audit, and JP2 wrapping.
- Added the bounded single-tile main-header POC writer. `LosslessOptions` and
  CLI `--poc` accept checked records, the encoder permutes the real packet
  stream to their complete duplicate-free schedule, and the marker payload is
  serialized by the same standalone component as the reader. z2000,
  OpenJPEG 2.5.4, and Kakadu decode the two-layer LRCP-to-RPCL output
  pixel-exactly. Grok 20.3.6 misdecodes both this output and an equivalent
  Kakadu-produced POC file; this is tracked as an external interop limitation.
  The same main-header schedule now applies independently to every tile in the
  one-part-per-tile multi-tile path; strict decode preserves tile-local T2
  state and normalizes each catalog to RPCL. A 2x2-tile CLI fixture is
  pixel-exact through z2000, OpenJPEG, and Kakadu.
- Extended POC through `L` tile-parts when the composed schedule keeps every
  quality layer contiguous. Encode and strict decode validate the actual
  packet sequence against each part boundary and preserve tile-local T2 state
  across parts; incompatible/interleaved schedules fail closed. A dense 2x2
  tile fixture with 8x8 precincts and 4x4 blocks is pixel-exact through z2000,
  OpenJPEG, and Kakadu.
- Added component-contiguous POC across `C` tile-parts. Three checked records
  delimit RGB component ranges, encode/decode validate the composed sequence
  against the three PLT/TLM part spans, and tile-local T2 state persists across
  every boundary. The dense 2x2-tile fixture is pixel-exact through z2000,
  OpenJPEG, Grok, and Kakadu.
- Added resolution-contiguous POC across `R` tile-parts. Per-tile validators
  use each resolution's exact packet count rather than equal slices, and
  compare every PLT/TLM span against the reference-grid packet plan. A dense
  fixture using LRCP inside COD-RPCL resolution parts is pixel-exact through
  z2000, OpenJPEG, Grok, and Kakadu.
- Added reference-grid position POC across `P` tile-parts. The validator
  compares every composed packet's projected position against canonical PCRL,
  derives variable per-tile part boundaries from position runs, and checks
  each PLT/TLM span. The dense 2x2-tile fixture is pixel-exact through z2000,
  OpenJPEG, Grok, and Kakadu. Main-header POC now covers all direct division
  modes. Score at this stage: 95/100.
- Added bounded tile-part-header POC. Strict decode parses records only from
  `TPsot=0`, appends them after inherited main-header records independently per
  tile, and rejects malformed or later-part markers. `--poc-location tile`
  writes the checked schedule into every tile's first part and includes its
  bytes in both `Psot` and TLM; one-part and compatible `R`/`L`/`C`/`P`
  layouts share the existing packet scheduler. A 16-tile/48-part `R` JP2 is
  pixel-exact through z2000, OpenJPEG 2.5.4, and Grok 20.3.6, while jpylyzer
  2.2.1 reports valid JP2. POC remains intentionally incompatible with
  PPM/PPT until packed-header combinations have their own independent gates.
  Full Part 1 estimate: 96/100.

### PPM Framing Foundation

- Added an owned PPM framing component. It joins ordered `Zppm`
  marker payloads even when marker boundaries split `Nppm` or `Ippm`, iterates
  length-delimited tile-part header groups with checked arithmetic, and builds
  bounded marker payloads from groups. Focused tests cover split length/data,
  empty groups, malformed segment order, truncation, the 256-segment ceiling,
  and the ISO marker-length bound.
- Connected PPM to the bounded single-tile RPCL writer and strict reader for
  one part or `R` resolution parts with SOP/EPH disabled. Each tile-part gets
  one `Nppm/Ippm` group; the initial version used PLT for SOD bodies, and the
  follow-up below removes that redundancy. The JP2 wrapper checks
  marker ordering/conflicts, and strict decode validates all framing and T2
  state. A 128x128, two-layer, three-part live output decodes pixel-exactly
  through z2000, OpenJPEG, Grok, and Kakadu. This first integration kept
  multi-tile PPM fail-closed; the following increment opens it. Score: 95/100.
- Extended PPM across multi-tile RPCL `R` streams. Main-header groups follow
  codestream tile-part order while inclusion/zero-bitplane tag-trees and
  `numlenbits` remain independent per tile. PPM output is now PLT-less: strict
  decode derives each SOD body span from its decoded packed header, avoiding
  redundant and decoder-sensitive PL accounting. A 16-tile/48-part output is
  pixel-exact through z2000, OpenJPEG, and Kakadu. Grok 20.3.6 decodes the
  one-part-per-tile and all single-tile PPM cases losslessly but misdecodes
  multiple PPM groups per tile; that interop gate remains open. Score: 95/100.

### PPT Packed Packet Headers

- Added a real opt-in `--ppt` encode/decode path for RPCL JP2 streams with
  SOP/EPH disabled. Single-tile streams support one part or `R` resolution
  parts; multi-tile streams require `R` parts and preserve independent `Zppt`
  and T2 precinct/tag-tree state for each tile. The
  writer concatenates byte-stuffed T2
  headers into ordered PPT segments, writes PLT lengths for SOD packet bodies,
  and emits bodies without inline headers. Strict decode parses the packed
  header stream with persistent precinct/tag-tree state and reconstructs the
  normal internal header+body packet view. Coverage includes multi-layer
  roundtrip, empty packets with zero-length bodies, malformed `Zppt`, wrapper
  validation, globally ordered tile-local `Zppt` across parts, and fail-closed
  SOP/EPH or multi-tile non-`R` combinations. Live one-part, three-part, and
  16-tile/48-part outputs decode pixel-exactly through z2000, OpenJPEG, Grok,
  and Kakadu. Main-header PPM is covered by the newer slices above, with the
  multi-part Grok gate still open. The score stays 95/100.

### Per-Position Tile-Part Divisions (`--tile-parts P`)

- Added PLT-backed precinct-position tile-parts for multi-tile PCRL streams.
  Packet runs are grouped by their upper-left precinct coordinate on the image
  reference grid, reusing `packet_plan.packetPosition`; edge tiles may carry
  different `TNsot` counts. The shared multipart writer now derives each
  tile's part count from its plan instead of assuming one global count. A
  multi-layer regression covers PLT/TLM/Psot accounting, continuous SOP state,
  strict `P` metadata, threaded determinism, pixel-exact decode, and
  progression mismatch rejection. A live 16-tile/256-part JP2 decodes
  losslessly through z2000, OpenJPEG, Grok, and Kakadu. The score remains
  95/100 because POC and packed-header breadth were still open at that stage.

### Per-Component Tile-Part Divisions (`--tile-parts C`)

- Added PLT-backed component tile-parts for multi-tile CPRL streams. Each RGB
  tile is split into three component-contiguous packet ranges with ordered
  `TPsot`, `TNsot = 3`, per-part PLT, TLM/Psot accounting, and continuous SOP
  sequence state. Strict metadata now reports the division as `C` rather than
  assuming every multipart stream is `R`. A 16-tile, two-layer regression is
  deterministic across thread counts and roundtrips losslessly; the live JP2
  smoke is pixel-exact through z2000, OpenJPEG, Grok, and Kakadu. `C` with a
  non-CPRL order fails closed. The subsequent `P` slice above completes the
  direct tile-part division set; POC and PPM remained open at that stage.

### Origin-Aware Multi-Tile Irreversible 9/7

- Removed the multi-tile 9/7 alignment guard by carrying each tile's
  reference-grid `x0/y0` through all decomposition levels. Odd origins swap
  the local high/low lifting parity, scaling, and packed layout; inverse 9/7
  and scalar quantization use the same origin-aware subband catalog. Added
  direct floating-point roundtrips for four odd-origin geometries and a 17x17
  public multi-tile ICT/9/7 roundtrip with cross-thread determinism and JP2
  validation. Bidirectional live interop is within max byte diff 1: OpenJPEG,
  Grok, and Kakadu decode z2000 output, and z2000 decodes each reference's
  odd-origin 9/7 output against that reference's own raster. The score remains
  95/100 because the lossy row's final point still includes the measured PCRD
  PSNR gap.

### Rate-Targeted Multi-Tile Irreversible 9/7

- Lifted the last multi-tile 9/7 gate: `--rates` are now accepted with
  irreversible tiles. The global cross-tile PCRD allocation gained a per-band
  distortion weight table `(reconstruction step delta x 9/7 synthesis norm)^2`
  (built once in codestream.zig, identical for every tile, threaded through
  `PacketScaffoldOptions.band_weights`) that converts the quantized-domain
  squared error `passDistortions` measures into weighted reconstruction
  squared error — the reversible path keeps its squared 5/3 norm. Coverage: a
  rate-targeted multi-tile 9/7 roundtrip (lossless final layer, cross-thread
  determinism, first layer smaller than the lossless final layer via the PLT
  byte sums) plus the existing odd-origin fail-closed guard. Live interop
  (2048x2048 noise, 512x512 tiles, `--rates 20,10,1`): layer prefixes progress
  11.6 -> 12.3 -> 53 dB under `opj -l`, and the full stream decodes through
  kdu_expand, opj_decompress, and grk_decompress within max byte diff 1 of
  z2000's own decode. Scorecard: full lossy encode/decode 13->14, moving the
  full codec estimate to 95/100.

### Multi-Tile Irreversible 9/7

- Opened the multi-tile gate for the lossy path: a tile front-end hook
  (`TileFrontEnd`) lets codestream's ICT + 9/7 + deadzone-quantization
  stage replace the RCT + 5/3 stage per tile while the tile pipeline stays
  transform-agnostic, and per-band nominal bitplanes (Mb) now come from a
  scaffold-carried table built from the signalled irreversible step
  exponents (E-2) instead of the reversible bit-depth rule. Tile origins
  must be multiples of 2^levels (tile-local 9/7 lifting parity equals the
  reference grid there); odd origins and 9/7 rate targets stay fail-closed.
  Coverage: scalar-expounded and scalar-derived multi-tile roundtrips
  within lossy tolerance with cross-thread determinism and JP2 acceptance,
  plus fail-closed rates/odd-origin cases. Live interop on 2048x2048 noise
  with 512x512 tiles: kdu_expand, opj_decompress, and grk_decompress all
  reconstruct z2000's multi-tile 9/7 output within max byte diff 1 of
  z2000's own decode; conversely, foreign kdu (-rate 1/4), opj (-I -r 6),
  and grok (-I -r 6) lossy multi-tile files decode through z2000 within
  max 2 / 53-55 dB of each reference's own output — the foreign lossy
  multi-tile decode surface needed no new code and is now documented and
  claimed. Scorecard: full lossy encode/decode 12->13, moving the full
  codec estimate to 94/100.

### Per-Layer Tile-Part Divisions (`--tile-parts L`)

- Added the `L` tile-part division for the multi-tile LRCP path: the layer
  is the outermost packet loop inside every tile, so each tile emits one
  tile-part per quality layer (TPsot 0..layers-1, TNsot = layers) with its
  own PLT, reusing the generalized multi-part sequence writer the `R`
  divisions introduced. The single-tile assembler normalizes `L` to one
  part (mirroring the existing multi-layer-LRCP `R` normalization), `L`
  with non-LRCP progressions fails closed, and unknown divisions are now
  validated on the multi-tile gate too. The decoded side needs no new code:
  z2000's own `L` output rides the general foreign multi-part tile walk.
  Coverage: a 4x3 part-layout regression (SOT walk, per-part PLT packet
  counts, lossless 1/3-thread decode, deterministic re-encode, JP2
  acceptance, RPCL+L fail-closed, single-tile normalization) plus a live
  16-tile x 3-layer 2048x2048 smoke decoding pixel-exactly through z2000
  strict decode, kdu_expand, opj_decompress, and grk_decompress (with
  `opj -l 1` consuming the layer prefix). Scorecard: full T2 completeness
  8->9, moving the full codec estimate to 93/100.

### Global Cross-Tile PCRD Rate Targets

- Replaced the tile-local `--rates` allocation with a global cross-tile PCRD
  pass: every tile stores its blocks' band-weighted per-pass distortions
  while its RCT planes are alive, and after all tiles are encoded one slope
  threshold is allocated over every code-block of every tile with layer
  byte targets referenced to the whole-image compressed payload
  (`applyGridPcrdTargets`). Each tile's packet stream is rebuilt from the
  global truncations; a single-tile grid reduces exactly to the former
  tile-local allocation, so single-tile output is unchanged. A new
  heterogeneous-grid regression (one noisy tile, three shallow-gradient
  tiles) pins the cumulative layer-1 payload landing at or under the global
  /8 target while individual tiles deviate from the proportional shares the
  old allocation produced. Live interop: the 2048x2048 `--tile 512,512
  --progression LRCP --tile-parts none --rates 20,10,1` smoke decodes
  pixel-exactly through z2000 strict decode, kdu_expand, opj_decompress,
  and grk_decompress, and `opj -l 1` decodes the layer prefix. Scorecard:
  full lossless encode profiles 14->15 (row complete), moving the full
  codec estimate to 92/100.

### JP2 Container Metadata Breadth

- Broadened the JP2 reader beyond the minimal box set while keeping the
  fail-closed policy for semantics the codec does not implement:
  - Top-level `xml `, `uuid` (16-byte identifier enforced), and `uinf`
    metadata boxes are accepted anywhere after `ftyp` — before `jp2h`,
    between `jp2h` and `jp2c`, and after the codestream (Photoshop-style
    XMP / GeoJP2 placement). A jpylyzer-valid metadata-rich fixture decodes
    through z2000.
  - Multiple `colr` boxes follow the ISO I.5.3.3 rule: the reader keeps the
    first supported specification (method 1 sRGB or method 2 restricted
    ICC) and skips unsupported ones; PREC and APPROX (0..4) are treated as
    informative, APPROX > 4 is malformed. `extractIccProfile` mirrors the
    same choice.
  - Identity RGB `cdef` channel definitions (Cn=k, Typ=0, Asoc=k+1 in any
    order) are accepted; alpha, auxiliary, or reassociated channels fail
    closed, duplicates are malformed.
  - `res ` resolution superboxes are structurally validated (at most one
    `resc`/`resd`, 10-byte records, nonzero numerators/denominators)
    instead of blindly skipped.
  - Palette (`pclr`/`cmap`) stays fail-closed until palette expansion is
    implemented. Scorecard: containers/metadata 7->8, moving the full codec
    estimate to 91/100.

### Complete Code-Block Style Matrix (BYPASS+RESET, BYPASS+ERTERM)

- Landed the last two missing style-bit payload models, so every one of the
  64 combinations of the six Part 1 code-block style bits (0x00..0x3f) now
  has an implemented writer and strict reader. Raw BYPASS segments gained
  the predictable ER-TERM termination (ported from opj_mqc_bypass_flush_enc
  with erterm: partial bytes fill with the alternating 0,1 sequence, and
  the empty post-0xff byte is emitted as 0x2a instead of dropping the
  0xff — Kakadu verifies this in fussy mode). RESET now restarts the MQ
  contexts at every coding-pass boundary of the BYPASS and BYPASS+TERMALL
  segment models on both encode and decode. The direct/symbols byte-equality
  matrix gained the BYPASS+RESET/ERTERM rows, roundtrip tests cover 0x03,
  0x11, 0x13, 0x07, 0x15, and the full 0x3f, and the JP2 wrapper accepts
  every style byte up to 0x3f (reserved bits still rejected). Interop on
  the 2048x2048 noise smoke, all pixel-exact: the encode leg decodes through
  kdu_expand, opj_decompress, AND grk_decompress for BYPASS+RESET,
  BYPASS+ERTERM, BYPASS+RESET+ERTERM, both TERMALL triples, and the
  all-six-bit style; the decode leg reconstructs seven kdu Cmodes
  combinations up to {BYPASS|RESET|RESTART|ERTERM|CAUSAL|SEGMARK}.
  tools/interop_kakadu_styles.ps1 carries the new cases and drops the old
  BYPASS+ERTERM fail-closed assertion. Scorecard: full T1 completeness
  14->15 (row complete), moving the full codec estimate to 90/100.

### Foreign Multi-Part Tile Sequences

- Generalized the strict multi-tile SOT walk beyond z2000's own layouts:
  multi-part tiles are accepted in any progression when every non-empty part
  carries PLT — each part's packet count comes from its own PLT, parts
  consume the tile's packet sequence in TPsot order (grouped or interleaved
  across tiles), and the completed tile must land exactly on the tile packet
  plan. TNsot 0 ("count not signalled", ISO A.4.2) is supported: a later
  part may carry the real count, and unsignalled tiles complete via packet
  accounting at EOC. Empty SOT+SOD padding parts (Kakadu pads tiles to a
  fixed TNsot) need no PLT; joined non-RPCL tiles reorder to RPCL once
  assembled; the JP2 wrapper mirrors the TNsot rules and its TLM capacity is
  now tile-part sized (4096 entries). Non-empty PLT-less multi-part tiles
  stay fail-closed. Coverage: two embedded Kakadu 8.4.1 fixtures
  (ORGtparts=L interleaved TNsot-0 layer parts with genuine packet splits;
  ORGgen_tlm=8 empty-padding parts with a 32-entry TLM) decode the 64x64
  four-tile gradient exactly at 1 and 4 threads, with fail-closed negatives
  for stripped PLT, undershooting TNsot, and unsatisfied TNsot; the live
  Kakadu matrix (16- and 32-part 512x512 tiles, LRCP/RPCL/CPRL-3layers/
  ERTERM over 2048x2048 noise) decodes pixel-exactly, closing the historical
  kdu-multitile interop gap. Scorecard: full lossless decode profiles
  14->15, moving the full codec estimate to 89/100.

### Documentation And CLI Reference Fixes

- Corrected the README rate-layering example (`--rates` sets the layer count;
  a trailing `1` makes the lossless-final ladder explicit) and documented the
  `--rates` semantics: ratios reference the total compressed payload, unlike
  OpenJPEG's `-r`, which references the uncompressed size. Refreshed the
  `--tile` wording to the reference-grid envelope, updated the project
  direction note (narrow target is 100/100 and must stay green), and added
  the missing `--tile-parts`, `--sop`, and `--eph` options to the CLI usage
  text.

### Multi-Tile Resolution Parts

- Added PLT-backed RPCL `R` divisions to the bounded multi-tile encoder and
  strict decoder. Each tile emits `NL+1` SOT/SOD parts, TLM/PLT lengths are
  validated per resolution, SOP numbering remains continuous across a tile's
  parts, and the reader joins packet views into one tile catalog before T2/T1
  reconstruction. The JP2 boundary validates per-tile `TPsot`/`TNsot` state;
  malformed part indexes/counts fail deterministically. The 17x17 odd-origin
  gate decodes pixel-exactly through z2000, OpenJPEG, Grok, and Kakadu.
  PLT-less multi-part streams and non-RPCL `R` combinations remain fail-closed.
  This broadens the existing `R` profile without changing the 88/100 score.

### Reference-Grid Multi-Tile Strict Decode

- Added tile-region packet plans that retain each resolution's reference-grid
  bounds and first precinct indexes, so clipped precinct rectangles no longer
  assume a tile-local partition origin. Strict multi-tile metadata, PLT-less
  span derivation, packet audit, and decode now use those plans. Encode now
  partitions code-blocks and tag-tree leaves from each subband's global origin,
  removing the old `2^levels * precinct` tile-size guard. Origin-aware 5/3
  lifting, low/high subband origins, and global-to-band precinct projection
  then remove the remaining `2^levels` parity guard. Extended
  `tools/interop_pltless_multitile.ps1` with default-precinct and 17x17
  odd-origin OpenJPEG, Grok, and Kakadu files. All explicit, default, and
  odd-origin cases strict-audit and decode pixel-exactly. The strict T2 reader
  accepts the present geometry-empty edge packets emitted by the reference
  encoders while requiring zero block contributions and zero payload. The same
  gate encodes a 17x17 z2000 tile grid whose lifting parity starts inside
  precinct/code-block partitions and verifies pixel-exact decode through
  z2000, OpenJPEG, Grok, and Kakadu. Scorecard: the initial reference-grid
  decode slice moved lossless decode profiles 12->13 and the reconciled total
  86->87/100; bidirectional foreign odd-origin coverage moves that row 13->14
  and the total 87->88/100.

### Multi-Tile Rate Targets

- Opened `--rates` for the aligned multi-tile reversible profile with a
  tile-local PCRD allocation pass. Each tile now rewrites its T2 layer
  truncations from per-pass distortion metadata instead of even per-block
  splits, while preserving strict decode roundtrip and cross-thread
  deterministic encode output. Added `tools/interop_rate_multitile.ps1`, which
  encodes a 2x2 LRCP/rate-targeted multi-tile JP2 and verifies final-layer
  lossless decode through z2000 strict decode, OpenJPEG, Grok, and Kakadu.
  Cross-tile/global byte-target refinement and broader progression/style
  coverage remain before raising the scorecard.

### PCRD PSNR Ladder

- Added `tools/pcrd_psnr_ladder.ps1` plus an in-tree regression over the same
  256x256 mixed corpus. The test pins rate-targeted layer byte accounting,
  cross-thread deterministic output, and final-layer 9/7 reconstruction quality.
  The script decodes z2000 layer prefixes with OpenJPEG and compares them with
  OpenJPEG encodes at matched byte sizes. Current 2026-07-11 baseline:
  z2000 trails OpenJPEG by 1.78 / 0.69 / 1.21 / 1.78 dB across layers 1-4.
  No scorecard bump yet; this gives future PCRD changes a concrete quality gate.

### CI Reference-Relative 9/7 Decode Matrix

- Added a six-case embedded decode matrix that turns the out-of-process
  foreign-9/7 comparisons into an always-on CI gate: OpenJPEG 2.5.4 `-I -r
  4/16`, Grok 20.3.6 `-I -r 4/16`, and Kakadu 8.4.1 `Creversible=no -rate
  4/1` files of the shared 32x32 gradient, each paired with the reference
  decoder's own decoded RGB8 raster. The test decodes every fixture through
  the strict ISO-MQ path, asserts cross-thread determinism (1 vs 4 threads),
  and recomputes reference-relative agreement on every run: max byte diff
  <= 3 and PSNR >= 50 dB when not byte-identical (measured max 0-2 with
  55 dB up to byte-exact for `kdu -rate 1`). Scorecard: full lossy
  encode/decode 11->12, moving the full codec estimate to 85/100; the
  remaining lossy gap is encoder-side (PCRD PSNR regression at matched byte
  ladders, tile-aware rate targets).

### Kakadu 9/7 Lossy Decode Fixture And Ladder

- Added an embedded Kakadu 8.4.1 9/7 lossy decode fixture (32x32 gradient,
  `kdu_compress Creversible=no -rate 3`, 494 bytes): Kakadu signals
  scalar-expounded QCD with one guard bit and its own step mantissas
  (different from both z2000's generated OpenJPEG table and the Grok
  fixture), LRCP order, no PLT, and `res `/`resc` wrapper boxes. The
  regression pins a deterministic FNV-1a-64 hash of the decoded samples plus
  a source-error bound; out-of-process, z2000's decode agrees with
  kdu_expand's own within max byte diff 1 / 56.4 dB. The wider Kakadu
  reference-relative ladder (`-rate 1..8` on the 2048x2048 noise smoke) is
  within max byte diff 2-3 / 51-55 dB of kdu_expand — the same band as the
  documented OpenJPEG/Grok ladders. All three reference encoders now have
  pinned 9/7 decode fixtures. Scorecard: full lossy encode/decode 10->11,
  moving the full codec estimate to 84/100.

### Multi-Tile Standalone RESET/ERTERM

- Opened `validateMultiTileCodingPath` for standalone RESET (COD `0x02`),
  standalone ERTERM (`0x10`), and their combination (`0x12`): the tile
  pipeline already routes non-TERMALL styles through the same direct ISO-MQ
  block encoder as the single-tile path, so the guards were pure
  defense-in-depth duplicates. Added a 2x2 LRCP three-layer multi-tile
  roundtrip matrix (COD style byte, byte determinism at 1 and 3 encode
  threads, 1- and 3-thread strict decode, JP2 acceptance) and extended
  `tools/interop_kakadu_styles.ps1` with the three multi-tile standalone
  forward legs. Verified live: kdu_expand decodes genuine 512x512-tile
  z2000 output for all three profiles pixel-exactly, and z2000 strict
  decode roundtrips the same files. No scorecard change; this is breadth
  inside the already-counted multi-tile resilience rows.

### Standalone Predictable Termination (ERTERM)

- Opened COD code-block style `0x10` without TERMALL as a public single-tile
  opt-in: the continuous ISO-MQ encoders (symbol-based and hot direct-scratch,
  kept byte-identical by the extended direct/symbols equality matrix) flush
  the code-block's single termination point with the interop-verified ER-TERM
  procedure (ISO 15444-1 D.4.2), and the strict continuous decoders accept the
  style because MQ decode is flush-independent. `0x12` (ERTERM+RESET) is
  public as well; the legacy backend, BYPASS+ERTERM, and multi-tile standalone
  ERTERM stay fail-closed. Verified bidirectionally against Kakadu 8.4.1:
  kdu_expand decodes z2000 `--predictable-termination` (and `--reset-context`)
  output pixel-exactly, and z2000 strict decode reconstructs kdu
  `Cmodes=ERTERM`, `{ERTERM|RESET}`, and `{ERTERM|CAUSAL|SEGMARK}` files
  pixel-exactly. Scorecard: full T1 completeness 13->14, moving the full
  codec estimate to 83/100.

### PLT-less Multi-Tile Strict Decode And Interop

- Extended the aligned multi-tile strict path so z2000-generated streams can
  omit `PLT`: Stage B records PLT-less tile spans, and the per-tile catalog now
  derives packet boundaries from tile-local T2 packet headers. Added a 3x3
  multi-tile regression that strips every `PLT` segment, adjusts `SOT/Psot` and
  0x60 `TLM/Ptlm`, strict-decodes byte-exactly, and audits packet headers, plus
  no-TLM/no-SOP/no-EPH and reordered unique tile-part regressions. Added
  `tools/interop_pltless_multitile.ps1`, which generates aligned PLT-less
  multi-tile JP2s with OpenJPEG, Grok, and Kakadu and verifies z2000 strict
  decode pixel-exactly. Scorecard: full lossless decode profiles 10->12,
  moving the full codec estimate to 82/100.

### Narrow RGB Lossless JP2 Target Reaches 100/100

- Added a final no-sidecar strict T1 corpus regression over sparse,
  dense/sign-heavy, and refinement-heavy RGB inputs. The test verifies strict
  packet block catalogs contain metadata-ready, non-empty, multi-pass and
  multi-bitplane T1 payloads before strict decode reconstructs each image
  byte-exactly. Scorecard: narrow T1/EBCOT/MQ 19->20, bringing the narrow RGB
  lossless JP2 target to 100/100. The full JPEG2000 Part 1 codec family remains
  tracked separately.

### Narrow T2 Later-Layer State Corruption Gate

- Added a no-sidecar, rate-targeted, three-layer RPCL regression that verifies
  repeated block inclusions across layers, flips the header byte of packet
  index 1 using PLT-derived packet boundaries, and requires both strict packet
  audit and normal strict decode to fail as `InvalidCodestream`. Scorecard:
  narrow T2 RPCL packetization 14->15 (98->99).

### Narrow Strict Decode Sidecar-Retirement Proof

- Strengthened the BYPASS strict SOD roundtrip so it now asserts no BP8 sidecar
  is present, reads the strict packet block catalog, verifies BYPASS style
  metadata plus multi-segment lengths and non-empty payload views, then decodes
  through the normal no-sidecar path. Scorecard: narrow strict decode 9->10
  (97->98).

### Narrow T2 Consistent-Truncation Gate

- Added a no-sidecar rate-targeted multi-layer RPCL regression that removes the
  final SOD payload byte while shortening the final `PLT` packet length and
  `SOT`/`TLM` tile-part lengths consistently. Strict packet-catalog read and
  normal strict decode now fail deterministically as `TruncatedData` once the
  T2 packet reader reaches the incomplete packet. Scorecard: narrow T2 RPCL
  packetization 13->14 (96->97).

### Narrow Tile-Part Marker Phase Hardening

- Added a strict no-sidecar regression that moves a valid `PLT` segment out of
  the tile-part header and into the packet payload after `SOD`; both strict
  packet-catalog read and normal strict decode now reject the stream as
  `InvalidCodestream`. Scorecard: narrow tile-part markers 9->10 (95->96).

### Narrow Core Marker Duplicate/Ordering Hardening

- Tightened the strict codestream and JP2 main-header policy for supported
  marker segments: duplicate `SIZ`, `COD`, `QCD`, and same-index `TLM` are now
  explicitly rejected, and `TLM` must appear only after `COD` and `QCD` have
  established packet/tile-part context. Scorecard: narrow core main markers
  9->10 (94->95).

### Narrow Core Marker Fail-Closed Coverage

- Extended the raw strict codestream marker regression to cover unsupported
  main-header CAP, PLM, RGN, POC, PPM, and CRG marker segments, plus tile-part
  RGN/POC alongside the existing PPT/COC/QCC override cases. These remain
  `UnsupportedPayload` in the narrow profile instead of falling through to
  ambiguous parse failures. Scorecard: narrow core main markers 8->9
  (93->94).

### Narrow TIFF 6.0 Fail-Closed Matrix

- Added an explicit TIFF parser matrix for unsupported narrow RGB variants:
  compressed TIFF, palette/unsupported photometric interpretation, planar RGB,
  extra alpha/sample channels, mixed bit depths, signed sample format, and
  tile-only TIFFs without strip tags. All now have focused fail-closed tests,
  while the supported path remains uncompressed chunky RGB strips with 8/16-bit
  unsigned samples and optional ICC preservation. Scorecard: narrow
  TIFF input/output 6->7 (92->93).

### Narrow T2 Strict Decode Hardening

- Added no-sidecar strict T2 coverage for rate-targeted multi-layer streams:
  the packet-header audit now exercises real RPCL layer deltas from SOD bytes,
  confirms repeated block inclusions across layers, and the strict decoder
  reconstructs the final lossless layer without the BP8 oracle.
- Added a no-sidecar packet-header corruption regression that flips the first
  real SOD packet-header byte after SOP framing and requires both
  `auditStrictPacketHeaders` and normal strict decode to fail deterministically.
  This locks the narrow path closer to a pure strict T2 reader before the next
  scorecard bump.

### Kakadu Style and COC/QCC Interop Matrix

- Added `tools/interop_kakadu_styles.ps1`, a reproducible Windows smoke that
  exercises z2000 -> Kakadu and Kakadu -> z2000 code-block style profiles on
  `C:\temp\tools\images\0004.tif`. The current run is pixel-exact for z2000
  RESET, TERMALL, RESET+TERMALL, ERTERM+TERMALL, BYPASS+TERMALL,
  CAUSAL+SEGMARK, and the aligned multi-tile CAUSAL+SEGMARK,
  RESET+TERMALL, ERTERM+TERMALL, and BYPASS+TERMALL profiles. The reverse
  direction is pixel-exact for Kakadu RESTART, RESET+RESTART,
  ERTERM+RESTART, BYPASS+RESTART, CAUSAL+SEGMARK, and a uniform QCD guard-bit
  override fixture.
- The strict codestream reader and JP2 wrapper now accept main-header COC/QCC
  markers as uniform overrides across all RGB components when the signalled
  COD/QCD style is otherwise supported. Partial or divergent COC/QCC override
  sets fail closed in both paths; a standalone Kakadu ERTERM stream is also
  intentionally rejected until non-terminated ER-TERM payload behavior exists.
  Scorecard: narrow T1/EBCOT 18->19 (91->92), full T1 completeness 12->13
  (79->80).

### Standalone RESET Code-Block Style

- The COD RESET style bit (`0x02`, ISO 15444-1 D.4) is now a public opt-in
  profile without requiring TERMALL: `--reset-context` restarts the MQ
  contexts to the JPEG2000 initial states (Table D.7) at every coding-pass
  boundary inside the continuous codeword stream. The direct ISO encoder,
  the symbol-based reference encoder, the strict COD reader, and the JP2
  wrapper all accept COD style `0x02`; the byte-for-byte direct-vs-symbols
  equality matrix gained a RESET dimension.
- The inferred continuous decoder's per-pass reset now restores the JPEG2000
  initial context states (previously the all-default reset, unreachable
  through public gates) to match the encoder and OpenJPEG's `resetstates`.
- Interop: z2000 `--reset-context` streams decode losslessly in OpenJPEG
  2.5.4 and Grok 20.3.6; OpenJPEG and Grok `-M 2` streams decode losslessly
  in z2000 (all four legs pixel-exact on the 2048x2048 smoke; COD style byte
  verified `0x02`; jpylyzer-valid).
- BYPASS+RESET, RESET on the legacy T1 backend, and multi-tile standalone
  RESET stay fail-closed.

### Truncated-Plane Midpoint Reconstruction

- T1 decode now embeds the ISO-conventional uncertainty midpoint while
  decoding (matching OpenJPEG): a newly significant sample at plane p is
  reconstructed at 1.5*2^p, and each refinement re-centers the half at the
  new plane (+2^(p-1) for bit 1, -2^(p-1) for bit 0; exact at plane 0).
  Fully decoded blocks are unchanged (the half vanishes at plane 0), so all
  lossless byte-exactness invariants hold untouched; truncated blocks now
  reconstruct at the interval midpoint instead of the floor. Foreign
  truncated 9/7 decode agreement with the reference decoders jumps from
  ~34-38 dB PSNR (max byte diff 13-20) to ~50-55 dB (max 1-3) across the
  OpenJPEG and Grok -r 2..24 ladders, and z2000's own truncated-layer
  reconstruction improves the same way. The two embedded truncated-fixture
  gates were re-pinned with the new hashes and tightened error bounds
  (OpenJPEG -r 10: 7.93M vs old 8.5M bound; Grok -r 8: 2.21M vs old 3M).
  Scorecard: full "Lossy" 9->10 (77->78).

### Multi-Tile Progressions

- Multi-tile LRCP and RLCP now accept multiple untargeted quality layers. A
  tile-local state table keeps one T2 packet-reader state per
  resolution/precinct/component and enforces contiguous layer numbers when the
  stream revisits that precinct. Generated 2x2, three-layer LRCP and RLCP JP2s
  decode pixel-exactly through z2000, OpenJPEG 2.5.4, and Grok 20.3.6.
- Multi-tile lossless encode/decode now accepts PCRL and CPRL, including
  multiple untargeted quality layers. The tile pipeline reuses the shared ISO
  B.12 reference-grid position sort and keeps layers consecutive per precinct,
  so its existing packet-header state validator remains applicable. Generated
  2x2, three-layer PCRL and CPRL JP2s decode pixel-exactly through z2000,
  OpenJPEG 2.5.4, and Grok 20.3.6.
- Multi-tile lossless encode/decode now also accepts single-layer RLCP. Each
  tile's checked RPCL packet stream is permuted with the shared ISO B.12 RLCP
  iterator, and strict decode maps the tile-local catalog back to RPCL before
  the existing T2/T1 reconstruction. A generated 2x2 RLCP JP2 decodes
  pixel-exactly through z2000, OpenJPEG 2.5.4, and Grok 20.3.6. Multi-layer RLCP
  remains fail-closed until the tile-stream validator carries packet-header
  state across revisited precincts.
- Multi-tile lossless encode/decode now accepts the single-layer LRCP packet
  order inside the aligned RCT/5-3 tile envelope. The tile pipeline still
  builds packets from the checked RPCL scaffold, then byte-preservingly
  permutes each tile-part payload and PLT table into LRCP order; strict
  multi-tile decode reads the tile-part in COD progression order and reorders
  the packet catalog back to RPCL for the existing T2/T1 reconstruction path.
  That increment kept multi-layer LRCP/RLCP fail-closed; the stateful validator
  described above has since lifted the restriction.
- Multi-tile RPCL now accepts more than one untargeted quality layer. This
  reuses the existing per-block layer truncation table and per-precinct RPCL
  packet-state lifetime while keeping multi-tile compression-ratio targets
  fail-closed at that point; the later tile-local PCRD slice in Unreleased now
  lifts the bounded reversible `--rates` gate.

### T1 Code-Block Styles

- The aligned multi-tile RCT/5-3 path now accepts CAUSAL, SEGMARK,
  CAUSAL+SEGMARK, RESET+TERMALL, ERTERM+TERMALL, and BYPASS+TERMALL. T1 BYPASS
  metadata is preserved explicitly in the T2 layer-block view, so packet
  readback uses the encoded raw/MQ segment mode without inferring it from
  lengths. Focused 2x2 strict roundtrips cover threaded determinism, parallel
  decode, and corrupt second-tile PLT rejection; OpenJPEG and Grok decode the
  representative combined/terminated fixtures pixel-exactly. The malformed
  corpus sweep now includes multi-tile BYPASS+TERMALL.
- Multi-tile lossless encode now accepts TERMALL (`COD` code-block style
  `0x04`) inside the aligned v1 tile envelope. The tile encoder routes
  TERMALL blocks through the per-pass ISO-MQ segment writer, the tile-packet
  readback validator understands the resulting one-length-per-pass packet
  headers, and strict single-threaded/threaded decode reconstructs the source
  byte-exactly. The malformed-input fuzz sweep now includes a multi-tile
  TERMALL profile, and a dedicated multi-tile TERMALL corruption matrix checks
  second-tile PLT length damage, final tile-part truncation, and SOD payload
  byte flips.
- BYPASS+TERMALL (`COD` code-block style `0x05`) is now locally public for the
  ISO-MQ path. The encoder emits one terminated segment per coding pass, using
  D.6 raw bypass for eligible significance/refinement passes and MQ for
  cleanup/non-bypass passes; the strict decoder consumes the same per-pass
  segment table. RESET/ERTERM combined with BYPASS remains fail-closed until
  those segment models have their own tests and interop gates. A 256x256
  single-layer RPCL/RCT/5-3 smoke decodes losslessly through z2000 strict
  decode, OpenJPEG 2.5.4, Grok 20.3.6, and Kakadu 8.4.1. BYPASS+TERMALL now
  also participates in the
  malformed-input fuzz sweep and terminated-style corruption matrix, and T2
  packet-header decoding rejects terminated segment counts above the fixed
  per-block segment table capacity before reading segment lengths.

### JP2 Container Metadata

- The JP2 reader now accepts an `ihdr` BPC value of `255` when a matching
  `bpcc` child box supplies uniform unsigned RGB component precision. The
  supported boundary stays narrow and fail-closed: exactly three components,
  all 8-bit or all 16-bit, `bpcc` immediately following `ihdr`, matching the
  codestream SIZ component precision, with either enumerated sRGB or restricted
  ICC colour boxes. Missing `bpcc`, signed components, mixed precision,
  malformed lengths, and optional boxes inserted before required `bpcc` are
  rejected explicitly.
- The same JP2 header walk now treats only `res ` as safely ignorable metadata
  in the narrow RGB profile. Palette, component-mapping, channel-definition,
  and unknown `jp2h` boxes fail closed until their colour/component semantics
  are implemented.

### Foreign 9/7 Lossy Decode

- z2000 now decodes foreign OpenJPEG 2.5.4 irreversible 9/7 lossy JP2s
  byte-identically to OpenJPEG's own decode across a moderate rate ladder
  (`opj_compress -I` at `-r 1..8`, plus `-q`). A regression test embeds a 32x32
  OpenJPEG 9/7 file and asserts z2000's strict decode matches the reference by
  an FNV-1a hash over the decoded samples. This is the first "arbitrary lossy
  decode" capability (Lossy row 7->8, full 68->69).
- The continuous inferred T1 decoders now accept rate-truncated pass prefixes
  instead of requiring the full coding-pass count. A focused regression covers
  both legacy MQ and ISO-MQ inferred decode with two-pass prefixes, which
  removes the local T1-side blocker for heavily truncated foreign 9/7 packets;
  the embedded OpenJPEG `-r 10` fixture below now pins the real interop corner
  that motivated that partial-pass relaxation.
- Strict decode now also carries signalled QCD exponents into the irreversible
  scalar-expounded/scalar-derived `Mb = G + epsilon_b - 1` calculation instead
  of falling back to a locally re-derived table after validation. A local
  diagnostic OpenJPEG 2.5.4 `-I -r 10` smoke now decodes through z2000 without
  `InvalidBlock`; reconstruction still differs from OpenJPEG's own decode on
  that tiny fixture (about 30.67 dB PSNR, max byte diff 41), so the formal N4
  follow-up is a pinned PSNR/error-bound fixture matrix rather than a score
  claim.
- A focused embedded regression now pins the same heavily truncated OpenJPEG
  2.5.4 `opj_compress -I -r 10` JP2 on the strict ISO-MQ decode path. The test
  asserts deterministic decoded samples by FNV-1a and a bounded reconstruction
  error against the original synthetic gradient, keeping this interop corner
  covered without requiring OpenJPEG at unit-test runtime.
- The strict irreversible QCD parser now accepts signalled scalar-expounded and
  scalar-derived `(epsilon_b, mu_b)` step sizes instead of requiring z2000's
  locally generated OpenJPEG-compatible table byte-for-byte. Strict decode uses
  those signalled mantissas for 9/7 dequantization and derives `Mb` from the
  signalled guard bits plus exponents (E-2). A synthetic mantissa-rewrite
  regression plus scalar-expounded and scalar-derived guard-bit-one roundtrips
  keep the parser and dequantization path tied together; scalar-derived now has
  its own mantissa-rewrite regression proving the single signalled step reaches
  dequantization.
- The JP2 wrapper now applies the same signalled-step policy at the codestream
  boundary instead of rejecting foreign irreversible QCD mantissas before strict
  decode can see them. A new embedded Grok 20.3.6 `grk_compress -I -r 8`
  fixture exercises JP2 extraction, strict ISO-MQ decode, and bounded
  reconstruction on the shared 32x32 gradient. This closes the first real Grok
  9/7 QCD-step interop gate (Lossy row 8->9, full 69->70); Kakadu and broader
  reference-relative PSNR coverage remain open. The JP2 wrapper keeps malformed
  irreversible QCD fail-closed with explicit zero-step and zero-guard
  regressions, and now has positive scalar-derived metadata coverage plus
  scalar-derived zero-step/length regressions too; scalar-expounded wrapper
  coverage also rejects no-quantization, malformed scalar-derived, and invalid
  qstyle rewrites. The strict reader also has a focused irreversible-QCD
  corruption matrix for no-quantization style,
  malformed scalar-derived length, invalid qstyle, and zero scalar steps.

### Redundant COC/QCC Component Markers

- The strict reader and JP2 wrapper now accept COC (A.6.2) and QCC (A.6.5)
  component-specific coding/quantization markers when they byte-replicate the
  main COD/QCD for a valid component (some encoders emit a redundant COC/QCC
  per component even when identical to the main marker). Any genuine
  per-component override fails closed, since z2000 has no per-component coding
  path. A splice-oracle test inserts a redundant COC (component 1) and QCC
  (component 2) into a valid codestream and asserts byte-exact decode plus JP2
  acceptance. Mismatched COC and QCC overrides now fail closed in both the
  strict reader and JP2 wrapper, as do COC/QCC component indexes outside the
  RGB component set. COC `Scoc` plus SPcoc coding bytes are structurally
  validated before byte-replica comparison, and both paths validate QCC's
  QCD-style payload first too, so malformed COC/QCC qstyle/coding bytes report
  a bad codestream instead of being treated as merely unsupported. Shortened
  COC/QCC lengths are bounded as truncation in the raw reader and invalid at
  the JP2 boundary; syntactically known but unsupported COC style combinations
  still report `Unsupported*` rather than malformed input. COD/QCD and COC/QCC
  in tile-part headers also fail closed as unsupported, since z2000 only
  accepts redundant main-header component markers today.
  Scorecard: full
  "Core codestream syntax" 11→12 (full 67→68). Note: OpenJPEG/Grok do not emit
  COC/QCC for plain RGB, so this is strict-reader-gated (no reference file on
  hand); the follow-up is a Kakadu/tuned-encoder file that carries them.

### 16-bit RGB End-to-End

- Confirmed and locked in the full 16-bit RGB archival pipeline. A new test
  encodes a 16-bit gradient image (content spanning the full 16-bit range,
  SOP+EPH+TLM, four resolutions) and reconstructs it byte-exactly through
  z2000 strict decode, with the JP2 wrapper carrying the 16-bit depth. The
  equivalent 80x64 16-bit TIFF was verified out-of-process to decode
  losslessly through OpenJPEG 2.5.4 and Grok 20.3.6 and to be jpylyzer-valid,
  closing the 16-bit leg of the interop evidence (previously only the 8-bit
  smoke profile was interop-confirmed).

### Odd/Edge Dimension Coverage

- Added an odd/thin/minimal-dimension roundtrip matrix (1x1, 5x5, 17x13,
  3x100, 100x3, 255x1, 33x31, 63x65, 127x129, 2x2) through the archival
  encode/decode (SOP+EPH+TLM, 3 requested resolution levels so the clamp
  path runs on tiny dimensions). Each stresses the odd 5/3 DWT edge lifting,
  sub-band/precinct/code-block edge derivation, and the resolution clamp,
  and reconstructs byte-exactly through z2000 strict decode. Every case was
  also confirmed lossless through OpenJPEG 2.5.4 and Grok 20.3.6, including
  the archival profile with precincts. Scorecard: narrow RCT/5-3 DWT row
  9→10 (narrow 90→91).

### Malformed-Input Fuzzing Gate

- Added a CI-enforced corruption-sweep test that fuzzes every strict-decode
  parse surface. It builds a valid archival codestream (SOP+EPH+TLM, two
  resolutions, 8x8 blocks) and its JP2 wrapper, then sweeps truncation at
  every length plus single-byte corruption across SIZ/COD/QCD/TLM/SOT/SOD/
  PLT/SOP/EPH framing, packet headers, tag-trees, and T1 payloads, asserting
  every case is handled with a bounded error and no panic or out-of-bounds
  read under Debug, ReleaseSafe, and ReleaseFast. An out-of-process
  ReleaseSafe sweep over the full smoke JP2 (byte-flip, truncation, and
  multi-value corruption, ~96 K malformed inputs) independently found zero
  crashes, confirming the bounds-checked readers and fail-closed validation
  hold across the whole file. Scorecard: full-codec interop/conformance row
  4→5 (66→67).
- Broadened the corruption-sweep gate to four profiles: single-tile archival
  RCT/5-3, multi-tile RCT/5-3 (exercising the per-tile SOT/PLT walk and
  multi-tile strict decode), irreversible ICT/9-7 (QCD step-size parsing plus
  the float inverse-DWT/ICT path), and terminate-all (TERMALL) exercising the
  per-pass terminated-segment T1 decoder and multi-segment PLT/packet path.
  All green in Debug/ReleaseSafe/ReleaseFast; out-of-process ReleaseSafe
  sweeps of the multi-tile and 9/7 smoke JP2s independently found zero
  crashes.

### Balanced Low-Thread Decode

- Strict decode now routes every multi-thread run (2 threads and up) through
  the per-component block-level atomic scheduler instead of the special-case
  component-parallel path (one thread per component). Component-parallel was
  only load-balanced at exactly 3 threads and left a 2:1 imbalance at 2
  threads (~1.31x); on the 2048 noise image at 2 threads block-level
  balancing lifts decode from ~362 ms to ~291 ms (-19.5%). Scaling is now
  monotone across thread counts (the old path could make 3 threads
  accidentally faster than 4 via nested oversubscription, which would thrash
  on low-core machines). Single-thread and t10 are unchanged; byte-identical
  output verified across thread counts. Removes two now-dead worker types.

### Parallel Forward RCT

- The forward reversible color transform now splits its per-pixel work across
  the requested workers (bands aligned to the SIMD width, last band taking the
  scalar tail), the same "parallelize the phases the full-core DWT left as a
  serial tail" cleanup. Byte-identical to the serial transform (unit test
  across dimensions x worker counts). Measured encode t10 on the 2048 noise
  image (M4): ~123.6 -> 119.3 ms (-3.5% mean, reproducible across two A/B
  runs, and much tighter variance ±4.5 -> ±1.7); encode t1 unchanged. The
  inverse RCT (decode) was tried too but reverted — at ~3.4 ms the phase is
  too small for the thread-spawn + range-error-check overhead to pay off.

### Full-Core Parallel DWT

- The reversible 5/3 DWT now distributes each of the three components'
  per-level row and column bands across every requested worker instead of
  capping at three component threads. On multi-core machines the DWT phase
  was a large tail of threaded runs (forward DWT ~30% of encode t10, inverse
  ~13% of decode t10) with most cores idle. `wavelet_int.forward53Parallel` /
  `inverse53Parallel` keep the sequential per-level cascade but split column
  bands at SIMD-vector boundaries (final band takes the scalar tail) and row
  bands evenly, each worker with private scratch. Output is byte-identical to
  the serial workspace transform (unit test across 6 dimensions x 5 worker
  counts), so encode bytes and external interop are unaffected. Measured on
  a 2048x2048 noise image (Apple M4, 4P+6E): encode t10 143 -> 121 ms
  (-15.4%), decode t10 115 -> 110 ms (-4.2%); single-thread encode/decode
  unchanged (serial path untouched). See the optimization-plan history.

### Predictable Termination (ERTERM) Bring-up

- Added an ISO MQ ER-TERM flush path for `--terminate-all
  --predictable-termination`. The flush mirrors OpenJPEG/Grok's ERTERM
  treatment of the final guard byte, keeps standalone short MQ streams
  roundtrippable, and allows the public COD style byte `0x10` only when
  TERMALL (`0x04`) is also present.
- T2 segment-length handling now permits zero-byte terminated segments only
  through explicit segment metadata; the normal layer-delta path still rejects
  included zero-byte contributions. The ER-TERM final-byte handling now drops
  the non-payload trailing `0xff` case as well as the guard byte case, and a
  larger no-sidecar single-tile smoke decodes pixel-exactly through both z2000
  strict decode and Kakadu `kdu_expand`.
- Added `tools/interop_erterm.ps1` and ran the larger no-sidecar ERTERM smoke
  through OpenJPEG 2.5.4, Grok 20.3.6, and Kakadu 8.4.1 on
  `C:\temp\tools\images\0002.tif` and `0004.tif`; all three external decoders
  reconstructed the source pixels losslessly.
- Fixed the block-parallel strict decoder for TERMALL/ERTERM payloads: the
  worker now routes terminated code-blocks through the explicit per-pass
  segment decoder instead of the continuous MQ path. z2000 strict decode now
  reconstructs the same ERTERM smoke files losslessly at 16 threads, and the
  predictable-termination test covers the threaded path. The scorecard moves
  to 90/100 narrow and 66/100 full.
- Removed the obsolete tracked `sample.pgm` manual fixture; PGM support remains
  documented, but tests now generate their small fixtures directly.

### RESET+TERMALL Code-Block Style

- Opened COD style `RESET` (`0x02`) only in the implemented TERMALL ISO-MQ
  segment model: `--reset-context --terminate-all` resets JPEG2000 MQ context
  states between pass-terminated segments while preserving explicit T2 segment
  lengths. At that milestone, standalone RESET and BYPASS+TERMALL still
  remained fail-closed; BYPASS+TERMALL has since gained local strict coverage
  in the Unreleased T1 style section above.
- Added public roundtrip and strict COD mutation coverage. A larger no-sidecar
  single-tile smoke from `0002.tif` decodes pixel-exactly through z2000 strict
  decode, Kakadu, OpenJPEG, and Grok.
- Rechecked documentation against the row-level scorecard: the narrow RGB
  lossless JP2 target reached 89/100 and the broader Part 1 family reached
  63/100 before the later PLT-less foreign-stream and ERTERM interop gates.

### Foreign Stream Decode (Stage A)

- z2000 now decodes JP2 files produced by other encoders when they carry
  PLT packet lengths. The one missing profile piece was COD without
  precinct bytes (Scod bit 0 unset — the OpenJPEG/Grok default): the strict
  reader and the JP2 wrapper now map it to the ISO B.6 "no precinct
  partition" geometry (maximal 2^15 precinct, one per resolution) instead
  of failing closed. Verified pixel-lossless against the encoders' own
  decodes: OpenJPEG 2.5.4 and Grok 20.3.6 default configurations (LRCP,
  no precincts) plus RPCL, explicit precincts, 32x32 blocks with 4 levels,
  multi-layer rate-truncated ladders, and OpenJPEG 9/7 lossy (max-diff 1
  reconstruction agreement, identical to the z2000-encoded baseline).
- Stage B PLT-less foreign decode interop is now green for the current
  single-tile lossless profile. Real OpenJPEG 2.5.4, Grok 20.3.6, and Kakadu
  8.4.1 JP2 files were generated without PLT/TLM/SOP/EPH; z2000 strict decode
  matched both the source TIFF and each reference decoder byte-for-byte for
  default LRCP/no-precinct files, plus OpenJPEG/Grok `-r 20,10,1` multi-layer
  lossless-final ladders. The full scorecard estimate moves from 63/100 to
  65/100 by raising the lossless decode profile row from 8 to 10.
  Broader PLT-less foreign streams, especially multi-tile, remain a later
  matrix. Local oracle: splicing the precinct bytes out of a
  maximal-precinct z2000 stream decodes byte-exactly.

### Scalar-Derived Quantization

- Added `--qstyle scalar-derived` (ISO 15444-1 A.6.4) for the irreversible
  9/7 path: the QCD signals a single (exponent, mantissa) pair for the NL LL
  band and both sides derive every other subband step via E-5 (epsilon
  drops by one per resolution, mantissa shared). The fix that made external
  interop exact: the nominal bit-plane budget Mb (E-2) now derives from the
  *signalled* epsilon table — under derived quantization the expounded
  norm table would disagree with what decoders reconstruct, shifting
  zero-bitplane interpretation. OpenJPEG 2.5.4 reconstructs z2000
  scalar-derived output within max-diff 1 of z2000's own decode (identical
  agreement to the scalar-expounded baseline); Grok differs by its usual
  max-diff 3 reconstruction bias against both. jpylyzer reports valid JP2
  with `<qStyle>scalar derived</qStyle>`. Reversible + scalar-derived stays
  fail-closed.

### PCRD Refinements

- Layer byte targets now charge the real packet-header overhead: a probe
  assembly of the first allocation measures per-layer header bytes and one
  refinement round subtracts them from the budgets, so assembled layer
  sizes (headers included) land under the requested ladder (verified
  10603/21200/53157 against targets 10646/21293/53233 at rates 100/50/20).
- Parallelized the PCRD distortion extraction (the symbol-coder re-run)
  across code blocks with per-worker scratch; each slot writes a disjoint
  span, so the allocation stays byte-identical across thread counts
  (4-thread rate-targeted encode of the 1024x1024 fixture drops ~0.42 s ->
  ~0.15 s end to end).

### PCRD Rate Allocation

- Replaced the per-block proportional `--rates` split with a global
  PCRD-style allocation (ISO 15444-1 J.14). The symbol-based reference
  coder yields exact per-pass squared-error reductions (midpoint
  reconstruction model), weighted by (synthesis-basis norm x quantization
  step)^2 per band; `rate_alloc.allocatePcrdPasses` builds each block's
  convex hull over (bytes, distortion) truncation candidates and picks a
  global slope threshold per layer byte target. Runs single-threaded after
  the parallel block encode, so allocation is thread-count independent
  (covered by a determinism test). Layer payloads now land on the byte
  targets (the old split overshot the first layer by ~10x), and PSNR at
  matched sizes is within 0.2-0.4 dB of OpenJPEG's own PCRD (previous
  allocator trailed by 15+ dB at the first layer). BYPASS segment snapping
  is preserved via the existing truncation normalization; the full stream
  still decodes losslessly on the reversible path (opj/grk verified,
  jpylyzer valid).

### PCRL and CPRL Progressions

- Completed the Part 1 progression-order matrix: `--progression PCRL`
  (B.12.1.4) and `--progression CPRL` (B.12.1.5) order packets by precinct
  position on the image reference grid (upper-left corner scaled by
  `2^(levels - r)`), with component hoisted outermost for CPRL. Both are
  byte-preserving permutations of the RPCL packets built by a sorted
  sequence builder that now backs every non-RPCL order on both the encoder
  reorder and the strict-decoder slot walk. Position-major streams cannot be
  divided per resolution, so PCRL/CPRL always emit one tile-part. OpenJPEG
  2.5.4 and Grok 20.3.6 decode PCRL/CPRL output pixel-losslessly (1 and 4
  layers, plus dense 64x64-precinct/32x32-block configurations); jpylyzer
  confirms the signalled order. The undefined COD progression values 5+
  stay fail-closed.

### LRCP and RLCP Progressions

- Added the RLCP progression order (`--progression RLCP`, ISO 15444-1
  B.12.1.2) on top of the LRCP permutation machinery: a shared
  progression-aware stream iterator drives both the encoder reorder and the
  strict decoder slot walk. Resolution stays outermost in RLCP, so
  per-resolution R tile-part divisions remain valid for any layer count.
  OpenJPEG 2.5.4 and Grok 20.3.6 decode RLCP output pixel-losslessly (1, 4,
  and 4+BYPASS layers); jpylyzer confirms `<order>RLCP</order>` on valid
  JP2s. PCRL and CPRL stay fail-closed.

- Added the LRCP progression order (`--progression LRCP`, ISO 15444-1
  B.12.1.1) for the single-tile path. Packet bodies are order-independent
  (T2 coder state is per-precinct and layer order within each precinct is
  preserved), so the encoder emits the RPCL-built packets as a byte-preserving
  permutation into layer-major stream order; the strict decoder walks the
  stream with an LRCP slot iterator and permutes the packet catalog back to
  RPCL grouping for the unchanged downstream chain. Multi-layer LRCP encodes
  one tile-part (the stream cannot be divided per resolution); single-layer
  LRCP keeps R-divisions. The JP2 wrapper accepts progression 0/2; RLCP,
  PCRL, CPRL, and multi-tile LRCP stay fail-closed. OpenJPEG 2.5.4 and Grok
  20.3.6 decode LRCP output pixel-losslessly (1, 4, and 4+BYPASS layers) and
  jpylyzer confirms `<order>LRCP</order>` on valid JP2s.

### Interop Gates Closed

- Opened the JP2 wrapper profile validation to the code-block style bits the
  codestream layer already codes end-to-end (TERMALL `0x04`, CAUSAL `0x08`,
  SEGMARK `0x20`) and to disabled MCT (`0`), unblocking `--terminate-all`,
  `--vertical-causal`, `--segmentation-symbols`, and `--mct none` through the
  public `tiff-to-jp2` CLI. At that milestone, RESET (`0x02`) and ERTERM
  (`0x10`) still stayed fail-closed; accepted-profile and rejected-bit COD
  mutation tests were added.
- Passed the external interop gates staged in the next-steps history:
  OpenJPEG 2.5.4 and Grok 20.3.6 decode z2000 output pixel-losslessly for
  vertical-causal, segmentation-symbols, terminate-all, `--mct none`, and
  genuine multi-tile streams (2x2 aligned grid and 3x3 edge-tile grid), and
  jpylyzer reports every feature file as valid JP2.

### Multi-Tile Foundation

- Added a standalone JPEG2000 tile-grid helper for image/tile reference-grid
  geometry, including edge-tile rectangles for non-divisible dimensions and
  non-zero reference origins. Encoder and strict SIZ validation now use this
  shared geometry while still failing closed for real multi-tile payloads until
  per-tile DWT/T1/T2 state exists.
- Added tile-local RGB extraction and copy-back helpers with edge-tile
  roundtrip tests, giving future per-tile encode/decode scheduling a shared
  checked row-copy primitive.
- Added row-major tile descriptors and an iterator over the tile grid, including
  edge-tile classification for future tile work queues.
- Added a standalone tile-local RCT pipeline scaffold that transforms one tile
  descriptor into local RCT planes and roundtrips it back into the full RGB
  image without enabling multi-tile codestream output.
- Added in-place tile-local reversible 5/3 DWT and inverse-DWT scaffolding over
  the RCT tile planes, reusing the production integer wavelet workspace and
  roundtripping edge tiles in tests.
- Added a tile-local packet scaffold that derives subbands, code-block
  rectangles, and an RPCL packet plan for one transformed tile without emitting
  multi-tile codestream payloads yet.
- Added deterministic component-block job descriptors over the tile packet
  scaffold, giving future T1 scheduling an explicit component/block/band/rect
  iteration order.
- Added checked component-block plane views for tile-local T1 jobs, carrying a
  borrowed component plane, stride, and block rect in the shape expected by the
  existing EBCOT block encoder.
- Added an isolated tile-local ISO-MQ EBCOT component-block encode helper,
  byte-checked against the existing symbol-based EBCOT oracle while still
  leaving multi-tile packet emission disabled.
- Added a tile-local encoded block catalog builder that encodes every
  component-block job for one tile, owns the resulting EBCOT segments, and
  preserves deterministic component-major ordering for later T2 integration.
- Added tile-local quality-layer truncation metadata to each encoded block,
  using the same normalized `LayerTruncation` shape as the current RPCL packet
  writer so future per-tile T2 assembly can avoid recomputing block metadata.
- Added a borrowed tile-local `t2.EncodedLayerBlock` view over encoded catalog
  entries, including band-local leaf coordinates, EBCOT payload bytes, segment
  spans, and bitplane metadata for future RPCL packet assembly.
- Added a tile-local `RpclPacketIndex` that precomputes packet-sequence to
  code-block-index selections and maps those selections into the encoded block
  catalog, avoiding repeated per-packet code-block scans in the future per-tile
  T2 writer.
- Added tile-local RPCL packet band grouping with packet-local leaf coordinate
  normalization, producing borrowed `t2.EncodedLayerBlock` arrays that can
  initialize T2 tag-tree packet writer state.
- Added a standalone tile-local RPCL packet stream builder with packet and
  packet-header length tables, exercising real T2 packet-header and payload
  emission without enabling multi-tile codestream output yet.
- Added a tile-local RPCL packet stream readback validator that replays the
  emitted packets through T2 reader state and checks header lengths, decoded
  layer deltas, and payload slices against the shared encoded block catalog.
- Added an owned tile-local RPCL encode artifact wrapper that runs one tile
  through RCT, reversible 5/3 DWT, ISO-MQ EBCOT catalog construction, RPCL
  index creation, packet stream emission, and immediate T2 readback validation.
  This gives future multi-tile scheduling a single checked work item without
  enabling multi-tile codestream output yet.
- Added a deterministic tile-grid artifact builder that produces the same owned
  RPCL encode artifact for every tile in row-major order, providing a serial
  correctness baseline for the future persistent tile work queue.
- Added a parallel tile-grid RPCL artifact builder backed by an atomic tile work
  index. Results are written to their tile-index slots and tested byte-for-byte
  against the serial builder to preserve deterministic output.
- Added a deterministic cost-ordered tile work list for the parallel builder so
  larger tiles start first while output remains indexed in row-major tile order.
- Added a standalone tile-part layout derivation over tile-grid artifacts,
  computing one future tile-part per tile with packet counts, raw/framed packet
  bytes, PLT byte counts, and `Psot` values for later SOT/TLM/PLT writer wiring.
- Added a standalone TLM plan over tile-part layout entries, carrying 16-bit
  tile indexes and 32-bit `Psot` values plus marker byte-count validation for
  the future multi-tile writer.
- Added a standalone PLT plan over tile-part layout entries, grouping framed
  packet lengths per future tile-part and validating PLT marker byte totals
  against the computed `Psot` layout.
- Added standalone TLM and PLT marker-segment writers for the tile pipeline
  scaffold, with tests decoding the emitted bytes back to tile indexes, `Psot`
  values, and framed packet lengths.
- Added a standalone future tile-part byte writer over tile-grid artifacts,
  emitting `SOT`, optional `PLT`, `SOD`, and SOP/EPH-framed RPCL packet payloads
  while keeping real multi-tile codestream output disabled. Tests parse the
  generated tile-part bytes and compare packet payload slices back to the
  tile-local RPCL stream.
- Added a standalone tile-part sequence writer that concatenates all row-major
  future tile-parts, optionally prefixed by the derived `TLM` marker segment.
  Tests cover both TLM-present and no-TLM sequence buffers and compare each
  tile-part slice against the per-entry writer.
- Added an owned indexed tile-part sequence form carrying the emitted bytes,
  `TLM` span length, and per-tile-part offsets so future codestream assembly can
  use checked byte ranges instead of marker rescans.
- Added a standalone `SOC`/`EOC` codestream-fragment wrapper around indexed
  tile-part sequences, including validation that every `SOT/Psot` span matches
  the stored offsets. This keeps multi-tile output fail-closed while moving the
  scaffold closer to real Part 1 codestream structure.
- Added a matching strict parser for the standalone codestream fragment. It
  rebuilds the `TLM` span and tile-part offset map from bytes and rejects
  corrupted `SOC`, `EOC`, `SOT/Psot`, and `SOD` boundaries in tests.
- Extended the standalone fragment parser to decode explicit `TLM` entries
  (`Stlm=0x60`) and validate each tile index and `Psot` value against the parsed
  tile-part headers, with corrupt `Stlm` and TLM length regressions.
- Extended the standalone fragment parser to decode ordered `PLT` marker
  segments, expand variable-length packet lengths, and validate that each
  tile-part's PLT length sum exactly matches its `SOD` payload span. Tests now
  cover corrupt `Zplt`, packet-length bytes, and PLT marker corruption.
- Added parsed packet spans derived from those PLT lengths, exposing exact
  tile-part `SOD` payload slices for future strict T2 packet decode work.
- Added a standalone fragment-vs-grid-artifacts validator that checks parsed
  tile-part packet spans against the original tile-local RPCL streams,
  including SOP/EPH framing and corrupted packet-payload coverage.
- Added a raw RPCL stream extractor for parsed tile-part packet spans and a
  standalone fragment T2 readback validator that replays those reconstructed
  streams through the existing T2 packet reader state and tile-local EBCOT
  catalog.
- Added a marker-only parsed tile-part audit table with tile identity, `Psot`,
  PLT bytes, packet counts, framed bytes, and raw packet bytes. Tests now cover
  both SOP/EPH-framed tile-parts and no-framing tile-parts.
- Added full no-TLM standalone codestream-fragment coverage:
  `SOC -> SOT/PLT/SOD -> EOC` now parses, audits, validates against tile-grid
  artifacts, and replays through T2 readback without relying on `TLM`.
- Added an explicit single-part tile-order validator for the standalone
  multi-tile scaffold. It requires row-major tile indexes and exactly one
  tile-part per tile, with coverage for malformed tile order and tile-part
  count metadata.
- Added a tile-local encoded block catalog coverage validator and wired it into
  tile artifact construction. It checks that each component's code-block rects
  match the scaffold and cover the transformed tile plane exactly once.
- Added standalone tile-grid pixel reconstruction from encoded tile artifacts:
  direct-ISO T1 payloads decode through the inferred continuous ISO-MQ path,
  inverse 5-3 and inverse RCT run per tile, and the reconstructed edge tiles are
  copied back into the full RGB image in tests.

### Performance Instrumentation

- Added `decode-temp-jp2 --timings` and a public `DecodeTimings` profiling API
  for the supported strict JP2 decode path. The breakdown now separates JP2
  read, codestream extraction, metadata parsing, T2 packet catalog construction,
  T1 block payload reconstruction, inverse DWT, inverse MCT, ICC extraction,
  and TIFF write.
- Updated comparative benchmark scripts so `Z2000_THREADS=all` / `auto`
  resolves to all detected logical CPUs, including Windows environments via
  `NUMBER_OF_PROCESSORS`; profile benchmarks now default to the all-thread
  z2000 mode instead of a fixed three-worker run.
- Added `tools/bench_compare.ps1`, a Windows-native comparative benchmark for
  z2000, Grok, OpenJPEG, and Kakadu that uses `hyperfine --shell=none`, exports
  encode/decode JSON results, reports output sizes, and runs optional pixel
  checks when a Python with NumPy/Pillow is available.
- Switched the encode-side component block catalog builder from fixed contiguous
  worker ranges to an atomic block queue, matching the strict decode work-queue
  shape and improving all-thread encode load balance.
- Ordered encode-side block catalog work by estimated block cost before feeding
  the atomic queue, so large high-resolution code-blocks start earlier without
  changing deterministic catalog/output ordering.
- Flattened encode-side Y/Cb/Cr code-block catalog work into one cost-ordered
  atomic queue for `threads > 3`, keeping stable per-component catalogs while
  reducing the three sequential component payload phases.
- Sorted strict decode block work by payload size before feeding the atomic
  worker queue, reducing tail imbalance while keeping deterministic block
  scatter/output behavior.
- Reduced strict single-layer packet-catalog finalize overhead by storing
  decoded packet payloads in component-owned buffers and transferring those
  buffers into the block catalog instead of copying every code-block payload
  through an intermediate per-block `ArrayList`.
- Reduced strict single-layer packet-header assembly allocation churn by
  building short-lived T2 audit groups from a retained per-packet arena; the
  local timed decode split moved packet-header assembly from about 41 ms to
  about 32 ms on the 3520x5115 smoke file.
- Skipped full coefficient-plane zero-initialization for strict decodes whose
  packet block catalog has no zero blocks. On the local dense 3520x5115
  no-sidecar output, z2000 t16 decode measured about 548 ms with lossless
  output.
- Kept T1/MQ pass and branch profiling out of the normal strict decode hot path;
  worker T1 stats are now collected only when decode timings are requested.
- Added ReleaseFast T1 significance/refinement/cleanup decode paths for the
  common style without vertical causal mode; they derive candidate/context
  directly from the neighborhood flag word while Debug/ReleaseSafe keep the
  packed-context shadow assertions. On the local 3520x5115 smoke file, the
  combined shortcuts moved z2000 decode to about 3.58 s single-thread and
  566 ms with 16 threads.
- Added the matching ReleaseFast direct T1 refinement encode shortcut for the
  common non-vertical-causal style.
- Extended the ReleaseFast direct T1 encode shortcut to significance and
  cleanup passes. On the local 3520x5115 smoke file, z2000 encode measured
  about 3.35 s single-thread and 500 ms with 16 threads, with z2000,
  Grok/OpenJPEG/Kakadu decode all lossless.
- Fixed T2 packet-header termination when the final header byte is `0xff` by
  emitting and validating the required zero stuffing/padding byte; this aligns
  PLT packet lengths with Grok/OpenJPEG/Kakadu packet parsers on the current
  no-sidecar output.
- Updated the ISO scorecard after the current no-sidecar z2000/OpenJPEG/Grok/
  Kakadu lossless gate and jpylyzer 2.2.1 validity check: the narrow RGB
  lossless JP2 target is now estimated at 86/100 and the broader Part 1 codec
  family at 40/100. Validator warnings are treated as diagnostic leads rather
  than absolute failures, and ICC absence is acceptable when the source TIFF has
  no ICC tag.
- Split strict packet-catalog timing into scan, packet-header assembly, and
  final block-catalog materialization phases.
- Reduced packet-header assembly allocation churn by filling strict and legacy
  reader band-group block maps directly instead of allocating temporary
  location and occupancy buffers for each layer-zero packet.
- Reduced strict SOD packet scan overhead by pre-reserving the packet byte
  buffer per tile-part and by scanning only possible marker prefix bytes while
  validating unexpected SOP/EPH markers.
- Reduced strict packet-header assembly staging by appending decoded packet
  payloads directly into component assemblies instead of first storing temporary
  payload slices per audit band group.
- Skipped unnecessary decoded-block clearing for absent strict packets; the
  strict audit path now validates the absent packet length and returns before
  touching per-block temporary decode storage.
- Folded strict block-catalog validation/stat collection into final catalog
  construction, removing a separate assembly-wide pass from the serial finalize
  phase.
- Reused the validated per-tile-part packet payload byte count for strict SOD
  buffer reservation and span checks instead of summing PLT lengths again.
- Moved strict packet-reader band-group lists to fixed three-slot stack storage;
  legacy packet-reader lists are pre-sized to the same JPEG2000 bound and both
  paths reject malformed geometry that would exceed it.
- Skipped scratch pack/unpack copies for two-sample horizontal 5/3 DWT rows,
  where even/odd layout is already unchanged.
- Removed the unreachable non-renormalizing tail from ISO MQ decode MPS slow
  paths; after the fast-MPS and LPS tests, the remaining MPS case necessarily
  renormalizes.
- Updated the optimization roadmap after strict T2 profiling and MQ/DWT hygiene:
  LPT-by-payload scheduling is no longer prioritized, packet catalog is tracked
  as a smaller serial Amdahl term, and the next highest-leverage work is T1/MQ
  CPU cost, narrow packed-flag subpaths, horizontal 5/3 SIMD, and multi-tile
  scheduling.
- Split strict T1 significance candidate checks from zero-context lookup in the
  direct encode and inferred decode hot paths, so non-candidate samples avoid
  the extra context-table work while packed shadow parity checks remain active.
- Cached the current ISO MQ decoder byte across `byteIn()` calls, reducing
  repeated slice indexing in the renormalization path while preserving
  `reinitStream` segment restart behavior.
- Added portable SIMD shuffles to the horizontal integer 5/3 row lifting and
  pack/unpack steps, covering the repeated interior predict/update groups and
  low/high rearrangement used by both forward and inverse DWT.
- Batched T2 packet-header `readBits` consumption from the current byte instead
  of dispatching every bit through `readBit`, while preserving marker-stuffing
  validation at byte boundaries.
- Added pass-level T1 decode profiling for the strict ISO MQ/BYPASS path:
  significance, refinement, cleanup/RLC, and raw BYPASS passes now report
  CPU-sum timing, pass counts, and symbol counts across decode workers.
- Added strict block-payload worker balance counters to `decode-temp-jp2
  --timings`, reporting worker-job count plus max/average wall time, decoded
  blocks, and payload bytes.
- Added optional ISO MQ branch counters to the T1 decode timing profile:
  fast MPS, LPS, MPS-with-renormalization, renormalization shifts, and byte-in
  counts are aggregated per pass type without affecting non-profiled decode.
- Tightened ISO MQ branch-counter accounting by removing an unreachable
  profiled fast-MPS increment, documenting that profiled and unchecked decode
  transitions must stay in sync, and adding a test that profiled decode matches
  unchecked decisions while branch counters account for every symbol.
- Cached the ISO MQ state-table row inside each adaptive context, removing the
  per-symbol `state -> state_table[state]` lookup from the encoder and decoder
  hot loops while keeping the state index for diagnostics and reset parity.
- Batched ISO MQ decoder renormalization with a CLZ-derived shift count instead
  of shifting one bit per loop iteration; profiling still reports the logical
  number of renormalization bit shifts.
- Re-ran a short macOS 2048x2048 archival decode benchmark after the MQ context
  cache pass (`hyperfine --runs 5`, ten z2000 threads): z2000 decode of its
  current output measured 173.3 ms, Grok 85.6 ms on the same JP2, and OpenJPEG
  523.1 ms; `tiffcmp` confirmed pixel-lossless output for all three decoders.
- Reduced TIFF write overhead by reserving the exact output capacity and
  filling the 8/16-bit raster slice directly instead of issuing fallible
  appends per sample. The 8-bit output path now validates and narrows `u16`
  samples with the shared portable SIMD lane policy, while 16-bit output uses
  a native little-endian byte copy with an explicit big-endian fallback. A
  decode timing run on the 2048x2048 macOS sample showed the TIFF write phase
  at about 9 ms; the same output remained pixel-identical by `tiffcmp`.
- Vectorized TIFF 8-bit sample widening with the shared portable SIMD lane
  policy. A profiled encode pass on the 2048x2048 macOS sample reported TIFF
  read at 9.0 ms while preserving the existing RGB parser tests.
- Added a native little-endian byte-copy fast path for 16-bit TIFF strip reads
  with a scalar fallback for big-endian input/targets, plus a parser test that
  pins little-endian 16-bit RGB sample order.
- Added a big-endian 16-bit RGB TIFF parser test to pin the scalar endian
  conversion fallback used outside the native little-endian fast path.
- Added TIFF parser coverage for inline `SHORT` `StripOffsets` and
  `StripByteCounts` tags, matching another legal TIFF 6.0 encoding of small
  strip metadata.
- Added TIFF parser coverage for RGB data split across multiple strips, pinning
  offset/count array handling and sample-order continuity across strip
  boundaries.
- Added negative TIFF strip metadata coverage for mismatched `StripByteCounts`
  totals and truncated strip payload offsets.
- Hardened TIFF scalar metadata readers so `readU16` and `readU32` now
  bounds-check their offsets and return `TruncatedData`, improving ReleaseFast
  behavior for malformed tags and future parser changes.
- Added a public TIFF writer/reader roundtrip test for the optimized 8-bit and
  16-bit raster paths, plus negative coverage that the 8-bit SIMD narrowing
  path rejects out-of-range `u16` samples instead of truncating them.
- Tightened SIMD coverage so the TIFF 8-bit overflow test enters the vector
  narrowing branch and the ICT roundtrip test exercises vector-body plus scalar
  tail paths across NEON, AVX2, and AVX-512 lane widths.
- Tightened the TIFF raster append helper to restore the previous output
  length on validation failure.
- Added the first ISO MQ decoder fast-path slice: `mq_iso.Decoder` now exposes
  an inline unchecked read path, and EBCOT T1 decode dispatches ISO MQ reads
  through it while preserving the checked legacy MQ path.
- Kept the ISO MQ branch-counter wrapper out of the default hot loop: T1 pass
  dispatch hoists the per-block profiling flag once, then uses the unchecked
  decoder directly unless timing collection asks for detailed branch counters.
- Narrowed the direct T1 encode/decode decision helpers: significance and
  cleanup paths now compute sign coding only after a newly significant sample
  is known, MQ refinement computes only its membership and context, and raw
  BYPASS significance/refinement use even smaller membership predicates.
  Debug and ReleaseSafe builds still assert parity against the packed T1
  shadow state.
- Marked the tiny T1 index, row-mask, flag, and magnitude-bit helpers inline so
  the direct encode/decode loops keep those arithmetic operations local to the
  sample hot path.
- Reused the loaded coefficient value inside direct T1 significance and
  cleanup encode paths, avoiding duplicate plane indexing when the same sample
  needs both magnitude-bit and sign tests.
- Vectorized the irreversible ICT color transform with the shared portable SIMD
  lane policy: f32 lanes map to NEON-128 on AArch64 and AVX-family widths on
  x86_64 builds, with scalar tails covered for non-multiple pixel counts.
- Switched strict block-level decode workers from static contiguous block ranges
  to an atomic next-block scheduler so uneven code-block payloads balance better
  across decode threads.
- Added scratch-owned borrowed coefficient decode helpers for the strict ISO MQ
  and BYPASS paths, removing the per-code-block dupe/free cycle before
  scattering coefficients into the final component plane.
- Consolidated strict packet-catalog main-header scanning for COD/TLM/SOT,
  avoided a duplicate metadata parse when building strict block catalogs, and
  preallocated packet catalog entries from the RPCL packet plan. The strict
  metadata parser now also validates TLM entries during its existing main-header
  scan instead of running a second TLM-only pass, and the main decode path now
  reuses its already-parsed strict metadata when constructing the block catalog.
- Reduced strict SOD packet marker scanning from separate SOP and EPH searches
  to one pass that still rejects unexpected SOP markers and duplicate EPH
  markers while preserving EPH-before-payload packets.
- Kept legacy debug sidecar timing coarse while exposing the ISO/T2/T1 path
  phases needed for the next MQ decoder optimization pass.

### JPEG2000 Profile Handling

- Added fail-closed profile option handling for unsupported marker/payload
  combinations.
- Allowed only RPCL progression for now.
- Allowed only no tile-part division or resolution tile-part division (`R`).
- Rejected tile sizes smaller than the image until real multi-tile encoding
  exists.
- Distinguished RCT and ICT instead of mapping `ict` to generic MCT enabled.
- Added tests that reject unsupported LRCP/PCRL/CPRL progression, L/C/P
  tile-parts, scalar-derived quantization, invalid ICT/9-7 combinations, and
  multi-tile requests.
- Tightened the basic JP2 box reader for the supported `.jp2` profile:
  signature and `ftyp` ordering, `jp2 ` compatibility, RGB `ihdr`, sRGB `colr`,
  and one contiguous codestream are now validated fail-closed.
- Extended the JP2 box reader to accept standard Annex I codestream box lengths:
  `LBox == 0` for a final length-to-EOF box and `LBox == 1` with a 64-bit
  `XLBox`, with malformed/truncated XLBox coverage.
- Hardened JP2 big-endian numeric field reads so short box payloads return
  deterministic `InvalidBox` errors instead of relying on unchecked indexing.
- Kept `LBox == 0` fail-closed for nested JP2 header child boxes, so
  length-to-EOF remains a top-level final-box mechanism rather than silently
  consuming the rest of a superbox.
- Rejected empty contiguous codestream boxes in both JP2 wrapping and parsing
  so malformed `.jp2` inputs cannot pass metadata validation with a zero-byte
  `jp2c` payload.
- Tightened JP2 profile diagnostics further: `ftyp` now rejects any compatible
  brand outside the narrow `jp2 ` profile, and tests explicitly cover extra RGB
  components plus duplicate `colr` boxes.
- Added explicit JP2 header required-box regression coverage for missing
  `ihdr`, missing `colr`, and misplaced `colr` before `ihdr`.
- Added a narrow `jp2c` payload signature check: JP2 wrapping and metadata
  parsing now reject codestream boxes that do not start with `SOC` or end with
  `EOC`, while leaving full strict marker validation to the codestream reader.
- Extended that JP2 sanity check to the first `SIZ` marker: the reader now
  rejects codestream boxes whose width, height, component count, bit depth, or
  component sampling disagree with the JP2 `ihdr` metadata.
- Tightened the JP2 `SIZ` sanity gate to the current fail-closed profile:
  nonzero `Rsiz`, nonzero image origins, tile origins that differ from the image
  origin, or tile sizes that imply real multi-tile payloads are rejected until
  that path is enabled.
- Added explicit `SIZ` length validation in the JP2 container sanity check so
  malformed `Lsiz`/component-table combinations fail before metadata is trusted.
- Added a positive JP2 wrapper regression using a real z2000 lossless
  codestream, proving the stricter `SIZ` sanity gate still accepts normal
  encoder output and returns the exact embedded `jp2c` bytes.
- Added the same real-codestream JP2 `SIZ` sanity coverage for 16-bit RGB,
  including a negative `ihdr` bit-depth mismatch check.
- Added writer-side JP2 `SIZ` mismatch regressions so wrapping an image with
  codestream metadata for a different bit depth or image shape fails before
  emitting a container.
- Added real-codestream JP2 `SIZ` component-table regressions for signed
  components, mismatched per-component precision, and unsupported component
  subsampling.
- Consolidated the real-codestream JP2 test fixtures so the 8-bit and 16-bit
  `SIZ` sanity tests share one owned RGB fixture helper.
- Added a combined real-codestream JP2 + restricted ICC preservation regression
  that validates `SIZ` metadata, `jp2c` extraction, and ICC extraction together.
- Added a real-codestream JP2 negative ICC regression so empty restricted ICC
  payloads are rejected before emitting a `colr` box.
- Hardened JP2 codestream sanity checks so corrupted bytes immediately after
  the `SIZ` marker segment are rejected unless they start the next marker.
- Normalized malformed JP2 `XLBox` overflow handling to deterministic
  `InvalidBox` diagnostics.
- Added JP2 `ihdr` fail-closed regressions for unknown colorspace and
  intellectual-property flags in the narrow RGB profile.
- Tightened JP2 `ftyp` validation so nonzero minor versions fail closed for the
  current basic `jp2 ` profile.
- Added a lightweight JP2 codestream main-header walk so duplicate `SIZ`,
  premature `SOD`, malformed marker lengths, or non-marker bytes before the
  first tile-part are rejected before container metadata is trusted.
- Extended that JP2 main-header sanity gate to require `COD` and `QCD` before
  the first `SOT` in real tile-part codestreams.
- Tightened the same JP2 main-header gate to reject duplicate `COD` or `QCD`
  marker segments in the narrow single-profile codestream.
- Kept per-component `COC`/`QCC` main-header marker segments fail-closed in the
  JP2 wrapper/parser until their payload behavior is wired end-to-end.
- Kept additional profile-changing main-header markers (`CAP`, `RGN`, `POC`,
  `PPM`, `PPT`, and `CRG`) fail-closed at the JP2 wrapper/parser boundary.
- Changed the JP2 main-header sanity walk to a narrow whitelist: only `COD`,
  `QCD`, `TLM`, and `COM` are accepted before the first `SOT`; unknown
  length-segment markers now fail closed.
- Added a first-`SOT` sanity check in the JP2 wrapper/parser so malformed
  `Lsot` values are rejected before container metadata is trusted.
- Extended first-`SOT` sanity validation for the narrow single-tile profile:
  nonzero tile indexes, nonzero first tile-part indexes, unknown tile-part
  counts, zero `Psot`, and out-of-range `Psot` are rejected at the JP2 boundary.
- Added a lightweight first tile-part header sanity pass so JP2 wrapping/parsing
  requires a `SOD` delimiter after optional `PLT`/`COM` marker segments.
- Added JP2 boundary checks for minimum marker segment lengths on whitelisted
  `COD`, `QCD`, `TLM`, `PLT`, and `COM` segments.
- Tightened JP2 `TLM` sanity for the narrow single-tile profile: unsupported
  `Stlm`, nonzero tile indexes, malformed entry byte counts, and zero `Psot`
  entries fail closed.
- Tightened JP2 `PLT` sanity in the first tile-part header: empty length
  payloads and non-sequential `Zplt` indexes now fail closed.
- Added JP2 `COD` profile sanity for the current public path: reserved `Scod`,
  unsupported progression orders, zero layers, unsupported MCT flags,
  unsupported code-block style bits, malformed precinct payload lengths, and
  unknown transform bytes fail closed before container metadata is trusted.
- Extended JP2 `COD` sanity to reject oversized code-block exponents and
  code-block areas above the Part 1 limit used by the strict reader.
- Tightened JP2 `COD` MCT sanity so RGB codestreams with MCT disabled fail
  closed until `--mct none` has real payload behavior.
- Added JP2 `QCD` profile sanity so unsupported guard bits, scalar-derived
  quantization, invalid qstyle values, and band-count length mismatches fail
  closed at the wrapper/parser boundary.
- Added positive JP2 wrapper coverage for the public 9/7 ICT scalar-expounded
  codestream path so profile hardening keeps the irreversible RGB path green.
- Tightened JP2 codestream tile-part sanity so real z2000 codestream payloads
  audit every sequential `SOT` through `EOC`, reject hidden multi-tile indexes,
  skipped `TPsot` values, inconsistent `TNsot` counts, and missing final
  tile-parts while preserving the current resolution tile-part profile.
- Connected JP2-boundary `TLM` sanity to the audited tile-part sequence: `Ptlm`
  entries are now collected from the main header and checked against each
  corresponding `SOT/Psot` value in the current narrow profile.
- Tightened JP2-boundary `PLT` sanity for the same profile: tile-part `PLT`
  segments now parse JPEG2000 variable-length packet spans, reject unterminated
  length values, and require the summed packet spans to match the actual `SOD`
  payload byte count.
- Extended the same JP2-boundary packet audit to `COD/Scod` packet-marker
  policy: `SOP` and `EPH` framing must match the advertised flags across
  `PLT` packet spans, and `SOP` sequence numbers are checked before the
  codestream is trusted.
- Tightened JP2-boundary `QCD` sanity for the reversible 5/3 path: no-quant
  exponent bytes must now match the `SIZ` component bit depth and expected
  LL/HL/LH/HH subband gains before the codestream is trusted.
- Tightened JP2-boundary `QCD` sanity for the public irreversible 9/7 path as
  well: scalar-expounded step-size values must match the encoder's
  OpenJPEG-style 9/7 norm table and LL/HL/LH/HH band ordering.
- Tightened JP2-boundary `COD` sanity so real z2000 codestreams must carry
  explicit precinct size bytes in `Scod`; implicit/default precinct geometry
  remains fail-closed until it is wired through the RPCL/T2 profile.
- Tightened JP2-boundary `COD` layer-count sanity so quality-layer counts above
  the current rate-allocation/T2 fixed metadata limit fail closed at the
  wrapper/parser boundary.
- Reconciled the ISO coverage scorecard totals with the current row-level
  estimates: narrow RGB lossless JP2 is 86/100 and the broader Part 1 family is
  44/100; the TIFF reader hardening is robustness work rather than a new ISO
  coverage point.
- Tightened the JP2 wrapper writer to reject unsupported bit depths and RGB
  sample buffers that do not match `width * height * 3`.
- Tightened strict codestream metadata parsing for the supported packet path:
  SIZ component precision/sign/subsampling, single-tile geometry, COD layer
  count/segment length, and QCD ordering are now validated before T2 audit.
- Locked strict COD code-block style policy to fail-closed for every nonzero
  style byte; standalone EBCOT style tests remain internal until their payload
  behavior is wired through strict codestream decode.
- Defaulted normal encode to SOP-on and EPH-off for the current independent
  decoder interop path; explicit `--eph` remains available for packet-boundary
  diagnostics while EPH sequencing is hardened.
- Added the first ICC preservation slice: TIFF tag 34675 is carried as owned RGB
  image metadata, JP2 wrapping writes a restricted ICC `colr` box, `jp2-info`
  reports ICC presence/size, and `decode-temp-jp2` writes the profile back to
  TIFF without transforming pixel values.
- Added malformed ICC coverage for zero-length/truncated TIFF profile tags and
  unsupported restricted-ICC JP2 `colr` box variants.
- Added an ICC-absent TIFF-to-JP2 fixture test to keep no-profile RGB input
  explicit and valid without inventing a JP2 ICC profile.
- Recorded the current interop gate: no-sidecar/no-EPH output strict-decodes in
  z2000 and is accepted losslessly by OpenJPEG and Grok; Grok no longer reports
  PL marker length warnings after RPCL subband precinct projection was fixed.
- Added the first public irreversible profile path: ICT, ISO-scaled 9/7,
  scalar-expounded QCD, deadzone quantization, and inverse quantization for the
  narrow single-tile RPCL profile.

### Temporary JP2 Payload

- Advanced the private payload through BP5, BP6, BP7, and BP8 style metadata.
- BP5 records quality-layer allocation metadata.
- BP6 records EBCOT/MQ segment metadata for stats and future packetization.
- BP7 additionally carries actual EBCOT/MQ bytes while the temporary decoder
  still consumes the legacy bitplane payload.
- BP8 adds a shadow RPCL packet stream built from normalized packet-local
  code-block leaf locations.
- `jp2-stats` reports block, pass-stream, quality-layer, and EBCOT/MQ segment
  statistics plus shadow RPCL packet counts/bytes.
- For normal no-sidecar codestreams, `jp2-stats` now relies on strict SOD packet
  audit data instead of private BP metadata.

### T1 And MQ

- Added a standalone JPEG2000-style binary MQ coder module with context state
  table and marker-stuffing aware byte output.
- Added roundtrip tests for short, all-zero, all-one, alternating, and context
  reset symbol streams.
- Added EBCOT coding pass metadata and MQ-backed code-block segment assembly.
- Added direct MQ emission for code-block segments to avoid a separate symbol
  oracle on the hot path.
- Added scratch-buffer reuse for EBCOT direct encoding.
- Added cleanup pass run-mode symbols for full four-row clean stripes in both
  the symbol oracle and direct MQ T1 paths, with matching coefficient decode.
- Split EBCOT sign coding into JPEG2000-style horizontal and vertical sign
  contributions, including sign prediction and mixed-neighbor context tests.
- Added magnitude-refinement context selection for first refinement with and
  without significant neighbors, plus later refinement passes.
- Added standalone EBCOT segmentation-symbol cleanup trailers behind an
  internal code-block style flag, with direct MQ roundtrip and corruption tests.
- Added standalone EBCOT reset-context style support for continuous MQ segments,
  resetting probability states at coding-pass boundaries while preserving the
  continuous payload stream.
- Extended inferred continuous MQ/T1 payload decoding to honor the same
  internal reset-context and segmentation-symbol style state.
- Added standalone EBCOT vertical-causal context handling, ignoring south
  neighbors across stripe boundaries in the symbol oracle, direct MQ path, and
  coefficient decoder.
- Added style-aware partial coefficient decode helpers for direct and continuous
  EBCOT segments so quality-layer pass prefixes can be validated with the same
  internal code-block style state.
- Added standalone EBCOT terminate-all style support, writing pass-terminated
  MQ segments and decoding them through the continuous API when the internal
  style is supplied.
- Added explicit `CodeBlockStyle` metadata for all six COD code-block style
  bits. BYPASS is now wired through public codestream payloads for the ISO-MQ
  backend; the other style bits remain fail-closed until their payload behavior
  is implemented end to end.
- Tightened strict COD parsing so every nonzero code-block style byte remains
  `UnsupportedPayload` until that exact style is wired end-to-end through the
  writer, reader, tests, and interop gates.

### Quality Layers And Rate Allocation

- Added `rate_alloc.zig`.
- Added even layer allocation.
- Added compression-ratio target mapping.
- Stored per-code-block cumulative pass and byte truncation points.
- Connected layer truncation metadata to T2 packet delta helpers.
- Connected `--rates` to public quality-layer counts. Current allocation is
  byte-target based, so access-profile output can be larger and higher-PSNR
  than Grok/OpenJPEG for the same nominal compression-ratio ladder.

### T2 Packet Work

- Added packet-header bit writer/reader with JPEG2000 marker-safe stuffing.
- Added tag-tree encoder/decoder.
- Added tag-tree known-node state and rollback so continued packets do not
  re-consume already proven inclusion/zero-bitplane tag-tree bits after a
  successful threshold decision.
- Added code-block packet state, `numlenbits`/segment length state, and zero
  bit-plane handling.
- Added precinct packet writer/reader tests for first inclusion, continued
  inclusion, payload deltas, and truncated-payload rollback.
- Added RPCL packet iterator and direct packet lookup.
- Added precinct rectangle helpers and edge clipping.
- Added code-block selection helpers for RPCL packets.
- Added encoded-block to `LayerPacketBlock` bridge helpers.
- Added writer-state initialization from encoded blocks, including delayed first
  inclusion tests.
- Added a strict SOD-backed packet block catalog that reconstructs per-component
  code-block metadata, cumulative pass/byte counts, and owned payload views
  without requiring the BP8 debug sidecar.
- Normal no-sidecar decode now validates the strict packet block catalog
  instead of treating SOD bytes as a temporary payload; current T1
  reconstruction uses that catalog for the RPCL/RCT/5-3 roundtrip.
- BP8 debug validation now compares the public strict block catalog against the
  BP8 EBCOT catalog for geometry, cumulative pass/byte deltas, and payload bytes.
- ISO-MQ BP8 debug validation now uses the same strict SOD packet block catalog
  as normal no-sidecar decode for image reconstruction, while keeping byte-for-
  byte BP8 shadow-stream checks as the diagnostic oracle.
- Fixed RPCL code-block indexing so each block is assigned to one precinct cell
  instead of every intersecting precinct, avoiding duplicate first-inclusion
  state and reducing packet payload size on larger images.
- Fixed RPCL high-pass precinct projection so packet code-block selection uses
  subband-local low/high coordinates instead of transformed-plane offsets,
  aligning PLT packet lengths with Grok's packet parser.
- Fixed terminal `0xff` packet-header stuffing so PLT packet lengths also match
  independent decoder packet parsers when a packet header ends exactly on an
  all-ones byte.
- Strict main-header and tile-part readers now reject unsupported marker
  segments such as COC, QCC, POC, PPM/PPT, RGN, CRG, PLM, and CAP instead of
  silently skipping payload behavior that is not implemented.
- Tightened strict marker validation for the current no-sidecar path: SOT
  sequence/count, TLM tile indexes and Psot values, PLT packet spans, SOP/EPH
  policy and duplicate markers, and packet-header marker stuffing now have
  explicit regression coverage.
- Accepted ordered multi-segment TLM and PLT metadata in the strict reader while
  rejecting skipped marker indexes.
- Accepted tile-part COM marker segments as metadata before SOD.
- Added a metadata-inferred continuous MQ code-block decoder and wired complete
  single-layer strict RPCL reconstruction to use SOD payload bytes without
  relying on BP8 per-pass payload tables.
- Normal no-sidecar strict decode now reconstructs the current single-layer
  RPCL/RCT/5-3 path from the strict T2 block catalog, including zero-block
  geometry derived from codestream subband layout.
- Multi-layer lossless encode now uses continuous MQ code-block segments too,
  with quality-layer byte ranges snapped to actual coding-pass truncation
  points and mirrored consistently in BP8 debug metadata.

### Parallelism And Performance

- Added deterministic component-level encode/decode parallelism.
- Added encode-side code-block range scheduling for high thread counts.
- Reused scratch buffers in bitplane, entropy, and EBCOT paths.
- Added timing output for TIFF read, RCT, DWT, payload generation, JP2 wrapping,
  and disk write.
- Ran comparative local benchmarks against Grok, OpenJPEG, and Kakadu where
  available.
- Added `tools/bench_compare.sh` and `tools/compare_tiff.py` for local macOS
  benchmark and pixel-check workflows.
- Started the MQ fast-path optimization: direct ISO-MQ block encoding now
  finalizes codeword segments into the reusable per-worker payload buffer
  instead of returning a temporary owned slice. Raw BYPASS segments now use
  the same direct payload sink, MQ BYTEOUT keeps that active sink local through
  carry/marker handling, and the common MPS/no-renorm branch is split out in
  the ISO MQ encoder/decoder.
- Tightened continuous ISO/NBF decode state updates so inferred and BYPASS
  decode paths stop writing legacy per-sample `u8` flags when the packed
  neighborhood flags already carry the required significance/refinement state.
- Replaced generic scan-iterator use in raw BYPASS significance/refinement
  decode with direct stripe/x/dy loops matching the inferred ISO/NBF pass
  walkers, advancing packed-flag and coefficient indices incrementally inside
  each stripe column.
- Vectorized packed-neighborhood visit-bit clearing with the portable SIMD
  lane policy already used elsewhere in T1 scratch cleanup.
- Added word-granular T1 range skipping inside active 4-row stripes: inferred
  ISO-MQ and raw BYPASS significance/refinement passes now skip 64-column
  chunks whose row-significance window proves they cannot emit symbols.
- Added a guarded packed-column T1 cleanup-run cache prototype and measured the
  isolated RLC-only version as a regression on the local 2048 RGB lossless
  profile.
- Removed the measured-slower RLC-only packed cleanup-run cache and its scratch
  storage after the full OpenJPEG-style packed T1 context-word scaffold gained
  equivalent cleanup-run parity coverage.
- Added an OpenJPEG-style packed sigma/sign-window scaffold using the `3 * ci`
  shift layout, plus unit tests that prove zero-coding and sign-coding context
  parity with the current u16 neighborhood flags.
- Added PI/MU packed-bit parity tests for significance-pass membership,
  refinement-pass membership, and refinement context selection.
- Added an incremental OpenJPEG-style packed-word updater test that matches
  full rebuilds across block edges and 4-row stripe boundaries, covering sigma,
  CHI, PI, and MU state before the packed T1 hot path is enabled.
- Added packed ZC, SC, significance, and refinement helper parity tests against
  the current `u16` flag path for every subband and vertical-causal rows.
- Added a disabled packed T1 context-word scratch buffer/guard so the ZC/SC
  packed migration can be staged around the full OpenJPEG-style layout.
- Centralized packed T1 decision parity in helper functions and added a dense
  edge/stripe-boundary stress test covering all subbands and vertical-causal
  rows.
- Wired the disabled packed T1 context buffer into guarded visit, refine,
  significance, and per-bitplane visit-clear updates, with PI clear parity
  coverage against full rebuilds.
- Routed NBF/ISO significance, refinement, and cleanup context selection
  through shared T1 decision helpers, preserving the `u16` path while giving
  the packed guard a debug-checked loop boundary.
- Enabled Debug/ReleaseSafe packed T1 shadow maintenance with loop-boundary
  parity assertions, while keeping ReleaseFast free of shadow work unless the
  packed guard is explicitly enabled.
- Added a `-Dpacked-t1-context-flags=true` build option so the experimental
  packed T1 hot path can be tested and benchmarked without editing source.
- Added a cleanup-run eligibility helper over the full OpenJPEG-style packed
  T1 words, with parity coverage for PI blocking and vertical-causal
  stripe-boundary masking. The active cleanup-run hot path remains on the
  existing `u16` flags until the packed path is benchmarked as a shared
  ZC/SC/RLC replacement.
- Routed encode/decode cleanup-run candidate selection through scratch-aware
  helpers so a future packed T1 guard flip uses the shared packed context-word
  buffer.
- Routed decode cleanup-run sign-context selection through the shared T1
  decision helper after runlength decoding, extending packed shadow parity to
  the RLC decode corner and removing a local `u16`-only calculation.
- Added Debug/ReleaseSafe packed T1 shadow assertions for cleanup-run
  eligibility inside the real encode/decode RLC loops, while keeping ReleaseFast
  on the existing `u16` hot path unless the packed T1 guard is enabled.
- Removed the obsolete cleanup-sample `causal_row` plumbing now that
  vertical-causal handling is centralized in the shared T1 decision helpers.
- Removed the now-obsolete RLC-only cleanup-run cache test coverage; cleanup-run
  parity now lives on the full packed T1 context-word helper.
- Extended `tools/bench_compare.sh` with `ZIG_BUILD_FLAGS` so experimental
  build options can be benchmarked without editing source.
- Re-ran the local macOS 2048x2048 archival benchmark (`RUNS=3`, ten threads):
  z2000 encode 169.3 ms, decode 185.5 ms; Grok encode 109.9 ms, decode 78.0 ms;
  OpenJPEG encode 419.8 ms, decode 442.6 ms. `tiffcmp` confirmed pixel-lossless
  z2000 single-thread/ten-thread decode and Grok/OpenJPEG decodes of z2000
  output; the optional Python pixel checker was skipped because Pillow was not
  installed.
- Benchmarked the experimental packed T1 hot path with
  `ZIG_BUILD_FLAGS="-Dpacked-t1-context-flags=true"`: output remained
  lossless, but encode/decode regressed to 241.9 ms / 226.3 ms at ten threads
  and 918.1 ms / 837.2 ms single-thread, so the guard stays disabled by
  default.
- Updated the optimization roadmap to prioritize decode-side T1/MQ
  instrumentation, MQ decoder fast paths, block-level decode scheduling, and
  lower-maintenance packed T1 experiments before any packed hot-path default.
- Removed per-sample parity branches from integer inverse 5/3 unpacking by
  splitting low/high samples into separate even/odd loops for rows and columns.
- Added block-level strict decode workers for `--threads > 3`: each component
  validates block coverage first, then partitions code-block decoding across
  worker-local `DecodeBlockScratch` instances and scatters into disjoint rects.
- Changed the parallel strict decode coverage audit from a full per-pixel bool
  map to row-granular `u64` bitsets, reducing temporary RAM and validation
  memory traffic before worker scatter.
- Tightened RPCL packet assembly by preparing packet blocks directly from the
  cached encoded block table instead of allocating an intermediate
  `LayerPacketBlock` slice for every packet group/layer.
- Kept the small per-packet prepared group table on the stack for RPCL packet
  assembly, avoiding another heap allocation in the T2 hot path.
- Removed the now-redundant identity index table from encode-side RPCL band
  groups; encoded blocks are already stored in local tag-tree order.
- Removed the per-packet-group payload-slice array from RPCL assembly; payload
  slices are derived directly from encoded layer truncation points when needed.
- Applied the same payload-slice elision to the shared T2
  `appendPrecinctLayerPacket` helper, keeping only the packet-block array
  needed by the header writer.
- Removed the generic `appendRpclPacketForIndexes` `LayerPacketBlock` staging
  allocation; indexed RPCL helpers now prepare packet blocks directly from
  encoded layer blocks before writing payload bytes.
- Centralized T2 `LayerPacketBlock` to `PacketBlock` preparation so segment
  length validation is shared by precinct and indexed RPCL packet writers.
- Removed the extra worker-owned plane allocation/copy from the
  component-parallel strict decode path; workers now fill preallocated final
  Y/Cb/Cr planes while keeping temporary scratch state local.
- Changed strict decode scatter/coverage updates to operate row-by-row with
  slice copies and row coverage fills instead of per-sample destination writes.
- Tightened strict PLT parsing so a PLT marker segment that carries only an
  index byte and no packet lengths is rejected, with a malformed-codestream
  regression test that keeps SOT/TLM framing internally consistent.
- Added matching strict TLM malformed coverage for a TLM segment with `Ztlm`
  and `Stlm` but no tile-part entry payload.

### Documentation

- Added `docs/architecture.md`.
- Added `docs/changelog.md`.
- Added `docs/roadmap.md`.
- Added `docs/api.md`.
- Added `docs/iso_coverage.md` to track estimated progress toward the narrow
  RGB lossless JP2 target and the broader JPEG2000 Part 1 codec family.

## Initial Milestone

- Added grayscale PGM encode/decode for a custom `.z2000` codestream.
- Added reversible 5/3 and irreversible 9/7 wavelet experiments.
- Added multi-level decomposition and scalar quantization experiments.
- Added a narrow TIFF reader and JP2 box scaffold.
- Added reversible RCT for RGB.
- Added temporary RGB JP2 roundtrip back to TIFF.
