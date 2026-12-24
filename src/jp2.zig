const std = @import("std");
const color = @import("color.zig");
const image = @import("image.zig");
const profile_signaling = @import("profile_signaling.zig");
const rate_alloc = @import("rate_alloc.zig");
const tiff_ifd = @import("formats/tiff_ifd.zig");
const tlm = @import("tlm.zig");

pub const Jp2Error = error{
    ImageTooLarge,
    CodestreamTooLarge,
    InvalidCodestream,
    InvalidBox,
    MissingRequiredBox,
    PaletteIndexOutOfRange,
    UnsupportedColorSpace,
    UnsupportedProfile,
};

pub const ColorSpace = enum {
    unknown,
    grayscale,
    srgb,
    sycc,
    cmyk,
    cielab,
    esrgb,
    esycc,
    restricted_icc,

    pub fn label(self: ColorSpace) []const u8 {
        return switch (self) {
            .unknown => "unknown",
            .grayscale => "grayscale",
            .srgb => "sRGB",
            .sycc => "sYCC",
            .cmyk => "CMYK",
            .cielab => "CIELab",
            .esrgb => "e-sRGB",
            .esycc => "e-sYCC",
            .restricted_icc => "restricted ICC",
        };
    }

    /// Returns the standardized JP2/JPX Enumerated Colourspace value for
    /// colour spaces that can be carried by method 1 `colr` boxes.
    pub fn enumeratedCode(self: ColorSpace) ?u32 {
        return switch (self) {
            .cmyk => enum_cs_cmyk,
            .cielab => enum_cs_cielab,
            .srgb => enum_cs_srgb,
            .grayscale => enum_cs_grayscale,
            .sycc => enum_cs_sycc,
            .esrgb => enum_cs_esrgb,
            .esycc => enum_cs_esycc,
            .unknown, .restricted_icc => null,
        };
    }
};

pub const Info = struct {
    width: u32,
    height: u32,
    components: u16,
    output_components: u16,
    /// Uniform component precision, or zero when `component_bit_depths`
    /// contains a mixed BPCC layout.
    bits_per_component: u8,
    component_bit_depths: [color.max_components]u8,
    component_xrsiz: [color.max_components]u8,
    component_yrsiz: [color.max_components]u8,
    image_origin_x: u32 = 0,
    image_origin_y: u32 = 0,
    tile_origin_x: u32 = 0,
    tile_origin_y: u32 = 0,
    color_space: ColorSpace = .unknown,
    has_palette: bool = false,
    palette_entries: u16 = 0,
    palette_bits_per_component: u8 = 0,
    has_icc_profile: bool = false,
    icc_profile_bytes: usize = 0,
    alpha_mode: ?AlphaMode = null,
    codestream_bytes: usize,
    /// A JPH file (brand `jph `, ITU-T T.814 Annex D) rather than JP2.
    high_throughput: bool = false,

    pub fn componentBitDepth(self: Info, component: usize) ?u8 {
        if (component >= self.components) return null;
        return self.component_bit_depths[component];
    }

    pub fn componentSampling(self: Info, component: usize) ?[2]u8 {
        if (component >= self.components) return null;
        return .{ self.component_xrsiz[component], self.component_yrsiz[component] };
    }
};

/// Opaque metadata payloads carried in interoperable JP2 UUID boxes. EXIF is
/// a standalone TIFF stream without the JPEG `Exif\0\0` prefix; XMP is one
/// UTF-8 XML packet; IPTC is one or more complete IIM datasets.
pub const Metadata = struct {
    exif: ?[]const u8 = null,
    xmp: ?[]const u8 = null,
    iptc: ?[]const u8 = null,
};

pub const OwnedMetadata = struct {
    allocator: std.mem.Allocator,
    exif: ?[]u8 = null,
    xmp: ?[]u8 = null,
    iptc: ?[]u8 = null,

    pub fn deinit(self: *OwnedMetadata) void {
        if (self.exif) |value| self.allocator.free(value);
        if (self.xmp) |value| self.allocator.free(value);
        if (self.iptc) |value| self.allocator.free(value);
        self.* = undefined;
    }
};

/// JP2 channel-definition semantics for a whole-image alpha channel. TIFF
/// ExtraSamples value 2 maps to unassociated; value 1 maps to associated.
pub const AlphaMode = color.AlphaMode;

/// The bounded JP2 Part 1 palette profile currently accepted by z2000:
/// three unsigned, uniform 8- or 16-bit columns mapped to sRGB.
pub const Palette = struct {
    allocator: std.mem.Allocator,
    entries: u16,
    bit_depth: u8,
    samples: []u16,

    pub fn deinit(self: *Palette) void {
        self.allocator.free(self.samples);
        self.* = undefined;
    }

    pub fn expand(self: Palette, allocator: std.mem.Allocator, indexed: image.GrayImage) !image.RgbImage {
        if (self.entries == 0 or (self.bit_depth != 8 and self.bit_depth != 16)) {
            return Jp2Error.UnsupportedProfile;
        }
        const expected_palette_samples = std.math.mul(usize, @as(usize, self.entries), 3) catch
            return Jp2Error.ImageTooLarge;
        if (self.samples.len != expected_palette_samples) return Jp2Error.InvalidBox;
        const pixel_count = std.math.mul(usize, indexed.width, indexed.height) catch
            return Jp2Error.ImageTooLarge;
        if (indexed.samples.len != pixel_count) return Jp2Error.InvalidBox;
        const output_samples = std.math.mul(usize, pixel_count, 3) catch
            return Jp2Error.ImageTooLarge;
        const samples = try allocator.alloc(u16, output_samples);
        errdefer allocator.free(samples);

        try self.expandSamples(samples, indexed.samples);
        return .{
            .allocator = allocator,
            .width = indexed.width,
            .height = indexed.height,
            .bit_depth = self.bit_depth,
            .samples = samples,
        };
    }

    /// Expands `indices` into RGB triples. Shared by whole-image expansion and
    /// the streaming band conversion, so both reject the same out-of-range
    /// index. `destination` must hold three samples per index.
    pub fn expandSamples(self: Palette, destination: []u16, indices: []const u16) !void {
        if (self.entries == 0 or (self.bit_depth != 8 and self.bit_depth != 16)) {
            return Jp2Error.UnsupportedProfile;
        }
        const expected_palette_samples = std.math.mul(usize, @as(usize, self.entries), 3) catch
            return Jp2Error.ImageTooLarge;
        if (self.samples.len != expected_palette_samples) return Jp2Error.InvalidBox;
        const expected = std.math.mul(usize, indices.len, 3) catch return Jp2Error.ImageTooLarge;
        if (destination.len != expected) return Jp2Error.InvalidBox;

        for (indices, 0..) |palette_index, pixel_index| {
            if (palette_index >= self.entries) return Jp2Error.PaletteIndexOutOfRange;
            const source = @as(usize, palette_index) * 3;
            @memcpy(destination[pixel_index * 3 ..][0..3], self.samples[source..][0..3]);
        }
    }
};

const BoxType = enum(u32) {
    signature = fourcc("jP  "),
    file_type = fourcc("ftyp"),
    jp2_header = fourcc("jp2h"),
    image_header = fourcc("ihdr"),
    bits_per_component = fourcc("bpcc"),
    color = fourcc("colr"),
    palette = fourcc("pclr"),
    component_mapping = fourcc("cmap"),
    channel_definition = fourcc("cdef"),
    resolution = fourcc("res "),
    capture_resolution = fourcc("resc"),
    display_resolution = fourcc("resd"),
    contiguous_codestream = fourcc("jp2c"),
    xml = fourcc("xml "),
    uuid = fourcc("uuid"),
    uuid_info = fourcc("uinf"),
};

const signature_payload = [_]u8{ 0x0d, 0x0a, 0x87, 0x0a };
const uuid_exif = [16]u8{ 'J', 'p', 'g', 'T', 'i', 'f', 'f', 'E', 'x', 'i', 'f', '-', '>', 'J', 'P', '2' };
const uuid_exif_adobe = [16]u8{ 0x05, 0x37, 0xcd, 0xab, 0x9d, 0x0c, 0x44, 0x31, 0xa7, 0x2a, 0xfa, 0x56, 0x1f, 0x2a, 0x11, 0x3e };
const uuid_xmp = [16]u8{ 0xbe, 0x7a, 0xcf, 0xcb, 0x97, 0xa9, 0x42, 0xe8, 0x9c, 0x71, 0x99, 0x94, 0x91, 0xe3, 0xaf, 0xac };
const uuid_iptc = [16]u8{ 0x33, 0xc7, 0xa4, 0xd2, 0xb8, 0x1d, 0x47, 0x23, 0xa0, 0xba, 0xf1, 0xa3, 0xe0, 0x97, 0xad, 0x38 };
const uuid_iptc_alternate = [16]u8{ 0x09, 0xa1, 0x4e, 0x97, 0xc0, 0xb4, 0x42, 0xe0, 0xbe, 0xbf, 0x36, 0xdf, 0x6f, 0x0c, 0xe3, 0x6f };
const brand_jp2 = fourcc("jp2 ");
/// The JPH file of ITU-T T.814 Annex D: a JP2 file around an HTJ2K
/// codestream.
const brand_jph = fourcc("jph ");
const enum_cs_cmyk: u32 = 12;
const enum_cs_cielab: u32 = 14;
const enum_cs_srgb: u32 = 16;
const enum_cs_grayscale: u32 = 17;
const enum_cs_sycc: u32 = 18;
const enum_cs_esrgb: u32 = 20;
const enum_cs_esycc: u32 = 24;
const marker_soc = 0xff4f;
const marker_cap = 0xff50;
const marker_siz = 0xff51;
const marker_cod = 0xff52;
const marker_coc = 0xff53;
const marker_tlm = 0xff55;
const marker_prf = 0xff56;
const marker_cpf = 0xff59;
const marker_plm = 0xff57;
const marker_plt = 0xff58;
const marker_qcd = 0xff5c;
const marker_qcc = 0xff5d;
const marker_rgn = 0xff5e;
const marker_poc = 0xff5f;
const marker_ppm = 0xff60;
const marker_ppt = 0xff61;
const marker_crg = 0xff63;
const marker_com = 0xff64;
const marker_sot = 0xff90;
const marker_sop = 0xff91;
const marker_eph = 0xff92;
const marker_sod = 0xff93;
const marker_eoc = 0xffd9;

const CodestreamShape = struct {
    width: u32,
    height: u32,
    components: u16,
    bits_per_component: u8,
    component_bit_depths: [color.max_components]u8 = @splat(0),
    require_unit_sampling: bool = true,
    /// A JPH file, which shall carry an HTJ2K codestream (T.814 D.5).
    high_throughput: bool = false,
};

const CodestreamGeometry = struct {
    xrsiz: [color.max_components]u8 = @splat(0),
    yrsiz: [color.max_components]u8 = @splat(0),
    image_origin_x: u32 = 0,
    image_origin_y: u32 = 0,
    tile_origin_x: u32 = 0,
    tile_origin_y: u32 = 0,
};

const CodSegmentInfo = struct {
    levels: u8,
    layers: u16,
    transform: u8,
    sop: bool,
    eph: bool,
};

// TLM entries are tile-part sized, and multi-part tiles multiply them (Kakadu
// pads every tile to a fixed TNsot, so a 1024-tile grid with five resolution
// parts already carries 5120). The entries are therefore collected into
// allocated lists rather than a fixed-capacity array.
const TlmState = struct {
    next_segment_index: u16 = 0,
    lengths: std.ArrayList(u32) = .empty,
    tile_indices: std.ArrayList(u16) = .empty,
    count: usize = 0,
    saw: bool = false,

    fn deinit(self: *TlmState, allocator: std.mem.Allocator) void {
        self.lengths.deinit(allocator);
        self.tile_indices.deinit(allocator);
        self.* = .{};
    }
};

const PltState = struct {
    expected_segment_index: u8 = 0,
    packet_bytes: usize = 0,
    saw: bool = false,
};

const PptState = struct {
    expected_segment_index: u16 = 0,
    header_bytes: usize = 0,
    saw: bool = false,
};

const PpmState = struct {
    expected_segment_index: u16 = 0,
    saw: bool = false,
};

pub fn wrapRgbCodestream(
    allocator: std.mem.Allocator,
    input: image.RgbImage,
    codestream: []const u8,
) ![]u8 {
    return wrapCodestream(allocator, try rgbWrapProfile(input), codestream);
}

/// The bytes of `wrapRgbCodestream`'s file that precede the codestream (up
/// to the contiguous codestream box's header), for a writer that emits them
/// and then `codestream` itself instead of a copy of both.
pub fn wrapRgbCodestreamHeader(
    allocator: std.mem.Allocator,
    input: image.RgbImage,
    codestream: []const u8,
) ![]u8 {
    return wrapCodestreamHeader(allocator, try rgbWrapProfile(input), codestream);
}

fn rgbWrapProfile(input: image.RgbImage) !WrapProfile {
    if (input.width == 0 or input.height == 0) return Jp2Error.InvalidBox;
    if (input.width > std.math.maxInt(u32) or input.height > std.math.maxInt(u32)) {
        return Jp2Error.ImageTooLarge;
    }
    if (input.bit_depth == 0 or input.bit_depth > 16) return Jp2Error.UnsupportedProfile;
    const pixels = try std.math.mul(usize, input.width, input.height);
    const expected_samples = try std.math.mul(usize, pixels, 3);
    if (input.samples.len != expected_samples) return Jp2Error.InvalidBox;

    return .{
        .width = @intCast(input.width),
        .height = @intCast(input.height),
        .components = 3,
        .bits_per_component = input.bit_depth,
        .enumerated_color_space = enum_cs_srgb,
        .icc_profile = input.icc_profile,
    };
}

/// Wraps an unsigned, non-subsampled one-component codestream in the JP2
/// baseline grayscale colour space. TIFF WhiteIsZero samples must be inverted
/// before codestream encoding; accepting them here would silently change their
/// colour meaning because JP2 enumerated grayscale uses zero as black.
pub fn wrapGrayCodestream(
    allocator: std.mem.Allocator,
    input: image.GrayImage,
    codestream: []const u8,
) ![]u8 {
    if (input.width == 0 or input.height == 0) return Jp2Error.InvalidBox;
    if (input.width > std.math.maxInt(u32) or input.height > std.math.maxInt(u32)) {
        return Jp2Error.ImageTooLarge;
    }
    if (input.bit_depth == 0 or input.bit_depth > 16) return Jp2Error.UnsupportedProfile;
    const expected_samples = try std.math.mul(usize, input.width, input.height);
    if (input.samples.len != expected_samples) return Jp2Error.InvalidBox;
    if (input.white_is_zero) return Jp2Error.UnsupportedProfile;

    return wrapCodestream(allocator, .{
        .width = @intCast(input.width),
        .height = @intCast(input.height),
        .components = 1,
        .bits_per_component = input.bit_depth,
        .enumerated_color_space = enum_cs_grayscale,
        .icc_profile = input.icc_profile,
    }, codestream);
}

/// Wraps the bounded no-alpha planar profile. Mixed unsigned 8/16-bit
/// components use JP2's variable-BPC `ihdr` value and a matching `BPCC` box.
pub fn wrapPlanarCodestream(
    allocator: std.mem.Allocator,
    input: color.SamplePlanes,
    icc_profile: ?[]const u8,
    codestream: []const u8,
) ![]u8 {
    if (input.planes.len != 1 and input.planes.len != 3) return Jp2Error.UnsupportedProfile;
    return wrapPlanarEnumeratedCodestream(
        allocator,
        input,
        if (input.planes.len == 1) enum_cs_grayscale else enum_cs_srgb,
        icc_profile,
        codestream,
    );
}

/// Wraps full-resolution native planes with an explicit non-display colour
/// interpretation. This is a signalling and sample-preservation boundary:
/// CMYK, e-sRGB, e-sYCC, and default-parameter CIELab are not converted.
pub fn wrapPlanarColorCodestream(
    allocator: std.mem.Allocator,
    input: color.SamplePlanes,
    color_space: ColorSpace,
    codestream: []const u8,
) ![]u8 {
    const enumerated_color_space = color_space.enumeratedCode() orelse
        return Jp2Error.UnsupportedColorSpace;
    const expected_components: usize = switch (color_space) {
        .cmyk => 4,
        .cielab, .esrgb, .esycc => 3,
        else => return Jp2Error.UnsupportedColorSpace,
    };
    if (input.planes.len != expected_components) return Jp2Error.UnsupportedColorSpace;
    return wrapPlanarEnumeratedCodestream(
        allocator,
        input,
        enumerated_color_space,
        null,
        codestream,
    );
}

fn wrapPlanarEnumeratedCodestream(
    allocator: std.mem.Allocator,
    input: color.SamplePlanes,
    enumerated_color_space: u32,
    icc_profile: ?[]const u8,
    codestream: []const u8,
) ![]u8 {
    if (input.width == 0 or input.height == 0) return Jp2Error.InvalidBox;
    if (input.width > std.math.maxInt(u32) or input.height > std.math.maxInt(u32)) {
        return Jp2Error.ImageTooLarge;
    }
    if (input.planes.len == 0 or input.planes.len > color.max_components) {
        return Jp2Error.UnsupportedProfile;
    }
    const pixels = std.math.mul(usize, input.width, input.height) catch return Jp2Error.ImageTooLarge;
    var component_bit_depths: [color.max_components]u8 = @splat(0);
    for (input.planes, 0..) |plane, component| {
        if (plane.len != pixels) return Jp2Error.InvalidBox;
        const component_depth = input.componentBitDepth(component) orelse return Jp2Error.UnsupportedProfile;
        if (component_depth == 0 or component_depth > 16) return Jp2Error.UnsupportedProfile;
        component_bit_depths[component] = component_depth;
    }
    const mixed = input.bit_depth == 0;
    if (mixed) {
        var differs = false;
        for (1..input.planes.len) |component| {
            if (component_bit_depths[component] != component_bit_depths[0]) {
                differs = true;
                break;
            }
        }
        if (!differs) return Jp2Error.InvalidBox;
    } else if (input.bit_depth > 16) {
        return Jp2Error.UnsupportedProfile;
    } else {
        for (component_bit_depths[0..input.planes.len]) |component_depth| {
            if (component_depth != input.bit_depth) return Jp2Error.InvalidBox;
        }
    }

    return wrapCodestream(allocator, .{
        .width = @intCast(input.width),
        .height = @intCast(input.height),
        .components = @intCast(input.planes.len),
        .bits_per_component = input.bit_depth,
        .component_bit_depths = component_bit_depths,
        .enumerated_color_space = enumerated_color_space,
        .icc_profile = icc_profile,
    }, codestream);
}

/// Wraps the bounded F2 alpha layouts: gray+alpha (2 components) or RGBA
/// (4 components), with the alpha plane last. Gray+alpha remains no-MCT;
/// reversible RGBA may signal MCT=1 for RCT over the RGB triplet only.
pub fn wrapPlanarAlphaCodestream(
    allocator: std.mem.Allocator,
    input: color.SamplePlanes,
    alpha_mode: AlphaMode,
    icc_profile: ?[]const u8,
    codestream: []const u8,
) ![]u8 {
    if (input.width == 0 or input.height == 0) return Jp2Error.InvalidBox;
    if (input.width > std.math.maxInt(u32) or input.height > std.math.maxInt(u32)) {
        return Jp2Error.ImageTooLarge;
    }
    if (input.bit_depth == 0 or input.bit_depth > 16) return Jp2Error.UnsupportedProfile;
    if (input.planes.len != 2 and input.planes.len != 4) return Jp2Error.UnsupportedProfile;
    const pixels = std.math.mul(usize, input.width, input.height) catch
        return Jp2Error.ImageTooLarge;
    for (input.planes) |plane| {
        if (plane.len != pixels) return Jp2Error.InvalidBox;
    }

    return wrapCodestream(allocator, .{
        .width = @intCast(input.width),
        .height = @intCast(input.height),
        .components = @intCast(input.planes.len),
        .bits_per_component = input.bit_depth,
        .enumerated_color_space = if (input.planes.len == 2) enum_cs_grayscale else enum_cs_srgb,
        .icc_profile = icc_profile,
        .alpha_mode = alpha_mode,
    }, codestream);
}

pub fn wrapPaletteCodestream(
    allocator: std.mem.Allocator,
    indexed: image.GrayImage,
    palette: Palette,
    codestream: []const u8,
) ![]u8 {
    if (indexed.width == 0 or indexed.height == 0) return Jp2Error.InvalidBox;
    if (indexed.width > std.math.maxInt(u32) or indexed.height > std.math.maxInt(u32)) {
        return Jp2Error.ImageTooLarge;
    }
    if (indexed.bit_depth != 8 and indexed.bit_depth != 16) return Jp2Error.UnsupportedProfile;
    const expected_indices = std.math.mul(usize, indexed.width, indexed.height) catch
        return Jp2Error.ImageTooLarge;
    if (indexed.samples.len != expected_indices) return Jp2Error.InvalidBox;
    if (indexed.white_is_zero or indexed.icc_profile != null) {
        return Jp2Error.UnsupportedProfile;
    }
    if (palette.entries == 0 or (palette.bit_depth != 8 and palette.bit_depth != 16)) {
        return Jp2Error.UnsupportedProfile;
    }
    const expected_palette_samples = std.math.mul(usize, @as(usize, palette.entries), 3) catch
        return Jp2Error.ImageTooLarge;
    if (palette.samples.len != expected_palette_samples) return Jp2Error.InvalidBox;
    const palette_max: u16 = if (palette.bit_depth == 16)
        std.math.maxInt(u16)
    else
        std.math.maxInt(u8);
    for (palette.samples) |sample| {
        if (sample > palette_max) return Jp2Error.InvalidBox;
    }
    for (indexed.samples) |palette_index| {
        if (palette_index >= palette.entries) return Jp2Error.PaletteIndexOutOfRange;
    }

    return wrapCodestream(allocator, .{
        .width = @intCast(indexed.width),
        .height = @intCast(indexed.height),
        .components = 1,
        .bits_per_component = indexed.bit_depth,
        .enumerated_color_space = enum_cs_srgb,
        .icc_profile = null,
        .palette = palette,
    }, codestream);
}

const WrapProfile = struct {
    width: u32,
    height: u32,
    components: u16,
    bits_per_component: u8,
    component_bit_depths: [color.max_components]u8 = @splat(0),
    enumerated_color_space: u32,
    icc_profile: ?[]const u8,
    palette: ?Palette = null,
    alpha_mode: ?AlphaMode = null,
};

fn appendAlphaChannelDefinition(
    allocator: std.mem.Allocator,
    jp2_header: *std.ArrayList(u8),
    components: u16,
    alpha_mode: AlphaMode,
) !void {
    if (components != 2 and components != 4) return Jp2Error.UnsupportedProfile;
    var cdef: std.ArrayList(u8) = .empty;
    defer cdef.deinit(allocator);
    try appendU16Be(allocator, &cdef, components);
    const color_components = components - 1;
    for (0..color_components) |component| {
        try appendU16Be(allocator, &cdef, @intCast(component));
        try appendU16Be(allocator, &cdef, 0);
        try appendU16Be(allocator, &cdef, @intCast(component + 1));
    }
    try appendU16Be(allocator, &cdef, color_components);
    try appendU16Be(allocator, &cdef, switch (alpha_mode) {
        .unassociated => 1,
        .associated => 2,
    });
    try appendU16Be(allocator, &cdef, 0);
    try appendBox(allocator, jp2_header, .channel_definition, cdef.items);
}

fn wrapCodestream(
    allocator: std.mem.Allocator,
    profile: WrapProfile,
    codestream: []const u8,
) ![]u8 {
    const header = try wrapCodestreamHeader(allocator, profile, codestream);
    defer allocator.free(header);
    const out = try allocator.alloc(u8, header.len + codestream.len);
    @memcpy(out[0..header.len], header);
    @memcpy(out[header.len..], codestream);
    return out;
}

/// `wrapCodestream` up to and including the contiguous codestream box's
/// header; the codestream itself follows it.
fn wrapCodestreamHeader(
    allocator: std.mem.Allocator,
    profile: WrapProfile,
    codestream: []const u8,
) ![]u8 {
    // An HTJ2K codestream goes in a JPH file, a Part 1 one in a JP2 file
    // (T.814 D.5).
    const high_throughput = codestreamDeclaresHighThroughput(codestream);
    try validateCodestreamPayload(allocator, codestream, .{
        .width = profile.width,
        .height = profile.height,
        .components = profile.components,
        .bits_per_component = profile.bits_per_component,
        .component_bit_depths = profile.component_bit_depths,
        .high_throughput = high_throughput,
    }, null);
    if (codestream.len > std.math.maxInt(u32) - 8) return Jp2Error.CodestreamTooLarge;

    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);

    try appendBox(allocator, &out, .signature, signature_payload[0..]);

    var ftyp: std.ArrayList(u8) = .empty;
    defer ftyp.deinit(allocator);
    const brand = if (high_throughput) "jph " else "jp2 ";
    try appendFourcc(allocator, &ftyp, brand);
    try appendU32Be(allocator, &ftyp, 0);
    try appendFourcc(allocator, &ftyp, brand);
    try appendBox(allocator, &out, .file_type, ftyp.items);

    var jp2h: std.ArrayList(u8) = .empty;
    defer jp2h.deinit(allocator);

    var ihdr: std.ArrayList(u8) = .empty;
    defer ihdr.deinit(allocator);
    try appendU32Be(allocator, &ihdr, profile.height);
    try appendU32Be(allocator, &ihdr, profile.width);
    try appendU16Be(allocator, &ihdr, profile.components);
    try ihdr.append(allocator, if (profile.bits_per_component == 0) 255 else profile.bits_per_component - 1);
    try ihdr.append(allocator, 7);
    try ihdr.append(allocator, 0);
    try ihdr.append(allocator, 0);
    try appendBox(allocator, &jp2h, .image_header, ihdr.items);

    if (profile.bits_per_component == 0) {
        var bpcc: std.ArrayList(u8) = .empty;
        defer bpcc.deinit(allocator);
        for (profile.component_bit_depths[0..profile.components]) |component_depth| {
            if (component_depth != 8 and component_depth != 16) return Jp2Error.UnsupportedProfile;
            try bpcc.append(allocator, component_depth - 1);
        }
        try appendBox(allocator, &jp2h, .bits_per_component, bpcc.items);
    }

    var colr: std.ArrayList(u8) = .empty;
    defer colr.deinit(allocator);
    if (profile.icc_profile) |icc_profile| {
        if (icc_profile.len == 0) return Jp2Error.UnsupportedProfile;
        if (icc_profile.len > std.math.maxInt(u32) - 11) return Jp2Error.CodestreamTooLarge;
        try colr.append(allocator, 2);
        try colr.append(allocator, 0);
        try colr.append(allocator, 0);
        try colr.appendSlice(allocator, icc_profile);
    } else {
        try colr.append(allocator, 1);
        try colr.append(allocator, 0);
        try colr.append(allocator, 0);
        try appendU32Be(allocator, &colr, profile.enumerated_color_space);
    }
    try appendBox(allocator, &jp2h, .color, colr.items);
    if (profile.alpha_mode) |alpha_mode| {
        try appendAlphaChannelDefinition(allocator, &jp2h, profile.components, alpha_mode);
    }
    if (profile.palette) |palette| {
        var pclr: std.ArrayList(u8) = .empty;
        defer pclr.deinit(allocator);
        try appendU16Be(allocator, &pclr, palette.entries);
        try pclr.append(allocator, 3);
        const descriptor = palette.bit_depth - 1;
        try pclr.appendNTimes(allocator, descriptor, 3);
        for (palette.samples) |sample| {
            if (palette.bit_depth == 8) {
                try pclr.append(allocator, @intCast(sample));
            } else {
                try appendU16Be(allocator, &pclr, sample);
            }
        }
        try appendBox(allocator, &jp2h, .palette, pclr.items);

        const component_mapping = [_]u8{
            0x00, 0x00, 0x01, 0x00,
            0x00, 0x00, 0x01, 0x01,
            0x00, 0x00, 0x01, 0x02,
        };
        try appendBox(allocator, &jp2h, .component_mapping, &component_mapping);
    }
    try appendBox(allocator, &out, .jp2_header, jp2h.items);

    try appendU32Be(allocator, &out, @intCast(8 + codestream.len));
    try appendU32Be(allocator, &out, @backingInt(BoxType.contiguous_codestream));
    return out.toOwnedSlice(allocator);
}

pub fn parseInfo(allocator: std.mem.Allocator, bytes: []const u8) !Info {
    return parseInfoCapturing(allocator, bytes, null);
}

/// The tile-part walk that closes `parseInfo`'s codestream validation (every
/// tile-part's markers and packet frames against the main header), captured
/// so a caller can run it beside other work. `run` reports exactly what
/// `parseInfo` would have reported at that point.
pub const TilePartAudit = struct {
    allocator: std.mem.Allocator,
    pending: bool = false,
    payload: []const u8 = &.{},
    first_sot: usize = 0,
    cod: CodSegmentInfo = undefined,
    components: u16 = 0,
    tile_count: u32 = 0,
    has_ppm: bool = false,
    tlm: TlmState = .{},

    /// Safe on any thread: reads only the codestream bytes and its own
    /// state, and allocates (multi-tile audits) from the thread-safe
    /// page-level allocator.
    pub fn run(self: *const TilePartAudit) TilePartAuditError!void {
        if (!self.pending) return;
        const tlm_markers: ?*const TlmState = if (self.tlm.saw) &self.tlm else null;
        if (self.tile_count == 1) {
            return validateTilePartSequence(self.payload, self.first_sot, self.cod, self.components, tlm_markers, self.has_ppm);
        }
        return validateMultiTileTilePartSequence(std.heap.smp_allocator, self.payload, self.first_sot, self.cod, self.components, tlm_markers, self.tile_count, self.has_ppm);
    }

    pub fn deinit(self: *TilePartAudit) void {
        self.tlm.deinit(self.allocator);
    }
};

pub const TilePartAuditError = Jp2Error || std.mem.Allocator.Error;

pub const DeferredInfo = struct {
    info: Info,
    audit: TilePartAudit,
};

/// `parseInfo` with its tile-part walk left to the caller (`audit.run`),
/// which must run it before relying on the codestream's tile-parts. An error
/// found after the codestream box still comes after the audit's own, as in
/// `parseInfo`.
pub fn parseInfoDeferringTilePartAudit(allocator: std.mem.Allocator, bytes: []const u8) !DeferredInfo {
    var audit = TilePartAudit{ .allocator = allocator };
    errdefer audit.deinit();
    const info = parseInfoCapturing(allocator, bytes, &audit) catch |err| {
        try audit.run();
        return err;
    };
    return .{ .info = info, .audit = audit };
}

fn parseInfoCapturing(allocator: std.mem.Allocator, bytes: []const u8, audit: ?*TilePartAudit) !Info {
    var cursor: usize = 0;
    var saw_signature = false;
    var saw_ftyp = false;
    var saw_jp2h = false;
    var saw_jp2c = false;
    var box_index: usize = 0;
    var info: Info = .{
        .width = 0,
        .height = 0,
        .components = 0,
        .output_components = 0,
        .bits_per_component = 0,
        .component_bit_depths = @as([color.max_components]u8, @splat(0)),
        .component_xrsiz = @as([color.max_components]u8, @splat(0)),
        .component_yrsiz = @as([color.max_components]u8, @splat(0)),
        .image_origin_x = 0,
        .image_origin_y = 0,
        .tile_origin_x = 0,
        .tile_origin_y = 0,
        .color_space = .unknown,
        .has_palette = false,
        .palette_entries = 0,
        .palette_bits_per_component = 0,
        .has_icc_profile = false,
        .icc_profile_bytes = 0,
        .alpha_mode = null,
        .codestream_bytes = 0,
    };

    while (cursor < bytes.len) {
        const box = try nextBox(bytes, &cursor, true);
        if (box_index == 0 and box.kind != @backingInt(BoxType.signature)) return Jp2Error.InvalidBox;
        if (box_index == 1 and box.kind != @backingInt(BoxType.file_type)) return Jp2Error.InvalidBox;
        switch (box.kind) {
            @backingInt(BoxType.signature) => {
                if (box_index != 0 or saw_signature) return Jp2Error.InvalidBox;
                if (box.payload.len != signature_payload.len or
                    !std.mem.eql(u8, box.payload, signature_payload[0..]))
                {
                    return Jp2Error.InvalidBox;
                }
                saw_signature = true;
            },
            @backingInt(BoxType.file_type) => {
                if (box_index != 1 or saw_ftyp) return Jp2Error.InvalidBox;
                info.high_throughput = try validateFileTypeBox(box.payload);
                saw_ftyp = true;
            },
            @backingInt(BoxType.jp2_header) => {
                if (!saw_ftyp or saw_jp2h or saw_jp2c) return Jp2Error.InvalidBox;
                try parseJp2Header(box.payload, &info);
                saw_jp2h = true;
            },
            @backingInt(BoxType.contiguous_codestream) => {
                if (!saw_jp2h or saw_jp2c) return Jp2Error.InvalidBox;
                var geometry = CodestreamGeometry{};
                try validateCodestreamPayloadCapturing(allocator, box.payload, .{
                    .width = info.width,
                    .height = info.height,
                    .components = info.components,
                    .bits_per_component = info.bits_per_component,
                    .component_bit_depths = info.component_bit_depths,
                    .require_unit_sampling = false,
                    .high_throughput = info.high_throughput,
                }, &geometry, audit);
                info.component_xrsiz = geometry.xrsiz;
                info.component_yrsiz = geometry.yrsiz;
                info.image_origin_x = geometry.image_origin_x;
                info.image_origin_y = geometry.image_origin_y;
                info.tile_origin_x = geometry.tile_origin_x;
                info.tile_origin_y = geometry.tile_origin_y;
                info.codestream_bytes = box.payload.len;
                saw_jp2c = true;
            },
            // Top-level metadata boxes (ISO 15444-1 I.7): `xml `, `uuid`,
            // and `uinf` may appear anywhere after the file type box. Their
            // content is opaque to the codec; the box framing is validated
            // by nextBox and a uuid payload must at least carry its 16-byte
            // identifier.
            @backingInt(BoxType.xml),
            @backingInt(BoxType.uuid_info),
            => {
                if (!saw_ftyp) return Jp2Error.InvalidBox;
            },
            @backingInt(BoxType.uuid) => {
                if (!saw_ftyp) return Jp2Error.InvalidBox;
                if (box.payload.len < 16) return Jp2Error.InvalidBox;
            },
            else => return Jp2Error.InvalidBox,
        }
        box_index += 1;
    }

    if (!saw_signature or !saw_ftyp or !saw_jp2h or !saw_jp2c) {
        return Jp2Error.MissingRequiredBox;
    }
    try validateSelectedColorSpace(info);
    return info;
}

pub fn extractCodestream(allocator: std.mem.Allocator, bytes: []const u8) ![]const u8 {
    _ = try parseInfo(allocator, bytes);
    return extractParsedCodestream(bytes);
}

/// `extractCodestream` for bytes that `parseInfo` already accepted: only the
/// box walk, without validating the file (and its codestream) again.
pub fn extractParsedCodestream(bytes: []const u8) ![]const u8 {
    var cursor: usize = 0;
    while (cursor < bytes.len) {
        const box = try nextBox(bytes, &cursor, true);
        if (box.kind == @backingInt(BoxType.contiguous_codestream)) {
            return box.payload;
        }
    }
    return Jp2Error.MissingRequiredBox;
}

/// Inserts canonical EXIF/XMP/IPTC UUID boxes immediately before `jp2c`.
/// Existing managed UUIDs are rejected so a caller cannot silently replace or
/// duplicate metadata. All original JP2 and codestream bytes remain unchanged.
pub fn attachMetadata(
    allocator: std.mem.Allocator,
    bytes: []const u8,
    metadata: Metadata,
) ![]u8 {
    _ = try parseInfo(allocator, bytes);
    try validateMetadata(metadata);
    if (metadata.exif == null and metadata.xmp == null and metadata.iptc == null) {
        return allocator.dupe(u8, bytes);
    }

    var cursor: usize = 0;
    var codestream_box_offset: ?usize = null;
    while (cursor < bytes.len) {
        const box_offset = cursor;
        const box = try nextBox(bytes, &cursor, true);
        if (box.kind == @backingInt(BoxType.uuid)) {
            if (managedMetadataKind(box.payload) != null) return Jp2Error.InvalidBox;
        }
        if (box.kind == @backingInt(BoxType.contiguous_codestream)) {
            codestream_box_offset = box_offset;
        }
    }
    const insert_offset = codestream_box_offset orelse return Jp2Error.MissingRequiredBox;

    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    try out.appendSlice(allocator, bytes[0..insert_offset]);
    if (metadata.exif) |payload| try appendUuidMetadataBox(allocator, &out, &uuid_exif, payload);
    if (metadata.iptc) |payload| try appendUuidMetadataBox(allocator, &out, &uuid_iptc, payload);
    if (metadata.xmp) |payload| try appendUuidMetadataBox(allocator, &out, &uuid_xmp, payload);
    try out.appendSlice(allocator, bytes[insert_offset..]);
    const result = try out.toOwnedSlice(allocator);
    errdefer allocator.free(result);
    _ = try parseInfo(allocator, result);
    return result;
}

/// Extracts the recognized EXIF, XMP, and IPTC UUID payloads byte-for-byte.
/// Both established EXIF UUIDs and both deployed IPTC UUIDs are accepted, but
/// multiple boxes for one metadata family are ambiguous and fail closed.
pub fn extractMetadata(allocator: std.mem.Allocator, bytes: []const u8) !OwnedMetadata {
    _ = try parseInfo(allocator, bytes);
    var result = OwnedMetadata{ .allocator = allocator };
    errdefer result.deinit();
    var cursor: usize = 0;
    while (cursor < bytes.len) {
        const box = try nextBox(bytes, &cursor, true);
        if (box.kind != @backingInt(BoxType.uuid)) continue;
        const kind = managedMetadataKind(box.payload) orelse continue;
        const payload = box.payload[16..];
        switch (kind) {
            .exif => {
                if (result.exif != null) return Jp2Error.InvalidBox;
                try validateExif(payload);
                result.exif = try allocator.dupe(u8, payload);
            },
            .xmp => {
                if (result.xmp != null) return Jp2Error.InvalidBox;
                try validateXmp(payload);
                result.xmp = try allocator.dupe(u8, payload);
            },
            .iptc => {
                if (result.iptc != null) return Jp2Error.InvalidBox;
                try validateIptc(payload);
                result.iptc = try allocator.dupe(u8, payload);
            },
        }
    }
    return result;
}

const MetadataKind = enum { exif, xmp, iptc };

fn managedMetadataKind(payload: []const u8) ?MetadataKind {
    if (payload.len < 16) return null;
    const id = payload[0..16];
    if (std.mem.eql(u8, id, &uuid_exif) or std.mem.eql(u8, id, &uuid_exif_adobe)) return .exif;
    if (std.mem.eql(u8, id, &uuid_xmp)) return .xmp;
    if (std.mem.eql(u8, id, &uuid_iptc) or std.mem.eql(u8, id, &uuid_iptc_alternate)) return .iptc;
    return null;
}

fn appendUuidMetadataBox(
    allocator: std.mem.Allocator,
    out: *std.ArrayList(u8),
    id: *const [16]u8,
    payload: []const u8,
) !void {
    const payload_size = std.math.add(usize, 16, payload.len) catch return Jp2Error.CodestreamTooLarge;
    if (payload_size > std.math.maxInt(u32) - 8) return Jp2Error.CodestreamTooLarge;
    var value: std.ArrayList(u8) = .empty;
    defer value.deinit(allocator);
    try value.ensureTotalCapacity(allocator, payload_size);
    try value.appendSlice(allocator, id);
    try value.appendSlice(allocator, payload);
    try appendBox(allocator, out, .uuid, value.items);
}

fn validateMetadata(metadata: Metadata) !void {
    if (metadata.exif) |value| try validateExif(value);
    if (metadata.xmp) |value| try validateXmp(value);
    if (metadata.iptc) |value| try validateIptc(value);
}

fn validateExif(bytes: []const u8) !void {
    if (bytes.len >= 6 and std.mem.eql(u8, bytes[0..6], "Exif\x00\x00")) return Jp2Error.InvalidBox;
    _ = tiff_ifd.Document.parse(bytes) catch return Jp2Error.InvalidBox;
}

fn validateXmp(bytes: []const u8) !void {
    if (bytes.len == 0 or !std.unicode.utf8ValidateSlice(bytes) or
        std.mem.indexOfScalar(u8, bytes, 0) != null)
    {
        return Jp2Error.InvalidBox;
    }
    const trimmed = std.mem.trim(u8, bytes, " \t\r\n");
    if (trimmed.len == 0 or trimmed[0] != '<') return Jp2Error.InvalidBox;
}

fn validateIptc(bytes: []const u8) !void {
    if (bytes.len == 0) return Jp2Error.InvalidBox;
    var cursor: usize = 0;
    var datasets: usize = 0;
    while (cursor < bytes.len) {
        if (bytes.len - cursor < 5 or bytes[cursor] != 0x1c) return Jp2Error.InvalidBox;
        cursor += 3;
        const encoded_length = (@as(u16, bytes[cursor]) << 8) | bytes[cursor + 1];
        cursor += 2;
        var payload_length: usize = 0;
        if ((encoded_length & 0x8000) == 0) {
            payload_length = encoded_length;
        } else {
            const length_bytes: usize = encoded_length & 0x7fff;
            if (length_bytes == 0 or length_bytes > 4 or bytes.len - cursor < length_bytes) {
                return Jp2Error.InvalidBox;
            }
            for (bytes[cursor .. cursor + length_bytes]) |byte| {
                payload_length = std.math.mul(usize, payload_length, 256) catch
                    return Jp2Error.InvalidBox;
                payload_length = std.math.add(usize, payload_length, byte) catch
                    return Jp2Error.InvalidBox;
            }
            cursor += length_bytes;
        }
        if (payload_length > bytes.len - cursor) return Jp2Error.InvalidBox;
        cursor += payload_length;
        datasets += 1;
    }
    if (datasets == 0) return Jp2Error.InvalidBox;
}

pub fn extractIccProfile(allocator: std.mem.Allocator, bytes: []const u8) !?[]u8 {
    return extractParsedIccProfile(allocator, bytes, try parseInfo(allocator, bytes));
}

/// `extractIccProfile` for bytes that `parseInfo` already accepted, with the
/// `Info` it returned.
pub fn extractParsedIccProfile(allocator: std.mem.Allocator, bytes: []const u8, info: Info) !?[]u8 {
    if (!info.has_icc_profile) return null;

    var cursor: usize = 0;
    while (cursor < bytes.len) {
        const box = try nextBox(bytes, &cursor, true);
        if (box.kind == @backingInt(BoxType.jp2_header)) {
            return extractIccProfileFromJp2Header(
                allocator,
                box.payload,
                info,
            );
        }
    }
    return Jp2Error.MissingRequiredBox;
}

pub fn extractPalette(allocator: std.mem.Allocator, bytes: []const u8) !?Palette {
    const info = try parseInfo(allocator, bytes);
    if (!info.has_palette) return null;

    var cursor: usize = 0;
    while (cursor < bytes.len) {
        const box = try nextBox(bytes, &cursor, true);
        if (box.kind != @backingInt(BoxType.jp2_header)) continue;

        var child_cursor: usize = 0;
        while (child_cursor < box.payload.len) {
            const child = try nextBox(box.payload, &child_cursor, false);
            if (child.kind != @backingInt(BoxType.palette)) continue;
            const header = try parsePaletteHeader(child.payload);
            const sample_count = std.math.mul(usize, header.entries, 3) catch
                return Jp2Error.ImageTooLarge;
            const samples = try allocator.alloc(u16, sample_count);
            errdefer allocator.free(samples);

            var payload_offset: usize = 6;
            for (samples) |*sample| {
                sample.* = switch (header.bit_depth) {
                    8 => value: {
                        const value = child.payload[payload_offset];
                        payload_offset += 1;
                        break :value value;
                    },
                    16 => value: {
                        const value = try readU16Be(child.payload, payload_offset);
                        payload_offset += 2;
                        break :value value;
                    },
                    else => unreachable,
                };
            }
            return .{
                .allocator = allocator,
                .entries = header.entries,
                .bit_depth = header.bit_depth,
                .samples = samples,
            };
        }
    }
    return Jp2Error.MissingRequiredBox;
}

const Box = struct {
    kind: u32,
    payload: []const u8,
};

fn extractIccProfileFromJp2Header(
    allocator: std.mem.Allocator,
    bytes: []const u8,
    info: Info,
) !?[]u8 {
    // Mirrors parseJp2Header's colr choice: the first *supported*
    // specification wins (method 1 sRGB carries no profile; method 2 carries
    // the restricted ICC bytes); unsupported colr boxes are skipped.
    var cursor: usize = 0;
    while (cursor < bytes.len) {
        const box = try nextBox(bytes, &cursor, false);
        if (box.kind != @backingInt(BoxType.color)) continue;
        if (box.payload.len < 3) return Jp2Error.InvalidBox;
        switch (box.payload[0]) {
            1 => {
                if (box.payload.len == 7) {
                    const enum_cs = try readU32Be(box.payload, 3);
                    if (isSupportedEnumeratedColorSpace(info, enum_cs)) return null;
                }
            },
            2 => {
                if (box.payload.len <= 3) return Jp2Error.UnsupportedProfile;
                return try allocator.dupe(u8, box.payload[3..]);
            },
            3 => if (info.high_throughput and anyIccDataColourSpace(box.payload[3..]) != null) {
                return try allocator.dupe(u8, box.payload[3..]);
            },
            5 => if (info.high_throughput) {
                if (try parameterizedColourSpace(box.payload)) |enum_cs| {
                    // The sRGB code points also name sGrey.
                    if (isSupportedEnumeratedColorSpace(info, enum_cs)) return null;
                    if (enum_cs == enum_cs_srgb and isSupportedEnumeratedColorSpace(info, enum_cs_grayscale)) return null;
                }
            },
            else => {},
        }
    }
    return Jp2Error.MissingRequiredBox;
}

fn parseJp2Header(bytes: []const u8, info: *Info) !void {
    var cursor: usize = 0;
    var saw_ihdr = false;
    var saw_bpcc = false;
    var saw_colr = false;
    var saw_palette = false;
    var saw_component_mapping = false;
    var saw_channel_definition = false;
    var requires_bpcc = false;
    var srgb_colr_index: ?usize = null;
    var grayscale_colr_index: ?usize = null;
    var sycc_colr_index: ?usize = null;
    var cmyk_colr_index: ?usize = null;
    var cielab_colr_index: ?usize = null;
    var esrgb_colr_index: ?usize = null;
    var esycc_colr_index: ?usize = null;
    var icc_colr_index: ?usize = null;
    var icc_profile_bytes: usize = 0;
    // JPH's Any ICC method (METH 3): the data colour space of its profile,
    // which must match the colour channels.
    var any_icc_space: ?u32 = null;
    var colorspace_unknown = false;
    var box_index: usize = 0;
    while (cursor < bytes.len) {
        const box = try nextBox(bytes, &cursor, false);
        if (box_index == 0 and box.kind != @backingInt(BoxType.image_header)) return Jp2Error.InvalidBox;
        switch (box.kind) {
            @backingInt(BoxType.image_header) => {
                if (box_index != 0 or saw_ihdr) return Jp2Error.InvalidBox;
                if (box.payload.len != 14) return Jp2Error.InvalidBox;
                info.height = try readU32Be(box.payload, 0);
                info.width = try readU32Be(box.payload, 4);
                info.components = try readU16Be(box.payload, 8);
                const bpc = box.payload[10];
                const compression_type = box.payload[11];
                const unknown_flag = box.payload[12];
                const intellectual_property = box.payload[13];
                if (info.width == 0 or info.height == 0) return Jp2Error.InvalidBox;
                // UnkC is a boolean flag (ISO 15444-1 I.5.3.1): 0 = colourspace
                // known, 1 = unknown. Kakadu writes 1; both are legal.
                if (compression_type != 7 or unknown_flag > 1 or intellectual_property != 0) {
                    return Jp2Error.UnsupportedProfile;
                }
                colorspace_unknown = unknown_flag != 0;
                if (info.components == 0 or info.components > color.max_components) {
                    return Jp2Error.UnsupportedColorSpace;
                }
                info.output_components = info.components;
                if (bpc == 0xff) {
                    requires_bpcc = true;
                    info.bits_per_component = 0;
                } else {
                    if ((bpc & 0x80) != 0) return Jp2Error.UnsupportedProfile;
                    info.bits_per_component = bpc + 1;
                    // A uniform depth of 1..16 bits is decodable end to end;
                    // the TIFF writer packs the depths that are not whole
                    // bytes. Mixed BPCC depths stay at 8/16 below.
                    if (info.bits_per_component > 16) {
                        return Jp2Error.UnsupportedColorSpace;
                    }
                    for (info.component_bit_depths[0..info.components]) |*component_bits| {
                        component_bits.* = info.bits_per_component;
                    }
                }
                saw_ihdr = true;
            },
            @backingInt(BoxType.bits_per_component) => {
                if (!saw_ihdr or saw_bpcc or saw_colr) return Jp2Error.InvalidBox;
                if (!requires_bpcc) return Jp2Error.InvalidBox;
                if (box.payload.len != info.components) return Jp2Error.InvalidBox;
                var bits_per_component: u8 = 0;
                var mixed_precision = false;
                for (box.payload, 0..) |component_bpc, component| {
                    if ((component_bpc & 0x80) != 0) return Jp2Error.UnsupportedProfile;
                    const component_bits = (component_bpc & 0x7f) + 1;
                    if (component_bits != 8 and component_bits != 16) {
                        return Jp2Error.UnsupportedColorSpace;
                    }
                    info.component_bit_depths[component] = component_bits;
                    if (bits_per_component == 0) {
                        bits_per_component = component_bits;
                    } else if (component_bits != bits_per_component) {
                        mixed_precision = true;
                    }
                }
                if (bits_per_component == 0) return Jp2Error.InvalidBox;
                info.bits_per_component = if (mixed_precision) 0 else bits_per_component;
                saw_bpcc = true;
            },
            @backingInt(BoxType.color) => {
                if (!saw_ihdr) return Jp2Error.InvalidBox;
                if (requires_bpcc and !saw_bpcc) return Jp2Error.MissingRequiredBox;
                if (box.payload.len < 3) return Jp2Error.InvalidBox;
                saw_colr = true;
                const method = box.payload[0];
                // PREC is advisory ordering information and APPROX has the
                // defined values 0..4 (ISO 15444-1 I.5.3.3); both are
                // accepted as informative. A file may carry several colr
                // boxes; a reader uses one it supports. z2000 keeps the
                // first supported specification and skips the rest, matching
                // extractIccProfileFromJp2Header.
                const approximation = box.payload[2];
                if (approximation > 4) return Jp2Error.InvalidBox;
                switch (method) {
                    1 => {
                        if (box.payload.len != 7) return Jp2Error.UnsupportedProfile;
                        switch (try readU32Be(box.payload, 3)) {
                            enum_cs_srgb => if (srgb_colr_index == null) {
                                srgb_colr_index = box_index;
                            },
                            enum_cs_grayscale => if (grayscale_colr_index == null) {
                                grayscale_colr_index = box_index;
                            },
                            enum_cs_sycc => if (sycc_colr_index == null) {
                                sycc_colr_index = box_index;
                            },
                            enum_cs_cmyk => if (cmyk_colr_index == null) {
                                cmyk_colr_index = box_index;
                            },
                            enum_cs_cielab => if (cielab_colr_index == null) {
                                cielab_colr_index = box_index;
                            },
                            enum_cs_esrgb => if (esrgb_colr_index == null) {
                                esrgb_colr_index = box_index;
                            },
                            enum_cs_esycc => if (esycc_colr_index == null) {
                                esycc_colr_index = box_index;
                            },
                            else => {},
                        }
                    },
                    2 => {
                        if (box.payload.len <= 3) return Jp2Error.UnsupportedProfile;
                        if (icc_colr_index == null) {
                            icc_colr_index = box_index;
                            icc_profile_bytes = box.payload.len - 3;
                        }
                    },
                    // JPH only (T.814 D.4): any input ICC profile, used here
                    // when it describes grey or RGB data.
                    3 => if (info.high_throughput and icc_colr_index == null) {
                        if (anyIccDataColourSpace(box.payload[3..])) |space| {
                            icc_colr_index = box_index;
                            icc_profile_bytes = box.payload.len - 3;
                            any_icc_space = space;
                        }
                    },
                    // JPH only: H.273 code points, used when they name what
                    // an enumerated JP2 colour space does.
                    5 => if (info.high_throughput) {
                        switch ((try parameterizedColourSpace(box.payload)) orelse 0) {
                            enum_cs_srgb => {
                                if (srgb_colr_index == null) srgb_colr_index = box_index;
                                if (grayscale_colr_index == null) grayscale_colr_index = box_index;
                            },
                            enum_cs_sycc => if (sycc_colr_index == null) {
                                sycc_colr_index = box_index;
                            },
                            else => {},
                        }
                    },
                    else => {},
                }
            },
            @backingInt(BoxType.channel_definition) => {
                if (!saw_ihdr) return Jp2Error.InvalidBox;
                if (requires_bpcc and !saw_bpcc) return Jp2Error.MissingRequiredBox;
                if (saw_channel_definition) return Jp2Error.InvalidBox;
                if (saw_palette and !saw_component_mapping) return Jp2Error.MissingRequiredBox;
                info.alpha_mode = try validateChannelDefinition(
                    box.payload,
                    if (saw_palette) 3 else info.components,
                );
                saw_channel_definition = true;
            },
            @backingInt(BoxType.palette) => {
                if (!saw_ihdr or !saw_colr or saw_palette or saw_component_mapping or saw_channel_definition) {
                    return Jp2Error.InvalidBox;
                }
                if (requires_bpcc and !saw_bpcc) return Jp2Error.MissingRequiredBox;
                if (info.components != 1) return Jp2Error.UnsupportedProfile;
                const palette = try parsePaletteHeader(box.payload);
                info.has_palette = true;
                info.palette_entries = palette.entries;
                info.palette_bits_per_component = palette.bit_depth;
                info.output_components = 3;
                saw_palette = true;
            },
            @backingInt(BoxType.component_mapping) => {
                if (!saw_palette or saw_component_mapping or saw_channel_definition) {
                    return Jp2Error.InvalidBox;
                }
                try validatePaletteComponentMapping(box.payload);
                saw_component_mapping = true;
            },
            @backingInt(BoxType.resolution) => {
                if (!saw_ihdr) return Jp2Error.InvalidBox;
                if (requires_bpcc and !saw_bpcc) return Jp2Error.MissingRequiredBox;
                try validateResolutionBox(box.payload);
            },
            // Other optional jp2h boxes are not benign for the narrow RGB
            // profile until their component/colour semantics are implemented.
            else => {
                if (!saw_ihdr) return Jp2Error.InvalidBox;
                if (requires_bpcc and !saw_bpcc) return Jp2Error.MissingRequiredBox;
                return Jp2Error.UnsupportedProfile;
            },
        }
        box_index += 1;
    }
    if (!saw_ihdr) return Jp2Error.MissingRequiredBox;
    if (!saw_colr) {
        // A JPH file with UnkC set may leave its colour space unspecified
        // (T.814 D.2); its samples have no colour to render.
        if (info.high_throughput and colorspace_unknown) return Jp2Error.UnsupportedColorSpace;
        return Jp2Error.MissingRequiredBox;
    }
    if (requires_bpcc and !saw_bpcc) return Jp2Error.MissingRequiredBox;
    if (saw_palette != saw_component_mapping) return Jp2Error.MissingRequiredBox;
    if (info.components == 2 and (!saw_channel_definition or info.alpha_mode == null)) {
        return Jp2Error.MissingRequiredBox;
    }
    if (info.components == 4 and !saw_channel_definition and cmyk_colr_index == null) {
        return Jp2Error.MissingRequiredBox;
    }
    if (info.components != 2 and info.components != 4 and info.alpha_mode != null) {
        return Jp2Error.UnsupportedProfile;
    }

    const color_components = if (info.alpha_mode != null)
        info.output_components - 1
    else
        info.output_components;
    var expected_colr_index: ?usize = null;
    var expected_color_space: ColorSpace = .unknown;
    if (color_components == 1) {
        expected_colr_index = grayscale_colr_index;
        expected_color_space = .grayscale;
    } else if (color_components == 3) {
        selectEarlierColor(srgb_colr_index, .srgb, &expected_colr_index, &expected_color_space);
        if (!info.has_palette and info.alpha_mode == null) {
            selectEarlierColor(sycc_colr_index, .sycc, &expected_colr_index, &expected_color_space);
            selectEarlierColor(cielab_colr_index, .cielab, &expected_colr_index, &expected_color_space);
            selectEarlierColor(esrgb_colr_index, .esrgb, &expected_colr_index, &expected_color_space);
            selectEarlierColor(esycc_colr_index, .esycc, &expected_colr_index, &expected_color_space);
        }
    } else if (color_components == 4 and info.alpha_mode == null) {
        expected_colr_index = cmyk_colr_index;
        expected_color_space = .cmyk;
    }
    const supported_icc_index = if (color_components == 1 or color_components == 3)
        icc_colr_index
    else
        null;
    if (any_icc_space) |space| {
        if (space != (if (color_components == 1) icc_space_gray else icc_space_rgb)) {
            return Jp2Error.UnsupportedColorSpace;
        }
    }
    if (info.has_palette) {
        // The current expansion API produces RGB samples, so a restricted ICC
        // palette profile is deferred until the palette owns colour metadata.
        if (expected_colr_index == null or
            (supported_icc_index != null and supported_icc_index.? < expected_colr_index.?))
        {
            return Jp2Error.UnsupportedColorSpace;
        }
        info.has_icc_profile = false;
        info.icc_profile_bytes = 0;
        info.color_space = .srgb;
    } else if (expected_colr_index) |enumerated_index| {
        if (supported_icc_index == null or enumerated_index < supported_icc_index.?) {
            info.has_icc_profile = false;
            info.icc_profile_bytes = 0;
            info.color_space = expected_color_space;
        } else {
            info.has_icc_profile = true;
            info.icc_profile_bytes = icc_profile_bytes;
            info.color_space = .restricted_icc;
        }
    } else if (supported_icc_index != null) {
        info.has_icc_profile = true;
        info.icc_profile_bytes = icc_profile_bytes;
        info.color_space = .restricted_icc;
    } else {
        return Jp2Error.UnsupportedColorSpace;
    }
}

const icc_space_gray = fourcc("GRAY");
const icc_space_rgb = fourcc("RGB ");

/// The data colour space of an ICC profile (ISO 15076-1 7.2.6) when it is
/// grey or RGB; null for any other or a profile too short for a header.
fn anyIccDataColourSpace(profile: []const u8) ?u32 {
    if (profile.len < 128) return null;
    const space = readU32Be(profile, 16) catch return null;
    if (space != icc_space_gray and space != icc_space_rgb) return null;
    return space;
}

/// The enumerated JP2 colour space that a JPH parameterized colour box
/// (METH 5, T.814 D.4.3) names in Rec. ITU-T H.273 code points, if any:
/// BT.709 primaries, the IEC 61966-2-1 transfer, and full range are sRGB
/// (and sGrey) with the identity matrix and sYCC with a BT.601 matrix.
fn parameterizedColourSpace(payload: []const u8) !?u32 {
    if (payload.len != 10) return Jp2Error.InvalidBox;
    const primaries = try readU16Be(payload, 3);
    const transfer = try readU16Be(payload, 5);
    const matrix = try readU16Be(payload, 7);
    const range = payload[9];
    if ((range & 0x7f) != 0) return null;
    if (primaries != 1 or transfer != 13 or (range & 0x80) == 0) return null;
    return switch (matrix) {
        0 => enum_cs_srgb,
        5, 6 => enum_cs_sycc,
        else => null,
    };
}

fn selectEarlierColor(
    candidate_index: ?usize,
    candidate_space: ColorSpace,
    selected_index: *?usize,
    selected_space: *ColorSpace,
) void {
    const index = candidate_index orelse return;
    if (selected_index.* == null or index < selected_index.*.?) {
        selected_index.* = index;
        selected_space.* = candidate_space;
    }
}

const PaletteHeader = struct {
    entries: u16,
    bit_depth: u8,
};

fn parsePaletteHeader(payload: []const u8) !PaletteHeader {
    if (payload.len < 6) return Jp2Error.InvalidBox;
    const entries = try readU16Be(payload, 0);
    const columns = payload[2];
    if (entries == 0 or columns != 3) return Jp2Error.UnsupportedProfile;

    var bit_depth: u8 = 0;
    for (payload[3..6]) |descriptor| {
        if ((descriptor & 0x80) != 0) return Jp2Error.UnsupportedProfile;
        const column_bits = (descriptor & 0x7f) + 1;
        if (column_bits != 8 and column_bits != 16) return Jp2Error.UnsupportedProfile;
        if (bit_depth == 0) {
            bit_depth = column_bits;
        } else if (column_bits != bit_depth) {
            return Jp2Error.UnsupportedProfile;
        }
    }

    const sample_count = std.math.mul(usize, entries, 3) catch return Jp2Error.InvalidBox;
    const bytes_per_sample: usize = bit_depth / 8;
    const sample_bytes = std.math.mul(usize, sample_count, bytes_per_sample) catch
        return Jp2Error.InvalidBox;
    const expected_length = std.math.add(usize, 6, sample_bytes) catch
        return Jp2Error.InvalidBox;
    if (payload.len != expected_length) return Jp2Error.InvalidBox;
    return .{ .entries = entries, .bit_depth = bit_depth };
}

fn validatePaletteComponentMapping(payload: []const u8) !void {
    if (payload.len != 12) return Jp2Error.InvalidBox;
    for (0..3) |column| {
        const offset = column * 4;
        if (try readU16Be(payload, offset) != 0) return Jp2Error.UnsupportedProfile;
        if (payload[offset + 2] != 1 or payload[offset + 3] != column) {
            return Jp2Error.UnsupportedProfile;
        }
    }
}

/// ISO 15444-1 I.5.3.6: color channels use the identity association. The
/// bounded 2/4-component layouts add one final whole-image opacity channel,
/// either unassociated (Typ 1) or associated/premultiplied (Typ 2).
fn validateChannelDefinition(payload: []const u8, components: u16) !?AlphaMode {
    if (payload.len < 2) return Jp2Error.InvalidBox;
    const entry_count = try readU16Be(payload, 0);
    if (payload.len != 2 + @as(usize, entry_count) * 6) return Jp2Error.InvalidBox;
    if (entry_count != components or components == 0 or components > color.max_components) {
        return Jp2Error.UnsupportedProfile;
    }
    const has_alpha = components == 2 or components == 4;
    const color_components = if (has_alpha) components - 1 else components;
    var seen: [color.max_components]bool = @splat(false);
    var alpha_mode: ?AlphaMode = null;
    var index: usize = 0;
    while (index < entry_count) : (index += 1) {
        const offset = 2 + index * 6;
        const channel = try readU16Be(payload, offset);
        const channel_type = try readU16Be(payload, offset + 2);
        const association = try readU16Be(payload, offset + 4);
        if (channel >= components) return Jp2Error.UnsupportedProfile;
        if (seen[channel]) return Jp2Error.InvalidBox;
        seen[channel] = true;
        if (channel < color_components) {
            // A colour channel names its colour (Asoc = index + 1). With a
            // single colour channel, Asoc 0 ("the whole image", ISO I.5.3.6)
            // says the same thing, and it is what kdu_compress writes for
            // gray+alpha.
            const whole_image = association == 0 and color_components == 1;
            if (channel_type != 0 or (association != channel + 1 and !whole_image)) {
                return Jp2Error.UnsupportedProfile;
            }
            continue;
        }
        if (!has_alpha or channel != color_components or association != 0 or alpha_mode != null) {
            return Jp2Error.UnsupportedProfile;
        }
        alpha_mode = switch (channel_type) {
            1 => .unassociated,
            2 => .associated,
            else => return Jp2Error.UnsupportedProfile,
        };
    }
    if (has_alpha) return alpha_mode orelse return Jp2Error.UnsupportedProfile;
    return null;
}

fn isSupportedEnumeratedColorSpace(info: Info, enum_cs: u32) bool {
    if (info.has_palette) return enum_cs == enum_cs_srgb;
    const color_components = if (info.alpha_mode != null)
        info.output_components - 1
    else
        info.output_components;
    return switch (color_components) {
        1 => enum_cs == enum_cs_grayscale,
        3 => enum_cs == enum_cs_srgb or (info.alpha_mode == null and
            (enum_cs == enum_cs_sycc or enum_cs == enum_cs_cielab or
                enum_cs == enum_cs_esrgb or enum_cs == enum_cs_esycc)),
        4 => info.alpha_mode == null and enum_cs == enum_cs_cmyk,
        else => false,
    };
}

fn validateSelectedColorSpace(info: Info) !void {
    switch (info.color_space) {
        .sycc => {
            if (info.components != 3 or info.output_components != 3 or info.has_palette or
                info.has_icc_profile or info.alpha_mode != null or
                (info.bits_per_component != 8 and info.bits_per_component != 16))
            {
                return Jp2Error.UnsupportedColorSpace;
            }
            try validateYccSampling(info);
        },
        .esycc => {
            if (info.components != 3 or info.output_components != 3 or info.has_palette or
                info.has_icc_profile or info.alpha_mode != null)
            {
                return Jp2Error.UnsupportedColorSpace;
            }
            try validateYccSampling(info);
        },
        .cmyk => {
            if (info.components != 4 or info.output_components != 4 or info.has_palette or
                info.has_icc_profile or info.alpha_mode != null)
            {
                return Jp2Error.UnsupportedColorSpace;
            }
            try validateUnitSampling(info, 4);
        },
        .cielab, .esrgb => {
            if (info.components != 3 or info.output_components != 3 or info.has_palette or
                info.has_icc_profile or info.alpha_mode != null)
            {
                return Jp2Error.UnsupportedColorSpace;
            }
            try validateUnitSampling(info, 3);
        },
        else => {},
    }
}

fn validateYccSampling(info: Info) !void {
    if (info.component_xrsiz[0] != 1 or info.component_yrsiz[0] != 1 or
        info.component_xrsiz[1] != info.component_xrsiz[2] or
        info.component_yrsiz[1] != info.component_yrsiz[2])
    {
        return Jp2Error.UnsupportedColorSpace;
    }
    const chroma_x = info.component_xrsiz[1];
    const chroma_y = info.component_yrsiz[1];
    if (!((chroma_x == 1 and chroma_y == 1) or
        (chroma_x == 2 and chroma_y == 1) or
        (chroma_x == 2 and chroma_y == 2)))
    {
        return Jp2Error.UnsupportedColorSpace;
    }
}

fn validateUnitSampling(info: Info, components: usize) !void {
    for (0..components) |component| {
        if (info.component_xrsiz[component] != 1 or info.component_yrsiz[component] != 1) {
            return Jp2Error.UnsupportedColorSpace;
        }
    }
}

/// ISO 15444-1 I.5.3.7: the resolution superbox holds at most one capture
/// (`resc`) and one display (`resd`) resolution box, each a fixed 10-byte
/// record of nonzero numerator/denominator pairs plus exponents. The values
/// are informative for the codec, but the structure is validated so garbage
/// framed as `res ` no longer passes.
fn validateResolutionBox(payload: []const u8) !void {
    if (payload.len == 0) return Jp2Error.InvalidBox;
    var cursor: usize = 0;
    var saw_capture = false;
    var saw_display = false;
    while (cursor < payload.len) {
        const box = try nextBox(payload, &cursor, false);
        switch (box.kind) {
            @backingInt(BoxType.capture_resolution) => {
                if (saw_capture) return Jp2Error.InvalidBox;
                saw_capture = true;
            },
            @backingInt(BoxType.display_resolution) => {
                if (saw_display) return Jp2Error.InvalidBox;
                saw_display = true;
            },
            else => return Jp2Error.InvalidBox,
        }
        if (box.payload.len != 10) return Jp2Error.InvalidBox;
        const vertical_numerator = try readU16Be(box.payload, 0);
        const vertical_denominator = try readU16Be(box.payload, 2);
        const horizontal_numerator = try readU16Be(box.payload, 4);
        const horizontal_denominator = try readU16Be(box.payload, 6);
        if (vertical_numerator == 0 or vertical_denominator == 0 or
            horizontal_numerator == 0 or horizontal_denominator == 0)
        {
            return Jp2Error.InvalidBox;
        }
    }
}

/// Accepts a JP2 or a JPH (T.814 D.3) file type box, returning whether it
/// is JPH: BR names the brand, MinV is 0, and the compatibility list names
/// that brand and no other.
fn validateFileTypeBox(payload: []const u8) !bool {
    if (payload.len < 8 or (payload.len - 8) % 4 != 0) return Jp2Error.InvalidBox;
    const brand = try readU32Be(payload, 0);
    if (brand != brand_jp2 and brand != brand_jph) return Jp2Error.UnsupportedProfile;
    if (try readU32Be(payload, 4) != 0) return Jp2Error.UnsupportedProfile;

    var compatible = false;
    var cursor: usize = 8;
    while (cursor < payload.len) : (cursor += 4) {
        const compatibility = try readU32Be(payload, cursor);
        if (compatibility != brand) return Jp2Error.UnsupportedProfile;
        compatible = true;
    }
    if (!compatible) return Jp2Error.UnsupportedProfile;
    return brand == brand_jph;
}

/// Whether the codestream's SIZ sets Rsiz bit 14 and the CAP marker
/// segment after it declares Part 15; the payload audit checks the rest.
fn codestreamDeclaresHighThroughput(codestream: []const u8) bool {
    if (codestream.len < 8) return false;
    const rsiz_offset = 6;
    const lsiz = std.mem.readInt(u16, codestream[4..6], .big);
    const cap_offset = 4 + @as(usize, lsiz);
    if (codestream.len < cap_offset + 8 or (std.mem.readInt(u16, codestream[rsiz_offset..][0..2], .big) & profile_signaling.rsiz_cap_present) == 0) {
        return false;
    }
    if (std.mem.readInt(u16, codestream[cap_offset..][0..2], .big) != marker_cap) return false;
    return (std.mem.readInt(u32, codestream[cap_offset + 4 ..][0..4], .big) & profile_signaling.pcap_part15) != 0;
}

fn validateCodestreamPayload(
    allocator: std.mem.Allocator,
    payload: []const u8,
    expected: CodestreamShape,
    geometry_out: ?*CodestreamGeometry,
) !void {
    return validateCodestreamPayloadCapturing(allocator, payload, expected, geometry_out, null);
}

fn validateCodestreamPayloadCapturing(
    allocator: std.mem.Allocator,
    payload: []const u8,
    expected: CodestreamShape,
    geometry_out: ?*CodestreamGeometry,
    audit: ?*TilePartAudit,
) !void {
    if (payload.len < 4) return Jp2Error.InvalidCodestream;
    if (try readU16Be(payload, 0) != marker_soc) return Jp2Error.InvalidCodestream;
    if (try readU16Be(payload, payload.len - 2) != marker_eoc) return Jp2Error.InvalidCodestream;
    if (payload.len < 8 or try readU16Be(payload, 2) != marker_siz) return Jp2Error.InvalidCodestream;

    const lsiz = try readU16Be(payload, 4);
    if (lsiz < 38) return Jp2Error.InvalidCodestream;
    const segment_end = std.math.add(usize, 4, lsiz) catch return Jp2Error.InvalidCodestream;
    if (segment_end > payload.len - 2) return Jp2Error.InvalidCodestream;
    if (segment_end < payload.len - 2) {
        const marker_prefix = payload[segment_end];
        const marker_code = payload[segment_end + 1];
        if (marker_prefix != 0xff or marker_code == 0x00 or marker_code == 0xff) {
            return Jp2Error.InvalidCodestream;
        }
    }
    const segment = payload[6..segment_end];
    const rsiz = try readU16Be(segment, 0);
    const components = try readU16Be(segment, 34);
    if (components == 0 or segment.len != 36 + @as(usize, components) * 3) {
        return Jp2Error.InvalidCodestream;
    }
    if (@as(usize, lsiz) != 38 + @as(usize, components) * 3) return Jp2Error.InvalidCodestream;

    const xsiz = try readU32Be(segment, 2);
    const ysiz = try readU32Be(segment, 6);
    const xosiz = try readU32Be(segment, 10);
    const yosiz = try readU32Be(segment, 14);
    const xtsiz = try readU32Be(segment, 18);
    const ytsiz = try readU32Be(segment, 22);
    const xtosiz = try readU32Be(segment, 26);
    const ytosiz = try readU32Be(segment, 30);
    if (xsiz <= xosiz or ysiz <= yosiz) return Jp2Error.InvalidCodestream;
    if (xtsiz == 0 or ytsiz == 0) return Jp2Error.InvalidCodestream;
    if (xtosiz > xosiz or ytosiz > yosiz or
        xosiz - xtosiz >= xtsiz or yosiz - ytosiz >= ytsiz)
    {
        return Jp2Error.InvalidCodestream;
    }
    const width = xsiz - xosiz;
    const height = ysiz - yosiz;
    const tile_columns = (@as(u64, xsiz - xtosiz) + xtsiz - 1) / xtsiz;
    const tile_rows = (@as(u64, ysiz - ytosiz) + ytsiz - 1) / ytsiz;
    const tile_count_u64 = tile_columns * tile_rows;
    // The strict codestream reader bounds tile counts by the u16 the SOT
    // marker can express; the wrapper audit now allocates its per-tile state
    // instead of holding it in fixed arrays, so it bounds them the same way.
    if (tile_count_u64 == 0 or tile_count_u64 > std.math.maxInt(u16)) return Jp2Error.UnsupportedProfile;
    const tile_count: u32 = @intCast(tile_count_u64);
    if (width != expected.width or
        height != expected.height or
        components != expected.components)
    {
        return Jp2Error.InvalidCodestream;
    }
    if (geometry_out) |geometry| {
        geometry.image_origin_x = xosiz;
        geometry.image_origin_y = yosiz;
        geometry.tile_origin_x = xtosiz;
        geometry.tile_origin_y = ytosiz;
    }

    var component_index: usize = 0;
    while (component_index < components) : (component_index += 1) {
        const component_offset = 36 + component_index * 3;
        const ssiz = segment[component_offset];
        if ((ssiz & 0x80) != 0) return Jp2Error.UnsupportedProfile;
        const component_bits = (ssiz & 0x7f) + 1;
        const expected_bits = if (expected.bits_per_component != 0)
            expected.bits_per_component
        else
            expected.component_bit_depths[component_index];
        if (expected_bits == 0 or component_bits != expected_bits) {
            return Jp2Error.InvalidCodestream;
        }
        const xrsiz = segment[component_offset + 1];
        const yrsiz = segment[component_offset + 2];
        if (xrsiz == 0 or yrsiz == 0) return Jp2Error.InvalidCodestream;
        if (expected.require_unit_sampling and (xrsiz != 1 or yrsiz != 1)) {
            return Jp2Error.UnsupportedProfile;
        }
        if (geometry_out) |geometry| {
            geometry.xrsiz[component_index] = xrsiz;
            geometry.yrsiz[component_index] = yrsiz;
        }
    }
    try validateMainHeaderMarkers(allocator, payload, segment_end, tile_count, components, rsiz, expected.high_throughput, audit);
}

fn validateMainHeaderMarkers(
    allocator: std.mem.Allocator,
    payload: []const u8,
    cursor_after_siz: usize,
    tile_count: u32,
    components: u16,
    rsiz: u16,
    high_throughput_file: bool,
    audit: ?*TilePartAudit,
) !void {
    var cursor = cursor_after_siz;
    var cod_info: ?CodSegmentInfo = null;
    var cod_payload: []const u8 = &.{};
    var saw_qcd = false;
    var qcd_payload: []const u8 = &.{};
    var tlm_state = TlmState{};
    defer tlm_state.deinit(allocator);
    var ppm_state = PpmState{};
    var expected_plm_index: u16 = 0;
    var override_state = ComponentOverrideState{};
    var saw_crg = false;
    var saw_poc = false;
    var profile_state = profile_signaling.State.init(rsiz);
    while (cursor < payload.len - 2) {
        const marker = try readU16Be(payload, cursor);
        if ((marker >> 8) != 0xff) return Jp2Error.InvalidCodestream;
        observeProfileMarker(&profile_state, marker) catch |err| return mapProfileSignalingError(err);
        if (marker >= 0xff30 and marker <= 0xff3f) {
            cursor += 2;
            continue;
        }
        switch (marker) {
            marker_sot => {
                try finishProfile(profile_state, high_throughput_file);
                if (cod_info == null or !saw_qcd) return Jp2Error.InvalidCodestream;
                const effective_cod = try validateUniformComponentOverrides(
                    &override_state,
                    cod_payload,
                    components,
                    cod_info.?,
                );
                try validateQcdPayloadBytes(qcd_payload, effective_cod);
                if (audit) |captured| {
                    // The walk is left to the caller; the TLM state moves
                    // into the audit, which frees it.
                    captured.* = .{
                        .allocator = allocator,
                        .pending = true,
                        .payload = payload,
                        .first_sot = cursor,
                        .cod = effective_cod,
                        .components = components,
                        .tile_count = tile_count,
                        .has_ppm = ppm_state.saw,
                        .tlm = tlm_state,
                    };
                    tlm_state = .{};
                    return;
                }
                if (tile_count == 1) {
                    try validateTilePartSequence(payload, cursor, effective_cod, components, if (tlm_state.saw) &tlm_state else null, ppm_state.saw);
                } else {
                    try validateMultiTileTilePartSequence(allocator, payload, cursor, effective_cod, components, if (tlm_state.saw) &tlm_state else null, tile_count, ppm_state.saw);
                }
                return;
            },
            marker_cod => {
                if (cod_info != null) return Jp2Error.InvalidCodestream;
            },
            marker_qcd => {
                if (cod_info == null) return Jp2Error.InvalidCodestream;
                if (saw_qcd) return Jp2Error.InvalidCodestream;
            },
            marker_tlm => {
                if (cod_info == null or !saw_qcd) return Jp2Error.InvalidCodestream;
            },
            marker_com => {},
            // COC/QCC are accepted structurally here after their main COD/QCD.
            // Uniform JP2 profiles retain the uniform-override rule; BPCC
            // mixed-precision profiles may carry divergent per-component QCC.
            marker_coc => {
                if (cod_info == null) return Jp2Error.InvalidCodestream;
            },
            marker_qcc => {
                if (cod_info == null or !saw_qcd) return Jp2Error.InvalidCodestream;
            },
            marker_ppm => {
                if (!saw_qcd) return Jp2Error.InvalidCodestream;
            },
            marker_plm => {
                if (!saw_qcd) return Jp2Error.InvalidCodestream;
            },
            marker_poc => {
                if (!saw_qcd) return Jp2Error.InvalidCodestream;
                // ISO A.6.6: at most one POC marker segment in any header.
                if (saw_poc) return Jp2Error.InvalidCodestream;
                saw_poc = true;
            },
            marker_crg => {},
            marker_cap, marker_prf, marker_cpf => {},
            // RGN needs no COD/QCD context (ISO A.6.3); its fields are checked
            // with the other main-header segments.
            marker_rgn => {},
            marker_ppt => {
                return Jp2Error.UnsupportedProfile;
            },
            marker_soc, marker_siz, marker_sod, marker_eoc => return Jp2Error.InvalidCodestream,
            else => return Jp2Error.UnsupportedProfile,
        }

        const length_offset = std.math.add(usize, cursor, 2) catch return Jp2Error.InvalidCodestream;
        const marker_length = try readU16Be(payload, length_offset);
        try validateMarkerSegmentLength(marker, marker_length);
        const next = std.math.add(usize, length_offset, marker_length) catch return Jp2Error.InvalidCodestream;
        if (next > payload.len - 2) return Jp2Error.InvalidCodestream;
        switch (marker) {
            marker_cod => {
                cod_info = try validateCodSegment(payload, length_offset, marker_length, components, profile_state.high_throughput != null);
                cod_payload = payload[length_offset + 2 .. length_offset + marker_length];
            },
            marker_qcd => {
                qcd_payload = payload[length_offset + 2 .. length_offset + marker_length];
                saw_qcd = true;
            },
            marker_coc => try validateUniformCocSegment(payload, length_offset, marker_length, cod_payload, components, &override_state, profile_state.high_throughput != null),
            marker_qcc => try validateQccSegment(payload, length_offset, marker_length, cod_info.?, components, &override_state),
            marker_rgn => try validateRgnSegment(payload, length_offset, marker_length, components),
            marker_crg => {
                const expected_length = 2 + @as(usize, components) * 4;
                if (saw_crg or @as(usize, marker_length) != expected_length) {
                    return Jp2Error.InvalidCodestream;
                }
                saw_crg = true;
            },
            marker_cap => profile_state.recordCap(payload[length_offset + 2 .. length_offset + marker_length]) catch |err|
                return mapProfileSignalingError(err),
            marker_cpf => profile_signaling.validateCpf(payload[length_offset + 2 .. length_offset + marker_length]) catch |err|
                return mapProfileSignalingError(err),
            marker_prf => profile_signaling.validatePrf(payload[length_offset + 2 .. length_offset + marker_length]) catch |err|
                return mapProfileSignalingError(err),
            marker_plm => {
                if (expected_plm_index > std.math.maxInt(u8) or
                    payload[length_offset + 2] != @as(u8, @intCast(expected_plm_index)))
                {
                    return Jp2Error.InvalidCodestream;
                }
                expected_plm_index += 1;
            },
            else => try validateMainHeaderMarkerSegment(allocator, payload, marker, length_offset, marker_length, &tlm_state, &ppm_state, cod_info, components),
        }
        cursor = next;
    }
    try finishProfile(profile_state, high_throughput_file);
}

/// A JP2 file holds a Part 1 codestream and a JPH file an HTJ2K one (T.814
/// D.5); the profile gate fails closed on everything else.
fn finishProfile(state: profile_signaling.State, high_throughput_file: bool) !void {
    if (!high_throughput_file) return state.finish() catch |err| mapProfileSignalingError(err);
    const declared = state.finishHighThroughput() catch |err| return mapProfileSignalingError(err);
    if (declared == null) return Jp2Error.InvalidCodestream;
}

fn observeProfileMarker(state: *profile_signaling.State, marker: u16) profile_signaling.Error!void {
    try state.observeMarker(marker);
}

fn mapProfileSignalingError(err: profile_signaling.Error) Jp2Error {
    return switch (err) {
        error.InvalidCodestream => Jp2Error.InvalidCodestream,
        error.UnsupportedPayload => Jp2Error.UnsupportedProfile,
    };
}

fn validateTilePartSequence(
    payload: []const u8,
    first_sot_offset: usize,
    cod: CodSegmentInfo,
    components: u16,
    tlm_state: ?*const TlmState,
    has_ppm: bool,
) !void {
    var cursor = first_sot_offset;
    var expected_tile_part_index: u8 = 0;
    var tile_part_count: ?u8 = null;
    var packet_sequence: u16 = 0;
    var ppt_state = PptState{};
    while (cursor < payload.len - 2) {
        if (try readU16Be(payload, cursor) != marker_sot) return Jp2Error.InvalidCodestream;
        const expected_psot = if (tlm_state) |state| blk: {
            if (expected_tile_part_index >= state.count) return Jp2Error.InvalidCodestream;
            if (state.tile_indices.items[expected_tile_part_index] != 0) return Jp2Error.InvalidCodestream;
            break :blk state.lengths.items[expected_tile_part_index];
        } else null;
        cursor = try validateSotSegment(payload, cursor, expected_tile_part_index, expected_psot, cod, components, &packet_sequence, &tile_part_count, &ppt_state, has_ppm);
        expected_tile_part_index = std.math.add(u8, expected_tile_part_index, 1) catch return Jp2Error.InvalidCodestream;
    }
    if (cursor != payload.len - 2) return Jp2Error.InvalidCodestream;
    // A count signalled anywhere in the tile has to match the parts present;
    // a tile that never signals one (TNsot 0 throughout, ISO A.4.2) is
    // structurally complete with the parts it has, and the strict decoder's
    // packet accounting decides whether the data is whole.
    if (tile_part_count) |expected_count| {
        if (expected_tile_part_index != expected_count) return Jp2Error.InvalidCodestream;
    }
    if (tlm_state) |state| {
        if (state.count != expected_tile_part_index) return Jp2Error.InvalidCodestream;
    }
}

/// Multi-tile tile-part discipline: one-part tiles may appear in any unique
/// tile order (Kakadu writes some small grids as 0,1,3,2). Resolution-divided
/// tiles carry exactly NL+1 consecutive parts with TPsot increasing from zero.
fn validateMultiTileTilePartSequence(
    allocator: std.mem.Allocator,
    payload: []const u8,
    first_sot_offset: usize,
    cod: CodSegmentInfo,
    components: u16,
    tlm_state: ?*const TlmState,
    tile_count: u32,
    has_ppm: bool,
) !void {
    if (tile_count == 0 or tile_count > std.math.maxInt(u16)) return Jp2Error.UnsupportedProfile;
    // Per-tile audit state is allocated rather than held in fixed arrays, so a
    // grid is bounded only by what SOT can address.
    const next_parts = try allocator.alloc(u8, tile_count);
    defer allocator.free(next_parts);
    @memset(next_parts, 0);
    const expected_parts = try allocator.alloc(u8, tile_count);
    defer allocator.free(expected_parts);
    @memset(expected_parts, 0);
    const completed_tiles = try allocator.alloc(bool, tile_count);
    defer allocator.free(completed_tiles);
    @memset(completed_tiles, false);
    const packet_sequences = try allocator.alloc(u16, tile_count);
    defer allocator.free(packet_sequences);
    @memset(packet_sequences, 0);
    const ppt_states = try allocator.alloc(PptState, tile_count);
    defer allocator.free(ppt_states);
    @memset(ppt_states, .{});
    // Grok writes one PLT in a tile's first part covering the whole tile, while
    // Kakadu and OpenJPEG write one per part covering only that part. Both are
    // accepted: bytes a PLT describes beyond its own part are carried to the
    // tile's later parts, which must then carry no PLT of their own.
    const plt_carry = try allocator.alloc(usize, tile_count);
    defer allocator.free(plt_carry);
    @memset(plt_carry, 0);
    var cursor = first_sot_offset;
    var sequence_index: u32 = 0;
    while (cursor < payload.len - 2) {
        if (try readU16Be(payload, cursor) != marker_sot) return Jp2Error.InvalidCodestream;
        const length_offset = std.math.add(usize, cursor, 2) catch return Jp2Error.InvalidCodestream;
        if (try readU16Be(payload, length_offset) != 10) return Jp2Error.InvalidCodestream;
        const segment_end = length_offset + 10;
        if (segment_end > payload.len - 2) return Jp2Error.InvalidCodestream;
        const sot_tile_index = try readU16Be(payload, cursor + 4);
        const tile_part_length = try readU32Be(payload, cursor + 6);
        const sot_tile_part_index = payload[cursor + 10];
        const tile_part_total = payload[cursor + 11];
        if (sot_tile_index >= tile_count) return Jp2Error.InvalidCodestream;
        // Any TNsot is structurally acceptable here: 0 means "count not
        // signalled in this part" (ISO A.4.2), nonzero values must agree
        // across the tile and exceed the current part index. Each part's
        // header is validated below, and the strict decoder enforces the
        // per-part PLT packet accounting (non-empty PLT-less multi-part
        // tiles still fail closed there).
        const state_index = @as(usize, sot_tile_index);
        if (completed_tiles[state_index]) return Jp2Error.InvalidCodestream;
        if (tile_part_total != 0) {
            if (tile_part_total <= sot_tile_part_index) return Jp2Error.InvalidCodestream;
            if (expected_parts[state_index] == 0) {
                expected_parts[state_index] = tile_part_total;
            } else if (expected_parts[state_index] != tile_part_total) {
                return Jp2Error.InvalidCodestream;
            }
        }
        if (sot_tile_part_index != next_parts[state_index]) return Jp2Error.InvalidCodestream;
        if (tile_part_length == 0) return Jp2Error.UnsupportedProfile;
        if (tlm_state) |state| {
            if (sequence_index >= state.count) return Jp2Error.InvalidCodestream;
            if (state.tile_indices.items[sequence_index] != sot_tile_index) return Jp2Error.InvalidCodestream;
            if (state.lengths.items[sequence_index] != tile_part_length) return Jp2Error.InvalidCodestream;
        }
        const tile_part_end = std.math.add(usize, cursor, tile_part_length) catch return Jp2Error.InvalidCodestream;
        if (tile_part_end > payload.len - 2) return Jp2Error.InvalidCodestream;
        try validateFirstTilePartHeader(
            payload,
            segment_end,
            tile_part_end,
            cod,
            components,
            &packet_sequences[state_index],
            &ppt_states[state_index],
            has_ppm,
            &plt_carry[state_index],
        );
        cursor = tile_part_end;
        next_parts[state_index] = std.math.add(u8, next_parts[state_index], 1) catch return Jp2Error.InvalidCodestream;
        if (expected_parts[state_index] != 0 and next_parts[state_index] == expected_parts[state_index]) {
            // A tile-level PLT must be exhausted by the time its tile ends.
            if (plt_carry[state_index] != 0) return Jp2Error.InvalidCodestream;
            completed_tiles[state_index] = true;
        }
        sequence_index += 1;
    }
    if (cursor != payload.len - 2) return Jp2Error.InvalidCodestream;
    // Tiles whose count was never signalled (TNsot 0 everywhere) are
    // structurally complete with at least one part; the strict decoder's
    // packet accounting decides whether the data is actually whole.
    for (completed_tiles[0..tile_count], next_parts[0..tile_count], expected_parts[0..tile_count], plt_carry[0..tile_count], 0..) |completed, next, expected, carry, tile_index| {
        if (carry != 0) return Jp2Error.InvalidCodestream;
        if (completed) continue;
        if (expected == 0 and next > 0) continue;
        // A tile in which no component has a sample has no packets, and a
        // codestream may carry no tile-part for it: Kakadu writes none.
        if (next == 0 and try tileHasNoComponentSamples(payload, @intCast(tile_index))) continue;
        return Jp2Error.InvalidCodestream;
    }
    if (tlm_state) |state| {
        if (state.count != sequence_index) return Jp2Error.InvalidCodestream;
    }
}

/// Whether no component has a sample in tile `tile_index` of the codestream
/// `payload`, whose SIZ the caller has validated: between `ceil(tx0 / XRsiz)`
/// and `ceil(tx1 / XRsiz)`, and the same in y, there is none (ISO B.3).
fn tileHasNoComponentSamples(payload: []const u8, tile_index: u32) !bool {
    const lsiz = try readU16Be(payload, 4);
    const segment_end = std.math.add(usize, 4, lsiz) catch return Jp2Error.InvalidCodestream;
    if (segment_end > payload.len or segment_end < 6 + 36) return Jp2Error.InvalidCodestream;
    const segment = payload[6..segment_end];
    const components = try readU16Be(segment, 34);
    if (segment.len != 36 + @as(usize, components) * 3) return Jp2Error.InvalidCodestream;
    const xsiz: u64 = try readU32Be(segment, 2);
    const ysiz: u64 = try readU32Be(segment, 6);
    const xosiz: u64 = try readU32Be(segment, 10);
    const yosiz: u64 = try readU32Be(segment, 14);
    const xtsiz: u64 = try readU32Be(segment, 18);
    const ytsiz: u64 = try readU32Be(segment, 22);
    const xtosiz: u64 = try readU32Be(segment, 26);
    const ytosiz: u64 = try readU32Be(segment, 30);
    if (xtsiz == 0 or ytsiz == 0 or xsiz <= xtosiz or ysiz <= ytosiz) return Jp2Error.InvalidCodestream;
    const columns = (xsiz - xtosiz + xtsiz - 1) / xtsiz;
    const column = tile_index % columns;
    const row = tile_index / columns;
    const x0 = @max(xtosiz + column * xtsiz, xosiz);
    const y0 = @max(ytosiz + row * ytsiz, yosiz);
    const x1 = @min(xtosiz + (column + 1) * xtsiz, xsiz);
    const y1 = @min(ytosiz + (row + 1) * ytsiz, ysiz);
    for (0..components) |component| {
        const xrsiz: u64 = segment[36 + component * 3 + 1];
        const yrsiz: u64 = segment[36 + component * 3 + 2];
        if (xrsiz == 0 or yrsiz == 0) return Jp2Error.InvalidCodestream;
        if ((x1 + xrsiz - 1) / xrsiz > (x0 + xrsiz - 1) / xrsiz and
            (y1 + yrsiz - 1) / yrsiz > (y0 + yrsiz - 1) / yrsiz)
        {
            return false;
        }
    }
    return true;
}

fn validateSotSegment(
    payload: []const u8,
    marker_offset: usize,
    expected_tile_part_index: u8,
    expected_tile_part_length: ?u32,
    cod: CodSegmentInfo,
    components: u16,
    packet_sequence: *u16,
    tile_part_count: *?u8,
    ppt_state: *PptState,
    has_ppm: bool,
) !usize {
    const length_offset = std.math.add(usize, marker_offset, 2) catch return Jp2Error.InvalidCodestream;
    const marker_length = try readU16Be(payload, length_offset);
    if (marker_length != 10) return Jp2Error.InvalidCodestream;
    const segment_end = std.math.add(usize, length_offset, marker_length) catch return Jp2Error.InvalidCodestream;
    if (segment_end > payload.len - 2) return Jp2Error.InvalidCodestream;
    const tile_index = try readU16Be(payload, marker_offset + 4);
    const tile_part_length = try readU32Be(payload, marker_offset + 6);
    const tile_part_index = payload[marker_offset + 10];
    const current_tile_part_count = payload[marker_offset + 11];
    if (tile_index != 0 or tile_part_index != expected_tile_part_index) {
        return Jp2Error.UnsupportedProfile;
    }
    // TNsot == 0 means "part count not signalled in this part" (ISO A.4.2);
    // a later part may carry the real count. `kdu_compress ORGtparts=R` on a
    // single tile leaves it zero until the last part.
    if (current_tile_part_count != 0) {
        if (current_tile_part_count <= tile_part_index) return Jp2Error.InvalidCodestream;
        if (tile_part_count.*) |expected_count| {
            if (current_tile_part_count != expected_count) return Jp2Error.InvalidCodestream;
        } else {
            tile_part_count.* = current_tile_part_count;
        }
    }
    if (tile_part_length == 0) return Jp2Error.UnsupportedProfile;
    if (expected_tile_part_length) |expected_length| {
        if (tile_part_length != expected_length) return Jp2Error.InvalidCodestream;
    }
    const tile_part_end = std.math.add(usize, marker_offset, tile_part_length) catch return Jp2Error.InvalidCodestream;
    if (tile_part_end > payload.len - 2) return Jp2Error.InvalidCodestream;
    // Single-tile validation sees one tile-part at a time, so a PLT that
    // reaches past it has nowhere to carry to and must fail here.
    var plt_carry: usize = 0;
    try validateFirstTilePartHeader(
        payload,
        segment_end,
        tile_part_end,
        cod,
        components,
        packet_sequence,
        ppt_state,
        has_ppm,
        &plt_carry,
    );
    if (plt_carry != 0) return Jp2Error.InvalidCodestream;
    return tile_part_end;
}

fn validateFirstTilePartHeader(
    payload: []const u8,
    start: usize,
    end: usize,
    cod: CodSegmentInfo,
    components: u16,
    packet_sequence: *u16,
    ppt_state: *PptState,
    has_ppm: bool,
    plt_carry: *usize,
) !void {
    var cursor = start;
    var plt_state = PltState{};
    var part_has_ppt = false;
    var part_has_poc = false;
    while (cursor < end) {
        const marker = try readU16Be(payload, cursor);
        if ((marker >> 8) != 0xff) return Jp2Error.InvalidCodestream;
        switch (marker) {
            marker_sod => {
                const payload_start = std.math.add(usize, cursor, 2) catch return Jp2Error.InvalidCodestream;
                if (payload_start > end) return Jp2Error.InvalidCodestream;
                const body_bytes = end - payload_start;
                if (plt_state.saw) {
                    // A second PLT while an earlier one still describes later
                    // parts would leave the accounting ambiguous.
                    if (plt_carry.* != 0) return Jp2Error.InvalidCodestream;
                    if (plt_state.packet_bytes < body_bytes) return Jp2Error.InvalidCodestream;
                    plt_carry.* = plt_state.packet_bytes - body_bytes;
                    if (plt_carry.* == 0) {
                        if (has_ppm) {
                            if (part_has_ppt) return Jp2Error.UnsupportedProfile;
                        } else if (part_has_ppt) {
                            if (ppt_state.header_bytes == 0) return Jp2Error.UnsupportedProfile;
                        } else {
                            try validateTilePartPacketFrames(payload, start, cursor, payload_start, end, cod, packet_sequence);
                        }
                    }
                    // When the PLT reaches beyond this part, its lengths cannot
                    // frame these packets alone; the strict reader distributes
                    // them across the tile's parts and validates each span.
                } else if (plt_carry.* != 0) {
                    if (plt_carry.* < body_bytes) return Jp2Error.InvalidCodestream;
                    plt_carry.* -= body_bytes;
                }
                // PLT-less tile-parts (default OpenJPEG/Grok/Kakadu output):
                // packet spans are recoverable only by decoding the headers in
                // stream order, which the strict decoder does (foreign
                // Stage B); the wrapper skips per-packet frame validation. That
                // applies to a PLT-less PPT part too — its packet headers live
                // in the PPT segments, so there is nothing here to frame.
                return;
            },
            marker_plt, marker_com => {},
            // Part 1 permits POC in any tile-part header, not only the first,
            // but at most one per header (ISO A.6.6).
            marker_poc => {
                if (part_has_poc) return Jp2Error.InvalidCodestream;
                part_has_poc = true;
            },
            marker_rgn => {},
            marker_ppt => part_has_ppt = true,
            marker_sot, marker_eoc => return Jp2Error.InvalidCodestream,
            else => return Jp2Error.UnsupportedProfile,
        }

        const length_offset = std.math.add(usize, cursor, 2) catch return Jp2Error.InvalidCodestream;
        const marker_length = try readU16Be(payload, length_offset);
        try validateMarkerSegmentLength(marker, marker_length);
        const next = std.math.add(usize, length_offset, marker_length) catch return Jp2Error.InvalidCodestream;
        if (next > end) return Jp2Error.InvalidCodestream;
        try validateTilePartHeaderMarkerSegment(payload, marker, length_offset, marker_length, &plt_state, ppt_state);
        if (marker == marker_rgn) {
            try validateRgnSegment(payload, length_offset, marker_length, components);
        }
        if (marker == marker_poc) {
            try validatePocSegment(payload, length_offset, marker_length, cod, components);
        }
        cursor = next;
    }
    return Jp2Error.InvalidCodestream;
}

fn validateMarkerSegmentLength(marker: u16, marker_length: u16) !void {
    const min_length: u16 = switch (marker) {
        marker_cod => 12,
        marker_qcd => 4,
        marker_coc => 5, // Lcoc(2) Ccoc(1) Scoc(1) + >=1 SPcoc byte
        marker_qcc => 4, // Lqcc(2) Cqcc(1) Sqcc(1)
        marker_poc => 9,
        marker_rgn => 5, // Lrgn(2) Crgn(1) Srgn(1) SPrgn(1)
        marker_tlm => 6,
        marker_cap => 8,
        marker_prf => 4,
        marker_plm => 4,
        marker_plt => 4,
        marker_ppm => 4,
        marker_ppt => 4,
        marker_com => 4,
        else => 2,
    };
    if (marker_length < min_length) return Jp2Error.InvalidCodestream;
}

fn validateMainHeaderMarkerSegment(
    allocator: std.mem.Allocator,
    payload: []const u8,
    marker: u16,
    length_offset: usize,
    marker_length: u16,
    tlm_state: *TlmState,
    ppm_state: *PpmState,
    cod: ?CodSegmentInfo,
    components: u16,
) !void {
    switch (marker) {
        marker_tlm => try validateTlmSegment(allocator, payload, length_offset, marker_length, tlm_state),
        marker_ppm => {
            if (ppm_state.expected_segment_index > std.math.maxInt(u8) or
                payload[length_offset + 2] != @as(u8, @intCast(ppm_state.expected_segment_index)))
            {
                return Jp2Error.InvalidCodestream;
            }
            ppm_state.expected_segment_index += 1;
            ppm_state.saw = true;
        },
        marker_poc => try validatePocSegment(payload, length_offset, marker_length, cod orelse return Jp2Error.InvalidCodestream, components),
        else => {},
    }
}

fn validatePocSegment(
    payload: []const u8,
    length_offset: usize,
    marker_length: u16,
    cod: CodSegmentInfo,
    components: u16,
) !void {
    if (components == 0) return Jp2Error.InvalidCodestream;
    const component_bytes: usize = if (components <= 256) 1 else 2;
    const record_bytes = 5 + 2 * component_bytes;
    const data_start = length_offset + 2;
    const data_end = length_offset + @as(usize, marker_length);
    if (data_end > payload.len or data_end - data_start == 0 or
        (data_end - data_start) % record_bytes != 0)
    {
        return Jp2Error.InvalidCodestream;
    }
    var cursor = data_start;
    while (cursor < data_end) : (cursor += record_bytes) {
        const resolution_start = payload[cursor];
        const component_start = if (component_bytes == 1)
            @as(u16, payload[cursor + 1])
        else
            try readU16Be(payload, cursor + 1);
        const layer_offset = cursor + 1 + component_bytes;
        const layer_end = try readU16Be(payload, layer_offset);
        const resolution_end = payload[layer_offset + 2];
        const component_end = if (component_bytes == 1)
            @as(u16, payload[layer_offset + 3])
        else
            try readU16Be(payload, layer_offset + 3);
        const progression = payload[layer_offset + 3 + component_bytes];
        if (resolution_start >= resolution_end or resolution_end > cod.levels + 1 or
            component_start >= component_end or component_end > components or
            layer_end == 0 or layer_end > cod.layers or progression > 4)
        {
            return Jp2Error.InvalidCodestream;
        }
    }
}

/// ISO A.6.3: one component index (one byte below 257 components), the ROI
/// style, and the implicit-ROI shift. Only style 0 (Maxshift) exists in Part
/// 1; the shift's usable range is the codestream reader's concern.
fn validateRgnSegment(payload: []const u8, length_offset: usize, marker_length: u16, components: u16) !void {
    const component_bytes: usize = if (components < 257) 1 else 2;
    if (@as(usize, marker_length) != 2 + component_bytes + 2) return Jp2Error.InvalidCodestream;
    const data_start = length_offset + 2;
    if (data_start + component_bytes + 2 > payload.len) return Jp2Error.InvalidCodestream;
    const component = if (component_bytes == 1)
        @as(u16, payload[data_start])
    else
        try readU16Be(payload, data_start);
    if (component >= components) return Jp2Error.InvalidCodestream;
    const style = payload[data_start + component_bytes];
    if (style != 0) return Jp2Error.UnsupportedProfile;
}

fn validateCodSegment(payload: []const u8, length_offset: usize, marker_length: u16, components: u16, high_throughput: bool) !CodSegmentInfo {
    const scod = payload[length_offset + 2];
    if ((scod & ~@as(u8, 0x07)) != 0) return Jp2Error.InvalidCodestream;
    // All five Part 1 progression orders (LRCP..CPRL, values 0-4) are wired
    // through the codestream layer; higher values are undefined.
    const progression = payload[length_offset + 3];
    if (progression > 4) return Jp2Error.UnsupportedProfile;
    const layers = try readU16Be(payload, length_offset + 4);
    if (layers == 0) return Jp2Error.InvalidCodestream;
    if (layers > rate_alloc.max_layers) return Jp2Error.UnsupportedProfile;
    const mct = payload[length_offset + 6];
    if (mct != 0 and mct != 1) return Jp2Error.UnsupportedProfile;
    if (components != 3 and components != 4 and mct != 0) return Jp2Error.UnsupportedProfile;
    const levels = payload[length_offset + 7];
    if (levels > 32) return Jp2Error.InvalidCodestream;
    const block_width = try codeBlockSizeFromCodExponent(payload[length_offset + 8]);
    const block_height = try codeBlockSizeFromCodExponent(payload[length_offset + 9]);
    if (@as(u32, block_width) * @as(u32, block_height) > 4096) return Jp2Error.InvalidCodestream;
    try validateCodeBlockStyleByte(payload[length_offset + 10], high_throughput);
    const transform = payload[length_offset + 11];
    if (transform != 0 and transform != 1) return Jp2Error.InvalidCodestream;
    // Scod bit 0 unset (no precinct partition, ISO B.6) is a supported
    // profile: the codestream layer maps it to maximal 2^15 precincts.
    const precinct_bytes: u16 = if ((scod & 0x01) != 0) @as(u16, levels) + 1 else 0;
    if (marker_length != 12 + precinct_bytes) return Jp2Error.InvalidCodestream;
    try validateCodPrecinctBytes(payload, length_offset + 12, precinct_bytes);
    return .{
        .levels = levels,
        .layers = layers,
        .transform = transform,
        .sop = (scod & 0x02) != 0,
        .eph = (scod & 0x04) != 0,
    };
}

fn validateCodPrecinctBytes(payload: []const u8, start: usize, count: u16) !void {
    var index: usize = 0;
    while (index < count) : (index += 1) {
        const value = payload[start + index];
        const width_exponent = value & 0x0f;
        const height_exponent = value >> 4;
        if (width_exponent > 15 or height_exponent > 15) return Jp2Error.InvalidCodestream;
    }
}

fn codeBlockSizeFromCodExponent(exponent: u8) !u16 {
    if (exponent > 8) return Jp2Error.InvalidCodestream;
    return @as(u16, 1) << @as(u4, @intCast(exponent + 2));
}

/// `high_throughput`: the main header declares Part 15, whose SPcod bit 6
/// selects HT code-blocks; the codestream reader checks the rest of T.814
/// A.4 against Ccap15.
fn validateCodeBlockStyleByte(code_block_style: u8, high_throughput: bool) !void {
    if (high_throughput and (code_block_style & 0x40) != 0) {
        // Bit 7 too mixes the two block coders in one tile-component, whose
        // Part 1 blocks use neither BYPASS nor TERMALL (T.814 Table A.4).
        const reserved: u8 = if ((code_block_style & 0x80) != 0) 0x05 else ~@as(u8, 0x48);
        if ((code_block_style & reserved) != 0) return Jp2Error.UnsupportedProfile;
        return;
    }
    if ((code_block_style & 0xc0) != 0) return Jp2Error.InvalidCodestream;
    // BYPASS (0x01), RESET (0x02), TERMALL (0x04), CAUSAL (0x08), ERTERM
    // (0x10), and SEGMARK (0x20) all have implemented payload models in
    // every combination; only the two reserved bits stay rejected.
    if ((code_block_style & ~@as(u8, 0x3f)) != 0) return Jp2Error.UnsupportedProfile;
}

/// Cross-marker state for COC/QCC handling. Uniform JP2 profiles accept marker
/// replication or a complete uniform override (as emitted by Kakadu Cmodes /
/// Qguard requests). A BPCC mixed-precision profile may diverge in QCC only;
/// strict codestream validation consumes and checks every signalled table.
/// The fixed storage follows the bounded 1..4-component JP2 boundary.
const ComponentOverrideState = struct {
    coc_seen: [color.max_components]bool = @splat(false),
    coc_first: []const u8 = &.{},
    qcc_seen: [color.max_components]bool = @splat(false),
    qcc_first: []const u8 = &.{},
};

fn validateUniformCocSegment(payload: []const u8, length_offset: usize, marker_length: u16, cod_payload: []const u8, components: u16, state: *ComponentOverrideState, high_throughput: bool) !void {
    if (cod_payload.len < 6) return Jp2Error.InvalidCodestream;
    const component = payload[length_offset + 2];
    if (component >= components) return Jp2Error.UnsupportedProfile;
    const scoc = payload[length_offset + 3];
    if ((scoc & ~@as(u8, 0x01)) != 0) return Jp2Error.InvalidCodestream;
    if ((scoc & 0x01) != (cod_payload[0] & 0x01)) return Jp2Error.UnsupportedProfile;
    const coc_coding = payload[length_offset + 4 .. length_offset + marker_length];
    try validateCocCodingPayload(coc_coding, scoc, high_throughput);
    if (state.coc_seen[component]) return Jp2Error.InvalidCodestream;
    state.coc_seen[component] = true;
    const coc_body = payload[length_offset + 3 .. length_offset + marker_length];
    if (state.coc_first.len == 0) {
        state.coc_first = coc_body;
    } else if (!std.mem.eql(u8, coc_body, state.coc_first)) {
        return Jp2Error.UnsupportedProfile;
    }
}

fn validateUniformComponentOverrides(
    state: *ComponentOverrideState,
    cod_payload: []const u8,
    components: u16,
    cod: CodSegmentInfo,
) !CodSegmentInfo {
    var effective = cod;
    if (state.coc_first.len != 0) {
        const spcoc = state.coc_first[1..];
        const cod_coding = cod_payload[5..];
        if (!std.mem.eql(u8, spcoc, cod_coding)) {
            // A uniform override requires every component. The segment-local
            // validator already checked geometry, style, transform, and the
            // precinct count; make its levels/transform effective for QCD and
            // packet validation. Redundant byte-replication is fine on its own.
            for (state.coc_seen[0..components]) |seen| {
                if (!seen) return Jp2Error.UnsupportedProfile;
            }
            if (spcoc.len < 5) return Jp2Error.UnsupportedProfile;
            effective.levels = spcoc[0];
            effective.transform = spcoc[4];
        }
    }
    // QCC changes no packet structure, so the wrapper accepts it for any
    // subset of components once each segment is bounds-checked
    // (`validateQccSegment`); whether the effective quantization is supported
    // is the strict decoder's decision (T.803 p1_02 gives QCC to two of three
    // components).
    return effective;
}

fn validateCocCodingPayload(segment: []const u8, scoc: u8, high_throughput: bool) !void {
    if (segment.len < 5) return Jp2Error.InvalidCodestream;
    const levels = segment[0];
    if (levels > 32) return Jp2Error.InvalidCodestream;
    const block_width = try codeBlockSizeFromCodExponent(segment[1]);
    const block_height = try codeBlockSizeFromCodExponent(segment[2]);
    if (@as(u32, block_width) * @as(u32, block_height) > 4096) return Jp2Error.InvalidCodestream;
    try validateCodeBlockStyleByte(segment[3], high_throughput);
    const transform = segment[4];
    if (transform != 0 and transform != 1) return Jp2Error.InvalidCodestream;
    const precinct_bytes: usize = if ((scoc & 0x01) != 0) @as(usize, levels) + 1 else 0;
    if (segment.len != 5 + precinct_bytes) return Jp2Error.InvalidCodestream;
    try validateCodPrecinctBytes(segment, 5, @intCast(precinct_bytes));
}

fn validateQccSegment(
    payload: []const u8,
    length_offset: usize,
    marker_length: u16,
    cod: CodSegmentInfo,
    components: u16,
    state: *ComponentOverrideState,
) !void {
    const component = payload[length_offset + 2];
    if (component >= components) return Jp2Error.UnsupportedProfile;
    const qcc_quantization = payload[length_offset + 3 .. length_offset + marker_length];
    try validateQcdPayloadBytes(qcc_quantization, cod);
    if (state.qcc_seen[component]) return Jp2Error.InvalidCodestream;
    state.qcc_seen[component] = true;
    if (state.qcc_first.len == 0) state.qcc_first = qcc_quantization;
}

fn validateQcdPayloadBytes(segment: []const u8, cod: CodSegmentInfo) !void {
    if (segment.len < 1) return Jp2Error.InvalidCodestream;
    const style = segment[0];
    const guard_bits = style >> 5;
    const quantization_style = style & 0x1f;
    if (quantization_style > 2) return Jp2Error.InvalidCodestream;
    // The JP2 boundary validates the QCD shape and bounds. Strict codestream
    // decode consumes the signalled irreversible step sizes for Mb sizing and
    // dequantization; the wrapper must not require z2000's local norm table.
    // G is the unsigned three-bit field in Sqcd, so zero is legal. The step
    // validators below still reject an unusable Mb outside 1..31.
    if (guard_bits > 7) return Jp2Error.InvalidCodestream;
    const bands: u16 = 1 + 3 * @as(u16, cod.levels);
    if (cod.transform == 0) {
        if (quantization_style == 1) {
            // Scalar-derived (A.6.4): a single signalled step for the NL LL
            // band; every other subband is derived via E-5.
            if (segment.len != 1 + 2) return Jp2Error.InvalidCodestream;
            var cursor: usize = 1;
            try validateScalarQcdStep(segment, &cursor, guard_bits);
            return;
        }
        if (quantization_style != 2) return Jp2Error.UnsupportedProfile;
        if (segment.len != 1 + 2 * bands) return Jp2Error.InvalidCodestream;
        try validateScalarQcdSteps(segment, 1, bands, guard_bits);
    } else {
        if (quantization_style != 0) return Jp2Error.UnsupportedProfile;
        if (segment.len != 1 + bands) return Jp2Error.InvalidCodestream;
        try validateReversibleQcdExponents(segment, 1, bands, guard_bits);
    }
}

fn validateScalarQcdSteps(payload: []const u8, start: usize, bands: u16, guard_bits: u8) !void {
    var cursor = start;
    var band: u16 = 0;
    while (band < bands) : (band += 1) {
        try validateScalarQcdStep(payload, &cursor, guard_bits);
    }
}

fn validateScalarQcdStep(payload: []const u8, cursor: *usize, guard_bits: u8) !void {
    const value = try readU16Be(payload, cursor.*);
    cursor.* += 2;
    const epsilon: u8 = @intCast(value >> 11);
    if (epsilon == 0) return Jp2Error.InvalidCodestream;
    const sum = @as(u16, epsilon) + guard_bits;
    if (sum == 0) return Jp2Error.InvalidCodestream;
    const nominal = sum - 1;
    if (nominal == 0 or nominal > 31) return Jp2Error.InvalidCodestream;
}

/// Reversible SPqcd values carry epsilon_b in bits 7..3 (low bits must be
/// zero). Foreign encoders choose legal exponents that differ from z2000's
/// formula (Kakadu widens for the RCT), so the wrapper only bounds-checks:
/// Mb = guard + epsilon - 1 must land in 1..31 (E-2).
fn validateReversibleQcdExponents(payload: []const u8, start: usize, bands: u16, guard_bits: u8) !void {
    var cursor = start;
    var band: u16 = 0;
    while (band < bands) : (band += 1) {
        const value = payload[cursor];
        if ((value & 0x07) != 0) return Jp2Error.UnsupportedProfile;
        const epsilon = value >> 3;
        if (epsilon == 0) return Jp2Error.InvalidCodestream;
        const sum = @as(u16, epsilon) + guard_bits;
        if (sum == 0) return Jp2Error.InvalidCodestream;
        const nominal = sum - 1;
        if (nominal == 0 or nominal > 31) return Jp2Error.InvalidCodestream;
        cursor += 1;
    }
}

const SubbandKind = enum { ll, hl, lh, hh };

fn reversibleQcdExponentByte(bit_depth: u8, kind: SubbandKind) !u8 {
    if (bit_depth == 0) return Jp2Error.InvalidCodestream;
    const gain: u8 = switch (kind) {
        .ll => 0,
        .hl, .lh => 1,
        .hh => 2,
    };
    const exponent = std.math.add(u8, bit_depth, gain) catch return Jp2Error.InvalidCodestream;
    if (exponent > 31) return Jp2Error.InvalidCodestream;
    return exponent << 3;
}

fn validateTlmSegment(
    allocator: std.mem.Allocator,
    payload: []const u8,
    length_offset: usize,
    marker_length: u16,
    state: *TlmState,
) !void {
    const segment_payload = payload[length_offset + 2 .. length_offset + @as(usize, marker_length)];
    const parsed = tlm.parse(segment_payload, state.next_segment_index, state.count) catch
        return Jp2Error.InvalidCodestream;
    try state.tile_indices.ensureUnusedCapacity(allocator, parsed.count);
    try state.lengths.ensureUnusedCapacity(allocator, parsed.count);
    for (0..parsed.count) |index| {
        const entry = parsed.entry(index) catch return Jp2Error.InvalidCodestream;
        state.tile_indices.appendAssumeCapacity(entry.tile_index);
        state.lengths.appendAssumeCapacity(entry.psot);
        state.count += 1;
    }
    state.next_segment_index += 1;
    state.saw = true;
}

fn validateTilePartHeaderMarkerSegment(
    payload: []const u8,
    marker: u16,
    length_offset: usize,
    marker_length: u16,
    plt_state: *PltState,
    ppt_state: *PptState,
) !void {
    switch (marker) {
        marker_plt => try validatePltSegment(payload, length_offset, marker_length, plt_state),
        marker_ppt => try validatePptSegment(payload, length_offset, marker_length, ppt_state),
        else => {},
    }
}

fn validatePptSegment(payload: []const u8, length_offset: usize, marker_length: u16, state: *PptState) !void {
    if (state.expected_segment_index > std.math.maxInt(u8) or
        payload[length_offset + 2] != @as(u8, @intCast(state.expected_segment_index)))
    {
        return Jp2Error.InvalidCodestream;
    }
    state.expected_segment_index += 1;
    const data_bytes = @as(usize, marker_length) - 3;
    if (data_bytes == 0) return Jp2Error.InvalidCodestream;
    state.header_bytes = std.math.add(usize, state.header_bytes, data_bytes) catch return Jp2Error.InvalidCodestream;
    state.saw = true;
}

fn validatePltSegment(payload: []const u8, length_offset: usize, marker_length: u16, state: *PltState) !void {
    if (payload[length_offset + 2] != state.expected_segment_index) return Jp2Error.InvalidCodestream;
    state.expected_segment_index = std.math.add(u8, state.expected_segment_index, 1) catch return Jp2Error.InvalidCodestream;

    var cursor = length_offset + 3;
    const end = length_offset + @as(usize, marker_length);
    var packet_length: usize = 0;
    var pending_length = false;
    while (cursor < end) : (cursor += 1) {
        packet_length = std.math.mul(usize, packet_length, 128) catch return Jp2Error.InvalidCodestream;
        packet_length = std.math.add(usize, packet_length, @as(usize, payload[cursor] & 0x7f)) catch return Jp2Error.InvalidCodestream;
        pending_length = true;
        if ((payload[cursor] & 0x80) == 0) {
            state.packet_bytes = std.math.add(usize, state.packet_bytes, packet_length) catch return Jp2Error.InvalidCodestream;
            packet_length = 0;
            pending_length = false;
            state.saw = true;
        }
    }
    if (pending_length) return Jp2Error.InvalidCodestream;
}

fn validateTilePartPacketFrames(
    payload: []const u8,
    tile_header_start: usize,
    sod_offset: usize,
    payload_start: usize,
    payload_end: usize,
    cod: CodSegmentInfo,
    packet_sequence: *u16,
) !void {
    var packet_cursor = payload_start;
    var cursor = tile_header_start;
    var expected_plt_index: u8 = 0;
    while (cursor < sod_offset) {
        const marker = try readU16Be(payload, cursor);
        const length_offset = std.math.add(usize, cursor, 2) catch return Jp2Error.InvalidCodestream;
        const marker_length = try readU16Be(payload, length_offset);
        const next = std.math.add(usize, length_offset, marker_length) catch return Jp2Error.InvalidCodestream;
        if (next > sod_offset) return Jp2Error.InvalidCodestream;
        if (marker == marker_plt) {
            try validatePltPacketFrameSegment(payload, length_offset, marker_length, &expected_plt_index, &packet_cursor, payload_end, cod, packet_sequence);
        }
        cursor = next;
    }
    if (packet_cursor != payload_end) return Jp2Error.InvalidCodestream;
}

fn validatePltPacketFrameSegment(
    payload: []const u8,
    length_offset: usize,
    marker_length: u16,
    expected_plt_index: *u8,
    packet_cursor: *usize,
    payload_end: usize,
    cod: CodSegmentInfo,
    packet_sequence: *u16,
) !void {
    if (payload[length_offset + 2] != expected_plt_index.*) return Jp2Error.InvalidCodestream;
    expected_plt_index.* = std.math.add(u8, expected_plt_index.*, 1) catch return Jp2Error.InvalidCodestream;
    var cursor = length_offset + 3;
    const end = length_offset + @as(usize, marker_length);
    var packet_length: usize = 0;
    var pending_length = false;
    while (cursor < end) : (cursor += 1) {
        packet_length = std.math.mul(usize, packet_length, 128) catch return Jp2Error.InvalidCodestream;
        packet_length = std.math.add(usize, packet_length, @as(usize, payload[cursor] & 0x7f)) catch return Jp2Error.InvalidCodestream;
        pending_length = true;
        if ((payload[cursor] & 0x80) == 0) {
            try validatePacketFrame(payload, packet_cursor, payload_end, packet_length, cod, packet_sequence);
            packet_length = 0;
            pending_length = false;
        }
    }
    if (pending_length) return Jp2Error.InvalidCodestream;
}

fn validatePacketFrame(
    payload: []const u8,
    packet_cursor: *usize,
    payload_end: usize,
    packet_length: usize,
    cod: CodSegmentInfo,
    packet_sequence: *u16,
) !void {
    const packet_start = packet_cursor.*;
    const packet_end = std.math.add(usize, packet_start, packet_length) catch return Jp2Error.InvalidCodestream;
    if (packet_end > payload_end) return Jp2Error.InvalidCodestream;
    var packet_payload_start = packet_start;
    if (cod.sop) {
        if (packet_end - packet_start < 6) return Jp2Error.InvalidCodestream;
        if (try readU16Be(payload, packet_start) != marker_sop) return Jp2Error.InvalidCodestream;
        if (try readU16Be(payload, packet_start + 2) != 4) return Jp2Error.InvalidCodestream;
        if (try readU16Be(payload, packet_start + 4) != packet_sequence.*) return Jp2Error.InvalidCodestream;
        packet_sequence.* +%= 1;
        packet_payload_start += 6;
    } else if (packet_end - packet_start >= 2 and try readU16Be(payload, packet_start) == marker_sop) {
        return Jp2Error.InvalidCodestream;
    }

    const eph_offset = try packetEphOffsetRejectingSop(payload, packet_payload_start, packet_end);
    if (cod.eph != (eph_offset != null)) return Jp2Error.InvalidCodestream;
    packet_cursor.* = packet_end;
}

fn packetEphOffsetRejectingSop(payload: []const u8, start: usize, end: usize) !?usize {
    var eph_offset: ?usize = null;
    // Whole vectors of marker starts first: only an 0xFF before 0x91 (SOP)
    // or 0x92 (EPH) matters, and coded data has 0xFF bytes often enough
    // that stopping at each one costs more than the scan.
    const lanes = 32;
    const Bytes = @Vector(lanes, u8);
    var cursor = start;
    while (cursor + lanes < end) : (cursor += lanes) {
        const first: Bytes = payload[cursor..][0..lanes].*;
        const second: Bytes = payload[cursor + 1 ..][0..lanes].*;
        const candidates = (first == @as(Bytes, @splat(0xff))) &
            ((second == @as(Bytes, @splat(0x91))) | (second == @as(Bytes, @splat(0x92))));
        var mask: u32 = @bitCast(candidates);
        while (mask != 0) : (mask &= mask - 1) {
            try checkPacketMarker(payload, cursor + @ctz(mask), &eph_offset);
        }
    }
    while (cursor + 1 < end) : (cursor += 1) {
        if (payload[cursor] == 0xff) try checkPacketMarker(payload, cursor, &eph_offset);
    }
    return eph_offset;
}

fn checkPacketMarker(payload: []const u8, offset: usize, eph_offset: *?usize) !void {
    const marker = try readU16Be(payload, offset);
    if (marker == marker_sop) return Jp2Error.InvalidCodestream;
    if (marker == marker_eph) {
        if (eph_offset.* != null) return Jp2Error.InvalidCodestream;
        eph_offset.* = offset;
    }
}

test "packet marker scan finds SOP and EPH as a byte-by-byte search does" {
    const reference = struct {
        fn scan(payload: []const u8, start: usize, end: usize) !?usize {
            var eph_offset: ?usize = null;
            var cursor = start;
            while (cursor + 1 < end) : (cursor += 1) {
                if (payload[cursor] == 0xff) try checkPacketMarker(payload, cursor, &eph_offset);
            }
            return eph_offset;
        }
    };
    var prng = std.Random.DefaultPrng.init(0x4a503253);
    const random = prng.random();
    var payload: [200]u8 = undefined;
    for (0..20_000) |_| {
        for (&payload) |*byte| byte.* = switch (random.uintLessThan(u8, 64)) {
            0...3 => 0xff,
            4 => 0x91,
            5, 6 => 0x92,
            else => random.int(u8),
        };
        const start = random.uintLessThan(usize, 40);
        const end = start + random.uintLessThan(usize, payload.len - start + 1);
        if (reference.scan(&payload, start, end)) |expected| {
            try std.testing.expectEqual(expected, try packetEphOffsetRejectingSop(&payload, start, end));
        } else |err| {
            try std.testing.expectError(err, packetEphOffsetRejectingSop(&payload, start, end));
        }
    }
}

fn nextBox(bytes: []const u8, cursor: *usize, allow_length_to_eof: bool) !Box {
    if (cursor.* > bytes.len or bytes.len - cursor.* < 8) return Jp2Error.InvalidBox;
    const start = cursor.*;
    const length = try readU32Be(bytes, start);
    const kind = try readU32Be(bytes, start + 4);
    var payload_start = try std.math.add(usize, start, 8);
    const end = switch (length) {
        0 => if (allow_length_to_eof) bytes.len else return Jp2Error.InvalidBox,
        1 => blk: {
            if (bytes.len - start < 16) return Jp2Error.InvalidBox;
            const xl_box = try readU64Be(bytes, start + 8);
            if (xl_box < 16 or xl_box > std.math.maxInt(usize)) return Jp2Error.InvalidBox;
            payload_start = std.math.add(usize, start, 16) catch return Jp2Error.InvalidBox;
            break :blk std.math.add(usize, start, @as(usize, @intCast(xl_box))) catch return Jp2Error.InvalidBox;
        },
        2...7 => return Jp2Error.InvalidBox,
        else => std.math.add(usize, start, length) catch return Jp2Error.InvalidBox,
    };
    if (end > bytes.len) return Jp2Error.InvalidBox;
    cursor.* = end;
    return .{
        .kind = kind,
        .payload = bytes[payload_start..end],
    };
}

fn appendBox(
    allocator: std.mem.Allocator,
    out: *std.ArrayList(u8),
    box_type: BoxType,
    payload: []const u8,
) !void {
    const length = try std.math.add(u32, 8, @as(u32, @intCast(payload.len)));
    try appendU32Be(allocator, out, length);
    try appendU32Be(allocator, out, @backingInt(box_type));
    try out.appendSlice(allocator, payload);
}

fn appendFourcc(allocator: std.mem.Allocator, out: *std.ArrayList(u8), value: *const [4]u8) !void {
    try out.appendSlice(allocator, value);
}

fn appendU16Be(allocator: std.mem.Allocator, out: *std.ArrayList(u8), value: u16) !void {
    try out.append(allocator, @as(u8, @truncate(value >> 8)));
    try out.append(allocator, @as(u8, @truncate(value)));
}

fn appendU32Be(allocator: std.mem.Allocator, out: *std.ArrayList(u8), value: u32) !void {
    try out.append(allocator, @as(u8, @truncate(value >> 24)));
    try out.append(allocator, @as(u8, @truncate(value >> 16)));
    try out.append(allocator, @as(u8, @truncate(value >> 8)));
    try out.append(allocator, @as(u8, @truncate(value)));
}

fn readU16Be(bytes: []const u8, offset: usize) !u16 {
    const end = std.math.add(usize, offset, 2) catch return Jp2Error.InvalidBox;
    if (end > bytes.len) return Jp2Error.InvalidBox;
    return (@as(u16, bytes[offset]) << 8) | @as(u16, bytes[offset + 1]);
}

fn readU32Be(bytes: []const u8, offset: usize) !u32 {
    const end = std.math.add(usize, offset, 4) catch return Jp2Error.InvalidBox;
    if (end > bytes.len) return Jp2Error.InvalidBox;
    return (@as(u32, bytes[offset]) << 24) |
        (@as(u32, bytes[offset + 1]) << 16) |
        (@as(u32, bytes[offset + 2]) << 8) |
        @as(u32, bytes[offset + 3]);
}

fn readU64Be(bytes: []const u8, offset: usize) !u64 {
    const end = std.math.add(usize, offset, 8) catch return Jp2Error.InvalidBox;
    if (end > bytes.len) return Jp2Error.InvalidBox;
    return (@as(u64, bytes[offset]) << 56) |
        (@as(u64, bytes[offset + 1]) << 48) |
        (@as(u64, bytes[offset + 2]) << 40) |
        (@as(u64, bytes[offset + 3]) << 32) |
        (@as(u64, bytes[offset + 4]) << 24) |
        (@as(u64, bytes[offset + 5]) << 16) |
        (@as(u64, bytes[offset + 6]) << 8) |
        @as(u64, bytes[offset + 7]);
}

fn fourcc(comptime value: *const [4]u8) u32 {
    return (@as(u32, value[0]) << 24) |
        (@as(u32, value[1]) << 16) |
        (@as(u32, value[2]) << 8) |
        @as(u32, value[3]);
}
