const std = @import("std");
const worker_pool = @import("worker_pool.zig");
const file_read = @import("file_read.zig");
const builtin = @import("builtin");
const color = @import("color.zig");
const image = @import("image.zig");
const simd = @import("simd.zig");
const tiff_compression = @import("tiff_compression.zig");
const jpeg = @import("formats/jpeg.zig");

pub const TiffError = error{
    InvalidHeader,
    InvalidIfd,
    InvalidTagValue,
    MissingRequiredTag,
    UnsupportedCompression,
    UnsupportedPhotometric,
    UnsupportedBitsPerSample,
    UnsupportedPlanarConfiguration,
    UnsupportedSampleFormat,
    UnsupportedExtraSamples,
    TruncatedData,
    ImageTooLarge,
    InvalidCompressedData,
};

const max_file_size = 1024 * 1024 * 1024;
const max_pixels = 268_435_456;
const max_icc_profile_bytes = 16 * 1024 * 1024;
const max_default_tile_pixels = 2048 * 2048;
const sample_lanes = simd.i32_lanes;
const SampleU8Vector = @Vector(sample_lanes, u8);
const SampleU16Vector = @Vector(sample_lanes, u16);

const Endian = enum {
    little,
    big,
};

const IfdEntry = struct {
    tag: u16,
    field_type: u16,
    count: u32,
    value_or_offset: u32,
};

pub const AlphaColorSpace = enum {
    grayscale,
    rgb,

    pub fn colorComponentCount(self: AlphaColorSpace) usize {
        return switch (self) {
            .grayscale => 1,
            .rgb => 3,
        };
    }
};

/// Bounded TIFF alpha layout: chunky gray+alpha or RGBA with one final
/// associated/unassociated alpha sample. The samples remain interleaved so a
/// TIFF read/write roundtrip does not change their numeric representation.
pub const AlphaImage = struct {
    allocator: std.mem.Allocator,
    width: usize,
    height: usize,
    bit_depth: u8,
    color_space: AlphaColorSpace,
    alpha_mode: color.AlphaMode,
    samples: []u16,
    white_is_zero: bool = false,
    icc_profile: ?[]u8 = null,
    metadata: image.Metadata = .{},

    pub fn componentCount(self: AlphaImage) usize {
        return self.color_space.colorComponentCount() + 1;
    }

    pub fn deinit(self: *AlphaImage) void {
        if (self.icc_profile) |profile| self.allocator.free(profile);
        self.metadata.deinit(self.allocator);
        self.allocator.free(self.samples);
        self.* = undefined;
    }

    /// Converts chunky TIFF samples into the planar no-MCT codec boundary.
    /// WhiteIsZero normalization affects only the grayscale color plane.
    pub fn toSamplePlanes(self: AlphaImage, allocator: std.mem.Allocator) !color.SamplePlanes {
        if (self.width == 0 or self.height == 0 or
            self.bit_depth == 0 or self.bit_depth > 16 or
            (self.color_space == .rgb and self.white_is_zero))
        {
            return TiffError.InvalidTagValue;
        }
        const pixels = try std.math.mul(usize, self.width, self.height);
        const components = self.componentCount();
        if (self.samples.len != try std.math.mul(usize, pixels, components)) {
            return TiffError.InvalidTagValue;
        }
        var planes = try color.SamplePlanes.init(
            allocator,
            self.width,
            self.height,
            self.bit_depth,
            components,
        );
        errdefer planes.deinit();
        const max_sample = maxSampleForDepth(self.bit_depth);
        for (0..pixels) |pixel| {
            for (0..components) |component| {
                const sample = self.samples[pixel * components + component];
                if (sample > max_sample) return TiffError.InvalidTagValue;
                planes.planes[component][pixel] = if (self.white_is_zero and component == 0)
                    max_sample - sample
                else
                    sample;
            }
        }
        return planes;
    }

    pub fn fromSamplePlanes(
        allocator: std.mem.Allocator,
        planes: color.SamplePlanes,
        alpha_mode: color.AlphaMode,
    ) !AlphaImage {
        if (planes.width == 0 or planes.height == 0 or
            planes.bit_depth == 0 or planes.bit_depth > 16 or
            (planes.planes.len != 2 and planes.planes.len != 4))
        {
            return TiffError.UnsupportedExtraSamples;
        }
        const pixels = try std.math.mul(usize, planes.width, planes.height);
        const max_sample = maxSampleForDepth(planes.bit_depth);
        for (planes.planes) |plane| {
            if (plane.len != pixels) return TiffError.InvalidTagValue;
            for (plane) |sample| {
                if (sample > max_sample) return TiffError.InvalidTagValue;
            }
        }
        const samples = try allocator.alloc(u16, try std.math.mul(usize, pixels, planes.planes.len));
        errdefer allocator.free(samples);
        for (0..pixels) |pixel| {
            for (planes.planes, 0..) |plane, component| {
                samples[pixel * planes.planes.len + component] = plane[pixel];
            }
        }
        return .{
            .allocator = allocator,
            .width = planes.width,
            .height = planes.height,
            .bit_depth = planes.bit_depth,
            .color_space = if (planes.planes.len == 2) .grayscale else .rgb,
            .alpha_mode = alpha_mode,
            .samples = samples,
        };
    }
};

pub const DecodedImage = union(enum) {
    rgb: image.RgbImage,
    grayscale: image.GrayImage,
    alpha: AlphaImage,

    pub fn deinit(self: *DecodedImage) void {
        switch (self.*) {
            .rgb => |*rgb| rgb.deinit(),
            .grayscale => |*gray| gray.deinit(),
            .alpha => |*alpha| alpha.deinit(),
        }
        self.* = undefined;
    }
};

/// The whole file, under the same size limit `read` applies; pair it with
/// `pageOffsets` and `parsePage` for multi-page input.
pub fn readBytes(io: std.Io, allocator: std.mem.Allocator, path: []const u8) ![]u8 {
    return file_read.readWholeFile(io, allocator, path, max_file_size);
}

pub fn read(io: std.Io, allocator: std.mem.Allocator, path: []const u8) !DecodedImage {
    const bytes = try std.Io.Dir.cwd().readFileAlloc(
        io,
        path,
        allocator,
        .limited(max_file_size),
    );
    defer allocator.free(bytes);

    return parse(allocator, bytes);
}

pub fn readRgb(io: std.Io, allocator: std.mem.Allocator, path: []const u8) !image.RgbImage {
    const bytes = try std.Io.Dir.cwd().readFileAlloc(
        io,
        path,
        allocator,
        .limited(max_file_size),
    );
    defer allocator.free(bytes);

    return parseRgb(allocator, bytes);
}

pub fn readGray(io: std.Io, allocator: std.mem.Allocator, path: []const u8) !image.GrayImage {
    const bytes = try std.Io.Dir.cwd().readFileAlloc(
        io,
        path,
        allocator,
        .limited(max_file_size),
    );
    defer allocator.free(bytes);

    return parseGray(allocator, bytes);
}

pub fn readAlpha(io: std.Io, allocator: std.mem.Allocator, path: []const u8) !AlphaImage {
    const bytes = try std.Io.Dir.cwd().readFileAlloc(
        io,
        path,
        allocator,
        .limited(max_file_size),
    );
    defer allocator.free(bytes);

    return parseAlpha(allocator, bytes);
}

/// Byte layout of a bounded chunky RGB TIFF. Every offset follows from the
/// dimensions, precision, and ICC length alone, which is what lets the raster
/// be streamed instead of buffered.
const RgbLayout = struct {
    width: usize,
    height: usize,
    bit_depth: u8,
    icc_len: usize,
    entry_count: u16,
    bits_offset: u32,
    raster_offset: u32,
    raster_bytes: u32,
    icc_offset: u32,

    fn init(width: usize, height: usize, bit_depth: u8, icc_len: usize) !RgbLayout {
        if (width == 0 or height == 0 or bit_depth == 0 or bit_depth > 16) {
            return TiffError.InvalidTagValue;
        }
        const row_bytes = try rasterRowBytes(try std.math.mul(usize, width, 3), bit_depth);
        const raster_bytes = try std.math.mul(usize, row_bytes, height);
        if (width > std.math.maxInt(u32) or height > std.math.maxInt(u32) or
            raster_bytes > std.math.maxInt(u32))
        {
            return TiffError.ImageTooLarge;
        }
        if (icc_len != 0) {
            if (icc_len > max_icc_profile_bytes) return TiffError.InvalidTagValue;
            if (icc_len > std.math.maxInt(u32)) return TiffError.ImageTooLarge;
        }
        const entry_count: u16 = if (icc_len != 0) 11 else 10;
        const bits_offset: u32 = 8 + 2 + @as(u32, entry_count) * 12 + 4;
        const raster_offset: u32 = bits_offset + 6;
        return .{
            .width = width,
            .height = height,
            .bit_depth = bit_depth,
            .icc_len = icc_len,
            .entry_count = entry_count,
            .bits_offset = bits_offset,
            .raster_offset = raster_offset,
            .raster_bytes = @intCast(raster_bytes),
            .icc_offset = try std.math.add(u32, raster_offset, @as(u32, @intCast(raster_bytes))),
        };
    }

    fn totalBytes(self: RgbLayout) !usize {
        return std.math.add(usize, @as(usize, self.icc_offset), self.icc_len);
    }

    fn rowBytes(self: RgbLayout) usize {
        return rasterRowBytes(self.width * 3, self.bit_depth) catch unreachable;
    }

    /// Appends everything before the raster: header, IFD, and the BitsPerSample
    /// array. Shared so the buffered and streaming writers cannot diverge.
    fn appendPrefix(self: RgbLayout, allocator: std.mem.Allocator, out: *std.ArrayList(u8)) !void {
        try out.appendSlice(allocator, "II");
        try appendU16Le(allocator, out, 42);
        try appendU32Le(allocator, out, 8);
        try appendU16Le(allocator, out, self.entry_count);
        try appendIfdEntryLe(allocator, out, 256, 4, 1, @as(u32, @intCast(self.width)));
        try appendIfdEntryLe(allocator, out, 257, 4, 1, @as(u32, @intCast(self.height)));
        try appendIfdEntryLe(allocator, out, 258, 3, 3, self.bits_offset);
        try appendIfdEntryLe(allocator, out, 259, 3, 1, 1);
        try appendIfdEntryLe(allocator, out, 262, 3, 1, 2);
        try appendIfdEntryLe(allocator, out, 273, 4, 1, self.raster_offset);
        try appendIfdEntryLe(allocator, out, 277, 3, 1, 3);
        try appendIfdEntryLe(allocator, out, 278, 4, 1, @as(u32, @intCast(self.height)));
        try appendIfdEntryLe(allocator, out, 279, 4, 1, self.raster_bytes);
        try appendIfdEntryLe(allocator, out, 284, 3, 1, 1);
        if (self.icc_len != 0) {
            try appendIfdEntryLe(allocator, out, 34675, 7, @as(u32, @intCast(self.icc_len)), self.icc_offset);
        }
        try appendU32Le(allocator, out, 0);
        try appendU16Le(allocator, out, self.bit_depth);
        try appendU16Le(allocator, out, self.bit_depth);
        try appendU16Le(allocator, out, self.bit_depth);
    }
};

pub fn writeRgb(io: std.Io, allocator: std.mem.Allocator, rgb: image.RgbImage, path: []const u8) !void {
    return writeRgbThreaded(io, allocator, rgb, path, 1);
}

/// Bytes before the raster in the file `writeRgb` writes for this geometry.
pub fn rgbRasterOffset(width: usize, height: usize, bit_depth: u8, icc_len: usize) !usize {
    const layout = try RgbLayout.init(width, height, bit_depth, icc_len);
    return layout.raster_offset;
}

/// Writes the same file as `writeRgb` for an 8-bit image whose raster is
/// already in place: `bytes` holds `rgbRasterOffset` free bytes, the
/// interleaved samples, and room for the ICC profile; the header and the
/// profile are filled in and `bytes` is written as the file.
pub fn writeRgb8Raster(
    io: std.Io,
    allocator: std.mem.Allocator,
    bytes: []u8,
    width: usize,
    height: usize,
    icc_profile: ?[]const u8,
    path: []const u8,
) !void {
    const icc_len = if (icc_profile) |profile| profile.len else 0;
    if (icc_profile) |profile| {
        if (profile.len == 0) return TiffError.InvalidTagValue;
    }
    const layout = try RgbLayout.init(width, height, 8, icc_len);
    const raster_len = try std.math.mul(usize, try std.math.mul(usize, width, height), 3);
    if (bytes.len != @as(usize, layout.raster_offset) + raster_len + icc_len) return TiffError.InvalidTagValue;

    var prefix: std.ArrayList(u8) = .empty;
    defer prefix.deinit(allocator);
    try prefix.ensureTotalCapacity(allocator, layout.raster_offset);
    try layout.appendPrefix(allocator, &prefix);
    if (prefix.items.len != layout.raster_offset) return TiffError.InvalidTagValue;
    @memcpy(bytes[0..prefix.items.len], prefix.items);
    if (icc_profile) |profile| @memcpy(bytes[layout.raster_offset + raster_len ..], profile);

    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = path, .data = bytes });
}

/// `writeRgb` with the raster serialized by up to `threads` workers, each
/// over whole rows. The file is still written only once every row passed.
pub fn writeRgbThreaded(io: std.Io, allocator: std.mem.Allocator, rgb: image.RgbImage, path: []const u8, threads: usize) !void {
    const icc_profile = rgb.icc_profile;
    const layout = try RgbLayout.init(
        rgb.width,
        rgb.height,
        rgb.bit_depth,
        if (icc_profile) |profile| profile.len else 0,
    );
    if (icc_profile) |profile| {
        if (profile.len == 0) return TiffError.InvalidTagValue;
    }
    const sample_count = try std.math.mul(usize, try std.math.mul(usize, rgb.width, rgb.height), 3);
    if (rgb.samples.len != sample_count) return TiffError.InvalidTagValue;

    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(allocator);
    try out.ensureTotalCapacity(allocator, try layout.totalBytes());
    try layout.appendPrefix(allocator, &out);

    appendRasterLeThreaded(&out, rgb.samples, rgb.width * 3, rgb.bit_depth, threads) catch |err| switch (err) {
        error.InvalidTagValue => return TiffError.InvalidTagValue,
        else => |other| return other,
    };
    if (icc_profile) |profile| try out.appendSlice(allocator, profile);

    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = path, .data = out.items });
}

/// The file a streaming writer fills. Rows reach it as they are decoded, so
/// a decode that fails later has written by then. To keep that away from
/// the destination, the file is created next to it under a temporary name,
/// `<path>.<8 hex digits>.tmp`, and takes the destination's name only when
/// the image is complete. Until then an earlier file of that name is as it
/// was, and after a failure it still is.
///
/// Replacing a name is not the same as rewriting a file, so the destination
/// is written in place, as every destination used to be, where the
/// difference would show: when it is not a regular file (a device such as
/// `NUL` or `/dev/null`, a pipe, a symbolic link), when the file has other
/// hard links, and when no file can be created next to it. A complete image
/// whose temporary file cannot take the destination's name is copied over
/// the destination. In place there is no earlier content to return to after
/// a failure; a regular file is then removed, so that nothing under the
/// destination's name looks like a result, and anything else is left alone.
const OutputFile = struct {
    io: std.Io,
    allocator: std.mem.Allocator,
    file: std.Io.File,
    /// Borrowed from the caller until `commit` or `discard`.
    path: []const u8,
    /// Owned. Empty when the destination is written in place.
    temporary_path: []u8,
    open: bool,
    /// What `discard` removes.
    unfinished: enum { temporary, destination, nothing },

    const Plan = enum { temporary, in_place, in_place_kept };

    fn create(io: std.Io, allocator: std.mem.Allocator, path: []const u8) !OutputFile {
        const cwd = std.Io.Dir.cwd();
        const plan: Plan = plan: {
            const stat = cwd.statFile(io, path, .{ .follow_symlinks = false }) catch |err| switch (err) {
                error.FileNotFound => break :plan .temporary,
                // Opening the destination reports what is wrong with it.
                else => break :plan .in_place_kept,
            };
            if (stat.kind != .file) break :plan .in_place_kept;
            if (stat.nlink > 1) break :plan .in_place;
            // A rename replaces a file that cannot be opened for writing:
            // one that is read-only, or held by another program. Rewriting
            // it in place was refused, and so is replacing it, before any
            // row is decoded and not after the last.
            const probe = try cwd.openFile(io, path, .{ .mode = .write_only });
            probe.close(io);
            break :plan .temporary;
        };

        if (plan == .temporary) temporary: {
            for (0..8) |_| {
                var random: [4]u8 = undefined;
                io.random(&random);
                const temporary_path = try std.fmt.allocPrint(
                    allocator,
                    "{s}.{x:0>8}.tmp",
                    .{ path, std.mem.readInt(u32, &random, .little) },
                );
                const file = cwd.createFile(io, temporary_path, .{ .exclusive = true }) catch |err| {
                    allocator.free(temporary_path);
                    switch (err) {
                        error.PathAlreadyExists => continue,
                        // No file can be made next to the destination: a
                        // directory that only lets its files be rewritten,
                        // a name too long with the suffix.
                        else => break :temporary,
                    }
                };
                return .{
                    .io = io,
                    .allocator = allocator,
                    .file = file,
                    .path = path,
                    .temporary_path = temporary_path,
                    .open = true,
                    .unfinished = .temporary,
                };
            }
        }

        const file = try cwd.createFile(io, path, .{ .truncate = true });
        return .{
            .io = io,
            .allocator = allocator,
            .file = file,
            .path = path,
            .temporary_path = &.{},
            .open = true,
            .unfinished = if (plan == .in_place_kept) .nothing else .destination,
        };
    }

    /// Closes the complete file and gives it the destination's name. After
    /// an error the caller still owes `discard`.
    fn commit(self: *OutputFile) !void {
        self.file.close(self.io);
        self.open = false;
        if (self.unfinished == .temporary) {
            const cwd = std.Io.Dir.cwd();
            cwd.rename(self.temporary_path, cwd, self.path, self.io) catch {
                // The name cannot be replaced. On Windows that is an
                // earlier file another program holds open, a viewer
                // showing it: such a file can be rewritten and not
                // replaced. Rewriting it is what was done before, and the
                // image to write is complete by now.
                try self.copyToDestination();
                cwd.deleteFile(self.io, self.temporary_path) catch {};
            };
        }
        self.unfinished = .nothing;
        self.allocator.free(self.temporary_path);
        self.temporary_path = &.{};
    }

    fn copyToDestination(self: *OutputFile) !void {
        const cwd = std.Io.Dir.cwd();
        const source = try cwd.openFile(self.io, self.temporary_path, .{});
        defer source.close(self.io);
        const destination = try cwd.createFile(self.io, self.path, .{ .truncate = true });
        // From here the earlier content is gone, and a destination that
        // does not get all of the image is removed like one written in
        // place.
        errdefer cwd.deleteFile(self.io, self.path) catch {};
        defer destination.close(self.io);
        const buffer = try self.allocator.alloc(u8, 1 << 20);
        defer self.allocator.free(buffer);
        var offset: u64 = 0;
        while (true) {
            const count = try source.readPositionalAll(self.io, buffer, offset);
            try destination.writeStreamingAll(self.io, buffer[0..count]);
            offset += count;
            if (count < buffer.len) break;
        }
    }

    /// Closes and removes what was not completed. A failure to remove it is
    /// not reported: the error that led here is. Does nothing after a
    /// successful `commit` or a second time.
    fn discard(self: *OutputFile) void {
        if (self.open) {
            self.file.close(self.io);
            self.open = false;
        }
        const cwd = std.Io.Dir.cwd();
        switch (self.unfinished) {
            .temporary => cwd.deleteFile(self.io, self.temporary_path) catch {},
            .destination => cwd.deleteFile(self.io, self.path) catch {},
            .nothing => {},
        }
        self.unfinished = .nothing;
        self.allocator.free(self.temporary_path);
        self.temporary_path = &.{};
    }
};

/// Streaming chunky RGB TIFF writer. The header, IFD, and BitsPerSample array
/// are emitted from the declared geometry, then complete rows are appended as
/// they arrive and the optional ICC profile is appended last. Output is
/// byte-identical to `writeRgb` for the same image, but peak memory is one
/// band of rows rather than the whole file.
pub const RgbBandWriter = struct {
    io: std.Io,
    allocator: std.mem.Allocator,
    /// Holds the caller's `path`, which stays valid until `finish` or
    /// `deinit`.
    output: OutputFile,
    layout: RgbLayout,
    icc_profile: ?[]const u8,
    raster: std.ArrayList(u8),
    rows_written: usize = 0,
    finished: bool = false,

    pub fn init(
        io: std.Io,
        allocator: std.mem.Allocator,
        path: []const u8,
        width: usize,
        height: usize,
        bit_depth: u8,
        icc_profile: ?[]const u8,
    ) !RgbBandWriter {
        if (icc_profile) |profile| {
            if (profile.len == 0) return TiffError.InvalidTagValue;
        }
        const layout = try RgbLayout.init(
            width,
            height,
            bit_depth,
            if (icc_profile) |profile| profile.len else 0,
        );

        var prefix: std.ArrayList(u8) = .empty;
        defer prefix.deinit(allocator);
        try prefix.ensureTotalCapacity(allocator, layout.raster_offset);
        try layout.appendPrefix(allocator, &prefix);
        std.debug.assert(prefix.items.len == layout.raster_offset);

        var output = try OutputFile.create(io, allocator, path);
        errdefer output.discard();
        try output.file.writeStreamingAll(io, prefix.items);
        return .{
            .io = io,
            .allocator = allocator,
            .output = output,
            .layout = layout,
            .icc_profile = icc_profile,
            .raster = .empty,
        };
    }

    /// Appends one or more complete interleaved RGB rows in top-to-bottom
    /// order. `samples` must hold a whole number of rows.
    pub fn writeRows(self: *RgbBandWriter, samples: []const u16) !void {
        if (self.finished) return TiffError.InvalidTagValue;
        const row_samples = self.layout.width * 3;
        if (row_samples == 0 or samples.len % row_samples != 0) return TiffError.InvalidTagValue;
        const rows = samples.len / row_samples;
        if (rows == 0) return;
        if (try std.math.add(usize, self.rows_written, rows) > self.layout.height) {
            return TiffError.InvalidTagValue;
        }

        const bytes = rows * (rasterRowBytes(row_samples, self.layout.bit_depth) catch unreachable);
        try self.raster.resize(self.allocator, bytes);
        serializeRasterLe(self.raster.items, samples, row_samples, self.layout.bit_depth) catch |err| switch (err) {
            error.InvalidTagValue => return TiffError.InvalidTagValue,
        };
        try self.output.file.writeStreamingAll(self.io, self.raster.items);
        self.rows_written += rows;
    }

    /// `writeRows` of an 8-bit image's rows already in file order: three
    /// bytes per pixel, red first.
    pub fn writeRows8(self: *RgbBandWriter, bytes: []const u8) !void {
        if (self.finished or self.layout.bit_depth != 8) return TiffError.InvalidTagValue;
        const row_bytes = self.layout.width * 3;
        if (row_bytes == 0 or bytes.len % row_bytes != 0) return TiffError.InvalidTagValue;
        const rows = bytes.len / row_bytes;
        if (rows == 0) return;
        if (try std.math.add(usize, self.rows_written, rows) > self.layout.height) {
            return TiffError.InvalidTagValue;
        }
        try self.output.file.writeStreamingAll(self.io, bytes);
        self.rows_written += rows;
    }

    /// Appends the ICC profile, closes the file, and gives it the
    /// destination's name. Fails closed unless exactly the declared number of
    /// rows was written.
    pub fn finish(self: *RgbBandWriter) !void {
        if (self.finished) return TiffError.InvalidTagValue;
        if (self.rows_written != self.layout.height) return TiffError.InvalidTagValue;
        if (self.icc_profile) |profile| try self.output.file.writeStreamingAll(self.io, profile);
        // Whether or not the file gets its name, nothing more is written.
        self.finished = true;
        self.output.commit() catch |err| {
            self.output.discard();
            return err;
        };
        self.raster.deinit(self.allocator);
        self.raster = .empty;
    }

    /// Safe to call after `finish`. Without it the image is incomplete: what
    /// was written is removed and the destination is as it was.
    pub fn deinit(self: *RgbBandWriter) void {
        if (!self.finished) {
            self.finished = true;
            self.output.discard();
        }
        self.raster.deinit(self.allocator);
        self.raster = .empty;
    }
};

/// Band sink that converts upsampled reference-grid bands into interleaved RGB
/// rows and appends them to an `RgbBandWriter`, so a subsampled JP2-to-TIFF
/// conversion holds neither the whole raster nor the whole output file. The
/// band types are taken as `anytype` so this stays a TIFF-layer concern without
/// depending on the codestream layer.
pub const RgbBandSink = struct {
    io: std.Io,
    allocator: std.mem.Allocator,
    path: []const u8,
    bit_depth: u8,
    icc_profile: ?[]const u8 = null,
    writer: ?RgbBandWriter = null,
    rows: std.ArrayList(u16) = .empty,
    width: usize = 0,
    height: usize = 0,

    pub fn begin(self: *RgbBandSink, info: anytype) !void {
        if (self.writer != null) return TiffError.InvalidTagValue;
        if (info.components.len != 3) return TiffError.InvalidTagValue;
        for (info.components) |layout| {
            if (layout.bit_depth != self.bit_depth) return TiffError.InvalidTagValue;
        }
        self.width = info.width;
        self.height = info.height;
        self.writer = try RgbBandWriter.init(
            self.io,
            self.allocator,
            self.path,
            info.width,
            info.height,
            self.bit_depth,
            self.icc_profile,
        );
    }

    pub fn writeBand(self: *RgbBandSink, region: anytype) !void {
        if (self.writer == null) return TiffError.InvalidTagValue;
        const writer = &self.writer.?;
        if (region.components.len != 3) return TiffError.InvalidTagValue;
        const pixels = try std.math.mul(usize, region.width, region.height);
        for (region.components) |component| {
            // Upsampling puts every component on the shared reference grid, so
            // a band's planes are contiguous and equally sized.
            if (component.width != region.width or component.height != region.height or
                component.stride != region.width or component.samples.len != pixels)
            {
                return TiffError.InvalidTagValue;
            }
        }
        try self.rows.resize(self.allocator, try std.math.mul(usize, pixels, 3));
        try color.interleaveRgbSamples(
            self.rows.items,
            region.components[0].samples,
            region.components[1].samples,
            region.components[2].samples,
            self.bit_depth,
        );
        try writer.writeRows(self.rows.items);
    }

    pub fn finish(self: *RgbBandSink) !void {
        if (self.writer == null) return TiffError.InvalidTagValue;
        try self.writer.?.finish();
    }

    pub fn deinit(self: *RgbBandSink) void {
        if (self.writer) |*writer| writer.deinit();
        self.writer = null;
        self.rows.deinit(self.allocator);
        self.rows = .empty;
    }
};

/// Byte layout of a bounded single-channel TIFF. BitsPerSample fits inline in
/// its IFD entry, so the raster starts immediately after the directory and
/// every offset again follows from the declared geometry alone.
const GrayLayout = struct {
    width: usize,
    height: usize,
    bit_depth: u8,
    white_is_zero: bool,
    icc_len: usize,
    entry_count: u16,
    raster_offset: u32,
    raster_bytes: u32,
    icc_offset: u32,

    fn init(
        width: usize,
        height: usize,
        bit_depth: u8,
        white_is_zero: bool,
        icc_len: usize,
    ) !GrayLayout {
        if (width == 0 or height == 0 or bit_depth == 0 or bit_depth > 16) {
            return TiffError.InvalidTagValue;
        }
        const row_bytes = try rasterRowBytes(width, bit_depth);
        const raster_bytes = try std.math.mul(usize, row_bytes, height);
        if (width > std.math.maxInt(u32) or height > std.math.maxInt(u32) or
            raster_bytes > std.math.maxInt(u32))
        {
            return TiffError.ImageTooLarge;
        }
        if (icc_len != 0) {
            if (icc_len > max_icc_profile_bytes) return TiffError.InvalidTagValue;
            if (icc_len > std.math.maxInt(u32)) return TiffError.ImageTooLarge;
        }
        const entry_count: u16 = if (icc_len != 0) 11 else 10;
        const raster_offset: u32 = 8 + 2 + @as(u32, entry_count) * 12 + 4;
        return .{
            .width = width,
            .height = height,
            .bit_depth = bit_depth,
            .white_is_zero = white_is_zero,
            .icc_len = icc_len,
            .entry_count = entry_count,
            .raster_offset = raster_offset,
            .raster_bytes = @intCast(raster_bytes),
            .icc_offset = try std.math.add(u32, raster_offset, @as(u32, @intCast(raster_bytes))),
        };
    }

    fn totalBytes(self: GrayLayout) !usize {
        return std.math.add(usize, @as(usize, self.icc_offset), self.icc_len);
    }

    fn appendPrefix(self: GrayLayout, allocator: std.mem.Allocator, out: *std.ArrayList(u8)) !void {
        try out.appendSlice(allocator, "II");
        try appendU16Le(allocator, out, 42);
        try appendU32Le(allocator, out, 8);
        try appendU16Le(allocator, out, self.entry_count);
        try appendIfdEntryLe(allocator, out, 256, 4, 1, @as(u32, @intCast(self.width)));
        try appendIfdEntryLe(allocator, out, 257, 4, 1, @as(u32, @intCast(self.height)));
        try appendIfdEntryLe(allocator, out, 258, 3, 1, self.bit_depth);
        try appendIfdEntryLe(allocator, out, 259, 3, 1, 1);
        try appendIfdEntryLe(allocator, out, 262, 3, 1, if (self.white_is_zero) 0 else 1);
        try appendIfdEntryLe(allocator, out, 273, 4, 1, self.raster_offset);
        try appendIfdEntryLe(allocator, out, 277, 3, 1, 1);
        try appendIfdEntryLe(allocator, out, 278, 4, 1, @as(u32, @intCast(self.height)));
        try appendIfdEntryLe(allocator, out, 279, 4, 1, self.raster_bytes);
        try appendIfdEntryLe(allocator, out, 284, 3, 1, 1);
        if (self.icc_len != 0) {
            try appendIfdEntryLe(allocator, out, 34675, 7, @as(u32, @intCast(self.icc_len)), self.icc_offset);
        }
        try appendU32Le(allocator, out, 0);
    }
};

pub fn writeGray(io: std.Io, allocator: std.mem.Allocator, gray: image.GrayImage, path: []const u8) !void {
    const icc_profile = gray.icc_profile;
    const layout = try GrayLayout.init(
        gray.width,
        gray.height,
        gray.bit_depth,
        gray.white_is_zero,
        if (icc_profile) |profile| profile.len else 0,
    );
    if (icc_profile) |profile| {
        if (profile.len == 0) return TiffError.InvalidTagValue;
    }
    const pixels = try std.math.mul(usize, gray.width, gray.height);
    if (gray.samples.len != pixels) return TiffError.InvalidTagValue;

    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(allocator);
    try out.ensureTotalCapacity(allocator, try layout.totalBytes());
    try layout.appendPrefix(allocator, &out);

    appendRasterLe(&out, gray.samples, gray.width, gray.bit_depth) catch |err| switch (err) {
        error.InvalidTagValue => return TiffError.InvalidTagValue,
    };
    if (icc_profile) |profile| try out.appendSlice(allocator, profile);

    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = path, .data = out.items });
}

/// Streaming single-channel TIFF writer, the grayscale counterpart of
/// `RgbBandWriter`. Output is byte-identical to `writeGray` for the same image.
pub const GrayBandWriter = struct {
    io: std.Io,
    allocator: std.mem.Allocator,
    /// Holds the caller's `path`, which stays valid until `finish` or
    /// `deinit`.
    output: OutputFile,
    layout: GrayLayout,
    icc_profile: ?[]const u8,
    raster: std.ArrayList(u8),
    rows_written: usize = 0,
    finished: bool = false,

    pub fn init(
        io: std.Io,
        allocator: std.mem.Allocator,
        path: []const u8,
        width: usize,
        height: usize,
        bit_depth: u8,
        white_is_zero: bool,
        icc_profile: ?[]const u8,
    ) !GrayBandWriter {
        if (icc_profile) |profile| {
            if (profile.len == 0) return TiffError.InvalidTagValue;
        }
        const layout = try GrayLayout.init(
            width,
            height,
            bit_depth,
            white_is_zero,
            if (icc_profile) |profile| profile.len else 0,
        );

        var prefix: std.ArrayList(u8) = .empty;
        defer prefix.deinit(allocator);
        try prefix.ensureTotalCapacity(allocator, layout.raster_offset);
        try layout.appendPrefix(allocator, &prefix);
        std.debug.assert(prefix.items.len == layout.raster_offset);

        var output = try OutputFile.create(io, allocator, path);
        errdefer output.discard();
        try output.file.writeStreamingAll(io, prefix.items);
        return .{
            .io = io,
            .allocator = allocator,
            .output = output,
            .layout = layout,
            .icc_profile = icc_profile,
            .raster = .empty,
        };
    }

    pub fn writeRows(self: *GrayBandWriter, samples: []const u16) !void {
        if (self.finished) return TiffError.InvalidTagValue;
        const row_samples = self.layout.width;
        if (row_samples == 0 or samples.len % row_samples != 0) return TiffError.InvalidTagValue;
        const rows = samples.len / row_samples;
        if (rows == 0) return;
        if (try std.math.add(usize, self.rows_written, rows) > self.layout.height) {
            return TiffError.InvalidTagValue;
        }

        const bytes = rows * (rasterRowBytes(row_samples, self.layout.bit_depth) catch unreachable);
        try self.raster.resize(self.allocator, bytes);
        serializeRasterLe(self.raster.items, samples, row_samples, self.layout.bit_depth) catch |err| switch (err) {
            error.InvalidTagValue => return TiffError.InvalidTagValue,
        };
        try self.output.file.writeStreamingAll(self.io, self.raster.items);
        self.rows_written += rows;
    }

    pub fn finish(self: *GrayBandWriter) !void {
        if (self.finished) return TiffError.InvalidTagValue;
        if (self.rows_written != self.layout.height) return TiffError.InvalidTagValue;
        if (self.icc_profile) |profile| try self.output.file.writeStreamingAll(self.io, profile);
        // Whether or not the file gets its name, nothing more is written.
        self.finished = true;
        self.output.commit() catch |err| {
            self.output.discard();
            return err;
        };
        self.raster.deinit(self.allocator);
        self.raster = .empty;
    }

    /// Safe to call after `finish`. Without it the image is incomplete: what
    /// was written is removed and the destination is as it was.
    pub fn deinit(self: *GrayBandWriter) void {
        if (!self.finished) {
            self.finished = true;
            self.output.discard();
        }
        self.raster.deinit(self.allocator);
        self.raster = .empty;
    }
};

/// Band sink that appends single-component bands to a `GrayBandWriter`. Like
/// `RgbBandSink` it takes the band types as `anytype`, so the TIFF layer gains
/// no dependency on the codestream layer.
pub const GrayBandSink = struct {
    io: std.Io,
    allocator: std.mem.Allocator,
    path: []const u8,
    bit_depth: u8,
    white_is_zero: bool = false,
    icc_profile: ?[]const u8 = null,
    writer: ?GrayBandWriter = null,
    width: usize = 0,
    height: usize = 0,

    pub fn begin(self: *GrayBandSink, info: anytype) !void {
        if (self.writer != null) return TiffError.InvalidTagValue;
        if (info.components.len != 1) return TiffError.InvalidTagValue;
        if (info.components[0].bit_depth != self.bit_depth) return TiffError.InvalidTagValue;
        self.width = info.width;
        self.height = info.height;
        self.writer = try GrayBandWriter.init(
            self.io,
            self.allocator,
            self.path,
            info.width,
            info.height,
            self.bit_depth,
            self.white_is_zero,
            self.icc_profile,
        );
    }

    pub fn writeBand(self: *GrayBandSink, region: anytype) !void {
        if (self.writer == null) return TiffError.InvalidTagValue;
        const writer = &self.writer.?;
        if (region.components.len != 1) return TiffError.InvalidTagValue;
        const component = region.components[0];
        const pixels = try std.math.mul(usize, region.width, region.height);
        if (component.width != region.width or component.height != region.height or
            component.stride != region.width or component.samples.len != pixels)
        {
            return TiffError.InvalidTagValue;
        }
        try writer.writeRows(component.samples);
    }

    pub fn finish(self: *GrayBandSink) !void {
        if (self.writer == null) return TiffError.InvalidTagValue;
        try self.writer.?.finish();
    }

    pub fn deinit(self: *GrayBandSink) void {
        if (self.writer) |*writer| writer.deinit();
        self.writer = null;
    }
};

/// Byte layout of a bounded chunky gray+alpha or RGBA TIFF. A two-component
/// image packs BitsPerSample inline; a four-component image places the array
/// right after the directory. Either way every offset follows from the declared
/// geometry, so the raster can be streamed.
const AlphaLayout = struct {
    width: usize,
    height: usize,
    bit_depth: u8,
    component_count: usize,
    color_space: AlphaColorSpace,
    alpha_mode: color.AlphaMode,
    white_is_zero: bool,
    icc_len: usize,
    entry_count: u16,
    metadata_end: u32,
    raster_offset: u32,
    raster_bytes: u32,
    icc_offset: u32,

    fn init(
        width: usize,
        height: usize,
        bit_depth: u8,
        color_space: AlphaColorSpace,
        alpha_mode: color.AlphaMode,
        white_is_zero: bool,
        icc_len: usize,
    ) !AlphaLayout {
        if (width == 0 or height == 0 or bit_depth == 0 or bit_depth > 16 or
            (color_space == .rgb and white_is_zero))
        {
            return TiffError.InvalidTagValue;
        }
        const component_count = color_space.colorComponentCount() + 1;
        const row_bytes = try rasterRowBytes(try std.math.mul(usize, width, component_count), bit_depth);
        const raster_bytes = try std.math.mul(usize, row_bytes, height);
        if (width > std.math.maxInt(u32) or height > std.math.maxInt(u32) or
            raster_bytes > std.math.maxInt(u32))
        {
            return TiffError.ImageTooLarge;
        }
        if (icc_len != 0) {
            if (icc_len > max_icc_profile_bytes) return TiffError.InvalidTagValue;
            if (icc_len > std.math.maxInt(u32)) return TiffError.ImageTooLarge;
        }
        const entry_count: u16 = if (icc_len != 0) 12 else 11;
        const metadata_end: u32 = 8 + 2 + @as(u32, entry_count) * 12 + 4;
        const external_bits_bytes: u32 = if (component_count == 4) 8 else 0;
        const raster_offset = try std.math.add(u32, metadata_end, external_bits_bytes);
        return .{
            .width = width,
            .height = height,
            .bit_depth = bit_depth,
            .component_count = component_count,
            .color_space = color_space,
            .alpha_mode = alpha_mode,
            .white_is_zero = white_is_zero,
            .icc_len = icc_len,
            .entry_count = entry_count,
            .metadata_end = metadata_end,
            .raster_offset = raster_offset,
            .raster_bytes = @intCast(raster_bytes),
            .icc_offset = try std.math.add(u32, raster_offset, @as(u32, @intCast(raster_bytes))),
        };
    }

    fn totalBytes(self: AlphaLayout) !usize {
        return std.math.add(usize, @as(usize, self.icc_offset), self.icc_len);
    }

    fn appendPrefix(self: AlphaLayout, allocator: std.mem.Allocator, out: *std.ArrayList(u8)) !void {
        const bits_value: u32 = if (self.component_count == 2)
            @as(u32, self.bit_depth) | (@as(u32, self.bit_depth) << 16)
        else
            self.metadata_end;
        try out.appendSlice(allocator, "II");
        try appendU16Le(allocator, out, 42);
        try appendU32Le(allocator, out, 8);
        try appendU16Le(allocator, out, self.entry_count);
        try appendIfdEntryLe(allocator, out, 256, 4, 1, @intCast(self.width));
        try appendIfdEntryLe(allocator, out, 257, 4, 1, @intCast(self.height));
        try appendIfdEntryLe(allocator, out, 258, 3, @intCast(self.component_count), bits_value);
        try appendIfdEntryLe(allocator, out, 259, 3, 1, 1);
        try appendIfdEntryLe(allocator, out, 262, 3, 1, switch (self.color_space) {
            .grayscale => if (self.white_is_zero) 0 else 1,
            .rgb => 2,
        });
        try appendIfdEntryLe(allocator, out, 273, 4, 1, self.raster_offset);
        try appendIfdEntryLe(allocator, out, 277, 3, 1, @intCast(self.component_count));
        try appendIfdEntryLe(allocator, out, 278, 4, 1, @intCast(self.height));
        try appendIfdEntryLe(allocator, out, 279, 4, 1, self.raster_bytes);
        try appendIfdEntryLe(allocator, out, 284, 3, 1, 1);
        try appendIfdEntryLe(allocator, out, 338, 3, 1, switch (self.alpha_mode) {
            .associated => 1,
            .unassociated => 2,
        });
        if (self.icc_len != 0) {
            try appendIfdEntryLe(allocator, out, 34675, 7, @intCast(self.icc_len), self.icc_offset);
        }
        try appendU32Le(allocator, out, 0);
        if (self.component_count == 4) {
            for (0..self.component_count) |_| try appendU16Le(allocator, out, self.bit_depth);
        }
    }
};

pub fn writeAlpha(io: std.Io, allocator: std.mem.Allocator, alpha: AlphaImage, path: []const u8) !void {
    const icc_profile = alpha.icc_profile;
    const layout = try AlphaLayout.init(
        alpha.width,
        alpha.height,
        alpha.bit_depth,
        alpha.color_space,
        alpha.alpha_mode,
        alpha.white_is_zero,
        if (icc_profile) |profile| profile.len else 0,
    );
    if (icc_profile) |profile| {
        if (profile.len == 0) return TiffError.InvalidTagValue;
    }
    const pixels = try std.math.mul(usize, alpha.width, alpha.height);
    const sample_count = try std.math.mul(usize, pixels, alpha.componentCount());
    if (alpha.samples.len != sample_count) return TiffError.InvalidTagValue;

    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(allocator);
    try out.ensureTotalCapacity(allocator, try layout.totalBytes());
    try layout.appendPrefix(allocator, &out);

    appendRasterLe(&out, alpha.samples, alpha.width * alpha.componentCount(), alpha.bit_depth) catch |err| switch (err) {
        error.InvalidTagValue => return TiffError.InvalidTagValue,
    };
    if (icc_profile) |profile| try out.appendSlice(allocator, profile);

    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = path, .data = out.items });
}

/// Streaming chunky gray+alpha or RGBA TIFF writer, the alpha counterpart of
/// `RgbBandWriter`. Output is byte-identical to `writeAlpha` for the same image.
pub const AlphaBandWriter = struct {
    io: std.Io,
    allocator: std.mem.Allocator,
    /// Holds the caller's `path`, which stays valid until `finish` or
    /// `deinit`.
    output: OutputFile,
    layout: AlphaLayout,
    icc_profile: ?[]const u8,
    raster: std.ArrayList(u8),
    rows_written: usize = 0,
    finished: bool = false,

    pub fn init(
        io: std.Io,
        allocator: std.mem.Allocator,
        path: []const u8,
        width: usize,
        height: usize,
        bit_depth: u8,
        color_space: AlphaColorSpace,
        alpha_mode: color.AlphaMode,
        white_is_zero: bool,
        icc_profile: ?[]const u8,
    ) !AlphaBandWriter {
        if (icc_profile) |profile| {
            if (profile.len == 0) return TiffError.InvalidTagValue;
        }
        const layout = try AlphaLayout.init(
            width,
            height,
            bit_depth,
            color_space,
            alpha_mode,
            white_is_zero,
            if (icc_profile) |profile| profile.len else 0,
        );

        var prefix: std.ArrayList(u8) = .empty;
        defer prefix.deinit(allocator);
        try prefix.ensureTotalCapacity(allocator, layout.raster_offset);
        try layout.appendPrefix(allocator, &prefix);
        std.debug.assert(prefix.items.len == layout.raster_offset);

        var output = try OutputFile.create(io, allocator, path);
        errdefer output.discard();
        try output.file.writeStreamingAll(io, prefix.items);
        return .{
            .io = io,
            .allocator = allocator,
            .output = output,
            .layout = layout,
            .icc_profile = icc_profile,
            .raster = .empty,
        };
    }

    pub fn writeRows(self: *AlphaBandWriter, samples: []const u16) !void {
        if (self.finished) return TiffError.InvalidTagValue;
        const row_samples = self.layout.width * self.layout.component_count;
        if (row_samples == 0 or samples.len % row_samples != 0) return TiffError.InvalidTagValue;
        const rows = samples.len / row_samples;
        if (rows == 0) return;
        if (try std.math.add(usize, self.rows_written, rows) > self.layout.height) {
            return TiffError.InvalidTagValue;
        }

        const bytes = rows * (rasterRowBytes(row_samples, self.layout.bit_depth) catch unreachable);
        try self.raster.resize(self.allocator, bytes);
        serializeRasterLe(self.raster.items, samples, row_samples, self.layout.bit_depth) catch |err| switch (err) {
            error.InvalidTagValue => return TiffError.InvalidTagValue,
        };
        try self.output.file.writeStreamingAll(self.io, self.raster.items);
        self.rows_written += rows;
    }

    pub fn finish(self: *AlphaBandWriter) !void {
        if (self.finished) return TiffError.InvalidTagValue;
        if (self.rows_written != self.layout.height) return TiffError.InvalidTagValue;
        if (self.icc_profile) |profile| try self.output.file.writeStreamingAll(self.io, profile);
        // Whether or not the file gets its name, nothing more is written.
        self.finished = true;
        self.output.commit() catch |err| {
            self.output.discard();
            return err;
        };
        self.raster.deinit(self.allocator);
        self.raster = .empty;
    }

    /// Safe to call after `finish`. Without it the image is incomplete: what
    /// was written is removed and the destination is as it was.
    pub fn deinit(self: *AlphaBandWriter) void {
        if (!self.finished) {
            self.finished = true;
            self.output.discard();
        }
        self.raster.deinit(self.allocator);
        self.raster = .empty;
    }
};

/// Band sink that interleaves two- or four-component bands into chunky
/// gray+alpha or RGBA rows and appends them to an `AlphaBandWriter`. Like the
/// other band sinks it takes the band types as `anytype`, so the TIFF layer
/// gains no dependency on the codestream layer.
pub const AlphaBandSink = struct {
    io: std.Io,
    allocator: std.mem.Allocator,
    path: []const u8,
    bit_depth: u8,
    alpha_mode: color.AlphaMode,
    icc_profile: ?[]const u8 = null,
    writer: ?AlphaBandWriter = null,
    rows: std.ArrayList(u16) = .empty,
    width: usize = 0,
    height: usize = 0,

    pub fn begin(self: *AlphaBandSink, info: anytype) !void {
        if (self.writer != null) return TiffError.InvalidTagValue;
        const components = info.components.len;
        if (components != 2 and components != 4) return TiffError.UnsupportedExtraSamples;
        for (info.components) |layout| {
            if (layout.bit_depth != self.bit_depth) return TiffError.InvalidTagValue;
        }
        self.width = info.width;
        self.height = info.height;
        self.writer = try AlphaBandWriter.init(
            self.io,
            self.allocator,
            self.path,
            info.width,
            info.height,
            self.bit_depth,
            if (components == 2) .grayscale else .rgb,
            self.alpha_mode,
            false,
            self.icc_profile,
        );
    }

    pub fn writeBand(self: *AlphaBandSink, region: anytype) !void {
        if (self.writer == null) return TiffError.InvalidTagValue;
        const writer = &self.writer.?;
        const components = region.components.len;
        if (components != writer.layout.component_count) return TiffError.InvalidTagValue;
        const pixels = try std.math.mul(usize, region.width, region.height);
        for (region.components) |component| {
            // The alpha profile has no subsampling, so every component window
            // is the band itself.
            if (component.width != region.width or component.height != region.height or
                component.stride != region.width or component.samples.len != pixels)
            {
                return TiffError.InvalidTagValue;
            }
        }
        try self.rows.resize(self.allocator, try std.math.mul(usize, pixels, components));
        const max_sample: u16 = if (self.bit_depth == 8)
            255
        else
            @intCast((@as(u32, 1) << @as(u5, @intCast(self.bit_depth))) - 1);
        for (0..pixels) |pixel| {
            for (region.components, 0..) |component, index| {
                const sample = component.samples[pixel];
                if (sample > max_sample) return TiffError.InvalidTagValue;
                self.rows.items[pixel * components + index] = sample;
            }
        }
        try writer.writeRows(self.rows.items);
    }

    pub fn finish(self: *AlphaBandSink) !void {
        if (self.writer == null) return TiffError.InvalidTagValue;
        try self.writer.?.finish();
    }

    pub fn deinit(self: *AlphaBandSink) void {
        if (self.writer) |*writer| writer.deinit();
        self.writer = null;
        self.rows.deinit(self.allocator);
        self.rows = .empty;
    }
};

/// Packs samples of 1..15 bits (other than 8) MSB-first, one padded row at a
/// time. A sample outside the depth's range fails closed.
fn serializeRasterPacked(raster: []u8, samples: []const u16, row_samples: usize, bit_depth: u8) error{InvalidTagValue}!void {
    if (bit_depth == 0 or bit_depth > 16 or row_samples == 0 or samples.len % row_samples != 0) {
        return error.InvalidTagValue;
    }
    const row_bytes = (row_samples * bit_depth + 7) / 8;
    std.debug.assert(raster.len == (samples.len / row_samples) * row_bytes);
    const max_sample: u32 = (@as(u32, 1) << @as(u5, @intCast(bit_depth))) - 1;
    var out: usize = 0;
    var row_start: usize = 0;
    while (row_start < samples.len) : (row_start += row_samples) {
        var accumulator: u32 = 0;
        var pending: u5 = 0;
        for (samples[row_start .. row_start + row_samples]) |sample| {
            if (sample > max_sample) return error.InvalidTagValue;
            accumulator = (accumulator << @as(u5, @intCast(bit_depth))) | sample;
            pending += @intCast(bit_depth);
            while (pending >= 8) {
                pending -= 8;
                raster[out] = @intCast((accumulator >> pending) & 0xff);
                out += 1;
            }
            accumulator &= (@as(u32, 1) << pending) - 1;
        }
        if (pending != 0) {
            raster[out] = @intCast((accumulator << @as(u5, @intCast(8 - pending))) & 0xff);
            out += 1;
        }
    }
    std.debug.assert(out == raster.len);
}

fn appendRasterLe(out: *std.ArrayList(u8), samples: []const u16, row_samples: usize, bit_depth: u8) error{InvalidTagValue}!void {
    const start = out.items.len;
    errdefer out.items.len = start;

    if (row_samples == 0 or samples.len % row_samples != 0) return error.InvalidTagValue;
    const row_bytes = rasterRowBytes(row_samples, bit_depth) catch return error.InvalidTagValue;
    const raster_len = (samples.len / row_samples) * row_bytes;
    std.debug.assert(out.capacity >= start + raster_len);
    out.items.len = start + raster_len;
    try serializeRasterLe(out.items[start..][0..raster_len], samples, row_samples, bit_depth);
}

/// Rows below which splitting the serialization costs more than it saves.
const parallel_raster_min_samples = 1 << 20;

const RasterSlice = struct {
    raster: []u8,
    samples: []const u16,
    row_samples: usize,
    bit_depth: u8,
    result: error{InvalidTagValue}!void = {},

    fn run(self: *RasterSlice) void {
        self.result = serializeRasterLe(self.raster, self.samples, self.row_samples, self.bit_depth);
    }
};

/// `appendRasterLe` with the rows split over up to `threads` workers; every
/// row is byte-aligned, so each worker serializes its rows independently.
fn appendRasterLeThreaded(out: *std.ArrayList(u8), samples: []const u16, row_samples: usize, bit_depth: u8, threads: usize) !void {
    if (threads < 2 or samples.len < parallel_raster_min_samples) return appendRasterLe(out, samples, row_samples, bit_depth);
    const start = out.items.len;
    errdefer out.items.len = start;

    if (row_samples == 0 or samples.len % row_samples != 0) return error.InvalidTagValue;
    const row_bytes = rasterRowBytes(row_samples, bit_depth) catch return error.InvalidTagValue;
    const rows = samples.len / row_samples;
    const raster_len = rows * row_bytes;
    std.debug.assert(out.capacity >= start + raster_len);
    out.items.len = start + raster_len;
    const raster = out.items[start..][0..raster_len];

    var slices: [max_raster_workers]RasterSlice = undefined;
    const workers = @min(@min(threads, max_raster_workers), rows);
    const rows_per_worker = (rows + workers - 1) / workers;
    var used: usize = 0;
    var row: usize = 0;
    while (row < rows) : (row += rows_per_worker) {
        const count = @min(rows_per_worker, rows - row);
        slices[used] = .{
            .raster = raster[row * row_bytes ..][0 .. count * row_bytes],
            .samples = samples[row * row_samples ..][0 .. count * row_samples],
            .row_samples = row_samples,
            .bit_depth = bit_depth,
        };
        used += 1;
    }
    if (!worker_pool.runJobs(RasterSlice, slices[0..used], RasterSlice.run)) {
        var spawned: [max_raster_workers]std.Thread = undefined;
        var spawn_count: usize = 0;
        defer for (spawned[0..spawn_count]) |thread| thread.join();
        while (spawn_count + 1 < used) : (spawn_count += 1) {
            spawned[spawn_count] = try std.Thread.spawn(.{}, RasterSlice.run, .{&slices[spawn_count]});
        }
        slices[used - 1].run();
        for (spawned[0..spawn_count]) |thread| thread.join();
        spawn_count = 0;
    }
    for (slices[0..used]) |slice| try slice.result;
}

/// The raster is memory-bound; more workers than this only contend.
const max_raster_workers = 8;

/// Bytes one raster row occupies. Eight- and sixteen-bit samples are whole
/// bytes; any other depth is packed MSB-first and each row is padded to a byte
/// boundary (TIFF 6.0, section 7), which is how libtiff and Kakadu lay out a
/// 12-bit image.
fn rasterRowBytes(row_samples: usize, bit_depth: u8) !usize {
    return switch (bit_depth) {
        8 => row_samples,
        16 => std.math.mul(usize, row_samples, 2),
        else => (try std.math.mul(usize, row_samples, bit_depth) + 7) / 8,
    };
}

/// Writes `samples` into `raster` in the TIFF little-endian layout for
/// `bit_depth`. Shared by the whole-image writers and the streaming band
/// writer, so both serialize identically. `row_samples` matters only for
/// packed depths, where every row is padded to a byte boundary.
fn serializeRasterLe(raster: []u8, samples: []const u16, row_samples: usize, bit_depth: u8) error{InvalidTagValue}!void {
    if (bit_depth != 8 and bit_depth != 16) return serializeRasterPacked(raster, samples, row_samples, bit_depth);
    if (bit_depth == 8) {
        std.debug.assert(raster.len == samples.len);
        var index: usize = 0;
        const max_value: SampleU16Vector = @splat(255);
        while (index + sample_lanes <= samples.len) : (index += sample_lanes) {
            const values: SampleU16Vector = samples[index..][0..sample_lanes].*;
            if (@reduce(.Or, values > max_value)) return error.InvalidTagValue;
            raster[index..][0..sample_lanes].* = @as(SampleU8Vector, @intCast(values));
        }
        while (index < samples.len) : (index += 1) {
            const sample = samples[index];
            if (sample > 255) return error.InvalidTagValue;
            raster[index] = @intCast(sample);
        }
        return;
    }

    std.debug.assert(raster.len == samples.len * 2);
    if (comptime builtin.target.cpu.arch.endian() == .little) {
        @memcpy(raster, std.mem.sliceAsBytes(samples));
        return;
    }

    for (samples, 0..) |sample, index| {
        const offset = index * 2;
        raster[offset] = @truncate(sample);
        raster[offset + 1] = @truncate(sample >> 8);
    }
}

const ParsedChunkyImage = struct {
    width: usize,
    height: usize,
    bit_depth: u8,
    photometric: u16,
    alpha_mode: ?color.AlphaMode,
    samples: []u16,
    icc_profile: ?[]u8,

    fn deinit(self: *ParsedChunkyImage, allocator: std.mem.Allocator) void {
        if (self.icc_profile) |profile| allocator.free(profile);
        allocator.free(self.samples);
        self.* = undefined;
    }
};

pub fn parse(allocator: std.mem.Allocator, bytes: []const u8) !DecodedImage {
    return decodedImage(allocator, try parseChunky(allocator, bytes));
}

/// Reads the page whose IFD starts at `ifd_offset`, one of the offsets
/// `pageOffsets` returns.
pub fn parsePage(allocator: std.mem.Allocator, bytes: []const u8, ifd_offset: usize) !DecodedImage {
    return parsePageThreaded(allocator, bytes, ifd_offset, 1);
}

/// `parsePage`, converting an uncompressed 8- or 16-bit raster's samples on
/// up to `threads` threads of the shared pool.
pub fn parsePageThreaded(allocator: std.mem.Allocator, bytes: []const u8, ifd_offset: usize, threads: usize) !DecodedImage {
    const endian = try headerEndian(bytes);
    return decodedImage(allocator, try parseChunkyAt(allocator, bytes, endian, ifd_offset, threads));
}

const max_ifds = 65536;

/// The IFD offsets of the pages of a TIFF, in file order. The whole IFD
/// chain is walked, so a chain that loops or points outside the file fails
/// closed rather than dropping the pages after the break. IFDs holding a
/// reduced-resolution copy (a thumbnail or pyramid level) or a transparency
/// mask, marked by NewSubfileType bits 0 and 2 or SubfileType 2, are not
/// pages and are skipped, as viewers skip them.
pub fn pageOffsets(allocator: std.mem.Allocator, bytes: []const u8) ![]usize {
    return walkPages(allocator, ByteSource{ .bytes = bytes }, bytes.len);
}

/// The number of pages `pageOffsets` would find, reading only the header and
/// the IFDs rather than the whole file; a batch uses it to plan the names of
/// every output before converting anything.
pub fn filePageCount(io: std.Io, allocator: std.mem.Allocator, path: []const u8) !usize {
    const file = try std.Io.Dir.cwd().openFile(io, path, .{});
    defer file.close(io);
    const size = try file.length(io);
    const pages = try walkPages(allocator, FileSource{ .io = io, .file = file }, size);
    defer allocator.free(pages);
    return pages.len;
}

const ByteSource = struct {
    bytes: []const u8,

    fn readAt(self: ByteSource, offset: u64, out: []u8) !void {
        @memcpy(out, self.bytes[@intCast(offset)..][0..out.len]);
    }
};

const FileSource = struct {
    io: std.Io,
    file: std.Io.File,

    fn readAt(self: FileSource, offset: u64, out: []u8) !void {
        if (try self.file.readPositionalAll(self.io, out, offset) != out.len) return TiffError.TruncatedData;
    }
};

/// Walks the IFD chain of a TIFF of `size` bytes through `source`, whose
/// `readAt` is only asked for ranges inside the file.
fn walkPages(allocator: std.mem.Allocator, source: anytype, size: u64) ![]usize {
    var header: [8]u8 = undefined;
    if (size < header.len) return TiffError.InvalidHeader;
    try source.readAt(0, &header);
    const endian = try headerEndian(&header);

    var pages: std.ArrayList(usize) = .empty;
    errdefer pages.deinit(allocator);
    var seen: std.AutoHashMapUnmanaged(usize, void) = .empty;
    defer seen.deinit(allocator);
    var block: std.ArrayList(u8) = .empty;
    defer block.deinit(allocator);

    var offset = @as(usize, try readU32(&header, 4, endian));
    if (offset == 0) return TiffError.InvalidIfd;
    while (offset != 0) {
        if (seen.count() >= max_ifds) return TiffError.InvalidIfd;
        const entry = try seen.getOrPut(allocator, offset);
        if (entry.found_existing) return TiffError.InvalidIfd;
        if (offset > size or size - offset < 2) return TiffError.InvalidIfd;
        var count_bytes: [2]u8 = undefined;
        try source.readAt(offset, &count_bytes);
        const entry_count = try readU16(&count_bytes, 0, endian);
        // The entries and the next-IFD pointer, read as one block.
        const block_len = @as(usize, entry_count) * 12 + 4;
        if (size - offset - 2 < block_len) return TiffError.InvalidIfd;
        try block.resize(allocator, block_len);
        try source.readAt(offset + 2, block.items);

        var reduced = false;
        for (0..entry_count) |index| {
            // Only inline single values are read, so the block is enough.
            const ifd_entry = try readEntry(block.items, index * 12, endian);
            switch (ifd_entry.tag) {
                254 => reduced = reduced or (try readSingleU32(block.items, endian, ifd_entry)) & 0b101 != 0,
                255 => reduced = reduced or (try readSingleU32(block.items, endian, ifd_entry)) == 2,
                else => {},
            }
        }
        if (!reduced) try pages.append(allocator, offset);
        offset = try readU32(block.items, block_len - 4, endian);
    }
    if (pages.items.len == 0) return TiffError.MissingRequiredTag;
    return pages.toOwnedSlice(allocator);
}

fn headerEndian(bytes: []const u8) !Endian {
    if (bytes.len < 8) return TiffError.InvalidHeader;
    const endian: Endian = if (std.mem.eql(u8, bytes[0..2], "II"))
        .little
    else if (std.mem.eql(u8, bytes[0..2], "MM"))
        .big
    else
        return TiffError.InvalidHeader;
    if (try readU16(bytes, 2, endian) != 42) return TiffError.InvalidHeader;
    return endian;
}

fn decodedImage(allocator: std.mem.Allocator, parsed: ParsedChunkyImage) DecodedImage {
    if (parsed.alpha_mode) |alpha_mode| {
        return .{ .alpha = .{
            .allocator = allocator,
            .width = parsed.width,
            .height = parsed.height,
            .bit_depth = parsed.bit_depth,
            .color_space = if (parsed.photometric == 2) .rgb else .grayscale,
            .alpha_mode = alpha_mode,
            .samples = parsed.samples,
            .white_is_zero = parsed.photometric == 0,
            .icc_profile = parsed.icc_profile,
        } };
    }
    return switch (parsed.photometric) {
        2 => .{ .rgb = .{
            .allocator = allocator,
            .width = parsed.width,
            .height = parsed.height,
            .bit_depth = parsed.bit_depth,
            .samples = parsed.samples,
            .icc_profile = parsed.icc_profile,
        } },
        0, 1 => .{ .grayscale = .{
            .allocator = allocator,
            .width = parsed.width,
            .height = parsed.height,
            .bit_depth = parsed.bit_depth,
            .samples = parsed.samples,
            .white_is_zero = parsed.photometric == 0,
            .icc_profile = parsed.icc_profile,
        } },
        else => unreachable,
    };
}

pub fn parseRgb(allocator: std.mem.Allocator, bytes: []const u8) !image.RgbImage {
    var parsed = try parseChunky(allocator, bytes);
    if (parsed.alpha_mode != null) {
        parsed.deinit(allocator);
        return TiffError.UnsupportedExtraSamples;
    }
    if (parsed.photometric != 2) {
        parsed.deinit(allocator);
        return TiffError.UnsupportedPhotometric;
    }
    return .{
        .allocator = allocator,
        .width = parsed.width,
        .height = parsed.height,
        .bit_depth = parsed.bit_depth,
        .samples = parsed.samples,
        .icc_profile = parsed.icc_profile,
    };
}

pub fn parseGray(allocator: std.mem.Allocator, bytes: []const u8) !image.GrayImage {
    var parsed = try parseChunky(allocator, bytes);
    if (parsed.alpha_mode != null) {
        parsed.deinit(allocator);
        return TiffError.UnsupportedExtraSamples;
    }
    if (parsed.photometric != 0 and parsed.photometric != 1) {
        parsed.deinit(allocator);
        return TiffError.UnsupportedPhotometric;
    }
    return .{
        .allocator = allocator,
        .width = parsed.width,
        .height = parsed.height,
        .bit_depth = parsed.bit_depth,
        .samples = parsed.samples,
        .white_is_zero = parsed.photometric == 0,
        .icc_profile = parsed.icc_profile,
    };
}

pub fn parseAlpha(allocator: std.mem.Allocator, bytes: []const u8) !AlphaImage {
    var parsed = try parseChunky(allocator, bytes);
    const alpha_mode = parsed.alpha_mode orelse {
        parsed.deinit(allocator);
        return TiffError.UnsupportedExtraSamples;
    };
    return .{
        .allocator = allocator,
        .width = parsed.width,
        .height = parsed.height,
        .bit_depth = parsed.bit_depth,
        .color_space = if (parsed.photometric == 2) .rgb else .grayscale,
        .alpha_mode = alpha_mode,
        .samples = parsed.samples,
        .white_is_zero = parsed.photometric == 0,
        .icc_profile = parsed.icc_profile,
    };
}

fn parseChunky(allocator: std.mem.Allocator, bytes: []const u8) !ParsedChunkyImage {
    const endian = try headerEndian(bytes);
    return parseChunkyAt(allocator, bytes, endian, @as(usize, try readU32(bytes, 4, endian)), 1);
}

fn parseChunkyAt(allocator: std.mem.Allocator, bytes: []const u8, endian: Endian, ifd_offset: usize, threads: usize) !ParsedChunkyImage {
    if (ifd_offset > bytes.len - 2) return TiffError.InvalidIfd;

    const entry_count = try readU16(bytes, ifd_offset, endian);
    const entries_offset = ifd_offset + 2;
    const entries_bytes = try std.math.mul(usize, entry_count, 12);
    if (entries_offset > bytes.len or bytes.len - entries_offset < entries_bytes) {
        return TiffError.InvalidIfd;
    }

    var width: ?u32 = null;
    var height: ?u32 = null;
    var compression: u16 = 1;
    var photometric: ?u16 = null;
    var bits_ref: ?ValueRef = null;
    var strip_offsets_ref: ?ValueRef = null;
    var strip_counts_ref: ?ValueRef = null;
    var samples_per_pixel: u16 = 1;
    var planar_config: u16 = 1;
    var sample_format: u16 = 1;
    var fill_order: u16 = 1;
    var rows_per_strip: u32 = std.math.maxInt(u32);
    var predictor: u16 = 1;
    var tile_width: ?u32 = null;
    var tile_length: ?u32 = null;
    var tile_offsets_ref: ?ValueRef = null;
    var tile_counts_ref: ?ValueRef = null;
    var jpeg_tables_ref: ?ValueRef = null;
    var ycbcr_coefficients_ref: ?ValueRef = null;
    var ycbcr_subsampling_ref: ?ValueRef = null;
    var reference_black_white_ref: ?ValueRef = null;
    var extra_samples_ref: ?ValueRef = null;
    var icc_profile_ref: ?ValueRef = null;

    for (0..entry_count) |i| {
        const entry = try readEntry(bytes, entries_offset + i * 12, endian);
        switch (entry.tag) {
            256 => width = try readSingleU32(bytes, endian, entry),
            257 => height = try readSingleU32(bytes, endian, entry),
            258 => bits_ref = try valueRef(bytes, entry),
            259 => compression = try readSingleU16(bytes, endian, entry),
            262 => photometric = try readSingleU16(bytes, endian, entry),
            266 => fill_order = try readSingleU16(bytes, endian, entry),
            273 => strip_offsets_ref = try valueRef(bytes, entry),
            277 => samples_per_pixel = try readSingleU16(bytes, endian, entry),
            278 => rows_per_strip = try readSingleU32(bytes, endian, entry),
            279 => strip_counts_ref = try valueRef(bytes, entry),
            284 => planar_config = try readSingleU16(bytes, endian, entry),
            317 => predictor = try readSingleU16(bytes, endian, entry),
            322 => tile_width = try readSingleU32(bytes, endian, entry),
            323 => tile_length = try readSingleU32(bytes, endian, entry),
            324 => tile_offsets_ref = try valueRef(bytes, entry),
            325 => tile_counts_ref = try valueRef(bytes, entry),
            347 => jpeg_tables_ref = try valueRef(bytes, entry),
            529 => ycbcr_coefficients_ref = try valueRef(bytes, entry),
            530 => ycbcr_subsampling_ref = try valueRef(bytes, entry),
            532 => reference_black_white_ref = try valueRef(bytes, entry),
            338 => {
                if (extra_samples_ref != null) return TiffError.InvalidIfd;
                extra_samples_ref = try valueRef(bytes, entry);
            },
            339 => sample_format = try readSampleFormat(bytes, endian, entry),
            34675 => icc_profile_ref = try valueRef(bytes, entry),
            else => {},
        }
    }

    const w = width orelse return TiffError.MissingRequiredTag;
    const h = height orelse return TiffError.MissingRequiredTag;
    const photo = photometric orelse return TiffError.MissingRequiredTag;
    // An image is stored either in strips or in tiles (TIFF 6.0 section
    // 15), never both.
    const tiled = tile_width != null or tile_length != null or
        tile_offsets_ref != null or tile_counts_ref != null;
    if (tiled and (strip_offsets_ref != null or strip_counts_ref != null)) return TiffError.InvalidTagValue;
    const offsets_ref = (if (tiled) tile_offsets_ref else strip_offsets_ref) orelse
        return TiffError.MissingRequiredTag;
    const counts_ref = (if (tiled) tile_counts_ref else strip_counts_ref) orelse
        return TiffError.MissingRequiredTag;

    if (w == 0 or h == 0) return TiffError.InvalidTagValue;
    const codec = tiff_compression.Compression.fromTag(compression) orelse
        return TiffError.UnsupportedCompression;
    const color_component_count: usize = switch (photo) {
        0, 1 => 1,
        2 => 3,
        // YCbCr is read only as JPEG-compressed data, which decodes to RGB.
        6 => if (codec == .jpeg) 3 else return TiffError.UnsupportedPhotometric,
        else => return TiffError.UnsupportedPhotometric,
    };
    const component_count = @as(usize, samples_per_pixel);
    if (component_count < color_component_count) return TiffError.InvalidTagValue;
    const extra_count = component_count - color_component_count;
    const alpha_mode: ?color.AlphaMode = switch (extra_count) {
        0 => no_alpha: {
            if (extra_samples_ref != null) return TiffError.InvalidTagValue;
            break :no_alpha null;
        },
        1 => has_alpha: {
            const extra = extra_samples_ref orelse return TiffError.InvalidTagValue;
            if (extra.count != 1) return TiffError.UnsupportedExtraSamples;
            break :has_alpha switch (try readU16Value(bytes, endian, extra, 0)) {
                1 => .associated,
                2 => .unassociated,
                else => return TiffError.UnsupportedExtraSamples,
            };
        },
        else => return TiffError.UnsupportedExtraSamples,
    };
    // PlanarConfiguration 2 stores each component in its own strips or
    // tiles; one component is the same either way.
    if (planar_config != 1 and planar_config != 2) return TiffError.UnsupportedPlanarConfiguration;
    const separate_planes = planar_config == 2 and component_count > 1;
    if (sample_format != 1) return TiffError.UnsupportedSampleFormat;
    const bit_values = bits_ref orelse return TiffError.UnsupportedBitsPerSample;
    if (bit_values.count != component_count) return TiffError.UnsupportedBitsPerSample;
    const bit_depth = try readU16Value(bytes, endian, bit_values, 0);
    var component: usize = 1;
    while (component < component_count) : (component += 1) {
        if (try readU16Value(bytes, endian, bit_values, component) != bit_depth) {
            return TiffError.UnsupportedBitsPerSample;
        }
    }
    // Depths other than 8 and 16 are packed MSB first with every row padded
    // to a byte boundary (TIFF 6.0 BitsPerSample, FillOrder 1), as libtiff and
    // the packed writer below lay them out.
    if (bit_depth == 0 or bit_depth > 16) return TiffError.UnsupportedBitsPerSample;
    const packed_depth = bit_depth != 8 and bit_depth != 16;
    // FillOrder 2 reverses the bits of every byte, which readers apply at any
    // depth; the samples would be read wrong, so fail closed.
    if (fill_order != 1) {
        return if (fill_order == 2) TiffError.UnsupportedBitsPerSample else TiffError.InvalidTagValue;
    }

    const width_usize = @as(usize, w);
    const height_usize = @as(usize, h);
    const pixels = try std.math.mul(usize, width_usize, height_usize);
    if (pixels > max_pixels) return TiffError.ImageTooLarge;
    const sample_count = try std.math.mul(usize, pixels, component_count);
    const bytes_per_sample: usize = if (bit_depth == 8) 1 else 2;
    const row_samples = try std.math.mul(usize, width_usize, component_count);
    const expected_raster_bytes = if (packed_depth)
        try std.math.mul(usize, height_usize, try rasterRowBytes(row_samples, @intCast(bit_depth)))
    else
        try std.math.mul(usize, sample_count, bytes_per_sample);

    if (offsets_ref.count != counts_ref.count or offsets_ref.count == 0) {
        return TiffError.InvalidTagValue;
    }

    var jpeg_layout: ?JpegLayout = null;
    if (codec == .jpeg) {
        // Baseline JPEG carries one or three 8-bit components; alpha, other
        // depths, and one JPEG per component plane are outside it.
        if (bit_depth != 8 or alpha_mode != null or separate_planes) return TiffError.UnsupportedCompression;
        jpeg_layout = .{
            .tables = if (jpeg_tables_ref) |ref| try byteSlice(bytes, ref) else null,
            .color = switch (photo) {
                0, 1 => .gray,
                2 => .rgb,
                6 => .ycbcr,
                else => unreachable,
            },
        };
        if (photo == 6) {
            jpeg_layout.?.subsampling = try readYcbcrSubsampling(bytes, endian, ycbcr_subsampling_ref);
            try requireDefaultYcbcr(bytes, endian, ycbcr_coefficients_ref, reference_black_white_ref);
        }
    }

    if (codec != .none or tiled or separate_planes) {
        var layout = ChunkLayout{
            .codec = codec,
            .predictor = predictor,
            .chunk_width = w,
            .chunk_height = rows_per_strip,
            .padded = false,
            .separate_planes = separate_planes,
            .jpeg = jpeg_layout,
            .offsets = offsets_ref,
            .counts = counts_ref,
            .width = width_usize,
            .height = height_usize,
            .samples_per_pixel = component_count,
            .bit_depth = @intCast(bit_depth),
            .sample_count = sample_count,
        };
        if (tiled) {
            layout.chunk_width = tile_width orelse return TiffError.MissingRequiredTag;
            layout.chunk_height = tile_length orelse return TiffError.MissingRequiredTag;
            layout.padded = true;
        }
        const samples = try readChunks(allocator, bytes, endian, layout);
        errdefer allocator.free(samples);
        const icc_profile = if (icc_profile_ref) |ref| try readIccProfile(allocator, bytes, endian, ref) else null;
        return .{
            .width = width_usize,
            .height = height_usize,
            .bit_depth = @as(u8, @intCast(bit_depth)),
            // JPEG YCbCr has been converted to RGB.
            .photometric = if (photo == 6) 2 else photo,
            .alpha_mode = alpha_mode,
            .samples = samples,
            .icc_profile = icc_profile,
        };
    }

    var total_strip_bytes: usize = 0;
    for (0..offsets_ref.count) |i| {
        const strip_count = try readU32Value(bytes, endian, counts_ref, i);
        total_strip_bytes = try std.math.add(usize, total_strip_bytes, strip_count);
    }
    if (total_strip_bytes != expected_raster_bytes) return TiffError.InvalidTagValue;

    const samples = try allocator.alloc(u16, sample_count);
    errdefer allocator.free(samples);

    // Packed rows may straddle strips only at row boundaries, but a strip
    // need not hold whole samples of the next row; gather the raster first.
    const packed_raster: []u8 = if (packed_depth) try allocator.alloc(u8, expected_raster_bytes) else &.{};
    defer if (packed_depth) allocator.free(packed_raster);
    var packed_cursor: usize = 0;
    // A large whole-byte raster is converted in sample ranges on the pool
    // once every strip has been checked.
    const parallel = !packed_depth and threads >= 2 and sample_count >= parallel_raster_min_samples;
    var strips: std.ArrayList(SampleStrip) = .empty;
    defer strips.deinit(allocator);

    var sample_index: usize = 0;
    for (0..offsets_ref.count) |strip| {
        const strip_offset = @as(usize, try readU32Value(bytes, endian, offsets_ref, strip));
        const strip_count = @as(usize, try readU32Value(bytes, endian, counts_ref, strip));
        if (strip_offset > bytes.len or bytes.len - strip_offset < strip_count) {
            return TiffError.TruncatedData;
        }
        const strip_bytes = bytes[strip_offset .. strip_offset + strip_count];
        if (packed_depth) {
            @memcpy(packed_raster[packed_cursor..][0..strip_bytes.len], strip_bytes);
            packed_cursor += strip_bytes.len;
            continue;
        }
        if (strip_bytes.len % bytes_per_sample != 0) return TiffError.InvalidTagValue;

        if (parallel) {
            try strips.append(allocator, .{ .bytes = strip_bytes, .first_sample = sample_index });
            sample_index += strip_bytes.len / bytes_per_sample;
        } else if (bit_depth == 8) {
            sample_index = widenU8Samples(samples, sample_index, strip_bytes);
        } else {
            sample_index = try readU16Samples(samples, sample_index, strip_bytes, endian);
        }
    }
    if (parallel and sample_index == sample_count) {
        try convertStripsThreaded(samples, strips.items, @intCast(bytes_per_sample), endian, threads);
    }

    if (packed_depth) {
        std.debug.assert(packed_cursor == packed_raster.len);
        unpackRasterPacked(samples, packed_raster, row_samples, @intCast(bit_depth));
        sample_index = sample_count;
    }
    if (sample_index != sample_count) return TiffError.InvalidTagValue;

    const icc_profile = if (icc_profile_ref) |ref| try readIccProfile(allocator, bytes, endian, ref) else null;
    errdefer if (icc_profile) |profile| allocator.free(profile);

    return .{
        .width = width_usize,
        .height = height_usize,
        .bit_depth = @as(u8, @intCast(bit_depth)),
        .photometric = photo,
        .alpha_mode = alpha_mode,
        .samples = samples,
        .icc_profile = icc_profile,
    };
}

/// Strips and tiles are both rectangles of the image laid out in a grid
/// (TIFF 6.0 sections 3 and 15): a strip is a chunk as wide as the image,
/// and the last strip is only as tall as the rows left. A tile always holds
/// its full width and length, padded past the right and bottom edges of the
/// image, and the padding is decoded and dropped.
const ChunkLayout = struct {
    codec: tiff_compression.Compression,
    predictor: u16,
    chunk_width: u32,
    chunk_height: u32,
    padded: bool,
    /// PlanarConfiguration 2: every chunk holds one component, and the
    /// chunks of component 0 come first, then those of component 1, and so
    /// on (TIFF 6.0 section 3).
    separate_planes: bool,
    jpeg: ?JpegLayout = null,
    offsets: ValueRef,
    counts: ValueRef,
    width: usize,
    height: usize,
    samples_per_pixel: usize,
    bit_depth: u8,
    sample_count: usize,
};

const JpegLayout = struct {
    tables: ?[]const u8,
    color: jpeg.TiffColor,
    subsampling: [2]u8 = .{ 1, 1 },
};

/// YCbCrSubSampling defaults to 2,2 (TIFF 6.0 section 21); baseline JPEG
/// allows luma factors of 1 or 2 with the vertical one at most the
/// horizontal one.
fn readYcbcrSubsampling(bytes: []const u8, endian: Endian, ref: ?ValueRef) ![2]u8 {
    const value = ref orelse return .{ 2, 2 };
    if (value.count != 2) return TiffError.InvalidTagValue;
    const horizontal = try readU16Value(bytes, endian, value, 0);
    const vertical = try readU16Value(bytes, endian, value, 1);
    if (horizontal < 1 or horizontal > 2 or vertical < 1 or vertical > 2 or vertical > horizontal) {
        return TiffError.UnsupportedCompression;
    }
    return .{ @intCast(horizontal), @intCast(vertical) };
}

/// JPEG decoding converts YCbCr with the JFIF (ITU-R BT.601 full-range)
/// equations. YCbCrCoefficients or ReferenceBlackWhite that say otherwise
/// would need a different conversion, so they fail closed.
fn requireDefaultYcbcr(bytes: []const u8, endian: Endian, coefficients: ?ValueRef, reference: ?ValueRef) !void {
    if (coefficients) |ref| {
        const expected = [_]f64{ 0.299, 0.587, 0.114 };
        if (ref.count != expected.len) return TiffError.InvalidTagValue;
        for (expected, 0..) |value, index| {
            if (@abs(try readRational(bytes, endian, ref, index) - value) > 0.0005) return TiffError.UnsupportedPhotometric;
        }
    }
    if (reference) |ref| {
        const expected = [_]f64{ 0, 255, 128, 255, 128, 255 };
        if (ref.count != expected.len) return TiffError.InvalidTagValue;
        for (expected, 0..) |value, index| {
            if (@abs(try readRational(bytes, endian, ref, index) - value) > 0.5) return TiffError.UnsupportedPhotometric;
        }
    }
}

fn readRational(bytes: []const u8, endian: Endian, ref: ValueRef, index: usize) !f64 {
    if (ref.field_type != 5 or index >= ref.count) return TiffError.InvalidTagValue;
    const offset = ref.offset orelse return TiffError.InvalidTagValue;
    const numerator = try readU32(bytes, offset + index * 8, endian);
    const denominator = try readU32(bytes, offset + index * 8 + 4, endian);
    if (denominator == 0) return TiffError.InvalidTagValue;
    return @as(f64, @floatFromInt(numerator)) / @as(f64, @floatFromInt(denominator));
}

/// The bytes of an UNDEFINED or BYTE tag stored out of line.
fn byteSlice(bytes: []const u8, ref: ValueRef) ![]const u8 {
    if (ref.field_type != 1 and ref.field_type != 7) return TiffError.InvalidTagValue;
    const offset = ref.offset orelse return TiffError.InvalidTagValue;
    return bytes[offset..][0..ref.count];
}

/// Decodes every compressed strip, or every tile, on its own: decompress
/// into a chunk raster laid out as uncompressed data, reverse the predictor
/// over the rows of the chunk, convert to samples, and copy the part inside
/// the image into place. A compressed chunk has no size of its own, only
/// the one the layout tags give, so the chunk count must match them.
fn readChunks(
    allocator: std.mem.Allocator,
    bytes: []const u8,
    endian: Endian,
    layout: ChunkLayout,
) ![]u16 {
    const packed_depth = layout.bit_depth != 8 and layout.bit_depth != 16;
    switch (layout.predictor) {
        1 => {},
        // Horizontal differencing is defined on whole 8- and 16-bit samples;
        // libtiff refuses it at other depths.
        2 => if (layout.codec.usesPredictor() and packed_depth) return TiffError.UnsupportedCompression,
        // Floating-point prediction needs floating-point samples.
        else => return TiffError.UnsupportedCompression,
    }
    if (layout.chunk_width == 0 or layout.chunk_height == 0) return TiffError.InvalidTagValue;
    // Strips never extend past the image; a tile may, up to its own size.
    const chunk_width: usize = if (layout.padded) layout.chunk_width else layout.width;
    const chunk_height: usize = if (layout.padded) layout.chunk_height else @min(layout.chunk_height, layout.height);
    // A tile is allocated whole before its data is read, so a few header
    // bytes could otherwise ask for gigabytes. Tiles up to 2048x2048 are
    // always taken; a larger one only when the image itself is as large.
    const chunk_pixels = try std.math.mul(usize, chunk_width, chunk_height);
    if (chunk_pixels > @max(layout.width * layout.height, max_default_tile_pixels)) return TiffError.ImageTooLarge;
    const across = (layout.width + chunk_width - 1) / chunk_width;
    const down = (layout.height + chunk_height - 1) / chunk_height;
    const planes: usize = if (layout.separate_planes) layout.samples_per_pixel else 1;
    const chunks_per_plane = try std.math.mul(usize, across, down);
    if (layout.offsets.count != try std.math.mul(usize, chunks_per_plane, planes)) return TiffError.InvalidTagValue;
    // Samples interleaved within one chunk: all components, or just one.
    const chunk_components: usize = if (layout.separate_planes) 1 else layout.samples_per_pixel;

    const chunk_row_samples = try std.math.mul(usize, chunk_width, chunk_components);
    const chunk_row_bytes = try rasterRowBytes(chunk_row_samples, layout.bit_depth);
    const raster = try allocator.alloc(u8, try std.math.mul(usize, chunk_row_bytes, chunk_height));
    defer allocator.free(raster);
    // A chunky strip spans the full image width, so its samples go straight
    // into place; tiles drop their padding and separate planes interleave
    // their component, both through a staging buffer.
    const staged = layout.padded or layout.separate_planes;
    const chunk_samples: []u16 = if (staged)
        try allocator.alloc(u16, try std.math.mul(usize, chunk_row_samples, chunk_height))
    else
        &.{};
    defer if (staged) allocator.free(chunk_samples);
    const samples = try allocator.alloc(u16, layout.sample_count);
    errdefer allocator.free(samples);

    const image_row_samples = layout.width * layout.samples_per_pixel;
    for (0..planes) |plane| for (0..down) |chunk_y| {
        for (0..across) |chunk_x| {
            const index = plane * chunks_per_plane + chunk_y * across + chunk_x;
            const offset = @as(usize, try readU32Value(bytes, endian, layout.offsets, index));
            const length = @as(usize, try readU32Value(bytes, endian, layout.counts, index));
            if (offset > bytes.len or bytes.len - offset < length) return TiffError.TruncatedData;

            const y0 = chunk_y * chunk_height;
            const x0 = chunk_x * chunk_width;
            const visible_rows = @min(chunk_height, layout.height - y0);
            const rows = if (layout.padded) chunk_height else visible_rows;
            const out = raster[0 .. rows * chunk_row_bytes];
            if (layout.jpeg) |jpeg_layout| {
                jpeg.decodeTiffChunk(allocator, bytes[offset..][0..length], .{
                    .tables = jpeg_layout.tables,
                    .color = jpeg_layout.color,
                    .subsampling = jpeg_layout.subsampling,
                    .width = chunk_width,
                    .rows = rows,
                }, out) catch |err| return switch (err) {
                    error.OutOfMemory => error.OutOfMemory,
                    jpeg.JpegError.UnsupportedFrame,
                    jpeg.JpegError.UnsupportedPrecision,
                    jpeg.JpegError.UnsupportedComponents,
                    jpeg.JpegError.UnsupportedSampling,
                    jpeg.JpegError.UnsupportedMultipleScans,
                    jpeg.JpegError.UnsupportedArithmeticCoding,
                    jpeg.JpegError.UnsupportedProgressive,
                    jpeg.JpegError.UnsupportedLossless,
                    => TiffError.UnsupportedCompression,
                    else => TiffError.InvalidCompressedData,
                };
            } else tiff_compression.decompressStrip(layout.codec, bytes[offset..][0..length], out) catch
                return TiffError.InvalidCompressedData;
            if (layout.predictor == 2 and layout.codec.usesPredictor()) {
                tiff_compression.undoHorizontalDifferencing(
                    out,
                    chunk_row_bytes,
                    chunk_components,
                    layout.bit_depth,
                    endian == .big,
                );
            }

            const decoded = if (staged)
                chunk_samples[0 .. rows * chunk_row_samples]
            else
                samples[y0 * image_row_samples ..][0 .. rows * chunk_row_samples];
            if (packed_depth) {
                unpackRasterPacked(decoded, out, chunk_row_samples, layout.bit_depth);
            } else if (layout.bit_depth == 8) {
                _ = widenU8Samples(decoded, 0, out);
            } else {
                _ = try readU16Samples(decoded, 0, out, endian);
            }

            if (!staged) continue;
            const visible_pixels = @min(chunk_width, layout.width - x0);
            for (0..visible_rows) |row| {
                const target = (y0 + row) * image_row_samples + x0 * layout.samples_per_pixel;
                const source = decoded[row * chunk_row_samples ..];
                if (layout.separate_planes) {
                    for (0..visible_pixels) |x| {
                        samples[target + x * layout.samples_per_pixel + plane] = source[x];
                    }
                } else {
                    const visible_samples = visible_pixels * layout.samples_per_pixel;
                    @memcpy(samples[target..][0..visible_samples], source[0..visible_samples]);
                }
            }
        }
    };
    return samples;
}

/// Inverse of `serializeRasterPacked`: MSB-first samples of `bit_depth`
/// bits, each row starting on a byte boundary. The caller sized `raster`
/// from the row count, so every read is in bounds.
fn unpackRasterPacked(samples: []u16, raster: []const u8, row_samples: usize, bit_depth: u8) void {
    std.debug.assert(bit_depth != 0 and bit_depth <= 16 and samples.len % row_samples == 0);
    const row_bytes = (row_samples * bit_depth + 7) / 8;
    std.debug.assert(raster.len == (samples.len / row_samples) * row_bytes);
    const depth: u5 = @intCast(bit_depth);
    var row_start: usize = 0;
    var cursor: usize = 0;
    while (row_start < samples.len) : (row_start += row_samples) {
        const row_end = cursor + row_bytes;
        var accumulator: u32 = 0;
        var pending: u5 = 0;
        for (samples[row_start .. row_start + row_samples]) |*sample| {
            while (pending < depth) {
                accumulator = (accumulator << 8) | raster[cursor];
                cursor += 1;
                pending += 8;
            }
            pending -= depth;
            sample.* = @intCast(accumulator >> pending);
            accumulator &= (@as(u32, 1) << pending) - 1;
        }
        // Padding bits at the end of the row are ignored.
        cursor = row_end;
    }
}

fn maxSampleForDepth(bit_depth: u8) u16 {
    std.debug.assert(bit_depth != 0 and bit_depth <= 16);
    return @intCast((@as(u32, 1) << @as(u5, @intCast(bit_depth))) - 1);
}

/// One strip of an uncompressed raster and the index of its first sample.
const SampleStrip = struct {
    bytes: []const u8,
    first_sample: usize,
};

/// Samples `begin..end` of the raster, taken from whichever strips hold them.
const SampleRangeJob = struct {
    samples: []u16,
    strips: []const SampleStrip,
    bytes_per_sample: u8,
    endian: Endian,
    begin: usize,
    end: usize,
    result: anyerror!void = {},

    fn run(job: *SampleRangeJob) void {
        job.result = job.convert();
    }

    fn convert(job: *SampleRangeJob) !void {
        const size: usize = job.bytes_per_sample;
        for (job.strips) |strip| {
            const strip_end = strip.first_sample + strip.bytes.len / size;
            const begin = @max(job.begin, strip.first_sample);
            const end = @min(job.end, strip_end);
            if (begin >= end) continue;
            const bytes = strip.bytes[(begin - strip.first_sample) * size .. (end - strip.first_sample) * size];
            if (size == 1) {
                _ = widenU8Samples(job.samples, begin, bytes);
            } else {
                _ = try readU16Samples(job.samples, begin, bytes, job.endian);
            }
        }
    }
};

/// Converts every strip's samples into `samples`, split in equal sample
/// ranges over up to `threads` threads (inline when the pool is busy).
fn convertStripsThreaded(samples: []u16, strips: []const SampleStrip, bytes_per_sample: u8, endian: Endian, threads: usize) !void {
    var jobs: [max_raster_workers]SampleRangeJob = undefined;
    const count = @min(threads, max_raster_workers);
    for (jobs[0..count], 0..) |*job, index| {
        job.* = .{
            .samples = samples,
            .strips = strips,
            .bytes_per_sample = bytes_per_sample,
            .endian = endian,
            .begin = samples.len * index / count,
            .end = samples.len * (index + 1) / count,
        };
    }
    if (!worker_pool.runJobs(SampleRangeJob, jobs[0..count], SampleRangeJob.run)) {
        for (jobs[0..count]) |*job| job.run();
    }
    for (jobs[0..count]) |job| try job.result;
}

fn widenU8Samples(out: []u16, start: usize, bytes: []const u8) usize {
    var index: usize = 0;
    while (index + sample_lanes <= bytes.len) : (index += sample_lanes) {
        const packed_bytes: SampleU8Vector = bytes[index..][0..sample_lanes].*;
        out[start + index ..][0..sample_lanes].* = @as(SampleU16Vector, @intCast(packed_bytes));
    }
    while (index < bytes.len) : (index += 1) {
        out[start + index] = bytes[index];
    }
    return start + bytes.len;
}

fn readU16Samples(out: []u16, start: usize, bytes: []const u8, endian: Endian) !usize {
    const sample_count = bytes.len / 2;
    if (comptime builtin.target.cpu.arch.endian() == .little) {
        if (endian == .little) {
            @memcpy(std.mem.sliceAsBytes(out[start..][0..sample_count]), bytes);
            return start + sample_count;
        }
    }

    var cursor: usize = 0;
    var sample_index = start;
    while (cursor < bytes.len) : (cursor += 2) {
        out[sample_index] = try readU16(bytes, cursor, endian);
        sample_index += 1;
    }
    return sample_index;
}

const ValueRef = struct {
    field_type: u16,
    count: usize,
    inline_value: u32,
    offset: ?usize,
};

fn readEntry(bytes: []const u8, offset: usize, endian: Endian) !IfdEntry {
    return .{
        .tag = try readU16(bytes, offset, endian),
        .field_type = try readU16(bytes, offset + 2, endian),
        .count = try readU32(bytes, offset + 4, endian),
        .value_or_offset = try readU32(bytes, offset + 8, endian),
    };
}

fn valueRef(bytes: []const u8, entry: IfdEntry) !ValueRef {
    const elem_size = typeSize(entry.field_type) orelse return TiffError.InvalidTagValue;
    const count = @as(usize, @intCast(entry.count));
    const byte_count = try std.math.mul(usize, count, elem_size);
    const offset: ?usize = if (byte_count <= 4) null else @as(usize, entry.value_or_offset);
    if (offset) |start| {
        if (start > bytes.len or bytes.len - start < byte_count) return TiffError.TruncatedData;
    }
    return .{
        .field_type = entry.field_type,
        .count = count,
        .inline_value = entry.value_or_offset,
        .offset = offset,
    };
}

fn typeSize(field_type: u16) ?usize {
    return switch (field_type) {
        1, 2, 7 => 1,
        3 => 2,
        4 => 4,
        5 => 8,
        else => null,
    };
}

fn readIccProfile(allocator: std.mem.Allocator, bytes: []const u8, endian: Endian, ref: ValueRef) ![]u8 {
    if (ref.count == 0 or ref.count > max_icc_profile_bytes) return TiffError.InvalidTagValue;
    if (ref.field_type != 1 and ref.field_type != 7) return TiffError.InvalidTagValue;
    const out = try allocator.alloc(u8, ref.count);
    errdefer allocator.free(out);
    if (ref.offset) |offset| {
        @memcpy(out, bytes[offset..][0..ref.count]);
    } else {
        var inline_bytes: [4]u8 = undefined;
        switch (endian) {
            .little => {
                inline_bytes[0] = @as(u8, @truncate(ref.inline_value));
                inline_bytes[1] = @as(u8, @truncate(ref.inline_value >> 8));
                inline_bytes[2] = @as(u8, @truncate(ref.inline_value >> 16));
                inline_bytes[3] = @as(u8, @truncate(ref.inline_value >> 24));
            },
            .big => {
                inline_bytes[0] = @as(u8, @truncate(ref.inline_value >> 24));
                inline_bytes[1] = @as(u8, @truncate(ref.inline_value >> 16));
                inline_bytes[2] = @as(u8, @truncate(ref.inline_value >> 8));
                inline_bytes[3] = @as(u8, @truncate(ref.inline_value));
            },
        }
        @memcpy(out, inline_bytes[0..ref.count]);
    }
    return out;
}

fn readSingleU16(bytes: []const u8, endian: Endian, entry: IfdEntry) !u16 {
    const ref = try valueRef(bytes, entry);
    if (ref.count != 1) return TiffError.InvalidTagValue;
    return readU16Value(bytes, endian, ref, 0);
}

fn readSingleU32(bytes: []const u8, endian: Endian, entry: IfdEntry) !u32 {
    const ref = try valueRef(bytes, entry);
    if (ref.count != 1) return TiffError.InvalidTagValue;
    return readU32Value(bytes, endian, ref, 0);
}

fn readSampleFormat(bytes: []const u8, endian: Endian, entry: IfdEntry) !u16 {
    const ref = try valueRef(bytes, entry);
    if (ref.count == 0) return TiffError.InvalidTagValue;
    const first = try readU16Value(bytes, endian, ref, 0);
    var index: usize = 1;
    while (index < ref.count) : (index += 1) {
        if (try readU16Value(bytes, endian, ref, index) != first) {
            return TiffError.UnsupportedSampleFormat;
        }
    }
    return first;
}

fn readU16Value(bytes: []const u8, endian: Endian, ref: ValueRef, index: usize) !u16 {
    if (index >= ref.count) return TiffError.InvalidTagValue;
    return switch (ref.field_type) {
        3 => if (ref.offset) |offset|
            try readU16(bytes, offset + index * 2, endian)
        else
            inlineU16(ref.inline_value, endian, index),
        else => TiffError.InvalidTagValue,
    };
}

fn readU32Value(bytes: []const u8, endian: Endian, ref: ValueRef, index: usize) !u32 {
    if (index >= ref.count) return TiffError.InvalidTagValue;
    return switch (ref.field_type) {
        3 => try readU16Value(bytes, endian, ref, index),
        4 => if (ref.offset) |offset| try readU32(bytes, offset + index * 4, endian) else ref.inline_value,
        else => TiffError.InvalidTagValue,
    };
}

fn inlineU16(value: u32, endian: Endian, index: usize) u16 {
    return switch (endian) {
        .little => @as(u16, @truncate(value >> @as(u5, @intCast(index * 16)))),
        .big => @as(u16, @truncate(value >> @as(u5, @intCast((1 - index) * 16)))),
    };
}

fn readU16(bytes: []const u8, offset: usize, endian: Endian) !u16 {
    const end = std.math.add(usize, offset, 2) catch return TiffError.TruncatedData;
    if (end > bytes.len) return TiffError.TruncatedData;
    return switch (endian) {
        .little => @as(u16, bytes[offset]) | (@as(u16, bytes[offset + 1]) << 8),
        .big => (@as(u16, bytes[offset]) << 8) | @as(u16, bytes[offset + 1]),
    };
}

fn readU32(bytes: []const u8, offset: usize, endian: Endian) !u32 {
    const end = std.math.add(usize, offset, 4) catch return TiffError.TruncatedData;
    if (end > bytes.len) return TiffError.TruncatedData;
    return switch (endian) {
        .little => @as(u32, bytes[offset]) |
            (@as(u32, bytes[offset + 1]) << 8) |
            (@as(u32, bytes[offset + 2]) << 16) |
            (@as(u32, bytes[offset + 3]) << 24),
        .big => (@as(u32, bytes[offset]) << 24) |
            (@as(u32, bytes[offset + 1]) << 16) |
            (@as(u32, bytes[offset + 2]) << 8) |
            @as(u32, bytes[offset + 3]),
    };
}

fn appendIfdEntryLe(
    allocator: std.mem.Allocator,
    out: *std.ArrayList(u8),
    tag: u16,
    field_type: u16,
    count: u32,
    value: u32,
) !void {
    try appendU16Le(allocator, out, tag);
    try appendU16Le(allocator, out, field_type);
    try appendU32Le(allocator, out, count);
    try appendU32Le(allocator, out, value);
}

fn appendU16Le(allocator: std.mem.Allocator, out: *std.ArrayList(u8), value: u16) !void {
    try out.append(allocator, @as(u8, @truncate(value)));
    try out.append(allocator, @as(u8, @truncate(value >> 8)));
}

fn appendU32Le(allocator: std.mem.Allocator, out: *std.ArrayList(u8), value: u32) !void {
    try out.append(allocator, @as(u8, @truncate(value)));
    try out.append(allocator, @as(u8, @truncate(value >> 8)));
    try out.append(allocator, @as(u8, @truncate(value >> 16)));
    try out.append(allocator, @as(u8, @truncate(value >> 24)));
}
