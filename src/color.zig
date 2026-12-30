const std = @import("std");
const worker_pool = @import("worker_pool.zig");
const image = @import("image.zig");
const simd = @import("simd.zig");

pub const ColorError = error{
    InvalidImage,
    SampleOutOfRange,
    UnsupportedColorSpace,
};

/// F1 component-generic bound: layouts with 1..4 components are the public
/// surface (grayscale=1 and RGB=3 exist today; alpha and CMYK arrive on top).
pub const max_components = 4;

/// Whole-image alpha semantics shared by TIFF ExtraSamples and JP2 cdef.
/// Samples are preserved as stored; the codec never silently changes between
/// associated (premultiplied) and unassociated alpha.
pub const AlphaMode = enum {
    unassociated,
    associated,

    pub fn label(self: AlphaMode) []const u8 {
        return switch (self) {
            .unassociated => "unassociated",
            .associated => "associated",
        };
    }
};

/// N-plane sample carrier shared by the reversible (i32) and irreversible
/// (f32) pipelines. `init` allocates and owns `component_count` planes of
/// `width * height` samples; a borrowed instance (planes filled in from
/// slices owned elsewhere) must simply not call `deinit`.
pub fn ComponentPlanesOf(comptime Sample: type) type {
    return struct {
        const Self = @This();

        allocator: std.mem.Allocator,
        width: usize,
        height: usize,
        /// Common precision, or zero for a mixed-precision sample carrier.
        bit_depth: u8,
        component_bit_depths: [max_components]u8 = @splat(0),
        component_widths: [max_components]usize = @splat(0),
        component_heights: [max_components]usize = @splat(0),
        planes: [][]Sample,

        pub fn init(
            allocator: std.mem.Allocator,
            width: usize,
            height: usize,
            bit_depth: u8,
            component_count: usize,
        ) !Self {
            if (component_count == 0 or component_count > max_components) {
                return ColorError.InvalidImage;
            }
            const pixels = try std.math.mul(usize, width, height);
            const planes = try allocator.alloc([]Sample, component_count);
            errdefer allocator.free(planes);
            var allocated: usize = 0;
            errdefer for (planes[0..allocated]) |plane_slice| allocator.free(plane_slice);
            while (allocated < component_count) : (allocated += 1) {
                planes[allocated] = try allocator.alloc(Sample, pixels);
            }
            var component_bit_depths: [max_components]u8 = @splat(0);
            @memset(component_bit_depths[0..component_count], bit_depth);
            var component_widths: [max_components]usize = @splat(0);
            var component_heights: [max_components]usize = @splat(0);
            @memset(component_widths[0..component_count], width);
            @memset(component_heights[0..component_count], height);
            return .{
                .allocator = allocator,
                .width = width,
                .height = height,
                .bit_depth = bit_depth,
                .component_bit_depths = component_bit_depths,
                .component_widths = component_widths,
                .component_heights = component_heights,
                .planes = planes,
            };
        }

        pub fn initWithComponentBitDepths(
            allocator: std.mem.Allocator,
            width: usize,
            height: usize,
            bit_depths: []const u8,
        ) !Self {
            if (bit_depths.len == 0 or bit_depths.len > max_components) {
                return ColorError.InvalidImage;
            }
            var common = bit_depths[0];
            for (bit_depths) |bit_depth| {
                if (bit_depth == 0 or bit_depth > 16) return ColorError.InvalidImage;
                if (bit_depth != common) common = 0;
            }
            var out = try Self.init(allocator, width, height, common, bit_depths.len);
            @memcpy(out.component_bit_depths[0..bit_depths.len], bit_depths);
            return out;
        }

        /// A component may have no samples, given as both extents zero: the
        /// decode of a region, a tile, or a reduced resolution that holds
        /// none of its samples. Its plane is empty and `componentDimensions`
        /// reports it as 0 by 0.
        pub fn initWithComponentLayouts(
            allocator: std.mem.Allocator,
            width: usize,
            height: usize,
            bit_depths: []const u8,
            component_widths: []const usize,
            component_heights: []const usize,
        ) !Self {
            if (bit_depths.len == 0 or bit_depths.len > max_components or
                component_widths.len != bit_depths.len or component_heights.len != bit_depths.len)
            {
                return ColorError.InvalidImage;
            }

            var common = bit_depths[0];
            const planes = try allocator.alloc([]Sample, bit_depths.len);
            errdefer allocator.free(planes);
            var allocated: usize = 0;
            errdefer for (planes[0..allocated]) |plane_slice| allocator.free(plane_slice);

            var stored_depths: [max_components]u8 = @splat(0);
            var stored_widths: [max_components]usize = @splat(0);
            var stored_heights: [max_components]usize = @splat(0);
            while (allocated < bit_depths.len) : (allocated += 1) {
                const component_depth = bit_depths[allocated];
                const component_width = component_widths[allocated];
                const component_height = component_heights[allocated];
                if (component_depth == 0 or component_depth > 16 or
                    (component_width == 0) != (component_height == 0))
                {
                    return ColorError.InvalidImage;
                }
                if (component_depth != common) common = 0;
                const pixels = try std.math.mul(usize, component_width, component_height);
                planes[allocated] = try allocator.alloc(Sample, pixels);
                stored_depths[allocated] = component_depth;
                stored_widths[allocated] = component_width;
                stored_heights[allocated] = component_height;
            }

            return .{
                .allocator = allocator,
                .width = width,
                .height = height,
                .bit_depth = common,
                .component_bit_depths = stored_depths,
                .component_widths = stored_widths,
                .component_heights = stored_heights,
                .planes = planes,
            };
        }

        pub fn componentBitDepth(self: Self, component: usize) ?u8 {
            if (component >= self.planes.len) return null;
            const component_depth = self.component_bit_depths[component];
            return if (component_depth != 0) component_depth else self.bit_depth;
        }

        /// The component's width and height: its own when it has them, the
        /// carrier's otherwise, and 0 by 0 for a component with no samples.
        pub fn componentDimensions(self: Self, component: usize) ?[2]usize {
            if (component >= self.planes.len) return null;
            if (self.planes[component].len == 0) return .{ 0, 0 };
            const component_width = self.component_widths[component];
            const component_height = self.component_heights[component];
            return .{
                if (component_width != 0) component_width else self.width,
                if (component_height != 0) component_height else self.height,
            };
        }

        pub fn componentCount(self: Self) usize {
            return self.planes.len;
        }

        /// Whether `component` has no samples (see `initWithComponentLayouts`).
        pub fn componentIsEmpty(self: Self, component: usize) bool {
            return component < self.planes.len and self.planes[component].len == 0;
        }

        /// Whether any component has no samples.
        pub fn hasEmptyComponent(self: Self) bool {
            for (self.planes) |plane_slice| {
                if (plane_slice.len == 0) return true;
            }
            return false;
        }

        pub fn deinit(self: *Self) void {
            for (self.planes) |plane_slice| self.allocator.free(plane_slice);
            self.allocator.free(self.planes);
            self.* = undefined;
        }
    };
}

pub const RctPlanes = ComponentPlanesOf(i32);
pub const IctPlanes = ComponentPlanesOf(f32);

/// Unsigned sample planes as they enter/leave the codec (one plane per
/// component, no interleaving): the input/output carrier for the bounded
/// 1..4-component no-MCT layouts.
pub const SamplePlanes = ComponentPlanesOf(u16);

pub const SyccSampling = struct {
    image_origin_x: u32 = 0,
    image_origin_y: u32 = 0,
    chroma_x: u8 = 1,
    chroma_y: u8 = 1,
};

/// Converts unsigned native-size sYCC planes to interleaved sRGB samples.
/// Chroma may be full-resolution, 4:2:2, or 4:2:0. For an image origin not
/// aligned to the chroma grid, uncovered leading edge positions use zero-code
/// Cb/Cr with the same row/column phase as OpenJPEG's sYCC conversion. Native
/// planes remain unchanged; the edge rule exists only at this RGB boundary.
pub fn syccToSrgb(
    allocator: std.mem.Allocator,
    planes: SamplePlanes,
    sampling: SyccSampling,
) !image.RgbImage {
    if (planes.width == 0 or planes.height == 0 or planes.planes.len != 3) {
        return ColorError.InvalidImage;
    }
    const bit_depth = planes.componentBitDepth(0) orelse return ColorError.InvalidImage;
    if (bit_depth != 8 and bit_depth != 16) return ColorError.UnsupportedColorSpace;
    const pixels = try std.math.mul(usize, planes.width, planes.height);
    const luma_dimensions = planes.componentDimensions(0) orelse return ColorError.InvalidImage;
    if (luma_dimensions[0] != planes.width or luma_dimensions[1] != planes.height or
        planes.planes[0].len != pixels)
    {
        return ColorError.UnsupportedColorSpace;
    }
    if (!((sampling.chroma_x == 1 and sampling.chroma_y == 1) or
        (sampling.chroma_x == 2 and sampling.chroma_y == 1) or
        (sampling.chroma_x == 2 and sampling.chroma_y == 2)))
    {
        return ColorError.UnsupportedColorSpace;
    }
    const width_u32 = std.math.cast(u32, planes.width) orelse return ColorError.InvalidImage;
    const height_u32 = std.math.cast(u32, planes.height) orelse return ColorError.InvalidImage;
    const reference_x1 = std.math.add(u32, sampling.image_origin_x, width_u32) catch
        return ColorError.InvalidImage;
    const reference_y1 = std.math.add(u32, sampling.image_origin_y, height_u32) catch
        return ColorError.InvalidImage;
    const chroma_x0 = ceilDivU32Color(sampling.image_origin_x, sampling.chroma_x);
    const chroma_y0 = ceilDivU32Color(sampling.image_origin_y, sampling.chroma_y);
    const chroma_width = @as(usize, ceilDivU32Color(reference_x1, sampling.chroma_x) - chroma_x0);
    const chroma_height = @as(usize, ceilDivU32Color(reference_y1, sampling.chroma_y) - chroma_y0);
    const chroma_pixels = try std.math.mul(usize, chroma_width, chroma_height);
    for (1..3) |component| {
        const dimensions = planes.componentDimensions(component) orelse return ColorError.InvalidImage;
        if (planes.componentBitDepth(component) != bit_depth or
            dimensions[0] != chroma_width or dimensions[1] != chroma_height or
            planes.planes[component].len != chroma_pixels)
        {
            return ColorError.UnsupportedColorSpace;
        }
    }

    const max_sample: i32 = @intCast((@as(u32, 1) << @as(u5, @intCast(bit_depth))) - 1);
    const chroma_offset: i32 = @as(i32, 1) << @as(u5, @intCast(bit_depth - 1));
    const samples = try allocator.alloc(u16, try std.math.mul(usize, pixels, 3));
    errdefer allocator.free(samples);
    const edge_x = @as(usize, sampling.image_origin_x % sampling.chroma_x);
    const edge_y = @as(usize, sampling.image_origin_y % sampling.chroma_y);
    for (0..planes.height) |y| {
        for (0..planes.width) |x| {
            const luma_index = y * planes.width + x;
            const chroma_index = syccChromaIndex(
                x,
                y,
                edge_x,
                edge_y,
                sampling.chroma_x,
                sampling.chroma_y,
                chroma_width,
                chroma_height,
            );
            const cb_code = if (chroma_index) |index| planes.planes[1][index] else 0;
            const cr_code = if (chroma_index) |index| planes.planes[2][index] else 0;
            const rgb = try syccSampleToRgb(
                planes.planes[0][luma_index],
                cb_code,
                cr_code,
                max_sample,
                chroma_offset,
            );
            @memcpy(samples[luma_index * 3 ..][0..3], &rgb);
        }
    }
    return .{
        .allocator = allocator,
        .width = planes.width,
        .height = planes.height,
        .bit_depth = bit_depth,
        .samples = samples,
    };
}

/// Maps one full-resolution pixel to its sampled chroma plane. OpenJPEG's
/// established 4:2:0 edge phase uses zero chroma for a leading odd-origin row
/// and for the leading column of each first row in a two-row pair; the second
/// row reuses the first stored chroma sample at that column. In 4:2:2 every
/// leading odd-origin column position uses zero chroma.
fn syccChromaIndex(
    x: usize,
    y: usize,
    edge_x: usize,
    edge_y: usize,
    chroma_x: u8,
    chroma_y: u8,
    chroma_width: usize,
    chroma_height: usize,
) ?usize {
    if (y < edge_y) return null;
    const relative_y = y - edge_y;
    const source_y = relative_y / chroma_y;
    if (source_y >= chroma_height) return null;
    const source_x = if (x < edge_x) edge: {
        if (relative_y % chroma_y == 0) return null;
        break :edge 0;
    } else (x - edge_x) / chroma_x;
    if (source_x >= chroma_width) return null;
    return source_y * chroma_width + source_x;
}

/// Convenience entry point for full-resolution sYCC planes.
pub fn sycc444ToSrgb(allocator: std.mem.Allocator, planes: SamplePlanes) !image.RgbImage {
    return syccToSrgb(allocator, planes, .{});
}

fn syccSampleToRgb(y_code: u16, cb_code: u16, cr_code: u16, max_sample: i32, chroma_offset: i32) ![3]u16 {
    if (y_code > max_sample or cb_code > max_sample or cr_code > max_sample) {
        return ColorError.SampleOutOfRange;
    }
    const y: i32 = y_code;
    const cb = @as(i32, cb_code) - chroma_offset;
    const cr = @as(i32, cr_code) - chroma_offset;
    const red_delta: i32 = @intFromFloat(1.402 * @as(f32, @floatFromInt(cr)));
    const green_delta: i32 = @intFromFloat(0.344 * @as(f32, @floatFromInt(cb)) +
        0.714 * @as(f32, @floatFromInt(cr)));
    const blue_delta: i32 = @intFromFloat(1.772 * @as(f32, @floatFromInt(cb)));
    return .{
        @intCast(std.math.clamp(y + red_delta, 0, max_sample)),
        @intCast(std.math.clamp(y - green_delta, 0, max_sample)),
        @intCast(std.math.clamp(y + blue_delta, 0, max_sample)),
    };
}

fn ceilDivU32Color(value: u32, divisor: u8) u32 {
    return @intCast((@as(u64, value) + divisor - 1) / divisor);
}

/// Converts three full-resolution, equal-precision component planes to the
/// interleaved RGB carrier used by the TIFF boundary. This function performs
/// no colour-space conversion; callers must establish RGB semantics from the
/// container before using it.
pub fn interleaveRgb(allocator: std.mem.Allocator, planes: SamplePlanes) !image.RgbImage {
    if (planes.planes.len != 3 or planes.width == 0 or planes.height == 0) {
        return ColorError.InvalidImage;
    }
    const bit_depth = planes.componentBitDepth(0) orelse return ColorError.InvalidImage;
    if (bit_depth == 0 or bit_depth > 16) return ColorError.InvalidImage;
    const pixels = try std.math.mul(usize, planes.width, planes.height);
    for (0..3) |component| {
        const dimensions = planes.componentDimensions(component) orelse return ColorError.InvalidImage;
        if (planes.componentBitDepth(component) != bit_depth or
            dimensions[0] != planes.width or dimensions[1] != planes.height or
            planes.planes[component].len != pixels)
        {
            return ColorError.InvalidImage;
        }
    }

    const sample_count = try std.math.mul(usize, pixels, 3);
    const samples = try allocator.alloc(u16, sample_count);
    errdefer allocator.free(samples);
    try interleaveRgbSamples(
        samples,
        planes.planes[0],
        planes.planes[1],
        planes.planes[2],
        bit_depth,
    );
    return .{
        .allocator = allocator,
        .width = planes.width,
        .height = planes.height,
        .bit_depth = bit_depth,
        .samples = samples,
    };
}

/// Interleaves three equal-length component slices into RGB triples, checking
/// every sample against the declared precision. Shared by whole-image
/// interleaving and the streaming band conversion so both reject the same
/// out-of-range samples.
pub fn interleaveRgbSamples(
    destination: []u16,
    red: []const u16,
    green: []const u16,
    blue: []const u16,
    bit_depth: u8,
) !void {
    if (bit_depth == 0 or bit_depth > 16) return ColorError.InvalidImage;
    const pixels = red.len;
    if (green.len != pixels or blue.len != pixels or destination.len != pixels * 3) {
        return ColorError.InvalidImage;
    }
    const max_sample: u16 = @intCast((@as(u32, 1) << @as(u5, @intCast(bit_depth))) - 1);
    for (0..pixels) |pixel| {
        const red_sample = red[pixel];
        const green_sample = green[pixel];
        const blue_sample = blue[pixel];
        if (red_sample > max_sample or green_sample > max_sample or blue_sample > max_sample) {
            return ColorError.SampleOutOfRange;
        }
        destination[pixel * 3] = red_sample;
        destination[pixel * 3 + 1] = green_sample;
        destination[pixel * 3 + 2] = blue_sample;
    }
}

fn validatePixelPlanes(comptime Sample: type, planes: ComponentPlanesOf(Sample), expected_components: usize) !usize {
    const pixels = try std.math.mul(usize, planes.width, planes.height);
    if (planes.planes.len != expected_components) return ColorError.InvalidImage;
    for (planes.planes) |plane_slice| {
        if (plane_slice.len != pixels) return ColorError.InvalidImage;
    }
    return pixels;
}

pub fn forwardRct(allocator: std.mem.Allocator, rgb: image.RgbImage) !RctPlanes {
    if (rgb.width == 0 or rgb.height == 0) return ColorError.InvalidImage;
    const pixels = try std.math.mul(usize, rgb.width, rgb.height);
    const sample_count = try std.math.mul(usize, pixels, 3);
    if (rgb.samples.len != sample_count) return ColorError.InvalidImage;

    var out = try RctPlanes.init(allocator, rgb.width, rgb.height, rgb.bit_depth, 3);
    errdefer out.deinit();
    forwardRctVector(rgb.samples, out.planes[0], out.planes[1], out.planes[2], pixels, try dcLevelShift(rgb.bit_depth));
    return out;
}

pub fn inverseRct(allocator: std.mem.Allocator, planes: RctPlanes) !image.RgbImage {
    const pixels = try validatePixelPlanes(i32, planes, 3);
    const sample_count = try std.math.mul(usize, pixels, 3);

    const max_sample = try maxSample(planes.bit_depth);
    const samples = try allocator.alloc(u16, sample_count);
    errdefer allocator.free(samples);

    try inverseRctVector(samples, planes, pixels, max_sample);

    return .{
        .allocator = allocator,
        .width = planes.width,
        .height = planes.height,
        .bit_depth = planes.bit_depth,
        .samples = samples,
    };
}

/// JPEG2000 Part 1 MCT=1 on an RGBA layout: the reversible color transform
/// consumes components 0..2 while component 3 remains an independent alpha
/// plane with only the unsigned-sample DC level shift.
pub fn forwardRctAlpha(allocator: std.mem.Allocator, samples: SamplePlanes) !RctPlanes {
    const pixels = try validatePixelPlanes(u16, samples, 4);
    if (samples.width == 0 or samples.height == 0) return ColorError.InvalidImage;
    const level_shift = try dcLevelShift(samples.bit_depth);
    const max_sample = try maxSample(samples.bit_depth);

    var out = try RctPlanes.init(allocator, samples.width, samples.height, samples.bit_depth, 4);
    errdefer out.deinit();
    const r = samples.planes[0];
    const g = samples.planes[1];
    const b = samples.planes[2];
    const alpha = samples.planes[3];
    for (0..pixels) |pixel| {
        const r_value: i32 = r[pixel];
        const g_value: i32 = g[pixel];
        const b_value: i32 = b[pixel];
        const alpha_value: i32 = alpha[pixel];
        if (r_value > max_sample or g_value > max_sample or
            b_value > max_sample or alpha_value > max_sample)
        {
            return ColorError.SampleOutOfRange;
        }
        out.planes[0][pixel] = floorQuarter(r_value + 2 * g_value + b_value) - level_shift;
        out.planes[1][pixel] = b_value - g_value;
        out.planes[2][pixel] = r_value - g_value;
        out.planes[3][pixel] = alpha_value - level_shift;
    }
    return out;
}

pub fn inverseRctAlpha(allocator: std.mem.Allocator, planes: RctPlanes) !SamplePlanes {
    return inverseRctAlphaImpl(allocator, planes, false);
}

/// Partial decodes (a quality-layer prefix, a reduced resolution) legitimately
/// reconstruct samples slightly outside the component range; clamp them the
/// way `inverseRctPlanarSaturated` does for plain RGB.
pub fn inverseRctAlphaSaturated(allocator: std.mem.Allocator, planes: RctPlanes) !SamplePlanes {
    return inverseRctAlphaImpl(allocator, planes, true);
}

fn inverseRctAlphaImpl(
    allocator: std.mem.Allocator,
    planes: RctPlanes,
    saturate: bool,
) !SamplePlanes {
    const pixels = try validatePixelPlanes(i32, planes, 4);
    const level_shift = try dcLevelShift(planes.bit_depth);
    const max_sample = try maxSample(planes.bit_depth);

    var out = try SamplePlanes.init(allocator, planes.width, planes.height, planes.bit_depth, 4);
    errdefer out.deinit();
    for (0..pixels) |pixel| {
        const y = planes.planes[0][pixel] + level_shift;
        const cb = planes.planes[1][pixel];
        const cr = planes.planes[2][pixel];
        const g = y - floorQuarter(cb + cr);
        const r = cr + g;
        const b = cb + g;
        const alpha = planes.planes[3][pixel] + level_shift;
        if (!saturate and
            (r < 0 or g < 0 or b < 0 or alpha < 0 or
                r > max_sample or g > max_sample or b > max_sample or alpha > max_sample))
        {
            return ColorError.SampleOutOfRange;
        }
        out.planes[0][pixel] = @intCast(std.math.clamp(r, 0, max_sample));
        out.planes[1][pixel] = @intCast(std.math.clamp(g, 0, max_sample));
        out.planes[2][pixel] = @intCast(std.math.clamp(b, 0, max_sample));
        out.planes[3][pixel] = @intCast(std.math.clamp(alpha, 0, max_sample));
    }
    return out;
}

pub fn inverseRctPlanar(allocator: std.mem.Allocator, planes: RctPlanes) !SamplePlanes {
    return inverseRctPlanarImpl(allocator, planes, false, 1);
}

pub fn inverseRctPlanarSaturated(allocator: std.mem.Allocator, planes: RctPlanes) !SamplePlanes {
    return inverseRctPlanarImpl(allocator, planes, true, 1);
}

/// `inverseRctPlanarSaturated` in row bands on up to `requested_threads`
/// threads.
pub fn inverseRctPlanarSaturatedThreaded(
    allocator: std.mem.Allocator,
    planes: RctPlanes,
    requested_threads: usize,
) !SamplePlanes {
    return inverseRctPlanarImpl(allocator, planes, true, requested_threads);
}

fn inverseRctPlanarImpl(
    allocator: std.mem.Allocator,
    planes: RctPlanes,
    saturate: bool,
    requested_threads: usize,
) !SamplePlanes {
    const pixels = try validatePixelPlanes(i32, planes, 3);
    const level_shift = try dcLevelShift(planes.bit_depth);
    const max_sample = try maxSample(planes.bit_depth);

    var out = try SamplePlanes.init(allocator, planes.width, planes.height, planes.bit_depth, 3);
    errdefer out.deinit();
    if (saturate) {
        const sources = [3][]const i32{ planes.planes[0], planes.planes[1], planes.planes[2] };
        try inverseRctIntoPlanesSaturated(
            &sources,
            planes.width,
            out.planes,
            planes.width,
            planes.height,
            planes.bit_depth,
            requested_threads,
        );
        return out;
    }
    for (0..pixels) |pixel| {
        const y = planes.planes[0][pixel] + level_shift;
        const cb = planes.planes[1][pixel];
        const cr = planes.planes[2][pixel];
        const g = y - floorQuarter(cb + cr);
        const r = cr + g;
        const b = cb + g;
        if (r < 0 or g < 0 or b < 0 or
            r > max_sample or g > max_sample or b > max_sample)
        {
            return ColorError.SampleOutOfRange;
        }
        out.planes[0][pixel] = @intCast(r);
        out.planes[1][pixel] = @intCast(g);
        out.planes[2][pixel] = @intCast(b);
    }
    return out;
}

/// One run of `inverseRctPlanarSaturated`: the inverse RCT of `y`, `cb` and
/// `cr` with each sample clamped to the range, `rct_lanes` pixels at a time.
/// The sums wrap.
fn inverseRctRowSaturated(
    y: []const i32,
    cb: []const i32,
    cr: []const i32,
    r_out: []u16,
    g_out: []u16,
    b_out: []u16,
    level_shift: i32,
    max_sample: i32,
) void {
    const zero: RctVector = @splat(0);
    const max: RctVector = @splat(max_sample);
    const shift: RctVector = @splat(level_shift);
    const Samples = @Vector(rct_lanes, u16);
    var i: usize = 0;
    while (i + rct_lanes <= y.len) : (i += rct_lanes) {
        const cb_lanes: RctVector = cb[i..][0..rct_lanes].*;
        const cr_lanes: RctVector = cr[i..][0..rct_lanes].*;
        const g = (@as(RctVector, y[i..][0..rct_lanes].*) +% shift) -% floorQuarterVector(cb_lanes +% cr_lanes);
        const r = cr_lanes +% g;
        const b = cb_lanes +% g;
        r_out[i..][0..rct_lanes].* = @as(Samples, @intCast(@min(@max(r, zero), max)));
        g_out[i..][0..rct_lanes].* = @as(Samples, @intCast(@min(@max(g, zero), max)));
        b_out[i..][0..rct_lanes].* = @as(Samples, @intCast(@min(@max(b, zero), max)));
    }
    while (i < y.len) : (i += 1) {
        const g = (y[i] +% level_shift) -% floorQuarter(cb[i] +% cr[i]);
        const r = cr[i] +% g;
        const b = cb[i] +% g;
        r_out[i] = @intCast(std.math.clamp(r, 0, max_sample));
        g_out[i] = @intCast(std.math.clamp(g, 0, max_sample));
        b_out[i] = @intCast(std.math.clamp(b, 0, max_sample));
    }
}

const RctWindowJob = struct {
    sources: [3][]const i32,
    stride: usize,
    width: usize,
    outputs: [3][]u16,
    begin: usize,
    end: usize,
    level_shift: i32,
    max_sample: i32,

    fn work(job: *RctWindowJob) void {
        for (job.begin..job.end) |row| {
            const in = row * job.stride;
            const out = row * job.width;
            inverseRctRowSaturated(
                job.sources[0][in..][0..job.width],
                job.sources[1][in..][0..job.width],
                job.sources[2][in..][0..job.width],
                job.outputs[0][out..][0..job.width],
                job.outputs[1][out..][0..job.width],
                job.outputs[2][out..][0..job.width],
                job.level_shift,
                job.max_sample,
            );
        }
    }
};

/// `inverseRctPlanarSaturated` on a window: the `width` by `height` samples
/// that start each of the three `sources`, in rows `source_stride` apart,
/// into three planes of that extent. Row bands run on up to
/// `requested_threads` threads where there are samples enough.
pub fn inverseRctIntoPlanesSaturated(
    sources: []const []const i32,
    source_stride: usize,
    outputs: []const []u16,
    width: usize,
    height: usize,
    bit_depth: u8,
    requested_threads: usize,
) ColorError!void {
    if (sources.len != 3 or outputs.len != 3) return ColorError.InvalidImage;
    const level_shift = try dcLevelShift(bit_depth);
    const max_sample = try maxSample(bit_depth);
    const pixels = try windowPixels(source_stride, width, height);
    for (sources) |source| {
        if (source.len < windowReach(source_stride, width, height)) return ColorError.InvalidImage;
    }
    for (outputs) |output| {
        if (output.len != pixels) return ColorError.InvalidImage;
    }
    if (pixels == 0) return;
    var ranges: [max_inverse_color_workers][2]usize = undefined;
    const bands = rowBands(height, inverseColorThreadCount(pixels, requested_threads, max_inverse_rct_workers), &ranges);
    var jobs: [max_inverse_color_workers]RctWindowJob = undefined;
    for (jobs[0..bands], ranges[0..bands]) |*job, range| {
        job.* = .{
            .sources = sources[0..3].*,
            .stride = source_stride,
            .width = width,
            .outputs = outputs[0..3].*,
            .begin = range[0],
            .end = range[1],
            .level_shift = level_shift,
            .max_sample = max_sample,
        };
    }
    runColorJobs(RctWindowJob, jobs[0..bands], RctWindowJob.work);
}

/// The samples of a `width` by `height` window in rows `stride` apart.
fn windowPixels(stride: usize, width: usize, height: usize) ColorError!usize {
    if (stride < width) return ColorError.InvalidImage;
    _ = std.math.mul(usize, stride, height) catch return ColorError.InvalidImage;
    return width * height;
}

/// How far into its source such a window reaches.
fn windowReach(stride: usize, width: usize, height: usize) usize {
    return if (height == 0 or width == 0) 0 else (height - 1) * stride + width;
}

/// Splits `rows` into up to `thread_count` bands of whole rows; returns
/// their count.
fn rowBands(rows: usize, thread_count: usize, out: *[max_inverse_color_workers][2]usize) usize {
    const bands = @max(1, @min(@min(thread_count, max_inverse_color_workers), rows));
    var row: usize = 0;
    for (0..bands) |band| {
        const count = rows / bands + @intFromBool(band < rows % bands);
        out[band] = .{ row, row + count };
        row += count;
    }
    return bands;
}

/// mct = none: no inter-component decorrelation. Each component is coded
/// independently, so it carries only the ISO B.1.1 DC level shift
/// (2^(Ssiz-1)); component 0/1/2 land in planes 0/1/2 directly.
pub fn forwardNoTransform(allocator: std.mem.Allocator, rgb: image.RgbImage) !RctPlanes {
    if (rgb.width == 0 or rgb.height == 0) return ColorError.InvalidImage;
    const pixels = try std.math.mul(usize, rgb.width, rgb.height);
    const sample_count = try std.math.mul(usize, pixels, 3);
    if (rgb.samples.len != sample_count) return ColorError.InvalidImage;

    var out = try RctPlanes.init(allocator, rgb.width, rgb.height, rgb.bit_depth, 3);
    errdefer out.deinit();
    const c0 = out.planes[0];
    const c1 = out.planes[1];
    const c2 = out.planes[2];

    const level_shift = try dcLevelShift(rgb.bit_depth);
    var i: usize = 0;
    while (i < pixels) : (i += 1) {
        c0[i] = @as(i32, rgb.samples[i * 3]) - level_shift;
        c1[i] = @as(i32, rgb.samples[i * 3 + 1]) - level_shift;
        c2[i] = @as(i32, rgb.samples[i * 3 + 2]) - level_shift;
    }

    return out;
}

pub fn inverseNoTransform(allocator: std.mem.Allocator, planes: RctPlanes) !image.RgbImage {
    return inverseNoTransformImpl(allocator, planes, false);
}

/// `inverseNoTransform` that clamps a sample outside the component range
/// instead of refusing it, as `inverseRctSaturatedThreaded` does with RCT.
pub fn inverseNoTransformSaturated(allocator: std.mem.Allocator, planes: RctPlanes) !image.RgbImage {
    return inverseNoTransformImpl(allocator, planes, true);
}

fn inverseNoTransformImpl(allocator: std.mem.Allocator, planes: RctPlanes, comptime saturate: bool) !image.RgbImage {
    const pixels = try validatePixelPlanes(i32, planes, 3);
    const sample_count = try std.math.mul(usize, pixels, 3);
    const max_sample_value = try maxSample(planes.bit_depth);
    const level_shift = try dcLevelShift(planes.bit_depth);

    const samples = try allocator.alloc(u16, sample_count);
    errdefer allocator.free(samples);

    const plane0 = planes.planes[0][0..pixels];
    const plane1 = planes.planes[1][0..pixels];
    const plane2 = planes.planes[2][0..pixels];
    if (saturate) {
        // The decoder runs this on every untransformed RGB image, so it is
        // in the vector form of the inverse RCT.
        shiftedRowInterleaved(samples, plane0, plane1, plane2, max_sample_value, level_shift);
    } else {
        for (plane0, plane1, plane2, 0..) |value0, value1, value2, i| {
            const c0 = value0 + level_shift;
            const c1 = value1 + level_shift;
            const c2 = value2 + level_shift;
            if (c0 < 0 or c1 < 0 or c2 < 0 or
                c0 > max_sample_value or c1 > max_sample_value or c2 > max_sample_value)
            {
                return ColorError.SampleOutOfRange;
            }
            samples[i * 3] = @intCast(c0);
            samples[i * 3 + 1] = @intCast(c1);
            samples[i * 3 + 2] = @intCast(c2);
        }
    }

    return .{
        .allocator = allocator,
        .width = planes.width,
        .height = planes.height,
        .bit_depth = planes.bit_depth,
        .samples = samples,
    };
}

const rct_lanes = simd.i32_lanes;
const RctVector = @Vector(rct_lanes, i32);
const RctShiftVector = @Vector(rct_lanes, u5);
const rct_shift_1: RctShiftVector = @splat(1);
const rct_shift_2: RctShiftVector = @splat(2);
const ict_lanes = simd.i32_lanes;
const IctVector = @Vector(ict_lanes, f32);

fn forwardRctVector(samples: []const u16, y: []i32, cb: []i32, cr: []i32, pixels: usize, level_shift: i32) void {
    forwardRctRange(samples, y, cb, cr, 0, pixels, level_shift);
}

/// Forward RCT over the pixel range [`begin`, `end`). `begin` is a multiple
/// of `rct_lanes`; the scalar tail is emitted only when `end` is the real
/// pixel count. Each pixel is independent, so banding is byte-identical to a
/// single full pass.
fn forwardRctRange(samples: []const u16, y: []i32, cb: []i32, cr: []i32, begin: usize, end: usize, level_shift: i32) void {
    // ISO/IEC 15444-1 B.1.1 DC level shift: unsigned samples are shifted by
    // 2^(Ssiz-1) before the component transform. Cb/Cr are component
    // differences, so the shift cancels there; only Y needs it.
    const shift_vec: RctVector = @splat(level_shift);
    var i: usize = begin;
    while (i + rct_lanes <= end) : (i += rct_lanes) {
        const rgb = loadRgbVector(samples, i);
        const two_g = rgb.g << rct_shift_1;
        const y_vec = floorQuarterVector(rgb.r + two_g + rgb.b) - shift_vec;
        const cb_vec = rgb.b - rgb.g;
        const cr_vec = rgb.r - rgb.g;
        y[i..][0..rct_lanes].* = @as([rct_lanes]i32, y_vec);
        cb[i..][0..rct_lanes].* = @as([rct_lanes]i32, cb_vec);
        cr[i..][0..rct_lanes].* = @as([rct_lanes]i32, cr_vec);
    }

    while (i < end) : (i += 1) {
        const r = @as(i32, samples[i * 3]);
        const g = @as(i32, samples[i * 3 + 1]);
        const b = @as(i32, samples[i * 3 + 2]);
        y[i] = floorQuarter(r + 2 * g + b) - level_shift;
        cb[i] = b - g;
        cr[i] = r - g;
    }
}

fn inverseRctVector(samples: []u16, planes: RctPlanes, pixels: usize, max_sample: i32) !void {
    const level_shift = try dcLevelShift(planes.bit_depth);
    try inverseRctRange(samples, planes, 0, pixels, max_sample, level_shift);
}

fn inverseRctRange(samples: anytype, planes: RctPlanes, begin: usize, end: usize, max_sample: i32, level_shift: i32) !void {
    const zero: RctVector = @splat(0);
    const max: RctVector = @splat(max_sample);
    const shift_vec: RctVector = @splat(level_shift);
    const y_plane = planes.planes[0];
    const cb_plane = planes.planes[1];
    const cr_plane = planes.planes[2];

    var i: usize = begin;
    while (i + rct_lanes <= end) : (i += rct_lanes) {
        const y: RctVector = @as(RctVector, y_plane[i..][0..rct_lanes].*) + shift_vec;
        const cb: RctVector = cb_plane[i..][0..rct_lanes].*;
        const cr: RctVector = cr_plane[i..][0..rct_lanes].*;
        const g = y - floorQuarterVector(cb + cr);
        const r = cr + g;
        const b = cb + g;

        const out_of_range = (r < zero) | (g < zero) | (b < zero) |
            (r > max) | (g > max) | (b > max);
        if (@reduce(.Or, out_of_range)) return ColorError.SampleOutOfRange;

        storeRgbVector(samples, i, r, g, b);
    }

    while (i < end) : (i += 1) {
        const g = y_plane[i] + level_shift - floorQuarter(cb_plane[i] + cr_plane[i]);
        const r = cr_plane[i] + g;
        const b = cb_plane[i] + g;

        if (r < 0 or g < 0 or b < 0 or
            r > max_sample or g > max_sample or b > max_sample)
        {
            return ColorError.SampleOutOfRange;
        }

        samples[i * 3] = @intCast(r);
        samples[i * 3 + 1] = @intCast(g);
        samples[i * 3 + 2] = @intCast(b);
    }
}

// ---------------------------------------------------------------------------
// Parallel RCT: the color transform is per-pixel independent, so the pixel
// range splits cleanly across workers (bands aligned to rct_lanes, the last
// band taking the scalar tail). Output is byte-identical to the serial pass.
// Small phases (~3-5 ms at high thread counts) that were a serial tail once
// the DWT went full-core.
// ---------------------------------------------------------------------------

const max_rct_workers = 32;
// Inverse color is a short tail after T1. The integer RCT is memory-bound and
// peaks at eight workers on the i5-14500 (four on the earlier 8C/16T host);
// the float ICT and level shift do enough arithmetic per sample to keep
// gaining up to sixteen. Smaller images stay serial to avoid spawn cost.
const max_inverse_color_workers = 16;
const max_inverse_rct_workers = 8;
const min_inverse_color_pixels_per_worker = 64 * 1024;

const RctForwardJob = struct {
    samples: []const u16,
    y: []i32,
    cb: []i32,
    cr: []i32,
    begin: usize,
    end: usize,
    level_shift: i32,
};

fn rctForwardWorker(job: *RctForwardJob) void {
    forwardRctRange(job.samples, job.y, job.cb, job.cr, job.begin, job.end, job.level_shift);
}

/// Splits [0, pixels) into up to `thread_count` bands aligned to rct_lanes
/// (last band → pixels). Writes band [begin,end) pairs into `out` and returns
/// the count. A single scalar-only band is produced when there are no full
/// vector groups.
fn colorBands(pixels: usize, lanes: usize, thread_count: usize, out: *[max_rct_workers][2]usize) usize {
    const groups = pixels / lanes;
    if (groups == 0) {
        out[0] = .{ 0, pixels };
        return 1;
    }
    const bands = @max(1, @min(@min(thread_count, max_rct_workers), groups));
    const base = groups / bands;
    const extra = groups % bands;
    var group_start: usize = 0;
    var b: usize = 0;
    while (b < bands) : (b += 1) {
        const g = base + (if (b < extra) @as(usize, 1) else 0);
        const begin = group_start * lanes;
        const is_last = b == bands - 1;
        out[b] = .{ begin, if (is_last) pixels else (group_start + g) * lanes };
        group_start += g;
    }
    return bands;
}

fn inverseColorThreadCount(pixels: usize, requested_threads: usize, max_workers: usize) usize {
    const workers_for_size = if (pixels == 0)
        1
    else
        1 + (pixels - 1) / min_inverse_color_pixels_per_worker;
    return @max(1, @min(@min(requested_threads, max_workers), workers_for_size));
}

fn runColorJobs(
    comptime Job: type,
    jobs: []Job,
    comptime worker: fn (*Job) void,
) void {
    if (jobs.len == 1) {
        worker(&jobs[0]);
        return;
    }
    if (worker_pool.runJobs(Job, jobs, worker)) return;

    var threads: [max_inverse_color_workers - 1]std.Thread = undefined;
    var spawned: usize = 0;
    while (spawned < jobs.len - 1) : (spawned += 1) {
        threads[spawned] = std.Thread.spawn(.{}, worker, .{&jobs[spawned]}) catch break;
    }
    var remaining = spawned;
    while (remaining < jobs.len) : (remaining += 1) worker(&jobs[remaining]);
    for (threads[0..spawned]) |thread| thread.join();
}

fn RctInverseJob(comptime Sample: type) type {
    return struct {
        samples: []Sample,
        planes: RctPlanes,
        begin: usize,
        end: usize,
        max_sample: i32,
        level_shift: i32,
        result: ColorError!void = {},

        fn work(job: *@This()) void {
            job.result = inverseRctRange(job.samples, job.planes, job.begin, job.end, job.max_sample, job.level_shift);
        }
    };
}

/// Inverse RCT into interleaved `samples` (u16, or u8 for 8-bit planes).
fn inverseRctInto(comptime Sample: type, samples: []Sample, planes: RctPlanes, requested_threads: usize) !void {
    const pixels = try validatePixelPlanes(i32, planes, 3);
    if (samples.len != try std.math.mul(usize, pixels, 3)) return ColorError.InvalidImage;
    const max_sample = try maxSample(planes.bit_depth);
    if (max_sample > std.math.maxInt(Sample)) return ColorError.InvalidImage;
    const level_shift = try dcLevelShift(planes.bit_depth);

    var ranges: [max_rct_workers][2]usize = undefined;
    const band_count = colorBands(pixels, rct_lanes, inverseColorThreadCount(pixels, requested_threads, max_inverse_rct_workers), &ranges);
    const Job = RctInverseJob(Sample);
    var jobs: [max_inverse_color_workers]Job = undefined;
    for (0..band_count) |band| {
        jobs[band] = .{
            .samples = samples,
            .planes = planes,
            .begin = ranges[band][0],
            .end = ranges[band][1],
            .max_sample = max_sample,
            .level_shift = level_shift,
        };
    }
    runColorJobs(Job, jobs[0..band_count], Job.work);
    for (jobs[0..band_count]) |job| try job.result;
}

/// One band of `inverseRctThreadedInto8` (or, with `saturate`, of
/// `inverseRctSaturatedThreadedInto8`) on the calling thread: `y`, `cb` and
/// `cr` hold the band's samples and `out` receives its pixels.
pub fn inverseRctBandInto8(y: []i32, cb: []i32, cr: []i32, out: []u8, saturate: bool) ColorError!void {
    if (cb.len != y.len or cr.len != y.len or out.len != y.len * 3) return ColorError.InvalidImage;
    var slices = [3][]i32{ y, cb, cr };
    const planes = RctPlanes{
        .allocator = undefined,
        .width = y.len,
        .height = 1,
        .bit_depth = 8,
        .planes = &slices,
    };
    const max_sample = try maxSample(8);
    const level_shift = try dcLevelShift(8);
    if (saturate) {
        inverseRctSaturatedRange(out, planes, 0, y.len, max_sample, level_shift);
    } else {
        try inverseRctRange(out, planes, 0, y.len, max_sample, level_shift);
    }
}

/// `inverseRctThreaded` writing 8-bit planes' samples straight into `out`
/// (three bytes per pixel), with the same range check.
pub fn inverseRctThreadedInto8(planes: RctPlanes, out: []u8, requested_threads: usize) !void {
    return inverseRctInto(u8, out, planes, requested_threads);
}

pub fn inverseRctThreaded(
    allocator: std.mem.Allocator,
    planes: RctPlanes,
    requested_threads: usize,
) !image.RgbImage {
    const pixels = try validatePixelPlanes(i32, planes, 3);
    const sample_count = try std.math.mul(usize, pixels, 3);
    const samples = try allocator.alloc(u16, sample_count);
    errdefer allocator.free(samples);
    try inverseRctInto(u16, samples, planes, requested_threads);

    return .{
        .allocator = allocator,
        .width = planes.width,
        .height = planes.height,
        .bit_depth = planes.bit_depth,
        .samples = samples,
    };
}

/// `inverseRctRange` that clamps a sample outside the range instead of
/// refusing it, in the same vector form: the decoder runs this on every
/// reversible RGB image, so it must cost a valid stream no more than the
/// check did.
fn inverseRctSaturatedRange(samples: anytype, planes: RctPlanes, begin: usize, end: usize, max_sample: i32, level_shift: i32) void {
    inverseRctRowInterleaved(
        samples[begin * 3 .. end * 3],
        planes.planes[0][begin..end],
        planes.planes[1][begin..end],
        planes.planes[2][begin..end],
        max_sample,
        level_shift,
    );
}

/// The inverse RCT of a run of pixels into `samples`, three a pixel, each
/// clamped to the range. The sums wrap, in the lanes and after them alike,
/// so a pixel's samples do not depend on where in a run it lies.
fn inverseRctRowInterleaved(
    samples: anytype,
    y_row: []const i32,
    cb_row: []const i32,
    cr_row: []const i32,
    max_sample: i32,
    level_shift: i32,
) void {
    const zero: RctVector = @splat(0);
    const max: RctVector = @splat(max_sample);
    const shift_vec: RctVector = @splat(level_shift);
    var i: usize = 0;
    while (i + rct_lanes <= y_row.len) : (i += rct_lanes) {
        const y: RctVector = @as(RctVector, y_row[i..][0..rct_lanes].*) +% shift_vec;
        const cb: RctVector = cb_row[i..][0..rct_lanes].*;
        const cr: RctVector = cr_row[i..][0..rct_lanes].*;
        const g = y -% floorQuarterVector(cb +% cr);
        const r = cr +% g;
        const b = cb +% g;
        storeRgbVector(samples, i, @max(@min(r, max), zero), @max(@min(g, max), zero), @max(@min(b, max), zero));
    }
    for (i..y_row.len) |pixel| {
        const g = (y_row[pixel] +% level_shift) -% floorQuarter(cb_row[pixel] +% cr_row[pixel]);
        const r = cr_row[pixel] +% g;
        const b = cb_row[pixel] +% g;
        samples[pixel * 3] = @intCast(std.math.clamp(r, 0, max_sample));
        samples[pixel * 3 + 1] = @intCast(std.math.clamp(g, 0, max_sample));
        samples[pixel * 3 + 2] = @intCast(std.math.clamp(b, 0, max_sample));
    }
}

/// The level shift of a run of pixels of three untransformed components
/// into `samples`, as `inverseRctRowInterleaved`.
fn shiftedRowInterleaved(
    samples: anytype,
    row0: []const i32,
    row1: []const i32,
    row2: []const i32,
    max_sample: i32,
    level_shift: i32,
) void {
    const zero: RctVector = @splat(0);
    const max: RctVector = @splat(max_sample);
    const shift: RctVector = @splat(level_shift);
    var i: usize = 0;
    while (i + rct_lanes <= row0.len) : (i += rct_lanes) {
        const c0 = @as(RctVector, row0[i..][0..rct_lanes].*) +% shift;
        const c1 = @as(RctVector, row1[i..][0..rct_lanes].*) +% shift;
        const c2 = @as(RctVector, row2[i..][0..rct_lanes].*) +% shift;
        storeRgbVector(samples, i, @max(@min(c0, max), zero), @max(@min(c1, max), zero), @max(@min(c2, max), zero));
    }
    for (i..row0.len) |pixel| {
        samples[pixel * 3] = @intCast(std.math.clamp(row0[pixel] +% level_shift, 0, max_sample));
        samples[pixel * 3 + 1] = @intCast(std.math.clamp(row1[pixel] +% level_shift, 0, max_sample));
        samples[pixel * 3 + 2] = @intCast(std.math.clamp(row2[pixel] +% level_shift, 0, max_sample));
    }
}

fn SaturatedRctInverseJob(comptime Sample: type) type {
    return struct {
        samples: []Sample,
        planes: RctPlanes,
        begin: usize,
        end: usize,
        max_sample: i32,
        level_shift: i32,

        fn work(job: *@This()) void {
            inverseRctSaturatedRange(job.samples, job.planes, job.begin, job.end, job.max_sample, job.level_shift);
        }
    };
}

fn inverseRctSaturatedInto(comptime Sample: type, samples: []Sample, planes: RctPlanes, requested_threads: usize) !void {
    const pixels = try validatePixelPlanes(i32, planes, 3);
    if (samples.len != try std.math.mul(usize, pixels, 3)) return ColorError.InvalidImage;
    const max_sample = try maxSample(planes.bit_depth);
    if (max_sample > std.math.maxInt(Sample)) return ColorError.InvalidImage;
    const level_shift = try dcLevelShift(planes.bit_depth);

    var ranges: [max_rct_workers][2]usize = undefined;
    const band_count = colorBands(pixels, 1, inverseColorThreadCount(pixels, requested_threads, max_inverse_rct_workers), &ranges);
    const Job = SaturatedRctInverseJob(Sample);
    var jobs: [max_inverse_color_workers]Job = undefined;
    for (0..band_count) |band| {
        jobs[band] = .{
            .samples = samples,
            .planes = planes,
            .begin = ranges[band][0],
            .end = ranges[band][1],
            .max_sample = max_sample,
            .level_shift = level_shift,
        };
    }
    runColorJobs(Job, jobs[0..band_count], Job.work);
}

/// `inverseRctSaturatedThreaded` writing 8-bit planes' samples into `out`.
pub fn inverseRctSaturatedThreadedInto8(planes: RctPlanes, out: []u8, requested_threads: usize) !void {
    return inverseRctSaturatedInto(u8, out, planes, requested_threads);
}

/// Reduced-resolution RCT output may overshoot the unsigned component range
/// because omitted detail bands no longer cancel exactly. Apply the inverse
/// transform first, then saturate reconstructed RGB samples.
pub fn inverseRctSaturatedThreaded(
    allocator: std.mem.Allocator,
    planes: RctPlanes,
    requested_threads: usize,
) !image.RgbImage {
    const pixels = try validatePixelPlanes(i32, planes, 3);
    const sample_count = try std.math.mul(usize, pixels, 3);
    const samples = try allocator.alloc(u16, sample_count);
    errdefer allocator.free(samples);
    try inverseRctSaturatedInto(u16, samples, planes, requested_threads);

    return .{
        .allocator = allocator,
        .width = planes.width,
        .height = planes.height,
        .bit_depth = planes.bit_depth,
        .samples = samples,
    };
}

pub fn forwardRctThreaded(allocator: std.mem.Allocator, rgb: image.RgbImage, thread_count: usize) !RctPlanes {
    if (rgb.width == 0 or rgb.height == 0) return ColorError.InvalidImage;
    const pixels = try std.math.mul(usize, rgb.width, rgb.height);
    const sample_count = try std.math.mul(usize, pixels, 3);
    if (rgb.samples.len != sample_count) return ColorError.InvalidImage;

    var out = try RctPlanes.init(allocator, rgb.width, rgb.height, rgb.bit_depth, 3);
    errdefer out.deinit();
    const y = out.planes[0];
    const cb = out.planes[1];
    const cr = out.planes[2];

    const level_shift = try dcLevelShift(rgb.bit_depth);
    var ranges: [max_rct_workers][2]usize = undefined;
    const band_count = colorBands(pixels, rct_lanes, thread_count, &ranges);

    if (band_count <= 1) {
        forwardRctRange(rgb.samples, y, cb, cr, 0, pixels, level_shift);
    } else {
        var jobs: [max_rct_workers]RctForwardJob = undefined;
        for (0..band_count) |b| jobs[b] = .{ .samples = rgb.samples, .y = y, .cb = cb, .cr = cr, .begin = ranges[b][0], .end = ranges[b][1], .level_shift = level_shift };
        // The shared pool when it is free, threads of its own otherwise.
        if (worker_pool.runJobs(RctForwardJob, jobs[0..band_count], rctForwardWorker)) return out;
        var threads: [max_rct_workers]std.Thread = undefined;
        var spawned: usize = 0;
        while (spawned < band_count - 1) : (spawned += 1) {
            threads[spawned] = std.Thread.spawn(.{}, rctForwardWorker, .{&jobs[spawned]}) catch break;
        }
        var remaining = spawned;
        while (remaining < band_count) : (remaining += 1) rctForwardWorker(&jobs[remaining]);
        for (threads[0..spawned]) |thread| thread.join();
    }

    return out;
}

const RgbVector = struct {
    r: RctVector,
    g: RctVector,
    b: RctVector,
};

fn loadRgbVector(samples: []const u16, pixel_index: usize) RgbVector {
    // One load of the interleaved run, split by shuffles.
    const run: @Vector(3 * rct_lanes, u16) = samples[pixel_index * 3 ..][0 .. 3 * rct_lanes].*;
    return .{
        .r = @intCast(@shuffle(u16, run, undefined, channelMask(0))),
        .g = @intCast(@shuffle(u16, run, undefined, channelMask(1))),
        .b = @intCast(@shuffle(u16, run, undefined, channelMask(2))),
    };
}

fn channelMask(comptime channel: usize) @Vector(rct_lanes, i32) {
    var mask: [rct_lanes]i32 = undefined;
    for (&mask, 0..) |*index, lane| index.* = @intCast(3 * lane + channel);
    return mask;
}

fn storeRgbVector(samples: anytype, pixel_index: usize, r: RctVector, g: RctVector, b: RctVector) void {
    inline for (0..rct_lanes) |lane| {
        const base = (pixel_index + lane) * 3;
        samples[base] = @intCast(r[lane]);
        samples[base + 1] = @intCast(g[lane]);
        samples[base + 2] = @intCast(b[lane]);
    }
}

/// ISO/IEC 15444-1 G.3: irreversible component transform on DC level shifted
/// samples.
pub fn forwardIct(allocator: std.mem.Allocator, rgb: image.RgbImage) !IctPlanes {
    if (rgb.width == 0 or rgb.height == 0) return ColorError.InvalidImage;
    const pixels = try std.math.mul(usize, rgb.width, rgb.height);
    const sample_count = try std.math.mul(usize, pixels, 3);
    if (rgb.samples.len != sample_count) return ColorError.InvalidImage;
    const shift: f32 = @floatFromInt(try dcLevelShift(rgb.bit_depth));

    var out = try IctPlanes.init(allocator, rgb.width, rgb.height, rgb.bit_depth, 3);
    errdefer out.deinit();
    forwardIctVector(rgb.samples, out.planes[0], out.planes[1], out.planes[2], pixels, shift);
    return out;
}

const IctForwardJob = struct {
    samples: []const u16,
    y: []f32,
    cb: []f32,
    cr: []f32,
    begin: usize,
    end: usize,
    shift: f32,

    fn work(job: *IctForwardJob) void {
        const begin = job.begin;
        const end = job.end;
        forwardIctVector(job.samples[begin * 3 .. end * 3], job.y[begin..end], job.cb[begin..end], job.cr[begin..end], end - begin, job.shift);
    }
};

/// `forwardIct` over pixel bands on up to `thread_count` threads (the shared
/// pool when it is free). Each pixel's arithmetic is unchanged.
pub fn forwardIctThreaded(allocator: std.mem.Allocator, rgb: image.RgbImage, thread_count: usize) !IctPlanes {
    if (rgb.width == 0 or rgb.height == 0) return ColorError.InvalidImage;
    const pixels = try std.math.mul(usize, rgb.width, rgb.height);
    const sample_count = try std.math.mul(usize, pixels, 3);
    if (rgb.samples.len != sample_count) return ColorError.InvalidImage;
    const shift: f32 = @floatFromInt(try dcLevelShift(rgb.bit_depth));

    var out = try IctPlanes.init(allocator, rgb.width, rgb.height, rgb.bit_depth, 3);
    errdefer out.deinit();
    var ranges: [max_rct_workers][2]usize = undefined;
    const band_count = colorBands(pixels, ict_lanes, @min(thread_count, max_inverse_color_workers), &ranges);
    var jobs: [max_inverse_color_workers]IctForwardJob = undefined;
    for (0..band_count) |band| {
        jobs[band] = .{
            .samples = rgb.samples,
            .y = out.planes[0],
            .cb = out.planes[1],
            .cr = out.planes[2],
            .begin = ranges[band][0],
            .end = ranges[band][1],
            .shift = shift,
        };
    }
    runColorJobs(IctForwardJob, jobs[0..band_count], IctForwardJob.work);
    return out;
}

/// MCT=0 irreversible front end: convert each unsigned RGB component to the
/// floating-point, DC-level-shifted domain without inter-component mixing.
pub fn forwardNoTransformFloat(allocator: std.mem.Allocator, rgb: image.RgbImage) !IctPlanes {
    if (rgb.width == 0 or rgb.height == 0) return ColorError.InvalidImage;
    const pixels = try std.math.mul(usize, rgb.width, rgb.height);
    const sample_count = try std.math.mul(usize, pixels, 3);
    if (rgb.samples.len != sample_count) return ColorError.InvalidImage;
    const shift: f32 = @floatFromInt(try dcLevelShift(rgb.bit_depth));

    var out = try IctPlanes.init(allocator, rgb.width, rgb.height, rgb.bit_depth, 3);
    errdefer out.deinit();
    for (0..pixels) |pixel| {
        out.planes[0][pixel] = @as(f32, @floatFromInt(rgb.samples[pixel * 3])) - shift;
        out.planes[1][pixel] = @as(f32, @floatFromInt(rgb.samples[pixel * 3 + 1])) - shift;
        out.planes[2][pixel] = @as(f32, @floatFromInt(rgb.samples[pixel * 3 + 2])) - shift;
    }
    return out;
}

pub fn inverseIct(allocator: std.mem.Allocator, planes: IctPlanes) !image.RgbImage {
    const pixels = try validatePixelPlanes(f32, planes, 3);
    const sample_count = try std.math.mul(usize, pixels, 3);
    const max_sample = try maxSample(planes.bit_depth);
    const shift: f32 = @floatFromInt(try dcLevelShift(planes.bit_depth));

    const samples = try allocator.alloc(u16, sample_count);
    errdefer allocator.free(samples);

    inverseIctVector(samples, planes, pixels, shift, max_sample);

    return .{
        .allocator = allocator,
        .width = planes.width,
        .height = planes.height,
        .bit_depth = planes.bit_depth,
        .samples = samples,
    };
}

fn forwardIctVector(samples: []const u16, y: []f32, cb: []f32, cr: []f32, pixels: usize, shift: f32) void {
    const shift_vec: IctVector = @splat(shift);
    const y_r: IctVector = @splat(0.299);
    const y_g: IctVector = @splat(0.587);
    const y_b: IctVector = @splat(0.114);
    const cb_r: IctVector = @splat(-0.16875);
    const cb_g: IctVector = @splat(-0.331260);
    const cr_g: IctVector = @splat(0.41869);
    const cr_b: IctVector = @splat(0.08131);
    const half: IctVector = @splat(0.5);

    var i: usize = 0;
    while (i + ict_lanes <= pixels) : (i += ict_lanes) {
        const rgb = loadIctRgbVector(samples, i, shift_vec);
        y[i..][0..ict_lanes].* = @as([ict_lanes]f32, y_r * rgb.r + y_g * rgb.g + y_b * rgb.b);
        cb[i..][0..ict_lanes].* = @as([ict_lanes]f32, cb_r * rgb.r + cb_g * rgb.g + half * rgb.b);
        cr[i..][0..ict_lanes].* = @as([ict_lanes]f32, half * rgb.r - cr_g * rgb.g - cr_b * rgb.b);
    }

    while (i < pixels) : (i += 1) {
        const r = @as(f32, @floatFromInt(samples[i * 3])) - shift;
        const g = @as(f32, @floatFromInt(samples[i * 3 + 1])) - shift;
        const b = @as(f32, @floatFromInt(samples[i * 3 + 2])) - shift;
        y[i] = 0.299 * r + 0.587 * g + 0.114 * b;
        cb[i] = -0.16875 * r - 0.331260 * g + 0.5 * b;
        cr[i] = 0.5 * r - 0.41869 * g - 0.08131 * b;
    }
}

fn inverseIctVector(samples: []u16, planes: IctPlanes, pixels: usize, shift: f32, max_sample: i32) void {
    inverseIctRange(samples, planes, 0, pixels, shift, max_sample);
}

fn inverseIctRange(samples: anytype, planes: IctPlanes, begin: usize, end: usize, shift: f32, max_sample: i32) void {
    inverseIctRowInterleaved(
        samples[begin * 3 .. end * 3],
        planes.planes[0][begin..end],
        planes.planes[1][begin..end],
        planes.planes[2][begin..end],
        shift,
        max_sample,
    );
}

/// The inverse ICT of a run of pixels into `samples`, three a pixel. The
/// lanes round and clamp as the samples after them do
/// (`clampToSampleVector`), so a pixel's samples do not depend on where in
/// a run it lies.
fn inverseIctRowInterleaved(
    samples: anytype,
    y_row: []const f32,
    cb_row: []const f32,
    cr_row: []const f32,
    shift: f32,
    max_sample: i32,
) void {
    const shift_vec: IctVector = @splat(shift);
    const cr_to_r: IctVector = @splat(1.402);
    const cb_to_g: IctVector = @splat(0.34413);
    const cr_to_g: IctVector = @splat(0.71414);
    const cb_to_b: IctVector = @splat(1.772);

    var i: usize = 0;
    while (i + ict_lanes <= y_row.len) : (i += ict_lanes) {
        const y_vec: IctVector = y_row[i..][0..ict_lanes].*;
        const cb_vec: IctVector = cb_row[i..][0..ict_lanes].*;
        const cr_vec: IctVector = cr_row[i..][0..ict_lanes].*;
        const r = y_vec + cr_to_r * cr_vec + shift_vec;
        const g = y_vec - cb_to_g * cb_vec - cr_to_g * cr_vec + shift_vec;
        const b = y_vec + cb_to_b * cb_vec + shift_vec;
        storeIctRgbVector(samples, i, r, g, b, max_sample);
    }

    while (i < y_row.len) : (i += 1) {
        const y = y_row[i];
        const cb = cb_row[i];
        const cr = cr_row[i];
        const r = y + 1.402 * cr;
        const g = y - 0.34413 * cb - 0.71414 * cr;
        const b = y + 1.772 * cb;
        samples[i * 3] = @intCast(clampToSample(r + shift, max_sample));
        samples[i * 3 + 1] = @intCast(clampToSample(g + shift, max_sample));
        samples[i * 3 + 2] = @intCast(clampToSample(b + shift, max_sample));
    }
}

/// Inverse ICT from three reconstructed f32 planes (row stride `source_stride`,
/// only the top-left `width` x `height` window is valid) into three planar u16
/// outputs, with the rounding and clamping of the interleaved inverse. The
/// colour components must share a bit depth: the ICT is defined over one
/// sample range (ISO G.3).
pub fn inverseIctIntoPlanes(
    sources: []const []const f32,
    source_stride: usize,
    outputs: [][]u16,
    width: usize,
    height: usize,
    bit_depths: []const u8,
) !void {
    if (sources.len != 3 or outputs.len != 3 or bit_depths.len != 3) return ColorError.InvalidImage;
    if (bit_depths[1] != bit_depths[0] or bit_depths[2] != bit_depths[0]) return ColorError.InvalidImage;
    const max_sample = try maxSample(bit_depths[0]);
    const shift: f32 = @floatFromInt(try dcLevelShift(bit_depths[0]));
    const pixels = try std.math.mul(usize, width, height);
    const needed = if (height == 0) 0 else (height - 1) * source_stride + width;
    for (sources) |source| {
        if (source.len < needed) return ColorError.InvalidImage;
    }
    for (outputs) |output| {
        if (output.len != pixels) return ColorError.InvalidImage;
    }
    const shift_lanes: IctVector = @splat(shift);
    for (0..height) |row| {
        const in = row * source_stride;
        const out = row * width;
        var column: usize = 0;
        // The sums in the order of the scalar ones, so every lane is the
        // scalar's value.
        while (column + ict_lanes <= width) : (column += ict_lanes) {
            const y: IctVector = sources[0][in + column ..][0..ict_lanes].*;
            const cb: IctVector = sources[1][in + column ..][0..ict_lanes].*;
            const cr: IctVector = sources[2][in + column ..][0..ict_lanes].*;
            outputs[0][out + column ..][0..ict_lanes].* = clampToSampleVector(
                y + @as(IctVector, @splat(1.402)) * cr + shift_lanes,
                max_sample,
            );
            outputs[1][out + column ..][0..ict_lanes].* = clampToSampleVector(
                y - @as(IctVector, @splat(0.34413)) * cb - @as(IctVector, @splat(0.71414)) * cr + shift_lanes,
                max_sample,
            );
            outputs[2][out + column ..][0..ict_lanes].* = clampToSampleVector(
                y + @as(IctVector, @splat(1.772)) * cb + shift_lanes,
                max_sample,
            );
        }
        while (column < width) : (column += 1) {
            const y = sources[0][in + column];
            const cb = sources[1][in + column];
            const cr = sources[2][in + column];
            outputs[0][out + column] = clampToSample(y + 1.402 * cr + shift, max_sample);
            outputs[1][out + column] = clampToSample(y - 0.34413 * cb - 0.71414 * cr + shift, max_sample);
            outputs[2][out + column] = clampToSample(y + 1.772 * cb + shift, max_sample);
        }
    }
}

fn IctInverseJob(comptime Sample: type) type {
    return struct {
        samples: []Sample,
        planes: IctPlanes,
        begin: usize,
        end: usize,
        shift: f32,
        max_sample: i32,

        fn work(job: *@This()) void {
            inverseIctRange(job.samples, job.planes, job.begin, job.end, job.shift, job.max_sample);
        }
    };
}

fn inverseIctInto(comptime Sample: type, samples: []Sample, planes: IctPlanes, requested_threads: usize) !void {
    const pixels = try validatePixelPlanes(f32, planes, 3);
    if (samples.len != try std.math.mul(usize, pixels, 3)) return ColorError.InvalidImage;
    const max_sample = try maxSample(planes.bit_depth);
    if (max_sample > std.math.maxInt(Sample)) return ColorError.InvalidImage;
    const shift: f32 = @floatFromInt(try dcLevelShift(planes.bit_depth));

    var ranges: [max_rct_workers][2]usize = undefined;
    const band_count = colorBands(pixels, ict_lanes, inverseColorThreadCount(pixels, requested_threads, max_inverse_color_workers), &ranges);
    const Job = IctInverseJob(Sample);
    var jobs: [max_inverse_color_workers]Job = undefined;
    for (0..band_count) |band| {
        jobs[band] = .{
            .samples = samples,
            .planes = planes,
            .begin = ranges[band][0],
            .end = ranges[band][1],
            .shift = shift,
            .max_sample = max_sample,
        };
    }
    runColorJobs(Job, jobs[0..band_count], Job.work);
}

/// `inverseIctThreaded` writing 8-bit planes' samples into `out`.
pub fn inverseIctThreadedInto8(planes: IctPlanes, out: []u8, requested_threads: usize) !void {
    return inverseIctInto(u8, out, planes, requested_threads);
}

/// One band of `inverseIctThreadedInto8` on the calling thread: `y`, `cb` and
/// `cr` hold the band's samples and `out` receives its pixels.
pub fn inverseIctBandInto8(y: []const f32, cb: []const f32, cr: []const f32, out: []u8) ColorError!void {
    return inverseIctBandInto(u8, y, cb, cr, 8, out);
}

/// One band of `inverseIctThreaded` (`Sample` u16) or
/// `inverseIctThreadedInto8` (u8, `bit_depth` 8) on the calling thread.
pub fn inverseIctBandInto(comptime Sample: type, y: []const f32, cb: []const f32, cr: []const f32, bit_depth: u8, out: []Sample) ColorError!void {
    if (cb.len != y.len or cr.len != y.len or out.len != y.len * 3) return ColorError.InvalidImage;
    if (Sample == u8 and bit_depth > 8) return ColorError.InvalidImage;
    // The range kernel only reads the planes.
    var slices = [3][]f32{ @constCast(y), @constCast(cb), @constCast(cr) };
    const planes = IctPlanes{
        .allocator = undefined,
        .width = y.len,
        .height = 1,
        .bit_depth = bit_depth,
        .planes = &slices,
    };
    const shift: f32 = @floatFromInt(try dcLevelShift(bit_depth));
    inverseIctRange(out, planes, 0, y.len, shift, try maxSample(bit_depth));
}

/// One band of `inverseNoTransformFloatThreaded` on the calling thread:
/// `r`, `g` and `b` hold the band's samples and `out` receives its pixels.
pub fn inverseNoTransformFloatBand(r: []const f32, g: []const f32, b: []const f32, bit_depth: u8, out: []u16) ColorError!void {
    if (g.len != r.len or b.len != r.len or out.len != r.len * 3) return ColorError.InvalidImage;
    var slices = [3][]f32{ @constCast(r), @constCast(g), @constCast(b) };
    const planes = IctPlanes{
        .allocator = undefined,
        .width = r.len,
        .height = 1,
        .bit_depth = bit_depth,
        .planes = &slices,
    };
    const shift: f32 = @floatFromInt(try dcLevelShift(bit_depth));
    inverseNoTransformFloatRange(out, planes, 0, r.len, shift, try maxSample(bit_depth));
}

pub fn inverseIctThreaded(
    allocator: std.mem.Allocator,
    planes: IctPlanes,
    requested_threads: usize,
) !image.RgbImage {
    const pixels = try validatePixelPlanes(f32, planes, 3);
    const sample_count = try std.math.mul(usize, pixels, 3);
    const samples = try allocator.alloc(u16, sample_count);
    errdefer allocator.free(samples);
    try inverseIctInto(u16, samples, planes, requested_threads);

    return .{
        .allocator = allocator,
        .width = planes.width,
        .height = planes.height,
        .bit_depth = planes.bit_depth,
        .samples = samples,
    };
}

fn inverseNoTransformFloatRange(samples: []u16, planes: IctPlanes, begin: usize, end: usize, shift: f32, max_sample: i32) void {
    floatRowInterleaved(
        samples[begin * 3 .. end * 3],
        planes.planes[0][begin..end],
        planes.planes[1][begin..end],
        planes.planes[2][begin..end],
        shift,
        max_sample,
    );
}

/// The level shift of a run of pixels of three untransformed components
/// into `samples`, rounded and clamped as `inverseIctRowInterleaved` does.
fn floatRowInterleaved(
    samples: []u16,
    row0: []const f32,
    row1: []const f32,
    row2: []const f32,
    shift: f32,
    max_sample: i32,
) void {
    const shift_vec: IctVector = @splat(shift);
    var i: usize = 0;
    while (i + ict_lanes <= row0.len) : (i += ict_lanes) {
        const c0 = @as(IctVector, row0[i..][0..ict_lanes].*) + shift_vec;
        const c1 = @as(IctVector, row1[i..][0..ict_lanes].*) + shift_vec;
        const c2 = @as(IctVector, row2[i..][0..ict_lanes].*) + shift_vec;
        storeIctRgbVector(samples, i, c0, c1, c2, max_sample);
    }
    for (i..row0.len) |pixel| {
        samples[pixel * 3] = clampToSample(row0[pixel] + shift, max_sample);
        samples[pixel * 3 + 1] = clampToSample(row1[pixel] + shift, max_sample);
        samples[pixel * 3 + 2] = clampToSample(row2[pixel] + shift, max_sample);
    }
}

const NoTransformFloatInverseJob = struct {
    samples: []u16,
    planes: IctPlanes,
    begin: usize,
    end: usize,
    shift: f32,
    max_sample: i32,
};

fn noTransformFloatInverseWorker(job: *NoTransformFloatInverseJob) void {
    inverseNoTransformFloatRange(job.samples, job.planes, job.begin, job.end, job.shift, job.max_sample);
}

/// MCT=0 irreversible back end. The reconstruction rule is the same checked
/// nearest-integer rounding and precision saturation used by inverse ICT.
pub fn inverseNoTransformFloatThreaded(
    allocator: std.mem.Allocator,
    planes: IctPlanes,
    requested_threads: usize,
) !image.RgbImage {
    const pixels = try validatePixelPlanes(f32, planes, 3);
    const sample_count = try std.math.mul(usize, pixels, 3);
    const max_sample = try maxSample(planes.bit_depth);
    const shift: f32 = @floatFromInt(try dcLevelShift(planes.bit_depth));
    const samples = try allocator.alloc(u16, sample_count);
    errdefer allocator.free(samples);

    var ranges: [max_rct_workers][2]usize = undefined;
    const band_count = colorBands(pixels, 1, inverseColorThreadCount(pixels, requested_threads, max_inverse_color_workers), &ranges);
    var jobs: [max_inverse_color_workers]NoTransformFloatInverseJob = undefined;
    for (0..band_count) |band| {
        jobs[band] = .{
            .samples = samples,
            .planes = planes,
            .begin = ranges[band][0],
            .end = ranges[band][1],
            .shift = shift,
            .max_sample = max_sample,
        };
    }
    runColorJobs(NoTransformFloatInverseJob, jobs[0..band_count], noTransformFloatInverseWorker);

    return .{
        .allocator = allocator,
        .width = planes.width,
        .height = planes.height,
        .bit_depth = planes.bit_depth,
        .samples = samples,
    };
}

const IctRgbVector = struct {
    r: IctVector,
    g: IctVector,
    b: IctVector,
};

fn loadIctRgbVector(samples: []const u16, pixel_index: usize, shift: IctVector) IctRgbVector {
    var r: IctVector = @splat(0);
    var g: IctVector = @splat(0);
    var b: IctVector = @splat(0);
    inline for (0..ict_lanes) |lane| {
        const base = (pixel_index + lane) * 3;
        r[lane] = @as(f32, @floatFromInt(samples[base]));
        g[lane] = @as(f32, @floatFromInt(samples[base + 1]));
        b[lane] = @as(f32, @floatFromInt(samples[base + 2]));
    }
    return .{ .r = r - shift, .g = g - shift, .b = b - shift };
}

fn storeIctRgbVector(samples: anytype, pixel_index: usize, r: IctVector, g: IctVector, b: IctVector, max_sample: i32) void {
    const red = clampToSampleVector(r, max_sample);
    const green = clampToSampleVector(g, max_sample);
    const blue = clampToSampleVector(b, max_sample);
    if (@typeInfo(@TypeOf(samples)).pointer.child == u8) {
        // 8-bit samples: one pixel per u32 lane (red in the low byte), then
        // one byte shuffle drops each lane's top byte for a single store.
        const Lanes = @Vector(ict_lanes, u32);
        const pixels = @as(Lanes, red) | (@as(Lanes, green) << @splat(8)) | (@as(Lanes, blue) << @splat(16));
        const bytes: @Vector(ict_lanes * 4, u8) = @bitCast(pixels);
        samples[pixel_index * 3 ..][0 .. ict_lanes * 3].* = @shuffle(u8, bytes, undefined, rgb8_from_lanes);
        return;
    }
    inline for (0..ict_lanes) |lane| {
        const base = (pixel_index + lane) * 3;
        samples[base] = @intCast(red[lane]);
        samples[base + 1] = @intCast(green[lane]);
        samples[base + 2] = @intCast(blue[lane]);
    }
}

/// The bytes of `ict_lanes` pixels packed one per u32 lane, red first.
const rgb8_from_lanes = blk: {
    var mask: [ict_lanes * 3]i32 = undefined;
    for (0..ict_lanes) |pixel| {
        for (0..3) |channel| mask[pixel * 3 + channel] = pixel * 4 + channel;
    }
    break :blk mask;
};

/// `clampToSample` lane by lane: clamped to [0, max] first (NaN to 0
/// through `@max`), where `@round` (half away from zero) is the truncation
/// plus one where the dropped fraction is at least a half. Rounding before
/// the clamp gives the same result for every f32 (checked over all 2^32
/// inputs for maxima 1 to 65535): a value below 0 rounds to at most 0 and a
/// value above the integer maximum to at least it.
fn clampToSampleVector(value: IctVector, max_sample: i32) @Vector(ict_lanes, u16) {
    const zero: IctVector = @splat(0);
    const clamped = @min(@max(value, zero), @as(IctVector, @splat(@floatFromInt(max_sample))));
    const truncated = @trunc(clamped);
    const up = (clamped - truncated) >= @as(IctVector, @splat(0.5));
    return @intFromFloat(truncated + @select(f32, up, @as(IctVector, @splat(1)), zero));
}

/// A row of one component's reconstructed samples to `bit_depth`-bit
/// samples: the level shift added, then rounded half away from zero and
/// clamped to the range, NaN to 0 (`clampToSample`, eight lanes at a time).
pub fn floatRowToSamples(row: []const f32, bit_depth: u8, out: []u16) ColorError!void {
    if (out.len != row.len) return ColorError.InvalidImage;
    floatRow(row, out, try dcLevelShift(bit_depth), try maxSample(bit_depth));
}

fn floatRow(row: []const f32, out: []u16, level_shift: i32, max_sample: i32) void {
    const shift: f32 = @floatFromInt(level_shift);
    var index: usize = 0;
    while (index + ict_lanes <= row.len) : (index += ict_lanes) {
        const value: IctVector = row[index..][0..ict_lanes].*;
        out[index..][0..ict_lanes].* = clampToSampleVector(value + @as(IctVector, @splat(shift)), max_sample);
    }
    while (index < row.len) : (index += 1) out[index] = clampToSample(row[index] + shift, max_sample);
}

/// A row of one component's reconstructed integer samples to
/// `bit_depth`-bit samples: the level shift added, then clamped to the
/// range, `rct_lanes` samples at a time. The sum wraps.
pub fn shiftedRowToSamples(row: []const i32, bit_depth: u8, out: []u16) ColorError!void {
    if (out.len != row.len) return ColorError.InvalidImage;
    shiftedRow(row, out, try dcLevelShift(bit_depth), try maxSample(bit_depth));
}

fn shiftedRow(row: []const i32, out: []u16, level_shift: i32, max_sample: i32) void {
    const zero: RctVector = @splat(0);
    const max: RctVector = @splat(max_sample);
    const shift: RctVector = @splat(level_shift);
    var index: usize = 0;
    while (index + rct_lanes <= row.len) : (index += rct_lanes) {
        const value: RctVector = row[index..][0..rct_lanes].*;
        out[index..][0..rct_lanes].* = @as(@Vector(rct_lanes, u16), @intCast(@min(@max(value +% shift, zero), max)));
    }
    while (index < row.len) : (index += 1) {
        out[index] = @intCast(std.math.clamp(row[index] +% level_shift, 0, max_sample));
    }
}

fn SampleWindowJob(comptime Source: type) type {
    return struct {
        source: []const Source,
        stride: usize,
        width: usize,
        out: []u16,
        begin: usize,
        end: usize,
        level_shift: i32,
        max_sample: i32,

        fn work(job: *@This()) void {
            for (job.begin..job.end) |row| {
                const in = job.source[row * job.stride ..][0..job.width];
                const out = job.out[row * job.width ..][0..job.width];
                if (Source == i32) {
                    shiftedRow(in, out, job.level_shift, job.max_sample);
                } else {
                    floatRow(in, out, job.level_shift, job.max_sample);
                }
            }
        }
    };
}

fn windowToSamples(
    comptime Source: type,
    source: []const Source,
    stride: usize,
    width: usize,
    height: usize,
    bit_depth: u8,
    out: []u16,
    requested_threads: usize,
) ColorError!void {
    const level_shift = try dcLevelShift(bit_depth);
    const max_sample = try maxSample(bit_depth);
    const pixels = try windowPixels(stride, width, height);
    if (out.len != pixels or source.len < windowReach(stride, width, height)) return ColorError.InvalidImage;
    if (pixels == 0) return;
    // The integer shift is bound by memory, as the RCT is.
    const most = if (Source == i32) max_inverse_rct_workers else max_inverse_color_workers;
    var ranges: [max_inverse_color_workers][2]usize = undefined;
    const bands = rowBands(height, inverseColorThreadCount(pixels, requested_threads, most), &ranges);
    const Job = SampleWindowJob(Source);
    var jobs: [max_inverse_color_workers]Job = undefined;
    for (jobs[0..bands], ranges[0..bands]) |*job, range| {
        job.* = .{
            .source = source,
            .stride = stride,
            .width = width,
            .out = out,
            .begin = range[0],
            .end = range[1],
            .level_shift = level_shift,
            .max_sample = max_sample,
        };
    }
    runColorJobs(Job, jobs[0..bands], Job.work);
}

/// `shiftedRowToSamples` for the `width` by `height` samples that start
/// `source`, in rows `stride` apart, into `out` row after row. Row bands
/// run on up to `requested_threads` threads where there are samples enough.
pub fn shiftedWindowToSamples(
    source: []const i32,
    stride: usize,
    width: usize,
    height: usize,
    bit_depth: u8,
    out: []u16,
    requested_threads: usize,
) ColorError!void {
    return windowToSamples(i32, source, stride, width, height, bit_depth, out, requested_threads);
}

/// `floatRowToSamples` for a window, as `shiftedWindowToSamples`.
pub fn floatWindowToSamples(
    source: []const f32,
    stride: usize,
    width: usize,
    height: usize,
    bit_depth: u8,
    out: []u16,
    requested_threads: usize,
) ColorError!void {
    return windowToSamples(f32, source, stride, width, height, bit_depth, out, requested_threads);
}

fn PixelWindowJob(comptime Source: type) type {
    return struct {
        sources: [3][]const Source,
        stride: usize,
        width: usize,
        out: []u16,
        begin: usize,
        end: usize,
        transform: bool,
        level_shift: i32,
        max_sample: i32,

        fn work(job: *@This()) void {
            for (job.begin..job.end) |row| {
                const in = row * job.stride;
                const row0 = job.sources[0][in..][0..job.width];
                const row1 = job.sources[1][in..][0..job.width];
                const row2 = job.sources[2][in..][0..job.width];
                const out = job.out[row * job.width * 3 ..][0 .. job.width * 3];
                if (Source == i32) {
                    if (job.transform) {
                        inverseRctRowInterleaved(out, row0, row1, row2, job.max_sample, job.level_shift);
                    } else {
                        shiftedRowInterleaved(out, row0, row1, row2, job.max_sample, job.level_shift);
                    }
                } else {
                    const shift: f32 = @floatFromInt(job.level_shift);
                    if (job.transform) {
                        inverseIctRowInterleaved(out, row0, row1, row2, shift, job.max_sample);
                    } else {
                        floatRowInterleaved(out, row0, row1, row2, shift, job.max_sample);
                    }
                }
            }
        }
    };
}

/// The `width` by `height` pixels that start the three `sources`, in rows
/// `stride` apart, into `out`, three samples a pixel and row after row:
/// through the inverse component transform of `Source` with `transform`,
/// else each component by its level shift.
fn windowToPixels(
    comptime Source: type,
    sources: []const []const Source,
    stride: usize,
    width: usize,
    height: usize,
    bit_depth: u8,
    transform: bool,
    out: []u16,
    requested_threads: usize,
) ColorError!void {
    if (sources.len != 3) return ColorError.InvalidImage;
    const level_shift = try dcLevelShift(bit_depth);
    const max_sample = try maxSample(bit_depth);
    const pixels = try windowPixels(stride, width, height);
    if (out.len != (std.math.mul(usize, pixels, 3) catch return ColorError.InvalidImage)) return ColorError.InvalidImage;
    for (sources) |source| {
        if (source.len < windowReach(stride, width, height)) return ColorError.InvalidImage;
    }
    if (pixels == 0) return;
    // The integer forms are bound by memory.
    const most = if (Source == i32) max_inverse_rct_workers else max_inverse_color_workers;
    var ranges: [max_inverse_color_workers][2]usize = undefined;
    const bands = rowBands(height, inverseColorThreadCount(pixels, requested_threads, most), &ranges);
    const Job = PixelWindowJob(Source);
    var jobs: [max_inverse_color_workers]Job = undefined;
    for (jobs[0..bands], ranges[0..bands]) |*job, range| {
        job.* = .{
            .sources = sources[0..3].*,
            .stride = stride,
            .width = width,
            .out = out,
            .begin = range[0],
            .end = range[1],
            .transform = transform,
            .level_shift = level_shift,
            .max_sample = max_sample,
        };
    }
    runColorJobs(Job, jobs[0..bands], Job.work);
}

/// `inverseRctSaturatedThreaded` on a window: the `width` by `height`
/// pixels that start each of the three `sources`, in rows `source_stride`
/// apart, into `out`, three samples a pixel. Row bands run on up to
/// `requested_threads` threads where there are samples enough.
pub fn inverseRctWindowSaturated(
    sources: []const []const i32,
    source_stride: usize,
    width: usize,
    height: usize,
    bit_depth: u8,
    out: []u16,
    requested_threads: usize,
) ColorError!void {
    return windowToPixels(i32, sources, source_stride, width, height, bit_depth, true, out, requested_threads);
}

/// `inverseNoTransformSaturated` on a window, as `inverseRctWindowSaturated`.
pub fn inverseNoTransformWindowSaturated(
    sources: []const []const i32,
    source_stride: usize,
    width: usize,
    height: usize,
    bit_depth: u8,
    out: []u16,
    requested_threads: usize,
) ColorError!void {
    return windowToPixels(i32, sources, source_stride, width, height, bit_depth, false, out, requested_threads);
}

/// `inverseIctThreaded` on a window, as `inverseRctWindowSaturated`.
pub fn inverseIctWindow(
    sources: []const []const f32,
    source_stride: usize,
    width: usize,
    height: usize,
    bit_depth: u8,
    out: []u16,
    requested_threads: usize,
) ColorError!void {
    return windowToPixels(f32, sources, source_stride, width, height, bit_depth, true, out, requested_threads);
}

/// `inverseNoTransformFloatThreaded` on a window, as
/// `inverseRctWindowSaturated`.
pub fn inverseNoTransformFloatWindow(
    sources: []const []const f32,
    source_stride: usize,
    width: usize,
    height: usize,
    bit_depth: u8,
    out: []u16,
    requested_threads: usize,
) ColorError!void {
    return windowToPixels(f32, sources, source_stride, width, height, bit_depth, false, out, requested_threads);
}

fn clampToSample(value: f32, max_sample: i32) u16 {
    if (std.math.isNan(value)) return 0;
    const max_f: f32 = @floatFromInt(max_sample);
    const clamped = std.math.clamp(@round(value), 0.0, max_f);
    return @intFromFloat(clamped);
}

test "vector sample clamp matches the scalar one" {
    var prng = std.Random.DefaultPrng.init(0x2000_1c7);
    const random = prng.random();
    const specials = [_]f32{ 0, -0.0, 0.5, -0.5, 1.5, 2.5, -2.5, 0.49999997, -0.49999997, 254.5, 255.5, 255.49998, 65535.5, 1e9, -1e9, std.math.inf(f32), -std.math.inf(f32), std.math.nan(f32), 8388607.5, 8388608.0, 16777216.0 };
    for (0..20000) |round| {
        var values: IctVector = undefined;
        inline for (0..ict_lanes) |lane| {
            values[lane] = switch ((round + lane) % 4) {
                0 => specials[random.uintLessThan(usize, specials.len)],
                1 => @as(f32, @floatFromInt(random.intRangeAtMost(i32, -300, 70000))) + 0.5,
                else => (random.float(f32) - 0.25) * 70000,
            };
        }
        for ([_]i32{ 255, 4095, 65535 }) |max_sample| {
            const vector = clampToSampleVector(values, max_sample);
            inline for (0..ict_lanes) |lane| {
                try std.testing.expectEqual(clampToSample(values[lane], max_sample), vector[lane]);
            }
        }
    }
}

test "windows of samples in lanes and row bands match the scalar forms" {
    const allocator = std.testing.allocator;
    var prng = std.Random.DefaultPrng.init(0x2000_5417);
    const random = prng.random();
    const extremes = [_]i32{ std.math.maxInt(i32), std.math.minInt(i32), -1, 0, 1, 65535, 65536, -65536 };
    const floats = [_]f32{ 0, -0.0, 0.5, -0.5, 254.5, 255.5, 65535.5, 1e9, -1e9, std.math.inf(f32), -std.math.inf(f32), std.math.nan(f32) };
    for (0..400) |round| {
        const bit_depth: u8 = random.intRangeAtMost(u8, 1, 16);
        const max_sample = try maxSample(bit_depth);
        const level_shift = try dcLevelShift(bit_depth);
        // Small windows and, now and then, one that several threads share.
        const large = round % 50 == 49;
        const width = if (large) random.intRangeAtMost(usize, 300, 520) else random.intRangeAtMost(usize, 1, 70);
        const height = if (large) random.intRangeAtMost(usize, 300, 520) else random.intRangeAtMost(usize, 1, 40);
        const stride = width + random.uintLessThan(usize, 9);
        const offset = random.uintLessThan(usize, 2 * stride + 1);
        const threads = if (large) random.intRangeAtMost(usize, 1, 6) else 1;
        const length = offset + (height - 1) * stride + width;

        var integers: [3][]i32 = undefined;
        var reals: [3][]f32 = undefined;
        var planes: [3][]u16 = undefined;
        for (&integers, &reals, &planes) |*plane, *real, *out| {
            plane.* = try allocator.alloc(i32, length);
            real.* = try allocator.alloc(f32, length);
            out.* = try allocator.alloc(u16, width * height);
        }
        defer for (integers, reals, planes) |plane, real, out| {
            allocator.free(plane);
            allocator.free(real);
            allocator.free(out);
        };
        const span = @as(i32, max_sample) + 40;
        for (integers, reals) |plane, real| {
            for (plane, real) |*value, *float| {
                value.* = switch (random.uintLessThan(u8, 40)) {
                    0 => extremes[random.uintLessThan(usize, extremes.len)],
                    else => random.intRangeAtMost(i32, -span, span),
                };
                float.* = switch (random.uintLessThan(u8, 40)) {
                    0 => floats[random.uintLessThan(usize, floats.len)],
                    1 => @as(f32, @floatFromInt(random.intRangeAtMost(i32, -span, span))) + 0.5,
                    else => (random.float(f32) - 0.5) * @as(f32, @floatFromInt(2 * span)),
                };
            }
        }

        try shiftedWindowToSamples(integers[0][offset..], stride, width, height, bit_depth, planes[0], threads);
        for (0..height) |row| {
            for (0..width) |column| {
                const value = integers[0][offset + row * stride + column] +% level_shift;
                try std.testing.expectEqual(@as(u16, @intCast(std.math.clamp(value, 0, max_sample))), planes[0][row * width + column]);
            }
        }

        try floatWindowToSamples(reals[0][offset..], stride, width, height, bit_depth, planes[0], threads);
        for (0..height) |row| {
            for (0..width) |column| {
                const value = reals[0][offset + row * stride + column] + @as(f32, @floatFromInt(level_shift));
                try std.testing.expectEqual(clampToSample(value, max_sample), planes[0][row * width + column]);
            }
        }

        const sources = [3][]const i32{ integers[0][offset..], integers[1][offset..], integers[2][offset..] };
        try inverseRctIntoPlanesSaturated(&sources, stride, &planes, width, height, bit_depth, threads);
        for (0..height) |row| {
            for (0..width) |column| {
                const at = row * stride + column;
                const g = (sources[0][at] +% level_shift) -% floorQuarter(sources[1][at] +% sources[2][at]);
                const expected = [3]i32{ sources[2][at] +% g, g, sources[1][at] +% g };
                for (expected, planes) |value, plane| {
                    try std.testing.expectEqual(@as(u16, @intCast(std.math.clamp(value, 0, max_sample))), plane[row * width + column]);
                }
            }
        }

        const real_sources = [3][]const f32{ reals[0][offset..], reals[1][offset..], reals[2][offset..] };
        const depths = [3]u8{ bit_depth, bit_depth, bit_depth };
        try inverseIctIntoPlanes(&real_sources, stride, &planes, width, height, &depths);
        const shift: f32 = @floatFromInt(level_shift);
        for (0..height) |row| {
            for (0..width) |column| {
                const at = row * stride + column;
                const y = real_sources[0][at];
                const cb = real_sources[1][at];
                const cr = real_sources[2][at];
                const expected = [3]u16{
                    clampToSample(y + 1.402 * cr + shift, max_sample),
                    clampToSample(y - 0.34413 * cb - 0.71414 * cr + shift, max_sample),
                    clampToSample(y + 1.772 * cb + shift, max_sample),
                };
                for (expected, planes) |value, plane| {
                    try std.testing.expectEqual(value, plane[row * width + column]);
                }
            }
        }
    }

    // A window its source or its output cannot hold is refused.
    var four = [_]i32{ 0, 0, 0, 0 };
    var out = [_]u16{ 0, 0, 0, 0 };
    try std.testing.expectError(ColorError.InvalidImage, shiftedWindowToSamples(&four, 2, 2, 3, 8, &out, 1));
    try std.testing.expectError(ColorError.InvalidImage, shiftedWindowToSamples(&four, 1, 2, 2, 8, &out, 1));
    try std.testing.expectError(ColorError.InvalidImage, shiftedWindowToSamples(&four, 2, 2, 2, 8, out[0..3], 1));
    try std.testing.expectError(ColorError.InvalidImage, shiftedWindowToSamples(&four, 2, 2, 2, 17, &out, 1));
    try shiftedWindowToSamples(&four, 2, 2, 2, 8, &out, 1);
    try std.testing.expectEqualSlices(u16, &.{ 128, 128, 128, 128 }, &out);
}

test "windows of pixels match the scalar forms and the whole planes' images" {
    const allocator = std.testing.allocator;
    var prng = std.Random.DefaultPrng.init(0x2000_3310);
    const random = prng.random();
    const extremes = [_]i32{ std.math.maxInt(i32), std.math.minInt(i32), -1, 0, 1, 65535, 65536, -65536 };
    const floats = [_]f32{ 0, -0.0, 0.5, -0.5, 254.5, 255.5, 65535.5, 1e9, -1e9, std.math.inf(f32), -std.math.inf(f32), std.math.nan(f32) };
    for (0..400) |round| {
        const bit_depth: u8 = random.intRangeAtMost(u8, 1, 16);
        const max_sample = try maxSample(bit_depth);
        const level_shift = try dcLevelShift(bit_depth);
        const shift: f32 = @floatFromInt(level_shift);
        const large = round % 50 == 49;
        const width = if (large) random.intRangeAtMost(usize, 300, 520) else random.intRangeAtMost(usize, 1, 70);
        const height = if (large) random.intRangeAtMost(usize, 300, 520) else random.intRangeAtMost(usize, 1, 40);
        const stride = width + random.uintLessThan(usize, 9);
        const offset = random.uintLessThan(usize, 2 * stride + 1);
        const threads = if (large) random.intRangeAtMost(usize, 1, 6) else 1;
        const length = offset + (height - 1) * stride + width;

        var integers: [3][]i32 = undefined;
        var reals: [3][]f32 = undefined;
        for (&integers, &reals) |*plane, *real| {
            plane.* = try allocator.alloc(i32, length);
            real.* = try allocator.alloc(f32, length);
        }
        defer for (integers, reals) |plane, real| {
            allocator.free(plane);
            allocator.free(real);
        };
        const out = try allocator.alloc(u16, width * height * 3);
        defer allocator.free(out);
        const span = @as(i32, max_sample) + 40;
        for (integers, reals) |plane, real| {
            for (plane, real) |*value, *float| {
                value.* = switch (random.uintLessThan(u8, 40)) {
                    0 => extremes[random.uintLessThan(usize, extremes.len)],
                    else => random.intRangeAtMost(i32, -span, span),
                };
                float.* = switch (random.uintLessThan(u8, 40)) {
                    0 => floats[random.uintLessThan(usize, floats.len)],
                    1 => @as(f32, @floatFromInt(random.intRangeAtMost(i32, -span, span))) + 0.5,
                    else => (random.float(f32) - 0.5) * @as(f32, @floatFromInt(2 * span)),
                };
            }
        }
        const sources = [3][]const i32{ integers[0][offset..], integers[1][offset..], integers[2][offset..] };
        const real_sources = [3][]const f32{ reals[0][offset..], reals[1][offset..], reals[2][offset..] };

        // The window's planes on their own, for the whole planes' forms.
        var whole = try RctPlanes.init(allocator, width, height, bit_depth, 3);
        defer whole.deinit();
        var whole_real = try IctPlanes.init(allocator, width, height, bit_depth, 3);
        defer whole_real.deinit();
        for (0..3) |component| {
            for (0..height) |row| {
                @memcpy(whole.planes[component][row * width ..][0..width], sources[component][row * stride ..][0..width]);
                @memcpy(whole_real.planes[component][row * width ..][0..width], real_sources[component][row * stride ..][0..width]);
            }
        }

        try inverseRctWindowSaturated(&sources, stride, width, height, bit_depth, out, threads);
        for (0..height) |row| {
            for (0..width) |column| {
                const at = row * stride + column;
                const g = (sources[0][at] +% level_shift) -% floorQuarter(sources[1][at] +% sources[2][at]);
                const expected = [3]i32{ sources[2][at] +% g, g, sources[1][at] +% g };
                for (expected, out[(row * width + column) * 3 ..][0..3]) |value, sample| {
                    try std.testing.expectEqual(@as(u16, @intCast(std.math.clamp(value, 0, max_sample))), sample);
                }
            }
        }
        {
            var image_whole = try inverseRctSaturatedThreaded(allocator, whole, threads);
            defer image_whole.deinit();
            try std.testing.expectEqualSlices(u16, image_whole.samples, out);
        }

        try inverseNoTransformWindowSaturated(&sources, stride, width, height, bit_depth, out, threads);
        for (0..height) |row| {
            for (0..width) |column| {
                for (sources, out[(row * width + column) * 3 ..][0..3]) |source, sample| {
                    const value = source[row * stride + column] +% level_shift;
                    try std.testing.expectEqual(@as(u16, @intCast(std.math.clamp(value, 0, max_sample))), sample);
                }
            }
        }
        {
            var image_whole = try inverseNoTransformSaturated(allocator, whole);
            defer image_whole.deinit();
            try std.testing.expectEqualSlices(u16, image_whole.samples, out);
        }

        try inverseIctWindow(&real_sources, stride, width, height, bit_depth, out, threads);
        for (0..height) |row| {
            for (0..width) |column| {
                const at = row * stride + column;
                const y = real_sources[0][at];
                const cb = real_sources[1][at];
                const cr = real_sources[2][at];
                const expected = [3]u16{
                    clampToSample(y + 1.402 * cr + shift, max_sample),
                    clampToSample(y - 0.34413 * cb - 0.71414 * cr + shift, max_sample),
                    clampToSample(y + 1.772 * cb + shift, max_sample),
                };
                try std.testing.expectEqualSlices(u16, &expected, out[(row * width + column) * 3 ..][0..3]);
            }
        }
        {
            var image_whole = try inverseIctThreaded(allocator, whole_real, threads);
            defer image_whole.deinit();
            try std.testing.expectEqualSlices(u16, image_whole.samples, out);
        }

        try inverseNoTransformFloatWindow(&real_sources, stride, width, height, bit_depth, out, threads);
        for (0..height) |row| {
            for (0..width) |column| {
                for (real_sources, out[(row * width + column) * 3 ..][0..3]) |source, sample| {
                    try std.testing.expectEqual(clampToSample(source[row * stride + column] + shift, max_sample), sample);
                }
            }
        }
        {
            var image_whole = try inverseNoTransformFloatThreaded(allocator, whole_real, threads);
            defer image_whole.deinit();
            try std.testing.expectEqualSlices(u16, image_whole.samples, out);
        }
    }

    // A window its sources or its output cannot hold is refused.
    var four = [_]i32{ 0, 0, 0, 0 };
    const planes = [3][]const i32{ &four, &four, &four };
    var out: [12]u16 = @splat(0);
    try std.testing.expectError(ColorError.InvalidImage, inverseRctWindowSaturated(&planes, 2, 2, 3, 8, &out, 1));
    try std.testing.expectError(ColorError.InvalidImage, inverseRctWindowSaturated(&planes, 1, 2, 2, 8, &out, 1));
    try std.testing.expectError(ColorError.InvalidImage, inverseRctWindowSaturated(&planes, 2, 2, 2, 8, out[0..11], 1));
    try std.testing.expectError(ColorError.InvalidImage, inverseRctWindowSaturated(planes[0..2], 2, 2, 2, 8, &out, 1));
    try std.testing.expectError(ColorError.InvalidImage, inverseNoTransformWindowSaturated(&planes, 2, 2, 2, 17, &out, 1));
    try inverseRctWindowSaturated(&planes, 2, 2, 2, 8, &out, 1);
    for (out) |sample| try std.testing.expectEqual(@as(u16, 128), sample);
}

fn maxSample(bit_depth: u8) !i32 {
    if (bit_depth == 0 or bit_depth > 16) return ColorError.InvalidImage;
    return (@as(i32, 1) << @as(u5, @intCast(bit_depth))) - 1;
}

fn dcLevelShift(bit_depth: u8) !i32 {
    if (bit_depth == 0 or bit_depth > 16) return ColorError.InvalidImage;
    return @as(i32, 1) << @as(u5, @intCast(bit_depth - 1));
}

fn floorQuarter(value: i32) i32 {
    return value >> 2;
}

fn floorQuarterVector(value: RctVector) RctVector {
    return value >> rct_shift_2;
}
