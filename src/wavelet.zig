const std = @import("std");
const simd = @import("simd.zig");
const worker_pool = @import("worker_pool.zig");

pub const Wavelet = enum(u8) {
    reversible_5_3 = 0,
    irreversible_9_7 = 1,

    pub fn label(self: Wavelet) []const u8 {
        return switch (self) {
            .reversible_5_3 => "5-3",
            .irreversible_9_7 => "9-7",
        };
    }
};

pub const TransformError = error{
    InvalidDimensions,
    TooManyLevels,
};

pub const ResolutionShape = struct {
    width: usize,
    height: usize,
    x0: u32 = 0,
    y0: u32 = 0,
};

const LevelShape = ResolutionShape;

const dwt97_alpha: f32 = -1.586134342059924;
const dwt97_beta: f32 = -0.052980118572961;
const dwt97_gamma: f32 = 0.882911075530934;
const dwt97_delta: f32 = 0.443506852043971;
// ISO/IEC 15444-1 F.4.8.2 / OpenJPEG: lowpass scales by 1/K, highpass by K.
const dwt97_k: f32 = 1.230174104914001;
const dwt97_inv_k: f32 = 1.0 / dwt97_k;

pub fn forward2D(
    allocator: std.mem.Allocator,
    data: []f32,
    width: usize,
    height: usize,
    requested_levels: u8,
    wavelet: Wavelet,
) !u8 {
    _ = try forward2DOrigin(allocator, data, width, height, requested_levels, wavelet, 0, 0);
    // See `wavelet_int.forward53WithWorkspace`: origin-free callers keep
    // signalling the depth that still changed something.
    return levelsBeforeSinglePixel(width, height, requested_levels);
}

fn levelsBeforeSinglePixel(width: usize, height: usize, requested_levels: u8) u8 {
    var cur_width = width;
    var cur_height = height;
    var done: u8 = 0;
    while (done < requested_levels and (cur_width > 1 or cur_height > 1)) : (done += 1) {
        cur_width = lowCount(cur_width);
        cur_height = lowCount(cur_height);
    }
    return done;
}

pub fn forward2DOrigin(
    allocator: std.mem.Allocator,
    data: []f32,
    width: usize,
    height: usize,
    requested_levels: u8,
    wavelet: Wavelet,
    x0: u32,
    y0: u32,
) !u8 {
    if (width == 0 or height == 0 or data.len != width * height) {
        return TransformError.InvalidDimensions;
    }

    const max_dim = @max(width, height);
    var line = try allocator.alloc(f32, max_dim);
    defer allocator.free(line);
    var scratch = try allocator.alloc(f32, max_dim);
    defer allocator.free(scratch);
    // The whole band for `inverse97VerticalBandEven`.
    const vertical_scratch_len = if (wavelet == .irreversible_9_7)
        height * f32_block_lanes
    else
        0;
    const vertical_scratch = try allocator.alloc(f32, vertical_scratch_len);
    defer allocator.free(vertical_scratch);

    var cur_width = width;
    var cur_height = height;
    var cur_x0 = x0;
    var cur_y0 = y0;
    var done: u8 = 0;

    while (done < requested_levels) : (done += 1) {
        // Same descent rule as the integer 5/3 forward transform.
        if (cur_width == 0 or cur_height == 0) return requested_levels;
        if (cur_width == 1 and cur_height == 1 and cur_x0 == 0 and cur_y0 == 0) return requested_levels;
        const next_width = lowCountOrigin(cur_width, cur_x0);
        const next_height = lowCountOrigin(cur_height, cur_y0);
        // ISO/IEC 15444-1 F.4.8: forward transform filters vertically first,
        // then horizontally, matching independent codecs.
        var col: usize = 0;
        if (wavelet == .irreversible_9_7 and cur_height >= 2) {
            // Whole cache-line column bands take the wide-vector kernel; the
            // remainder falls back to the per-column line path below.
            while (col + f32_block_lanes <= cur_width) : (col += f32_block_lanes) {
                forward97VerticalBand(data, width, col, cur_height, (cur_y0 & 1) == 1, vertical_scratch);
            }
        }
        while (col < cur_width) : (col += 1) {
            for (0..cur_height) |row| line[row] = data[row * width + col];
            forward1DOrigin(line[0..cur_height], scratch[0..cur_height], wavelet, cur_y0);
            for (0..cur_height) |row| data[row * width + col] = line[row];
        }

        for (0..cur_height) |row| {
            forward1DOrigin(data[row * width ..][0..cur_width], scratch[0..cur_width], wavelet, cur_x0);
        }

        cur_width = next_width;
        cur_height = next_height;
        cur_x0 = ceilDiv2(cur_x0);
        cur_y0 = ceilDiv2(cur_y0);
    }

    return done;
}

pub fn inverse2D(
    allocator: std.mem.Allocator,
    data: []f32,
    width: usize,
    height: usize,
    levels: u8,
    wavelet: Wavelet,
) !void {
    return inverse2DOrigin(allocator, data, width, height, levels, wavelet, 0, 0);
}

pub fn inverse2DOrigin(
    allocator: std.mem.Allocator,
    data: []f32,
    width: usize,
    height: usize,
    levels: u8,
    wavelet: Wavelet,
    x0: u32,
    y0: u32,
) !void {
    _ = try inverse2DReducedOrigin(allocator, data, width, height, levels, 0, wavelet, x0, y0);
}

pub fn inverse2DReducedOrigin(
    allocator: std.mem.Allocator,
    data: []f32,
    width: usize,
    height: usize,
    levels: u8,
    reduction: u8,
    wavelet: Wavelet,
    x0: u32,
    y0: u32,
) !ResolutionShape {
    if (width == 0 or height == 0 or data.len != width * height) {
        return TransformError.InvalidDimensions;
    }
    if (reduction > levels) return TransformError.InvalidDimensions;

    var shapes: [32]LevelShape = undefined;
    var resolutions: [33]ResolutionShape = undefined;
    if (levels > shapes.len) return TransformError.TooManyLevels;

    var cur_width = width;
    var cur_height = height;
    var cur_x0 = x0;
    var cur_y0 = y0;
    resolutions[0] = .{ .width = width, .height = height, .x0 = x0, .y0 = y0 };
    var actual_levels: u8 = 0;
    // Every signalled decomposition is descended, even once a low-pass span has
    // collapsed to nothing: ISO F.3.8 makes 2D_SR a no-op on an empty region,
    // and the subband list and packet plan already carry those levels. Mirrors
    // the reversible path in `wavelet_int.zig`.
    while (actual_levels < levels) : (actual_levels += 1) {
        shapes[actual_levels] = .{ .width = cur_width, .height = cur_height, .x0 = cur_x0, .y0 = cur_y0 };
        cur_width = lowCountOrigin(cur_width, cur_x0);
        cur_height = lowCountOrigin(cur_height, cur_y0);
        cur_x0 = ceilDiv2(cur_x0);
        cur_y0 = ceilDiv2(cur_y0);
        resolutions[@as(usize, actual_levels) + 1] = .{
            .width = cur_width,
            .height = cur_height,
            .x0 = cur_x0,
            .y0 = cur_y0,
        };
    }
    if (reduction > actual_levels) return TransformError.InvalidDimensions;

    const max_dim = @max(width, height);
    var line = try allocator.alloc(f32, max_dim);
    defer allocator.free(line);
    var scratch = try allocator.alloc(f32, max_dim);
    defer allocator.free(scratch);
    // The whole band for `inverse97VerticalBandEven`.
    const vertical_scratch_len = if (wavelet == .irreversible_9_7)
        height * f32_block_lanes
    else
        0;
    const vertical_scratch = try allocator.alloc(f32, vertical_scratch_len);
    defer allocator.free(vertical_scratch);

    var level = actual_levels;
    while (level > reduction) {
        level -= 1;
        const shape = shapes[level];
        // An empty region synthesizes to itself (ISO F.3.8).
        if (shape.width == 0 or shape.height == 0) continue;

        // Mirror of the ISO forward order: horizontal first, then vertical.
        for (0..shape.height) |row| {
            inverse1DOrigin(data[row * width ..][0..shape.width], scratch[0..shape.width], wavelet, shape.x0);
        }

        var col: usize = 0;
        if (wavelet == .irreversible_9_7 and shape.height >= 2) {
            while (col + f32_block_lanes <= shape.width) : (col += f32_block_lanes) {
                inverse97VerticalBand(data, width, col, shape.height, (shape.y0 & 1) == 1, vertical_scratch);
            }
        }
        while (col < shape.width) : (col += 1) {
            for (0..shape.height) |row| line[row] = data[row * width + col];
            inverse1DOrigin(line[0..shape.height], scratch[0..shape.height], wavelet, shape.y0);
            for (0..shape.height) |row| data[row * width + col] = line[row];
        }
    }
    return resolutions[reduction];
}

fn lowCount(n: usize) usize {
    return (n + 1) / 2;
}

fn lowCountOrigin(n: usize, origin: u32) usize {
    return if ((origin & 1) == 0) (n + 1) / 2 else n / 2;
}

fn ceilDiv2(value: u32) u32 {
    return (value / 2) + @intFromBool((value & 1) != 0);
}

fn forward1DOrigin(data: []f32, scratch: []f32, wavelet: Wavelet, origin: u32) void {
    if (data.len == 0) return;
    if (data.len == 1) {
        // ISO F.4.8.2: a one-sample span at an odd origin becomes a single
        // high-pass coefficient 2X; at an even origin it passes through.
        // `inverse1DOrigin` halves it back.
        if ((origin & 1) == 1) data[0] *= 2.0;
        return;
    }
    switch (wavelet) {
        .reversible_5_3 => if ((origin & 1) == 0) forward53(data, scratch) else forward53OddOrigin(data, scratch),
        .irreversible_9_7 => if ((origin & 1) == 0) forward97(data, scratch) else forward97OddOrigin(data, scratch),
    }
}

fn inverse1DOrigin(data: []f32, scratch: []f32, wavelet: Wavelet, origin: u32) void {
    if (data.len == 0) return;
    if (data.len == 1) {
        // ISO F.3.7: a one-sample span holds a single high-pass coefficient
        // when its origin is odd, and is passed through when it is even.
        if ((origin & 1) == 1) data[0] = data[0] / 2.0;
        return;
    }

    switch (wavelet) {
        .reversible_5_3 => if ((origin & 1) == 0) inverse53(data, scratch) else inverse53OddOrigin(data, scratch),
        .irreversible_9_7 => if ((origin & 1) == 0) inverse97(data, scratch) else inverse97OddOrigin(data, scratch),
    }
}

fn forward53(data: []f32, scratch: []f32) void {
    var i: usize = 1;
    while (i < data.len) : (i += 2) {
        const right = if (i + 1 < data.len) data[i + 1] else data[i - 1];
        data[i] -= @floor((data[i - 1] + right) / 2.0);
    }

    i = 0;
    while (i < data.len) : (i += 2) {
        const left = if (i > 0) data[i - 1] else data[1];
        const right = if (i + 1 < data.len) data[i + 1] else data[i - 1];
        data[i] += @floor((left + right + 2.0) / 4.0);
    }

    packEvenOdd(data, scratch);
}

fn inverse53(data: []f32, scratch: []f32) void {
    unpackEvenOdd(data, scratch);

    var i: usize = 0;
    while (i < data.len) : (i += 2) {
        const left = if (i > 0) data[i - 1] else data[1];
        const right = if (i + 1 < data.len) data[i + 1] else data[i - 1];
        data[i] -= @floor((left + right + 2.0) / 4.0);
    }

    i = 1;
    while (i < data.len) : (i += 2) {
        const right = if (i + 1 < data.len) data[i + 1] else data[i - 1];
        data[i] += @floor((data[i - 1] + right) / 2.0);
    }
}

fn forward53OddOrigin(data: []f32, scratch: []f32) void {
    var i: usize = 0;
    while (i < data.len) : (i += 2) {
        const left = if (i > 0) data[i - 1] else data[i + 1];
        const right = if (i + 1 < data.len) data[i + 1] else data[i - 1];
        data[i] -= @floor((left + right) / 2.0);
    }

    i = 1;
    while (i < data.len) : (i += 2) {
        const right = if (i + 1 < data.len) data[i + 1] else data[i - 1];
        data[i] += @floor((data[i - 1] + right + 2.0) / 4.0);
    }
    packOddEven(data, scratch);
}

fn inverse53OddOrigin(data: []f32, scratch: []f32) void {
    unpackOddEven(data, scratch);

    var i: usize = 1;
    while (i < data.len) : (i += 2) {
        const right = if (i + 1 < data.len) data[i + 1] else data[i - 1];
        data[i] -= @floor((data[i - 1] + right + 2.0) / 4.0);
    }

    i = 0;
    while (i < data.len) : (i += 2) {
        const left = if (i > 0) data[i - 1] else data[i + 1];
        const right = if (i + 1 < data.len) data[i + 1] else data[i - 1];
        data[i] += @floor((left + right) / 2.0);
    }
}

// The 9/7 lifting kernels work on the line split into its even-position and
// odd-position halves so every step is a contiguous wide-vector pass instead
// of a per-sample gather over the interleaved layout. The per-element
// arithmetic (operand values and operation order) is identical to the
// interleaved formulation, so results stay bit-identical.
//
// Boundary rules mirror ISO 15444-1 F.4.8 symmetric extension and depend only
// on array-index parity, so the same two kernels serve both line origins: an
// odd origin merely swaps the lift order, the K scales, and the pack order.

fn forward97(data: []f32, scratch: []f32) void {
    const even_count = (data.len + 1) / 2;
    const even = scratch[0..even_count];
    const odd = scratch[even_count..data.len];
    deinterleaveSplit(data, even, odd);
    liftSplitOdd(even, odd, dwt97_alpha);
    liftSplitEven(even, odd, dwt97_beta);
    liftSplitOdd(even, odd, dwt97_gamma);
    liftSplitEven(even, odd, dwt97_delta);
    scaleSplit(even, dwt97_inv_k);
    scaleSplit(odd, dwt97_k);
    @memcpy(data[0..even_count], even);
    @memcpy(data[even_count..], odd);
}

fn inverse97(data: []f32, scratch: []f32) void {
    const even_count = (data.len + 1) / 2;
    const even = scratch[0..even_count];
    const odd = scratch[even_count..data.len];
    // The halves are scaled on their way into scratch, and the last lifting
    // step writes the line back interleaved: the same operations as
    // copying, scaling, lifting, and interleaving one after another.
    scaleSplitInto(even, data[0..even_count], dwt97_k);
    scaleSplitInto(odd, data[even_count..], dwt97_inv_k);
    liftSplitEven(even, odd, -dwt97_delta);
    liftSplitOdd(even, odd, -dwt97_gamma);
    liftSplitEven(even, odd, -dwt97_beta);
    liftSplitOddInterleave(data, even, odd, -dwt97_alpha);
}

fn forward97OddOrigin(data: []f32, scratch: []f32) void {
    const even_count = (data.len + 1) / 2;
    const odd_count = data.len / 2;
    const even = scratch[0..even_count];
    const odd = scratch[even_count..data.len];
    deinterleaveSplit(data, even, odd);
    liftSplitEven(even, odd, dwt97_alpha);
    liftSplitOdd(even, odd, dwt97_beta);
    liftSplitEven(even, odd, dwt97_gamma);
    liftSplitOdd(even, odd, dwt97_delta);
    scaleSplit(even, dwt97_k);
    scaleSplit(odd, dwt97_inv_k);
    @memcpy(data[0..odd_count], odd);
    @memcpy(data[odd_count..], even);
}

fn inverse97OddOrigin(data: []f32, scratch: []f32) void {
    const even_count = (data.len + 1) / 2;
    const odd_count = data.len / 2;
    const even = scratch[0..even_count];
    const odd = scratch[even_count..data.len];
    @memcpy(odd, data[0..odd_count]);
    @memcpy(even, data[odd_count..]);
    scaleSplit(even, dwt97_inv_k);
    scaleSplit(odd, dwt97_k);
    liftSplitOdd(even, odd, -dwt97_delta);
    liftSplitEven(even, odd, -dwt97_gamma);
    liftSplitOdd(even, odd, -dwt97_beta);
    liftSplitEven(even, odd, -dwt97_alpha);
    interleaveSplit(data, even, odd);
}

const F32Block = @Vector(simd.f32_block_lanes, f32);
const f32_block_lanes = simd.f32_block_lanes;

/// odd[j] += c * (even[j] + even[j+1]), mirroring the final right neighbor
/// when the line ends on an odd position (even.len == odd.len).
fn liftSplitOdd(even: []f32, odd: []f32, coefficient: f32) void {
    const coeff: F32Block = @splat(coefficient);
    var j: usize = 0;
    while (j + f32_block_lanes <= odd.len and j + 1 + f32_block_lanes <= even.len) : (j += f32_block_lanes) {
        const target: F32Block = odd[j..][0..f32_block_lanes].*;
        const left: F32Block = even[j..][0..f32_block_lanes].*;
        const right: F32Block = even[j + 1 ..][0..f32_block_lanes].*;
        odd[j..][0..f32_block_lanes].* = @as([f32_block_lanes]f32, target + coeff * (left + right));
    }
    while (j < odd.len) : (j += 1) {
        const right = if (j + 1 < even.len) even[j + 1] else even[j];
        odd[j] += coefficient * (even[j] + right);
    }
}

/// even[j] += c * (odd[j-1] + odd[j]), mirroring odd[0] on the left edge and
/// the final left neighbor when the line ends on an even position.
fn liftSplitEven(even: []f32, odd: []f32, coefficient: f32) void {
    const coeff: F32Block = @splat(coefficient);
    even[0] += coefficient * (odd[0] + odd[0]);
    var j: usize = 1;
    while (j + f32_block_lanes <= odd.len) : (j += f32_block_lanes) {
        const target: F32Block = even[j..][0..f32_block_lanes].*;
        const left: F32Block = odd[j - 1 ..][0..f32_block_lanes].*;
        const right: F32Block = odd[j..][0..f32_block_lanes].*;
        even[j..][0..f32_block_lanes].* = @as([f32_block_lanes]f32, target + coeff * (left + right));
    }
    while (j < even.len) : (j += 1) {
        const right = if (j < odd.len) odd[j] else odd[j - 1];
        even[j] += coefficient * (odd[j - 1] + right);
    }
}

/// `liftSplitOdd`, then `interleaveSplit` of the result into `data`; with
/// `scaled`, every written sample times `scale` (as a later pass would).
fn liftSplitOddInterleave(data: []f32, even: []const f32, odd: []f32, coefficient: f32) void {
    liftSplitOddInterleaveScaled(false, data, even, odd, coefficient, 1);
}

fn liftSplitOddInterleaveScaled(comptime scaled: bool, data: []f32, even: []const f32, odd: []f32, coefficient: f32, scale: f32) void {
    const scales: F32Block = @splat(scale);
    const coeff: F32Block = @splat(coefficient);
    var j: usize = 0;
    while (j + f32_block_lanes <= odd.len and j + 1 + f32_block_lanes <= even.len) : (j += f32_block_lanes) {
        const target: F32Block = odd[j..][0..f32_block_lanes].*;
        const left: F32Block = even[j..][0..f32_block_lanes].*;
        const right: F32Block = even[j + 1 ..][0..f32_block_lanes].*;
        const lifted = target + coeff * (left + right);
        const pair: @Vector(2 * f32_block_lanes, f32) = if (scaled)
            @shuffle(f32, left * scales, lifted * scales, f32_interleave_mask)
        else
            @shuffle(f32, left, lifted, f32_interleave_mask);
        data[2 * j ..][0 .. 2 * f32_block_lanes].* = @as([2 * f32_block_lanes]f32, pair);
    }
    while (j < odd.len) : (j += 1) {
        const right = if (j + 1 < even.len) even[j + 1] else even[j];
        odd[j] += coefficient * (even[j] + right);
        data[2 * j] = if (scaled) even[j] * scale else even[j];
        data[2 * j + 1] = if (scaled) odd[j] * scale else odd[j];
    }
    if (even.len > odd.len) data[2 * odd.len] = if (scaled) even[odd.len] * scale else even[odd.len];
}

/// `inverse1DOrigin` (9/7, even origin, two samples or more) of `source`
/// into `dest`, every sample then times `scale`: the same operations as
/// copying, transforming, and scaling the row in three passes.
fn inverse97RowScaled(dest: []f32, source: []const f32, scratch: []f32, scale: f32) void {
    const even_count = (source.len + 1) / 2;
    inverse97RowScaledSplit(dest, source[0..even_count], source[even_count..], scratch, scale);
}

/// `inverse97RowScaled` of the row whose low half is `low` and high half
/// `high`.
fn inverse97RowScaledSplit(dest: []f32, low: []const f32, high: []const f32, scratch: []f32, scale: f32) void {
    const even = scratch[0..low.len];
    const odd = scratch[low.len..][0..high.len];
    scaleSplitInto(even, low, dwt97_k);
    scaleSplitInto(odd, high, dwt97_inv_k);
    liftSplitEven(even, odd, -dwt97_delta);
    liftSplitOdd(even, odd, -dwt97_gamma);
    liftSplitEven(even, odd, -dwt97_beta);
    liftSplitOddInterleaveScaled(true, dest, even, odd, -dwt97_alpha, scale);
}

/// Lane i of the first vector, then lane i of the second.
const f32_interleave_mask = blk: {
    var mask: [2 * f32_block_lanes]i32 = undefined;
    for (0..f32_block_lanes) |index| {
        mask[2 * index] = @intCast(index);
        mask[2 * index + 1] = -@as(i32, @intCast(index + 1));
    }
    break :blk mask;
};

/// `half = source * scale`, as copying then `scaleSplit`.
fn scaleSplitInto(half: []f32, source: []const f32, scale: f32) void {
    const scales: F32Block = @splat(scale);
    var j: usize = 0;
    while (j + f32_block_lanes <= half.len) : (j += f32_block_lanes) {
        const block: F32Block = source[j..][0..f32_block_lanes].*;
        half[j..][0..f32_block_lanes].* = @as([f32_block_lanes]f32, block * scales);
    }
    while (j < half.len) : (j += 1) {
        half[j] = source[j] * scale;
    }
}

fn scaleSplit(half: []f32, scale: f32) void {
    const scales: F32Block = @splat(scale);
    var j: usize = 0;
    while (j + f32_block_lanes <= half.len) : (j += f32_block_lanes) {
        const block: F32Block = half[j..][0..f32_block_lanes].*;
        half[j..][0..f32_block_lanes].* = @as([f32_block_lanes]f32, block * scales);
    }
    while (j < half.len) : (j += 1) {
        half[j] *= scale;
    }
}

fn deinterleaveSplit(data: []const f32, even: []f32, odd: []f32) void {
    for (odd, 0..) |*value, j| {
        even[j] = data[2 * j];
        value.* = data[2 * j + 1];
    }
    if (even.len > odd.len) even[odd.len] = data[2 * odd.len];
}

fn interleaveSplit(data: []f32, even: []const f32, odd: []const f32) void {
    for (odd, 0..) |value, j| {
        data[2 * j] = even[j];
        data[2 * j + 1] = value;
    }
    if (even.len > odd.len) data[2 * odd.len] = even[odd.len];
}

// Vertical 9/7 over a band of f32_block_lanes columns at once: each lifting
// step is one wide vector op per row instead of a per-column strided gather,
// and one row access spans exactly one cache line. The row-parity boundary
// rules are the same as the split kernels above, so the per-column arithmetic
// is bit-identical to running the 1D transform on each column.

inline fn loadRow(data: []const f32, index: usize) F32Block {
    return data[index..][0..f32_block_lanes].*;
}

inline fn storeRow(data: []f32, index: usize, block: F32Block) void {
    data[index..][0..f32_block_lanes].* = @as([f32_block_lanes]f32, block);
}

fn forward97VerticalBand(
    data: []f32,
    stride: usize,
    col: usize,
    height: usize,
    origin_odd: bool,
    pack_scratch: []f32,
) void {
    if (!origin_odd) {
        liftVerticalOdd(data, stride, col, height, dwt97_alpha);
        liftVerticalEven(data, stride, col, height, dwt97_beta);
        liftVerticalOdd(data, stride, col, height, dwt97_gamma);
        liftVerticalEven(data, stride, col, height, dwt97_delta);
        scaleVertical(data, stride, col, height, dwt97_inv_k, dwt97_k);
        packVertical(data, stride, col, height, false, pack_scratch);
    } else {
        liftVerticalEven(data, stride, col, height, dwt97_alpha);
        liftVerticalOdd(data, stride, col, height, dwt97_beta);
        liftVerticalEven(data, stride, col, height, dwt97_gamma);
        liftVerticalOdd(data, stride, col, height, dwt97_delta);
        scaleVertical(data, stride, col, height, dwt97_k, dwt97_inv_k);
        packVertical(data, stride, col, height, true, pack_scratch);
    }
}

fn inverse97VerticalBand(
    data: []f32,
    stride: usize,
    col: usize,
    height: usize,
    origin_odd: bool,
    pack_scratch: []f32,
) void {
    if (!origin_odd) {
        inverse97VerticalBandEven(data, stride, col, height, pack_scratch);
    } else {
        unpackVertical(data, stride, col, height, true, pack_scratch);
        scaleVertical(data, stride, col, height, dwt97_inv_k, dwt97_k);
        liftVerticalOdd(data, stride, col, height, -dwt97_delta);
        liftVerticalEven(data, stride, col, height, -dwt97_gamma);
        liftVerticalOdd(data, stride, col, height, -dwt97_beta);
        liftVerticalEven(data, stride, col, height, -dwt97_alpha);
    }
}

/// `inverse97VerticalBand` for an even origin straight from the band's
/// halves: the scaled low rows and high rows go into `scratch` (the whole
/// band), the four lifting steps run there with the neighbours and the
/// operation order of `liftVerticalEven` and `liftVerticalOdd`, and the last
/// step writes the rows back interleaved. Row 2k + 1 of the band never holds
/// a high row still to be read.
fn inverse97VerticalBandEven(data: []f32, stride: usize, col: usize, height: usize, scratch: []f32) void {
    const lows = (height + 1) / 2;
    const highs = height / 2;
    const even = scratch[0 .. lows * f32_block_lanes];
    const odd = scratch[lows * f32_block_lanes ..][0 .. highs * f32_block_lanes];
    const scale_even: F32Block = @splat(dwt97_k);
    const scale_odd: F32Block = @splat(dwt97_inv_k);

    // Scaling, then the -delta step on the even rows: row 2k reads rows
    // 2k - 1 and 2k + 1, mirrored to 1 and 2k - 1 at the ends.
    const delta: F32Block = @splat(-dwt97_delta);
    for (0..lows) |k| {
        if (k < highs) storeRow(odd, k * f32_block_lanes, loadRow(data, (lows + k) * stride + col) * scale_odd);
        const left = loadRow(odd, (if (k > 0) k - 1 else 0) * f32_block_lanes);
        const right = loadRow(odd, (if (k < highs) k else k - 1) * f32_block_lanes);
        const target = loadRow(data, k * stride + col) * scale_even;
        storeRow(even, k * f32_block_lanes, target + delta * (left + right));
    }
    // -gamma on the odd rows: row 2k + 1 reads rows 2k and 2k + 2, mirrored
    // to 2k at the end.
    const gamma: F32Block = @splat(-dwt97_gamma);
    for (0..highs) |k| {
        const left = loadRow(even, k * f32_block_lanes);
        const right = loadRow(even, (if (k + 1 < lows) k + 1 else k) * f32_block_lanes);
        storeRow(odd, k * f32_block_lanes, loadRow(odd, k * f32_block_lanes) + gamma * (left + right));
    }
    const beta: F32Block = @splat(-dwt97_beta);
    for (0..lows) |k| {
        const left = loadRow(odd, (if (k > 0) k - 1 else 0) * f32_block_lanes);
        const right = loadRow(odd, (if (k < highs) k else k - 1) * f32_block_lanes);
        storeRow(even, k * f32_block_lanes, loadRow(even, k * f32_block_lanes) + beta * (left + right));
    }
    const alpha: F32Block = @splat(-dwt97_alpha);
    for (0..highs) |k| {
        const left = loadRow(even, k * f32_block_lanes);
        const right = loadRow(even, (if (k + 1 < lows) k + 1 else k) * f32_block_lanes);
        storeRow(data, (2 * k) * stride + col, left);
        storeRow(data, (2 * k + 1) * stride + col, loadRow(odd, k * f32_block_lanes) + alpha * (left + right));
    }
    if (height > 2 * highs) storeRow(data, (height - 1) * stride + col, loadRow(even, (lows - 1) * f32_block_lanes));
}

fn liftVerticalOdd(data: []f32, stride: usize, col: usize, height: usize, coefficient: f32) void {
    const coeff: F32Block = @splat(coefficient);
    var row: usize = 1;
    while (row < height) : (row += 2) {
        const right_row = if (row + 1 < height) row + 1 else row - 1;
        const target = loadRow(data, row * stride + col);
        const left = loadRow(data, (row - 1) * stride + col);
        const right = loadRow(data, right_row * stride + col);
        storeRow(data, row * stride + col, target + coeff * (left + right));
    }
}

fn liftVerticalEven(data: []f32, stride: usize, col: usize, height: usize, coefficient: f32) void {
    const coeff: F32Block = @splat(coefficient);
    var row: usize = 0;
    while (row < height) : (row += 2) {
        const left_row = if (row > 0) row - 1 else 1;
        const right_row = if (row + 1 < height) row + 1 else row - 1;
        const target = loadRow(data, row * stride + col);
        const left = loadRow(data, left_row * stride + col);
        const right = loadRow(data, right_row * stride + col);
        storeRow(data, row * stride + col, target + coeff * (left + right));
    }
}

fn scaleVertical(data: []f32, stride: usize, col: usize, height: usize, even_scale: f32, odd_scale: f32) void {
    const evens: F32Block = @splat(even_scale);
    const odds: F32Block = @splat(odd_scale);
    var row: usize = 0;
    while (row < height) : (row += 1) {
        const scales = if ((row & 1) == 0) evens else odds;
        storeRow(data, row * stride + col, loadRow(data, row * stride + col) * scales);
    }
}

/// Reorder the band's rows into low|high halves: even rows first for an even
/// origin, odd rows first for an odd origin. The soon-to-be high half is
/// staged in pack_scratch so the in-place compaction cannot clobber it.
fn packVertical(data: []f32, stride: usize, col: usize, height: usize, origin_odd: bool, pack_scratch: []f32) void {
    const first_parity: usize = if (origin_odd) 1 else 0;
    const second_parity: usize = 1 - first_parity;
    const first_count = if (origin_odd) height / 2 else (height + 1) / 2;

    var staged: usize = 0;
    var row: usize = second_parity;
    while (row < height) : (row += 2) {
        @memcpy(pack_scratch[staged * f32_block_lanes ..][0..f32_block_lanes], data[row * stride + col ..][0..f32_block_lanes]);
        staged += 1;
    }
    var out: usize = 0;
    row = first_parity;
    while (row < height) : (row += 2) {
        if (out != row) {
            @memcpy(data[out * stride + col ..][0..f32_block_lanes], data[row * stride + col ..][0..f32_block_lanes]);
        }
        out += 1;
    }
    for (0..staged) |j| {
        @memcpy(
            data[(first_count + j) * stride + col ..][0..f32_block_lanes],
            pack_scratch[j * f32_block_lanes ..][0..f32_block_lanes],
        );
    }
}

/// Inverse of packVertical: spread the low|high halves back to interleaved
/// row parities. The high half is staged first because expanding the low half
/// in place overwrites the band's tail rows.
fn unpackVertical(data: []f32, stride: usize, col: usize, height: usize, origin_odd: bool, pack_scratch: []f32) void {
    const first_parity: usize = if (origin_odd) 1 else 0;
    const second_parity: usize = 1 - first_parity;
    const first_count = if (origin_odd) height / 2 else (height + 1) / 2;
    const second_count = height - first_count;

    for (0..second_count) |j| {
        @memcpy(
            pack_scratch[j * f32_block_lanes ..][0..f32_block_lanes],
            data[(first_count + j) * stride + col ..][0..f32_block_lanes],
        );
    }
    var j = first_count;
    while (j > 0) {
        j -= 1;
        const dest = 2 * j + first_parity;
        if (dest != j) {
            @memcpy(data[dest * stride + col ..][0..f32_block_lanes], data[j * stride + col ..][0..f32_block_lanes]);
        }
    }
    for (0..second_count) |k| {
        @memcpy(
            data[(2 * k + second_parity) * stride + col ..][0..f32_block_lanes],
            pack_scratch[k * f32_block_lanes ..][0..f32_block_lanes],
        );
    }
}

fn packEvenOdd(data: []f32, scratch: []f32) void {
    var out: usize = 0;
    var i: usize = 0;
    while (i < data.len) : (i += 2) {
        scratch[out] = data[i];
        out += 1;
    }

    i = 1;
    while (i < data.len) : (i += 2) {
        scratch[out] = data[i];
        out += 1;
    }

    @memcpy(data, scratch[0..data.len]);
}

fn unpackEvenOdd(data: []f32, scratch: []f32) void {
    const lows = lowCount(data.len);

    var low: usize = 0;
    var high: usize = lows;
    var i: usize = 0;
    while (i < data.len) : (i += 1) {
        if (i % 2 == 0) {
            scratch[i] = data[low];
            low += 1;
        } else {
            scratch[i] = data[high];
            high += 1;
        }
    }

    @memcpy(data, scratch[0..data.len]);
}

fn packOddEven(data: []f32, scratch: []f32) void {
    var out: usize = 0;
    var i: usize = 1;
    while (i < data.len) : (i += 2) {
        scratch[out] = data[i];
        out += 1;
    }
    i = 0;
    while (i < data.len) : (i += 2) {
        scratch[out] = data[i];
        out += 1;
    }
    @memcpy(data, scratch[0..data.len]);
}

fn unpackOddEven(data: []f32, scratch: []f32) void {
    const lows = data.len / 2;
    var low: usize = 0;
    var high: usize = lows;
    for (0..data.len) |i| {
        if ((i & 1) != 0) {
            scratch[i] = data[low];
            low += 1;
        } else {
            scratch[i] = data[high];
            high += 1;
        }
    }
    @memcpy(data, scratch[0..data.len]);
}

// ---------------------------------------------------------------------------
// Parallel multi-component 9/7 DWT.
//
// Same design as wavelet_int's 5/3 driver: the per-level cascade is
// sequential, but within a level the column transforms are mutually
// independent and so are the row transforms. The per-plane job structure in
// the lossy pipeline caps DWT parallelism at three component threads; this
// driver distributes the three planes' column bands and row bands across
// `thread_count` workers with private scratch. The per-column and per-row
// arithmetic is exactly the serial `forward2DOrigin` / `inverse2DOrigin`
// kernels, so output stays bit-identical (covered by a unit test). Each
// phase runs on the process-wide `worker_pool` when it is free; only when it
// is busy (a transform started from inside a pool task) does `Dwt97Pool`
// spawn workers of its own, once per transform.
// ---------------------------------------------------------------------------

// Wide 9/7 bands are memory-heavy and short-lived. More than eight workers
// adds phase-spawn and SMT contention on the maintained x86 benchmark host;
// T1 still receives the full caller thread count.
const max_inverse_dwt_workers = 8;
// The forward transform of an encode runs on the shared pool's threads (no
// per-phase spawn) over the whole image, and keeps gaining up to sixteen.
const max_dwt_workers = 16;

const Dwt97Phase = enum { forward_columns, forward_rows, inverse_columns, inverse_rows };

const Dwt97BandJob = struct {
    planes: [3][]f32,
    stride: usize,
    cur_width: usize,
    cur_height: usize,
    x0: u32,
    y0: u32,
    line: []f32,
    scratch: []f32,
    pack_scratch: []f32,
    begin: usize,
    end: usize,
    phase: Dwt97Phase,

    fn runMutable(job: *Dwt97BandJob) void {
        job.run();
    }

    fn run(job: *const Dwt97BandJob) void {
        switch (job.phase) {
            .forward_columns => for (job.planes) |plane| {
                if (plane.len == 0) continue;
                var col = job.begin;
                if (job.cur_height >= 2) {
                    while (col + f32_block_lanes <= job.end) : (col += f32_block_lanes) {
                        forward97VerticalBand(plane, job.stride, col, job.cur_height, (job.y0 & 1) == 1, job.pack_scratch);
                    }
                }
                // The last band also runs the columns past the vector groups; on
                // a single-row level (no vector pass) every band runs its own.
                const line_end = if (job.cur_height < 2) job.end else if (job.end == job.cur_width) job.cur_width else col;
                while (col < line_end) : (col += 1) {
                    for (0..job.cur_height) |row| job.line[row] = plane[row * job.stride + col];
                    forward1DOrigin(job.line[0..job.cur_height], job.scratch[0..job.cur_height], .irreversible_9_7, job.y0);
                    for (0..job.cur_height) |row| plane[row * job.stride + col] = job.line[row];
                }
            },
            .inverse_columns => for (job.planes) |plane| {
                if (plane.len == 0) continue;
                var col = job.begin;
                if (job.cur_height >= 2) {
                    while (col + f32_block_lanes <= job.end) : (col += f32_block_lanes) {
                        inverse97VerticalBand(plane, job.stride, col, job.cur_height, (job.y0 & 1) == 1, job.pack_scratch);
                    }
                }
                // The last band also runs the columns past the vector groups; on
                // a single-row level (no vector pass) every band runs its own.
                const line_end = if (job.cur_height < 2) job.end else if (job.end == job.cur_width) job.cur_width else col;
                while (col < line_end) : (col += 1) {
                    for (0..job.cur_height) |row| job.line[row] = plane[row * job.stride + col];
                    inverse1DOrigin(job.line[0..job.cur_height], job.scratch[0..job.cur_height], .irreversible_9_7, job.y0);
                    for (0..job.cur_height) |row| plane[row * job.stride + col] = job.line[row];
                }
            },
            .forward_rows => for (job.planes) |plane| {
                if (plane.len == 0) continue;
                var row = job.begin;
                while (row < job.end) : (row += 1) {
                    forward1DOrigin(plane[row * job.stride ..][0..job.cur_width], job.scratch[0..job.cur_width], .irreversible_9_7, job.x0);
                }
            },
            .inverse_rows => for (job.planes) |plane| {
                if (plane.len == 0) continue;
                var row = job.begin;
                while (row < job.end) : (row += 1) {
                    inverse1DOrigin(plane[row * job.stride ..][0..job.cur_width], job.scratch[0..job.cur_width], .irreversible_9_7, job.x0);
                }
            },
        }
    }
};

const Dwt97PoolWorker = struct {
    pool: *Dwt97Pool,
    index: usize,
};

const Dwt97Pool = struct {
    jobs: [max_dwt_workers]Dwt97BandJob = undefined,
    worker_args: [max_dwt_workers - 1]Dwt97PoolWorker = undefined,
    threads: [max_dwt_workers - 1]std.Thread = undefined,
    worker_count: usize = 1,
    spawned: usize = 0,
    active_jobs: usize = 0,
    generation: std.atomic.Value(u32) = std.atomic.Value(u32).init(0),
    completed: std.atomic.Value(usize) = std.atomic.Value(usize).init(0),
    stopping: std.atomic.Value(bool) = std.atomic.Value(bool).init(false),
    spawn_failed: bool = false,

    fn start(pool: *Dwt97Pool, requested_workers: usize) void {
        pool.worker_count = @max(1, @min(requested_workers, max_dwt_workers));
    }

    /// Spawns this pool's own workers; false when that failed (the caller
    /// thread then runs every band).
    fn spawnOwnWorkers(pool: *Dwt97Pool) bool {
        if (pool.spawn_failed) return false;
        if (pool.spawned == pool.worker_count - 1) return true;
        while (pool.spawned < pool.worker_count - 1) : (pool.spawned += 1) {
            pool.worker_args[pool.spawned] = .{ .pool = pool, .index = pool.spawned };
            pool.threads[pool.spawned] = std.Thread.spawn(.{}, dwt97PoolWorker, .{&pool.worker_args[pool.spawned]}) catch {
                // A partial pool cannot safely change its barrier width. Stop
                // the threads already created and use the caller thread.
                pool.stopping.store(true, .release);
                _ = pool.generation.fetchAdd(1, .release);
                for (pool.threads[0..pool.spawned]) |thread| thread.join();
                pool.spawned = 0;
                pool.spawn_failed = true;
                return false;
            };
        }
        return true;
    }

    fn dispatch(pool: *Dwt97Pool, active_jobs: usize) void {
        if (pool.worker_count == 1) {
            pool.jobs[0].run();
            return;
        }
        if (pool.spawned == 0 and worker_pool.runJobs(Dwt97BandJob, pool.jobs[0..active_jobs], Dwt97BandJob.runMutable)) return;
        if (!pool.spawnOwnWorkers()) {
            for (pool.jobs[0..active_jobs]) |*job| job.run();
            return;
        }

        pool.active_jobs = active_jobs;
        pool.completed.store(0, .monotonic);
        _ = pool.generation.fetchAdd(1, .release);

        const caller_index = pool.worker_count - 1;
        if (caller_index < active_jobs) pool.jobs[caller_index].run();
        while (pool.completed.load(.acquire) != pool.spawned) std.atomic.spinLoopHint();
    }

    fn stop(pool: *Dwt97Pool) void {
        if (pool.spawned == 0) return;
        pool.stopping.store(true, .release);
        _ = pool.generation.fetchAdd(1, .release);
        for (pool.threads[0..pool.spawned]) |thread| thread.join();
        pool.spawned = 0;
    }
};

fn dwt97PoolWorker(worker: *Dwt97PoolWorker) void {
    const pool = worker.pool;
    var observed_generation: u32 = 0;
    while (true) {
        var generation = pool.generation.load(.acquire);
        while (generation == observed_generation) {
            std.atomic.spinLoopHint();
            generation = pool.generation.load(.acquire);
        }
        observed_generation = generation;
        if (pool.stopping.load(.acquire)) return;
        if (worker.index < pool.active_jobs) pool.jobs[worker.index].run();
        _ = pool.completed.fetchAdd(1, .acq_rel);
    }
}

/// Runs one 9/7 DWT phase across `worker_count` bands. Column phases split
/// the column index at `f32_block_lanes` boundaries (the final band absorbs
/// the per-column line tail); row phases split the row index evenly. Bands
/// touch disjoint output regions, so no synchronization beyond the join is
/// needed. Each worker's scratch is sliced pack|line|1D from one allocation.
fn runDwt97Phase(
    pool: *Dwt97Pool,
    planes: [3][]f32,
    stride: usize,
    cur_width: usize,
    cur_height: usize,
    x0: u32,
    y0: u32,
    scratches: []const []f32,
    pack_len: usize,
    max_dim: usize,
    phase: Dwt97Phase,
) void {
    const is_columns = phase == .forward_columns or phase == .inverse_columns;
    const span = if (is_columns) cur_width else cur_height;
    if (span == 0) return;

    const jobs = &pool.jobs;
    const worker_count = pool.worker_count;
    var job_count: usize = 0;

    const makeJob = struct {
        fn make(
            planes_: [3][]f32,
            stride_: usize,
            cur_width_: usize,
            cur_height_: usize,
            x0_: u32,
            y0_: u32,
            scratch_all: []f32,
            pack_len_: usize,
            max_dim_: usize,
            begin: usize,
            end: usize,
            phase_: Dwt97Phase,
        ) Dwt97BandJob {
            return .{
                .planes = planes_,
                .stride = stride_,
                .cur_width = cur_width_,
                .cur_height = cur_height_,
                .x0 = x0_,
                .y0 = y0_,
                .pack_scratch = scratch_all[0..pack_len_],
                .line = scratch_all[pack_len_..][0..max_dim_],
                .scratch = scratch_all[pack_len_ + max_dim_ ..][0..max_dim_],
                .begin = begin,
                .end = end,
                .phase = phase_,
            };
        }
    }.make;

    if (is_columns) {
        // Distribute full vector groups; the last populated band runs to
        // `cur_width` so it emits the per-column line tail.
        const vec_groups = cur_width / f32_block_lanes;
        if (vec_groups == 0) {
            jobs[0] = makeJob(planes, stride, cur_width, cur_height, x0, y0, scratches[0], pack_len, max_dim, 0, cur_width, phase);
            job_count = 1;
        } else {
            const bands = @min(worker_count, vec_groups);
            const base = vec_groups / bands;
            const extra = vec_groups % bands;
            var group_start: usize = 0;
            var b: usize = 0;
            while (b < bands) : (b += 1) {
                const groups = base + (if (b < extra) @as(usize, 1) else 0);
                const col_begin = group_start * f32_block_lanes;
                const is_last = b == bands - 1;
                const col_end = if (is_last) cur_width else (group_start + groups) * f32_block_lanes;
                jobs[b] = makeJob(planes, stride, cur_width, cur_height, x0, y0, scratches[b], pack_len, max_dim, col_begin, col_end, phase);
                group_start += groups;
                job_count += 1;
            }
        }
    } else {
        const bands = @min(worker_count, cur_height);
        const base = cur_height / bands;
        const extra = cur_height % bands;
        var row_start: usize = 0;
        var b: usize = 0;
        while (b < bands) : (b += 1) {
            const rows = base + (if (b < extra) @as(usize, 1) else 0);
            jobs[b] = makeJob(planes, stride, cur_width, cur_height, x0, y0, scratches[b], pack_len, max_dim, row_start, row_start + rows, phase);
            row_start += rows;
            job_count += 1;
        }
    }

    pool.dispatch(job_count);
}

fn dwt97WorkerCount(thread_count: usize) usize {
    return @max(1, @min(thread_count, max_inverse_dwt_workers));
}

fn forwardDwt97WorkerCount(thread_count: usize) usize {
    return @max(1, @min(thread_count, max_dwt_workers));
}

fn allocDwt97Scratches(allocator: std.mem.Allocator, workers: usize, scratch_len: usize) ![][]f32 {
    const scratches = try allocator.alloc([]f32, workers);
    errdefer allocator.free(scratches);
    var allocated: usize = 0;
    errdefer for (scratches[0..allocated]) |s| allocator.free(s);
    while (allocated < workers) : (allocated += 1) scratches[allocated] = try allocator.alloc(f32, scratch_len);
    return scratches;
}

fn freeDwt97Scratches(allocator: std.mem.Allocator, scratches: [][]f32) void {
    for (scratches) |s| allocator.free(s);
    allocator.free(scratches);
}

pub fn forward97Parallel(
    allocator: std.mem.Allocator,
    planes: [3][]f32,
    width: usize,
    height: usize,
    requested_levels: u8,
    x0: u32,
    y0: u32,
    thread_count: usize,
) !u8 {
    for (planes) |plane| {
        if (width == 0 or height == 0 or plane.len != width * height) return TransformError.InvalidDimensions;
    }
    const workers = forwardDwt97WorkerCount(thread_count);
    const max_dim = @max(width, height);
    // The whole band for `inverse97VerticalBandEven`.
    const pack_len = height * f32_block_lanes;
    const scratch_len = pack_len + 2 * max_dim;
    const scratches = try allocDwt97Scratches(allocator, workers, scratch_len);
    defer freeDwt97Scratches(allocator, scratches);
    var pool: Dwt97Pool = .{};
    pool.start(workers);
    defer pool.stop();

    var cur_width = width;
    var cur_height = height;
    var cur_x0 = x0;
    var cur_y0 = y0;
    var done: u8 = 0;
    while (done < requested_levels) : (done += 1) {
        // Same descent rule as `forward2DOrigin`.
        if (cur_width == 0 or cur_height == 0) return requested_levels;
        if (cur_width == 1 and cur_height == 1 and cur_x0 == 0 and cur_y0 == 0) return requested_levels;
        const next_width = lowCountOrigin(cur_width, cur_x0);
        const next_height = lowCountOrigin(cur_height, cur_y0);
        // ISO/IEC 15444-1 F.4.8 forward order: vertical first, then horizontal.
        runDwt97Phase(&pool, planes, width, cur_width, cur_height, cur_x0, cur_y0, scratches, pack_len, max_dim, .forward_columns);
        runDwt97Phase(&pool, planes, width, cur_width, cur_height, cur_x0, cur_y0, scratches, pack_len, max_dim, .forward_rows);
        cur_width = next_width;
        cur_height = next_height;
        cur_x0 = ceilDiv2(cur_x0);
        cur_y0 = ceilDiv2(cur_y0);
    }
    return done;
}

/// `inverse97Parallel` over one plane.
pub fn inverse97ParallelPlane(
    allocator: std.mem.Allocator,
    plane: []f32,
    width: usize,
    height: usize,
    levels: u8,
    x0: u32,
    y0: u32,
    thread_count: usize,
) !void {
    if (plane.len == 0) return TransformError.InvalidDimensions;
    const none: []f32 = &.{};
    return inverse97Parallel(allocator, .{ plane, none, none }, width, height, levels, x0, y0, thread_count);
}

/// Inverse 9/7 of up to three planes; an empty plane is skipped.
pub fn inverse97Parallel(
    allocator: std.mem.Allocator,
    planes: [3][]f32,
    width: usize,
    height: usize,
    levels: u8,
    x0: u32,
    y0: u32,
    thread_count: usize,
) !void {
    _ = try inverse97ParallelFrom(allocator, planes, width, height, levels, x0, y0, thread_count, 0);
}

/// `inverse97Parallel` for every level but the finest (full-resolution) one,
/// which `inverse97FinestRows` then produces band by band. Returns whether a
/// finest level remains to be applied.
pub fn inverse97ParallelAllButFinest(
    allocator: std.mem.Allocator,
    planes: [3][]f32,
    width: usize,
    height: usize,
    levels: u8,
    x0: u32,
    y0: u32,
    thread_count: usize,
) !bool {
    return inverse97ParallelFrom(allocator, planes, width, height, levels, x0, y0, thread_count, 1);
}

/// Runs the levels from the coarsest down to `last_level` and returns whether
/// the transform has any level at all.
fn inverse97ParallelFrom(
    allocator: std.mem.Allocator,
    planes: [3][]f32,
    width: usize,
    height: usize,
    levels: u8,
    x0: u32,
    y0: u32,
    thread_count: usize,
    last_level: u8,
) !bool {
    for (planes) |plane| {
        if (plane.len == 0) continue;
        if (width == 0 or height == 0 or plane.len != width * height) return TransformError.InvalidDimensions;
    }
    var shapes: [32]LevelShape = undefined;
    if (levels > shapes.len) return TransformError.TooManyLevels;
    if (levels <= last_level) return levels > 0;
    const workers = dwt97WorkerCount(thread_count);
    const max_dim = @max(width, height);
    // The whole band for `inverse97VerticalBandEven`.
    const pack_len = height * f32_block_lanes;
    const scratch_len = pack_len + 2 * max_dim;
    const scratches = try allocDwt97Scratches(allocator, workers, scratch_len);
    defer freeDwt97Scratches(allocator, scratches);
    var pool: Dwt97Pool = .{};
    pool.start(workers);
    defer pool.stop();

    var cur_width = width;
    var cur_height = height;
    var cur_x0 = x0;
    var cur_y0 = y0;
    var actual_levels: u8 = 0;
    // See `inverse2DReducedOrigin`: every signalled level is descended.
    while (actual_levels < levels) : (actual_levels += 1) {
        shapes[actual_levels] = .{ .width = cur_width, .height = cur_height, .x0 = cur_x0, .y0 = cur_y0 };
        cur_width = lowCountOrigin(cur_width, cur_x0);
        cur_height = lowCountOrigin(cur_height, cur_y0);
        cur_x0 = ceilDiv2(cur_x0);
        cur_y0 = ceilDiv2(cur_y0);
    }

    var level = actual_levels;
    while (level > last_level) {
        level -= 1;
        const shape = shapes[level];
        // An empty region synthesizes to itself (ISO F.3.8).
        if (shape.width == 0 or shape.height == 0) continue;
        // Mirror of the ISO forward order: horizontal first, then vertical.
        runDwt97Phase(&pool, planes, width, shape.width, shape.height, shape.x0, shape.y0, scratches, pack_len, max_dim, .inverse_rows);
        runDwt97Phase(&pool, planes, width, shape.width, shape.height, shape.x0, shape.y0, scratches, pack_len, max_dim, .inverse_columns);
    }
    return actual_levels > 0;
}

/// Scratch `inverse97FinestRows` needs for bands of up to `band_rows` rows.
pub fn finest97RowsScratchLen(width: usize, band_rows: usize) usize {
    // The band's rows with the four rows of context the vertical lifting
    // reads on each side, and one row of line scratch.
    return width * (band_rows + 9);
}

/// Rows `first_row..end_row` of a plane's finest inverse 9/7 level, given the
/// plane after `inverse97ParallelAllButFinest` (`has_finest` is what that
/// returned) and the full-resolution origin `x0`, `y0`. Returns the band's
/// rows (`width` samples each), held in `scratch` or, without a finest
/// level, in `plane`. The plane is only read, so bands can run on several
/// threads; each band repeats the horizontal pass of the four rows of
/// context on either side. The arithmetic and its order (rows, then the
/// column scaling and four lifting steps, with the same symmetric extension
/// at the plane's edges) are those of the in-place transform, so the result
/// is identical.
pub fn inverse97FinestRows(
    plane: []const f32,
    width: usize,
    height: usize,
    x0: u32,
    y0: u32,
    has_finest: bool,
    first_row: usize,
    end_row: usize,
    scratch: []f32,
) []const f32 {
    std.debug.assert(first_row < end_row and end_row <= height);
    const band_rows = end_row - first_row;
    std.debug.assert(scratch.len >= finest97RowsScratchLen(width, band_rows));
    if (!has_finest) return plane[first_row * width .. end_row * width];
    const line = scratch[0..width];
    if (height < 2) {
        // The column pass of a single row is the one-sample rule alone.
        const row = scratch[width..][0..width];
        @memcpy(row, plane[0..width]);
        inverse1DOrigin(row, line, .irreversible_9_7, x0);
        if ((y0 & 1) == 1) {
            for (row) |*value| value.* = value.* / 2.0;
        }
        return row;
    }

    // The window holds rows `lo..hi`: the band and the context its four
    // lifting steps read, clipped to the plane.
    const lo = first_row -| 4;
    const hi = @min(height, end_row + 4);
    const window = scratch[width..][0 .. (hi - lo) * width];
    const origin_odd = (y0 & 1) == 1;
    // The plane holds the low-pass rows first: the even rows for an even
    // origin, the odd ones for an odd origin (`unpackVertical`).
    const low_parity: usize = @intFromBool(origin_odd);
    const low_count = if (origin_odd) height / 2 else (height + 1) / 2;
    for (lo..hi) |index| {
        const source = if ((index & 1) == low_parity) index / 2 else low_count + index / 2;
        const row = window[(index - lo) * width ..][0..width];
        const scale = if ((index & 1) == low_parity) dwt97_k else dwt97_inv_k;
        if ((x0 & 1) == 0 and width >= 2) {
            inverse97RowScaled(row, plane[source * width ..][0..width], line, scale);
        } else {
            @memcpy(row, plane[source * width ..][0..width]);
            inverse1DOrigin(row, line, .irreversible_9_7, x0);
            for (row) |*value| value.* *= scale;
        }
    }

    // `inverse97VerticalBand`'s lifting steps. Step `k` updates the rows of
    // its parity whose neighbours step `k - 1` produced, so the valid range
    // shrinks by a row per step on each side that is not the plane's edge.
    const high_parity = 1 - low_parity;
    const Step = struct { parity: usize, coefficient: f32 };
    const steps = [4]Step{
        .{ .parity = low_parity, .coefficient = -dwt97_delta },
        .{ .parity = high_parity, .coefficient = -dwt97_gamma },
        .{ .parity = low_parity, .coefficient = -dwt97_beta },
        .{ .parity = high_parity, .coefficient = -dwt97_alpha },
    };
    for (steps, 1..) |step, k| {
        const step_lo = if (lo == 0) 0 else lo + k;
        const step_hi = if (hi == height) height else hi - k;
        var index = step_lo + ((step_lo & 1) ^ step.parity);
        while (index < step_hi) : (index += 2) {
            const left_index = if (index > 0) index - 1 else 1;
            const right_index = if (index + 1 < height) index + 1 else index - 1;
            const target = window[(index - lo) * width ..][0..width];
            const left = window[(left_index - lo) * width ..][0..width];
            const right = window[(right_index - lo) * width ..][0..width];
            for (target, left, right) |*value, l, r| value.* = value.* + step.coefficient * (l + r);
        }
    }
    return window[(first_row - lo) * width ..][0 .. band_rows * width];
}

/// Rows of a level's ring in `Inverse97Stream`: a row is read by the
/// lifting steps until five rows after it have been loaded.
const stream97_ring_rows = 8;

/// A plane's rows for `Inverse97StreamOf`.
pub const PlaneRows = struct {
    plane: []const f32,
    /// The plane's row stride: its full width.
    stride: usize,

    pub const Error = error{};

    pub fn row(self: *PlaneRows, index: usize, begin: usize, end: usize) Error![]const f32 {
        return self.plane[index * self.stride ..][begin..end];
    }
};

pub const Inverse97Stream = Inverse97StreamOf(PlaneRows);

/// The whole inverse 9/7 of a plane row by row, top to bottom, the plane
/// only read: `Source.row(index, begin, end)` gives samples `begin..end` of
/// the plane's row `index` (one band's part of it), the rows of each band
/// asked for in order, each once; the slice need only last until the next
/// request for that band. Each level (`Level`) loads row `t` of its region (the
/// horizontal pass and the column scaling) once row `t - 1` is out, taking
/// a low row's low-pass half from the next coarser level's output and the
/// rest from the plane; lifting step `s` then runs on row `t - s` when the
/// step updates that row's parity, its neighbours having had step `s - 1`
/// by then. So every sample gets the operations of the in-place transform
/// (`inverse2DOrigin`, `inverse97Parallel`) in their order, and the rows
/// come out identical, with eight rows per level held.
pub fn Inverse97StreamOf(comptime Source: type) type {
    return struct {
        const Self = @This();
        pub const Error = Source.Error;

        source: Source,
        width: usize,
        levels: [32]Level = undefined,
        /// Levels with a region; level 0 is the finest.
        level_count: usize = 0,
        scratch: []f32 = &.{},

        const Level = struct {
            shape: LevelShape,
            /// `stream97_ring_rows` rows, then one row of line scratch.
            ring: []f32,
            /// The next row to load.
            time: usize = 0,
        };

        /// Scratch for a plane of `width` columns.
        pub fn scratchLen(width: usize) usize {
            // A level is at most half its finer one plus a column.
            return (stream97_ring_rows + 1) * (2 * width + 32);
        }

        /// `scratch` holds `scratchLen(width)` samples; `levels` 0 streams the
        /// plane's rows as they are.
        pub fn init(source: Source, width: usize, height: usize, levels: u8, x0: u32, y0: u32, scratch: []f32) TransformError!Self {
            if (width == 0 or height == 0) return TransformError.InvalidDimensions;
            if (levels > 32) return TransformError.TooManyLevels;
            if (scratch.len < scratchLen(width)) return TransformError.InvalidDimensions;
            var self = Self{ .source = source, .width = width, .scratch = scratch };
            var shape = LevelShape{ .width = width, .height = height, .x0 = x0, .y0 = y0 };
            var used: usize = 0;
            // See `inverse2DReducedOrigin`: every signalled level is descended,
            // and an empty region synthesizes to itself, as do the coarser
            // ones inside it.
            for (0..levels) |_| {
                if (shape.width == 0 or shape.height == 0) break;
                const ring_len = (stream97_ring_rows + 1) * shape.width;
                self.levels[self.level_count] = .{ .shape = shape, .ring = scratch[used..][0..ring_len] };
                used += ring_len;
                self.level_count += 1;
                shape = .{
                    .width = lowCountOrigin(shape.width, shape.x0),
                    .height = lowCountOrigin(shape.height, shape.y0),
                    .x0 = ceilDiv2(shape.x0),
                    .y0 = ceilDiv2(shape.y0),
                };
            }
            return self;
        }

        /// Row `row` of the synthesized plane, with rows `0..row` asked for
        /// before it, in order. The slice stays valid until the next call.
        pub fn next(self: *Self, row: usize) Error![]const f32 {
            if (self.level_count == 0) return self.source.row(row, 0, self.width);
            return self.levelRow(0, row);
        }

        fn ringRow(level: *const Level, index: usize) []f32 {
            return level.ring[(index % stream97_ring_rows) * level.shape.width ..][0..level.shape.width];
        }

        /// Row `row` of level `index`'s output (its region of the plane after
        /// the in-place transform's level).
        fn levelRow(self: *Self, index: usize, row: usize) Error![]const f32 {
            const level = &self.levels[index];
            const shape = level.shape;
            const width = shape.width;
            const height = shape.height;
            std.debug.assert(row < height);
            const line = level.ring[stream97_ring_rows * width ..][0..width];
            const origin_odd = (shape.y0 & 1) == 1;
            const low_parity: usize = @intFromBool(origin_odd);
            const high_parity = 1 - low_parity;
            const low_count = lowCountOrigin(height, shape.y0);
            const low_width = lowCountOrigin(width, shape.x0);
            const coefficients = [4]f32{ -dwt97_delta, -dwt97_gamma, -dwt97_beta, -dwt97_alpha };
            // With one row the column pass is the one-sample rule alone, at
            // load time; otherwise row `row` has had its last step once row
            // `row + 4` is loaded (or every row is).
            const lag: usize = if (height < 2) 0 else 4;
            while (level.time <= row + lag and level.time < height + lag) : (level.time += 1) {
                const t = level.time;
                if (t < height) {
                    const low = (t & 1) == low_parity;
                    const source_row = if (low) t / 2 else low_count + t / 2;
                    const high = try self.source.row(source_row, low_width, width);
                    // A low row's low-pass half is the coarser level's output.
                    const coarse: []const f32 = if (low and index + 1 < self.level_count)
                        try self.levelRow(index + 1, t / 2)
                    else
                        try self.source.row(source_row, 0, low_width);
                    const out = ringRow(level, t);
                    const scale: f32 = if (height < 2)
                        (if (origin_odd) 0.5 else 1.0)
                    else if (low) dwt97_k else dwt97_inv_k;
                    if ((shape.x0 & 1) == 0 and width >= 2) {
                        inverse97RowScaledSplit(out, coarse, high, line, scale);
                    } else {
                        @memcpy(out[0..low_width], coarse);
                        @memcpy(out[low_width..], high);
                        inverse1DOrigin(out, line, .irreversible_9_7, shape.x0);
                        if (height >= 2 or origin_odd) {
                            for (out) |*value| value.* *= scale;
                        }
                    }
                }
                if (height < 2) continue;
                inline for (coefficients, 1..) |coefficient, s| {
                    const parity = if (s & 1 == 1) low_parity else high_parity;
                    if (t >= s and t - s < height and ((t - s) & 1) == parity) {
                        const target = t - s;
                        const left_index = if (target > 0) target - 1 else 1;
                        const right_index = if (target + 1 < height) target + 1 else target - 1;
                        liftRow(ringRow(level, target), ringRow(level, left_index), ringRow(level, right_index), coefficient);
                    }
                }
            }
            return ringRow(level, row);
        }
    };
}

/// `target[i] + coefficient * (left[i] + right[i])` over a row.
fn liftRow(target: []f32, left: []const f32, right: []const f32, coefficient: f32) void {
    const coeff: F32Block = @splat(coefficient);
    var j: usize = 0;
    while (j + f32_block_lanes <= target.len) : (j += f32_block_lanes) {
        const value: F32Block = target[j..][0..f32_block_lanes].*;
        const l: F32Block = left[j..][0..f32_block_lanes].*;
        const r: F32Block = right[j..][0..f32_block_lanes].*;
        target[j..][0..f32_block_lanes].* = @as([f32_block_lanes]f32, value + coeff * (l + r));
    }
    while (j < target.len) : (j += 1) {
        target[j] = target[j] + coefficient * (left[j] + right[j]);
    }
}

// Irreversible 9/7 in f64 for components above 24 bits, where f32 synthesis
// no longer carries a sample to the nearest integer. Scalar, with the same
// lifting order, boundary rules, and origin handling as the f32 kernels.
const dwt97_alpha_f64: f64 = -1.586134342059924;
const dwt97_beta_f64: f64 = -0.052980118572961;
const dwt97_gamma_f64: f64 = 0.882911075530934;
const dwt97_delta_f64: f64 = 0.443506852043971;
const dwt97_k_f64: f64 = 1.230174104914001;
const dwt97_inv_k_f64: f64 = 1.0 / dwt97_k_f64;

fn liftOddF64(even: []f64, odd: []f64, coefficient: f64) void {
    for (odd, 0..) |*value, j| {
        const right = if (j + 1 < even.len) even[j + 1] else even[j];
        value.* += coefficient * (even[j] + right);
    }
}

fn liftEvenF64(even: []f64, odd: []f64, coefficient: f64) void {
    for (even, 0..) |*value, j| {
        const left = if (j > 0) odd[j - 1] else odd[0];
        const right = if (j < odd.len) odd[j] else odd[j - 1];
        value.* += coefficient * (left + right);
    }
}

fn scaleF64(half: []f64, scale: f64) void {
    for (half) |*value| value.* *= scale;
}

fn forward97LineF64(data: []f64, scratch: []f64, origin: u32) void {
    if (data.len == 0) return;
    if (data.len == 1) {
        if ((origin & 1) == 1) data[0] *= 2.0;
        return;
    }
    const even_count = (data.len + 1) / 2;
    const odd_count = data.len / 2;
    const even = scratch[0..even_count];
    const odd = scratch[even_count..data.len];
    for (odd, 0..) |*value, j| {
        even[j] = data[2 * j];
        value.* = data[2 * j + 1];
    }
    if (even_count > odd_count) even[odd_count] = data[2 * odd_count];
    if ((origin & 1) == 0) {
        liftOddF64(even, odd, dwt97_alpha_f64);
        liftEvenF64(even, odd, dwt97_beta_f64);
        liftOddF64(even, odd, dwt97_gamma_f64);
        liftEvenF64(even, odd, dwt97_delta_f64);
        scaleF64(even, dwt97_inv_k_f64);
        scaleF64(odd, dwt97_k_f64);
        @memcpy(data[0..even_count], even);
        @memcpy(data[even_count..], odd);
    } else {
        liftEvenF64(even, odd, dwt97_alpha_f64);
        liftOddF64(even, odd, dwt97_beta_f64);
        liftEvenF64(even, odd, dwt97_gamma_f64);
        liftOddF64(even, odd, dwt97_delta_f64);
        scaleF64(even, dwt97_k_f64);
        scaleF64(odd, dwt97_inv_k_f64);
        @memcpy(data[0..odd_count], odd);
        @memcpy(data[odd_count..], even);
    }
}

fn inverse97LineF64(data: []f64, scratch: []f64, origin: u32) void {
    if (data.len == 0) return;
    if (data.len == 1) {
        if ((origin & 1) == 1) data[0] = data[0] / 2.0;
        return;
    }
    const even_count = (data.len + 1) / 2;
    const odd_count = data.len / 2;
    const even = scratch[0..even_count];
    const odd = scratch[even_count..data.len];
    if ((origin & 1) == 0) {
        @memcpy(even, data[0..even_count]);
        @memcpy(odd, data[even_count..]);
        scaleF64(even, dwt97_k_f64);
        scaleF64(odd, dwt97_inv_k_f64);
        liftEvenF64(even, odd, -dwt97_delta_f64);
        liftOddF64(even, odd, -dwt97_gamma_f64);
        liftEvenF64(even, odd, -dwt97_beta_f64);
        liftOddF64(even, odd, -dwt97_alpha_f64);
    } else {
        @memcpy(odd, data[0..odd_count]);
        @memcpy(even, data[odd_count..]);
        scaleF64(even, dwt97_inv_k_f64);
        scaleF64(odd, dwt97_k_f64);
        liftOddF64(even, odd, -dwt97_delta_f64);
        liftEvenF64(even, odd, -dwt97_gamma_f64);
        liftOddF64(even, odd, -dwt97_beta_f64);
        liftEvenF64(even, odd, -dwt97_alpha_f64);
    }
    for (odd, 0..) |value, j| {
        data[2 * j] = even[j];
        data[2 * j + 1] = value;
    }
    if (even_count > odd_count) data[2 * odd_count] = even[odd_count];
}

/// Forward 9/7 in f64 over an origin-aware region, `levels` decompositions in
/// the ISO order (vertical, then horizontal per level).
pub fn forward97OriginF64(allocator: std.mem.Allocator, data: []f64, width: usize, height: usize, levels: u8, x0: u32, y0: u32) !void {
    if (width == 0 or height == 0 or data.len != width * height) return TransformError.InvalidDimensions;
    const line = try allocator.alloc(f64, @max(width, height));
    defer allocator.free(line);
    const scratch = try allocator.alloc(f64, @max(width, height));
    defer allocator.free(scratch);
    var cur_width = width;
    var cur_height = height;
    var cur_x0 = x0;
    var cur_y0 = y0;
    for (0..levels) |_| {
        if (cur_width != 0 and cur_height != 0) {
            for (0..cur_width) |col| {
                for (0..cur_height) |row| line[row] = data[row * width + col];
                forward97LineF64(line[0..cur_height], scratch, cur_y0);
                for (0..cur_height) |row| data[row * width + col] = line[row];
            }
            for (0..cur_height) |row| forward97LineF64(data[row * width ..][0..cur_width], scratch, cur_x0);
        }
        cur_width = lowCountOrigin(cur_width, cur_x0);
        cur_height = lowCountOrigin(cur_height, cur_y0);
        cur_x0 = ceilDiv2(cur_x0);
        cur_y0 = ceilDiv2(cur_y0);
    }
}

/// Inverse 9/7 in f64 down to `reduction` levels below full resolution;
/// returns the reconstructed top-left shape. The f64 counterpart of
/// `inverse2DReducedOrigin` for irreversible components above 24 bits.
pub fn inverse97ReducedOriginF64(
    allocator: std.mem.Allocator,
    data: []f64,
    width: usize,
    height: usize,
    levels: u8,
    reduction: u8,
    x0: u32,
    y0: u32,
) !ResolutionShape {
    if (width == 0 or height == 0 or data.len != width * height) return TransformError.InvalidDimensions;
    if (reduction > levels) return TransformError.InvalidDimensions;
    if (levels > 32) return TransformError.TooManyLevels;
    var shapes: [32]LevelShape = undefined;
    var resolutions: [33]ResolutionShape = undefined;
    var cur_width = width;
    var cur_height = height;
    var cur_x0 = x0;
    var cur_y0 = y0;
    resolutions[0] = .{ .width = width, .height = height, .x0 = x0, .y0 = y0 };
    for (0..levels) |level| {
        shapes[level] = .{ .width = cur_width, .height = cur_height, .x0 = cur_x0, .y0 = cur_y0 };
        cur_width = lowCountOrigin(cur_width, cur_x0);
        cur_height = lowCountOrigin(cur_height, cur_y0);
        cur_x0 = ceilDiv2(cur_x0);
        cur_y0 = ceilDiv2(cur_y0);
        resolutions[level + 1] = .{ .width = cur_width, .height = cur_height, .x0 = cur_x0, .y0 = cur_y0 };
    }
    const line = try allocator.alloc(f64, @max(width, height));
    defer allocator.free(line);
    const scratch = try allocator.alloc(f64, @max(width, height));
    defer allocator.free(scratch);
    var level = levels;
    while (level > reduction) {
        level -= 1;
        const shape = shapes[level];
        // An empty region synthesizes to itself (ISO F.3.8).
        if (shape.width == 0 or shape.height == 0) continue;
        for (0..shape.height) |row| inverse97LineF64(data[row * width ..][0..shape.width], scratch, shape.x0);
        for (0..shape.width) |col| {
            for (0..shape.height) |row| line[row] = data[row * width + col];
            inverse97LineF64(line[0..shape.height], scratch, shape.y0);
            for (0..shape.height) |row| data[row * width + col] = line[row];
        }
    }
    return resolutions[reduction];
}

test "f64 9/7 inverts its forward transform and tracks the f32 synthesis" {
    const allocator = std.testing.allocator;
    var prng = std.Random.DefaultPrng.init(0x97f64);
    const random = prng.random();
    const Case = struct { width: usize, height: usize, levels: u8, x0: u32, y0: u32 };
    for ([_]Case{
        .{ .width = 37, .height = 23, .levels = 5, .x0 = 0, .y0 = 0 },
        .{ .width = 16, .height = 9, .levels = 3, .x0 = 3, .y0 = 5 },
        .{ .width = 1, .height = 7, .levels = 2, .x0 = 1, .y0 = 0 },
    }) |case| {
        const count = case.width * case.height;
        const original = try allocator.alloc(f64, count);
        defer allocator.free(original);
        for (original) |*value| value.* = @floatFromInt(random.intRangeAtMost(i64, -(1 << 37), (1 << 37) - 1));
        const data = try allocator.dupe(f64, original);
        defer allocator.free(data);
        try forward97OriginF64(allocator, data, case.width, case.height, case.levels, case.x0, case.y0);

        // The f32 synthesis of the same (scaled) coefficients agrees to f32
        // precision, so both run the same lifting.
        const scale: f64 = 1.0 / @as(f64, 1 << 26);
        const narrow = try allocator.alloc(f32, count);
        defer allocator.free(narrow);
        for (narrow, data) |*out, value| out.* = @floatCast(value * scale);
        _ = try inverse2DReducedOrigin(allocator, narrow, case.width, case.height, case.levels, 0, .irreversible_9_7, case.x0, case.y0);

        const shape = try inverse97ReducedOriginF64(allocator, data, case.width, case.height, case.levels, 0, case.x0, case.y0);
        try std.testing.expectEqual(case.width, shape.width);
        for (original, data, narrow) |expected, actual, single| {
            // A 38-bit integer comes back to well under one LSB.
            try std.testing.expectApproxEqAbs(expected, actual, 1e-3);
            try std.testing.expectApproxEqAbs(expected * scale, @as(f64, single), 0.05);
        }
    }
}
