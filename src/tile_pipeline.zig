const std = @import("std");
const color = @import("color.zig");
const ebcot = @import("ebcot.zig");
const image = @import("image.zig");
const ht = @import("ht.zig");
const packet_plan = @import("packet_plan.zig");
const rate_alloc = @import("rate_alloc.zig");
const subband = @import("subband.zig");
const t2 = @import("t2.zig");
const tile_grid = @import("tile_grid.zig");
const wavelet_int = @import("wavelet_int.zig");

pub const RctTile = struct {
    tile: tile_grid.Tile,
    planes: color.RctPlanes,

    pub fn deinit(self: *RctTile) void {
        self.planes.deinit();
        self.* = undefined;
    }
};

pub const PacketOrder = enum { rpcl, lrcp, rlcp, pcrl, cprl };

/// Replaces the RCT + reversible 5/3 tile stage with an alternate front end
/// that returns already-transformed, already-quantized coefficient planes
/// (the irreversible ICT + 9/7 path lives in codestream.zig and hooks in
/// here so the tile pipeline stays transform-agnostic).
pub const TileFrontEnd = struct {
    context: *const anyopaque,
    build: *const fn (
        context: *const anyopaque,
        allocator: std.mem.Allocator,
        source: image.RgbImage,
        tile: tile_grid.Tile,
        levels: u8,
    ) anyerror!RctTile,
};

/// Inter-component transform for the built-in reversible RGB tile stage.
pub const RgbTileTransform = enum { rct, none };

pub const PacketScaffoldOptions = struct {
    components: u16 = 3,
    /// RCT, or the DC level shift alone, for RGB tiles without a front end.
    rgb_transform: RgbTileTransform = .rct,
    component_bit_depths: [color.max_components]u8 = @splat(0),
    layers: u16 = 1,
    block_width: usize = 64,
    block_height: usize = 64,
    precincts: []const packet_plan.Precinct,
    packet_order: PacketOrder = .rpcl,
    rates: [rate_alloc.max_layers]f64 = @splat(0),
    rate_count: u8 = 0,
    /// Per-band nominal bitplane (Mb) overrides for irreversible tiles,
    /// indexed [band_level][@backingInt(kind)]; null keeps the reversible
    /// 5/3 rule (bit_depth + gain + 1).
    nominal_bitplanes: ?[33][4]u8 = null,
    /// Per-band PCRD distortion weights (squared reconstruction step x norm)
    /// indexed [band_level][@backingInt(kind)]; null keeps the reversible
    /// 5/3 squared-norm weight. Used only when rate targets are requested.
    band_weights: ?[33][4]f64 = null,
    front_end: ?TileFrontEnd = null,
    /// Code-block workers of the wide tile builder; the blocks are coded in
    /// any order and stored by index, so the output never depends on it.
    threads: u8 = 1,
    /// Maxshift ROI upshift of the wide encoder's blocks (Annex H). With
    /// several layers, the first carries exactly the passes of the bitplanes
    /// at or above it -- the region of interest -- and the rest are spread
    /// evenly over the remaining layers.
    roi_shift: u8 = 0,
};

pub const PacketScaffold = struct {
    allocator: std.mem.Allocator,
    tile: tile_grid.Tile,
    levels: u8,
    components: u16,
    component_bit_depths: [color.max_components]u8 = @splat(0),
    layers: u16,
    block_width: usize,
    block_height: usize,
    plan: packet_plan.Plan,
    bands: []subband.Band,
    blocks: []subband.CodeBlock,
    nominal_bitplanes: ?[33][4]u8 = null,
    band_weights: ?[33][4]f64 = null,

    pub fn deinit(self: *PacketScaffold) void {
        self.allocator.free(self.blocks);
        self.allocator.free(self.bands);
        self.* = undefined;
    }

    pub fn componentBlockCount(self: PacketScaffold) !usize {
        return std.math.mul(usize, self.blocks.len, self.components);
    }

    pub fn componentBitDepth(self: PacketScaffold, component: usize, fallback: u8) !u8 {
        if (component >= self.components) return PacketScaffoldError.InvalidComponentBlock;
        const depth = self.component_bit_depths[component];
        return if (depth != 0) depth else fallback;
    }

    fn effectiveBlockDimensions(self: PacketScaffold, band: subband.Band) !t2.CodeBlockDimensions {
        return t2.effectiveCodeBlockDimensions(
            self.plan,
            band,
            self.levels,
            self.block_width,
            self.block_height,
        );
    }

    pub fn componentBlock(self: PacketScaffold, index: usize) !ComponentBlock {
        const count = try self.componentBlockCount();
        if (index >= count) return PacketScaffoldError.InvalidComponentBlock;
        const component = index / self.blocks.len;
        const block_index = index % self.blocks.len;
        return self.componentBlockAt(@intCast(component), block_index);
    }

    pub fn componentBlockAt(self: PacketScaffold, component: u8, block_index: usize) !ComponentBlock {
        if (component >= self.components or block_index >= self.blocks.len) return PacketScaffoldError.InvalidComponentBlock;
        const block = self.blocks[block_index];
        if (block.band_index >= self.bands.len) return PacketScaffoldError.InvalidComponentBlock;
        const band = self.bands[block.band_index];
        return .{
            .tile = self.tile,
            .component = component,
            .block_index = block_index,
            .band_index = block.band_index,
            .band = band,
            .rect = block.rect,
        };
    }

    pub fn componentBlockIterator(self: PacketScaffold) ComponentBlockIterator {
        return .{ .scaffold = self };
    }
};

pub const PacketScaffoldError = error{
    InvalidComponentBlock,
    InvalidLayer,
    InvalidPacket,
    InvalidPlane,
};

pub const ComponentBlock = struct {
    tile: tile_grid.Tile,
    component: u8,
    block_index: usize,
    band_index: usize,
    band: subband.Band,
    rect: subband.Rect,

    pub fn view(self: ComponentBlock, rct_tile: RctTile) !ComponentBlockView {
        if (self.tile.index != rct_tile.tile.index) return PacketScaffoldError.InvalidComponentBlock;
        const plane = componentPlane(rct_tile, self.component) orelse return PacketScaffoldError.InvalidComponentBlock;
        try validateRectInPlane(self.rect, rct_tile.planes.width, rct_tile.planes.height);
        return .{
            .job = self,
            .plane = plane,
            .stride = rct_tile.planes.width,
            .rect = self.rect,
        };
    }
};

pub const ComponentBlockView = struct {
    job: ComponentBlock,
    plane: []i32,
    stride: usize,
    rect: subband.Rect,

    pub fn sample(self: ComponentBlockView, x: usize, y: usize) !i32 {
        if (x >= self.rect.width or y >= self.rect.height) return PacketScaffoldError.InvalidComponentBlock;
        return self.plane[(self.rect.y + y) * self.stride + self.rect.x + x];
    }
};

pub const EncodedComponentBlock = struct {
    job: ComponentBlock,
    segment: ebcot.CodeBlockSegment,
    layers: []t2.LayerTruncation = &.{},
    bypass: bool = false,
    /// Band-weighted per-pass distortion reductions, stored while the tile's
    /// RCT planes are alive so the grid-level global PCRD pass can run after
    /// every tile has been encoded. Freed once the allocation is applied.
    pass_distortions: []f64 = &.{},

    pub fn deinit(self: *EncodedComponentBlock, allocator: std.mem.Allocator) void {
        self.segment.deinit(allocator);
        if (self.layers.len > 0) allocator.free(self.layers);
        if (self.pass_distortions.len > 0) allocator.free(self.pass_distortions);
        self.* = undefined;
    }

    pub fn asEncodedLayerBlock(
        self: EncodedComponentBlock,
        scaffold: PacketScaffold,
        nominal_bitplanes: u8,
    ) !t2.EncodedLayerBlock {
        if (self.job.tile.index != scaffold.tile.index) return PacketScaffoldError.InvalidComponentBlock;
        if (self.layers.len != @as(usize, @intCast(scaffold.layers))) return PacketScaffoldError.InvalidLayer;
        if (self.segment.bitplanes > nominal_bitplanes) return PacketScaffoldError.InvalidLayer;

        const band_x0: usize = self.job.band.origin_x;
        const band_y0: usize = self.job.band.origin_y;
        const effective_block = try scaffold.effectiveBlockDimensions(self.job.band);
        const grid = try t2.CodeBlockGrid.initAnchored(
            self.job.band.rect.x,
            self.job.band.rect.y,
            self.job.band.rect.width,
            self.job.band.rect.height,
            effective_block.width,
            effective_block.height,
            band_x0 % effective_block.width,
            band_y0 % effective_block.height,
        );
        const location = try grid.locationForRect(.{
            .x = self.job.rect.x,
            .y = self.job.rect.y,
            .width = self.job.rect.width,
            .height = self.job.rect.height,
        });

        return .{
            .location = location,
            .nominal_bitplanes = nominal_bitplanes,
            .encoded_bitplanes = self.segment.signalledBitplanes(),
            .layers = self.layers,
            .payload = self.segment.bytes,
            .segments = if (self.segment.segments) |segments| segments else &.{},
            .bypass = self.bypass,
            .high_throughput = self.segment.high_throughput,
        };
    }
};

pub const EncodedBlockCatalog = struct {
    allocator: std.mem.Allocator,
    tile: tile_grid.Tile,
    components: u16,
    component_block_count: usize,
    blocks: []EncodedComponentBlock,

    pub fn deinit(self: *EncodedBlockCatalog) void {
        for (self.blocks) |*block| block.deinit(self.allocator);
        self.allocator.free(self.blocks);
        self.* = undefined;
    }

    pub fn componentBlocks(self: EncodedBlockCatalog, component: u8) ![]EncodedComponentBlock {
        if (component >= self.components) return PacketScaffoldError.InvalidComponentBlock;
        const start = @as(usize, component) * self.component_block_count;
        return self.blocks[start..][0..self.component_block_count];
    }

    pub fn totalPasses(self: EncodedBlockCatalog) u64 {
        var total: u64 = 0;
        for (self.blocks) |block| total += block.segment.pass_count;
        return total;
    }

    pub fn totalBytes(self: EncodedBlockCatalog) u64 {
        var total: u64 = 0;
        for (self.blocks) |block| total += block.segment.byte_length;
        return total;
    }
};

pub const RpclPacketIndexEntry = struct {
    packet: packet_plan.Packet,
    first_index: usize,
    index_count: usize,
};

pub const RpclPacketBandGroupEntry = struct {
    band_index: usize,
    first_index: usize,
    index_count: usize,
};

const TilePacketWriterBandGroup = struct {
    encoded: []t2.EncodedLayerBlock,
    writer_state: t2.PrecinctPacketWriterState,

    fn deinit(self: *TilePacketWriterBandGroup, allocator: std.mem.Allocator) void {
        self.writer_state.deinit();
        allocator.free(self.encoded);
        self.* = undefined;
    }
};

const TilePacketReaderBandGroup = struct {
    encoded: []t2.EncodedLayerBlock,
    reader_state: t2.PrecinctPacketReaderState,
    locations: []t2.PacketBlockLocation,
    decoded: []t2.DecodedPacketBlock,
    /// The segment lengths of `decoded`.
    segment_storage: []u64,
    payloads: []?[]const u8,
    max_zero_bitplanes: u8,

    fn deinit(self: *TilePacketReaderBandGroup, allocator: std.mem.Allocator) void {
        allocator.free(self.payloads);
        allocator.free(self.segment_storage);
        allocator.free(self.decoded);
        allocator.free(self.locations);
        self.reader_state.deinit();
        allocator.free(self.encoded);
        self.* = undefined;
    }
};

const TilePacketReaderStateSlots = struct {
    allocator: std.mem.Allocator,
    scaffold: PacketScaffold,
    catalog: EncodedBlockCatalog,
    index: RpclPacketIndex,
    bit_depth: u8,
    slots: []?Slot,

    const Slot = struct {
        groups: [max_rpcl_packet_band_groups]TilePacketReaderBandGroup,
        count: usize = 0,
        next_layer: u16 = 0,
    };

    fn init(
        allocator: std.mem.Allocator,
        scaffold: PacketScaffold,
        catalog: EncodedBlockCatalog,
        index: RpclPacketIndex,
        bit_depth: u8,
    ) !TilePacketReaderStateSlots {
        if (scaffold.layers == 0) return PacketScaffoldError.InvalidPacket;
        const packet_count = std.math.cast(usize, scaffold.plan.packets) orelse return PacketScaffoldError.InvalidPacket;
        const layer_count: usize = scaffold.layers;
        if (packet_count % layer_count != 0) return PacketScaffoldError.InvalidPacket;
        const slots = try allocator.alloc(?Slot, packet_count / layer_count);
        @memset(slots, null);
        return .{
            .allocator = allocator,
            .scaffold = scaffold,
            .catalog = catalog,
            .index = index,
            .bit_depth = bit_depth,
            .slots = slots,
        };
    }

    fn deinit(self: *TilePacketReaderStateSlots) void {
        for (self.slots) |*slot| {
            if (slot.*) |*active| {
                deinitTilePacketReaderGroups(active.groups[0..active.count], self.allocator);
            }
        }
        self.allocator.free(self.slots);
        self.* = undefined;
    }

    fn slotIndex(self: *const TilePacketReaderStateSlots, packet: packet_plan.Packet) !usize {
        const sequence = packet_plan.rpclSequenceForPacket(
            self.scaffold.plan,
            self.scaffold.components,
            self.scaffold.layers,
            packet,
        ) catch return PacketScaffoldError.InvalidPacket;
        const layer_count: u64 = self.scaffold.layers;
        if (sequence % layer_count != packet.layer) return PacketScaffoldError.InvalidPacket;
        const slot = std.math.cast(usize, sequence / layer_count) orelse return PacketScaffoldError.InvalidPacket;
        if (slot >= self.slots.len) return PacketScaffoldError.InvalidPacket;
        return slot;
    }

    fn groupsFor(self: *TilePacketReaderStateSlots, packet: packet_plan.Packet) ![]TilePacketReaderBandGroup {
        const slot_index = try self.slotIndex(packet);
        if (self.slots[slot_index] == null) {
            if (packet.layer != 0) return PacketScaffoldError.InvalidPacket;
            const rpcl_sequence = packet_plan.rpclSequenceForPacket(
                self.scaffold.plan,
                self.scaffold.components,
                self.scaffold.layers,
                packet,
            ) catch return PacketScaffoldError.InvalidPacket;
            var descriptions = try self.index.bandGroupsForPacket(self.allocator, self.scaffold, rpcl_sequence);
            defer descriptions.deinit();
            if (descriptions.groups.len > max_rpcl_packet_band_groups) return PacketScaffoldError.InvalidPacket;

            var slot = Slot{ .groups = undefined };
            var moved = false;
            errdefer if (!moved) deinitTilePacketReaderGroups(slot.groups[0..slot.count], self.allocator);
            while (slot.count < descriptions.groups.len) : (slot.count += 1) {
                slot.groups[slot.count] = try initTilePacketReaderBandGroup(
                    self.allocator,
                    descriptions,
                    self.scaffold,
                    self.catalog,
                    slot.count,
                    self.bit_depth,
                );
            }
            self.slots[slot_index] = slot;
            moved = true;
        }

        const active = if (self.slots[slot_index]) |*slot| slot else return PacketScaffoldError.InvalidPacket;
        if (active.next_layer != packet.layer) return PacketScaffoldError.InvalidPacket;
        return active.groups[0..active.count];
    }

    fn advance(self: *TilePacketReaderStateSlots, packet: packet_plan.Packet) !void {
        const slot_index = try self.slotIndex(packet);
        const active = if (self.slots[slot_index]) |*slot| slot else return PacketScaffoldError.InvalidPacket;
        if (active.next_layer != packet.layer or active.next_layer >= self.scaffold.layers) {
            return PacketScaffoldError.InvalidPacket;
        }
        active.next_layer += 1;
    }

    fn validateComplete(self: *const TilePacketReaderStateSlots) !void {
        for (self.slots) |slot| {
            const active = slot orelse return PacketScaffoldError.InvalidPacket;
            if (active.next_layer != self.scaffold.layers) return PacketScaffoldError.InvalidPacket;
        }
    }
};

const PreparedTilePacketGroup = struct {
    packet_blocks: []t2.PacketBlock,

    fn deinit(self: *PreparedTilePacketGroup, allocator: std.mem.Allocator) void {
        allocator.free(self.packet_blocks);
        self.* = undefined;
    }
};

pub const TileRpclPacketStream = struct {
    allocator: std.mem.Allocator,
    bytes: []u8,
    packet_lengths: []u32,
    packet_header_lengths: []u32,

    pub fn deinit(self: *TileRpclPacketStream) void {
        self.allocator.free(self.packet_header_lengths);
        self.allocator.free(self.packet_lengths);
        self.allocator.free(self.bytes);
        self.* = undefined;
    }

    pub fn totalPacketBytes(self: TileRpclPacketStream) !usize {
        var total: usize = 0;
        for (self.packet_lengths) |length| {
            total = try std.math.add(usize, total, length);
        }
        return total;
    }
};

pub const TileRpclEncodeArtifacts = struct {
    allocator: std.mem.Allocator,
    tile: tile_grid.Tile,
    bit_depth: u8,
    levels: u8,
    scaffold: PacketScaffold,
    catalog: EncodedBlockCatalog,
    index: RpclPacketIndex,
    stream: TileRpclPacketStream,

    pub fn deinit(self: *TileRpclEncodeArtifacts) void {
        self.stream.deinit();
        self.index.deinit();
        self.catalog.deinit();
        self.scaffold.deinit();
        self.* = undefined;
    }

    pub fn packetCount(self: TileRpclEncodeArtifacts) usize {
        return self.stream.packet_lengths.len;
    }

    pub fn totalPacketBytes(self: TileRpclEncodeArtifacts) !usize {
        return self.stream.totalPacketBytes();
    }

    pub fn totalPayloadBytes(self: TileRpclEncodeArtifacts) !usize {
        if (self.stream.packet_lengths.len != self.stream.packet_header_lengths.len) {
            return PacketScaffoldError.InvalidPacket;
        }
        var total: usize = 0;
        for (self.stream.packet_lengths, self.stream.packet_header_lengths) |packet_length, header_length| {
            if (packet_length < header_length) return PacketScaffoldError.InvalidPacket;
            total = try std.math.add(usize, total, packet_length - header_length);
        }
        return total;
    }
};

pub const TileRpclEncodeGridArtifacts = struct {
    allocator: std.mem.Allocator,
    grid: tile_grid.Grid,
    tiles: []TileRpclEncodeArtifacts,

    pub fn deinit(self: *TileRpclEncodeGridArtifacts) void {
        for (self.tiles) |*tile| tile.deinit();
        self.allocator.free(self.tiles);
        self.* = undefined;
    }

    pub fn tileCount(self: TileRpclEncodeGridArtifacts) usize {
        return self.tiles.len;
    }

    pub fn totalPackets(self: TileRpclEncodeGridArtifacts) !usize {
        var total: usize = 0;
        for (self.tiles) |tile| {
            total = try std.math.add(usize, total, tile.packetCount());
        }
        return total;
    }

    pub fn totalPacketBytes(self: TileRpclEncodeGridArtifacts) !usize {
        var total: usize = 0;
        for (self.tiles) |tile| {
            total = try std.math.add(usize, total, try tile.totalPacketBytes());
        }
        return total;
    }

    pub fn totalPayloadBytes(self: TileRpclEncodeGridArtifacts) !usize {
        var total: usize = 0;
        for (self.tiles) |tile| {
            total = try std.math.add(usize, total, try tile.totalPayloadBytes());
        }
        return total;
    }
};

pub const TilePartLayoutOptions = struct {
    sop: bool = false,
    eph: bool = false,
    plt: bool = true,
};

pub const TilePartSequenceOptions = struct {
    tlm: bool = true,
    tile_part: TilePartLayoutOptions = .{},
};

pub const TilePartSequence = struct {
    allocator: std.mem.Allocator,
    bytes: []u8,
    tile_part_offsets: []usize,
    tlm_bytes: usize,

    pub fn deinit(self: *TilePartSequence) void {
        self.allocator.free(self.tile_part_offsets);
        self.allocator.free(self.bytes);
        self.* = undefined;
    }

    pub fn tilePartSlice(self: TilePartSequence, index: usize) ![]const u8 {
        if (index >= self.tile_part_offsets.len) return PacketScaffoldError.InvalidPacket;
        const start = self.tile_part_offsets[index];
        const end = if (index + 1 < self.tile_part_offsets.len)
            self.tile_part_offsets[index + 1]
        else
            self.bytes.len;
        if (start < self.tlm_bytes or start > end or end > self.bytes.len) {
            return PacketScaffoldError.InvalidPacket;
        }
        return self.bytes[start..end];
    }

    pub fn tlmSlice(self: TilePartSequence) ![]const u8 {
        if (self.tlm_bytes > self.bytes.len) return PacketScaffoldError.InvalidPacket;
        return self.bytes[0..self.tlm_bytes];
    }

    pub fn totalTilePartBytes(self: TilePartSequence) !usize {
        if (self.tlm_bytes > self.bytes.len) return PacketScaffoldError.InvalidPacket;
        return self.bytes.len - self.tlm_bytes;
    }
};

pub const TilePartCodestreamFragment = struct {
    allocator: std.mem.Allocator,
    bytes: []u8,
    tile_part_offsets: []usize,
    tile_part_sequence_offset: usize,
    tlm_bytes: usize,

    pub fn deinit(self: *TilePartCodestreamFragment) void {
        self.allocator.free(self.tile_part_offsets);
        self.allocator.free(self.bytes);
        self.* = undefined;
    }

    pub fn tilePartSlice(self: TilePartCodestreamFragment, index: usize) ![]const u8 {
        if (index >= self.tile_part_offsets.len) return PacketScaffoldError.InvalidPacket;
        const start = self.tile_part_offsets[index];
        const end = if (index + 1 < self.tile_part_offsets.len)
            self.tile_part_offsets[index + 1]
        else if (self.bytes.len >= 2)
            self.bytes.len - 2
        else
            return PacketScaffoldError.InvalidPacket;
        if (start < self.tile_part_sequence_offset + self.tlm_bytes or start > end or end > self.bytes.len) {
            return PacketScaffoldError.InvalidPacket;
        }
        return self.bytes[start..end];
    }

    pub fn tlmSlice(self: TilePartCodestreamFragment) ![]const u8 {
        const start = self.tile_part_sequence_offset;
        const end = try std.math.add(usize, start, self.tlm_bytes);
        if (end > self.bytes.len) return PacketScaffoldError.InvalidPacket;
        return self.bytes[start..end];
    }

    pub fn tilePartSequenceSlice(self: TilePartCodestreamFragment) ![]const u8 {
        if (self.tile_part_sequence_offset > self.bytes.len or self.bytes.len < 2) {
            return PacketScaffoldError.InvalidPacket;
        }
        return self.bytes[self.tile_part_sequence_offset .. self.bytes.len - 2];
    }

    pub fn parseTlmEntries(self: TilePartCodestreamFragment, allocator: std.mem.Allocator) ![]ParsedTilePartTlmEntry {
        return parseTilePartTlmEntries(allocator, try self.tlmSlice());
    }

    pub fn validateTlmMatchesTileParts(self: TilePartCodestreamFragment, allocator: std.mem.Allocator) !void {
        const entries = try self.parseTlmEntries(allocator);
        defer allocator.free(entries);
        if (entries.len != self.tile_part_offsets.len) return PacketScaffoldError.InvalidPacket;

        for (entries, 0..) |entry, index| {
            const tile_part = try self.tilePartSlice(index);
            if (tile_part.len < 12) return PacketScaffoldError.InvalidPacket;
            if (entry.tile_index != readU16Be(tile_part, 4)) return PacketScaffoldError.InvalidPacket;
            if (entry.psot != readU32Be(tile_part, 6)) return PacketScaffoldError.InvalidPacket;
        }
    }

    pub fn parseTilePartPltLengths(self: TilePartCodestreamFragment, allocator: std.mem.Allocator, index: usize) ![]u32 {
        return parseTilePartPltLengthsFromBytes(allocator, try self.tilePartSlice(index));
    }

    pub fn validatePltMatchesTilePartPayload(self: TilePartCodestreamFragment, allocator: std.mem.Allocator, index: usize) !void {
        const lengths = try self.parseTilePartPltLengths(allocator, index);
        defer allocator.free(lengths);

        const tile_part = try self.tilePartSlice(index);
        const sod_offset = try tilePartSodOffset(tile_part);
        const payload_len = tile_part.len - (sod_offset + 2);

        var total: usize = 0;
        for (lengths) |length| {
            total = try std.math.add(usize, total, @as(usize, @intCast(length)));
        }
        if (total != payload_len) return PacketScaffoldError.InvalidPacket;
    }

    pub fn parseTilePartPacketSpans(self: TilePartCodestreamFragment, allocator: std.mem.Allocator, index: usize) ![]ParsedTilePartPacketSpan {
        const lengths = try self.parseTilePartPltLengths(allocator, index);
        defer allocator.free(lengths);

        const spans = try allocator.alloc(ParsedTilePartPacketSpan, lengths.len);
        errdefer allocator.free(spans);

        var payload_offset: usize = 0;
        for (lengths, spans) |length, *span| {
            span.* = .{
                .payload_offset = payload_offset,
                .length = length,
            };
            payload_offset = try std.math.add(usize, payload_offset, @as(usize, @intCast(length)));
        }

        const tile_part = try self.tilePartSlice(index);
        const sod_offset = try tilePartSodOffset(tile_part);
        const payload_len = tile_part.len - (sod_offset + 2);
        if (payload_offset != payload_len) return PacketScaffoldError.InvalidPacket;
        return spans;
    }

    pub fn tilePartPacketPayloadSlice(
        self: TilePartCodestreamFragment,
        index: usize,
        span: ParsedTilePartPacketSpan,
    ) ![]const u8 {
        const tile_part = try self.tilePartSlice(index);
        const sod_offset = try tilePartSodOffset(tile_part);
        const payload_start = sod_offset + 2;
        const start = try std.math.add(usize, payload_start, span.payload_offset);
        const end = try std.math.add(usize, start, @as(usize, @intCast(span.length)));
        if (end > tile_part.len) return PacketScaffoldError.InvalidPacket;
        return tile_part[start..end];
    }

    pub fn validatePltMatchesAllTileParts(self: TilePartCodestreamFragment, allocator: std.mem.Allocator) !void {
        for (self.tile_part_offsets, 0..) |_, index| {
            try self.validatePltMatchesTilePartPayload(allocator, index);
        }
    }

    pub fn parseTilePartAudit(self: TilePartCodestreamFragment, allocator: std.mem.Allocator, options: TilePartLayoutOptions) ![]ParsedTilePartAuditEntry {
        const entries = try allocator.alloc(ParsedTilePartAuditEntry, self.tile_part_offsets.len);
        errdefer allocator.free(entries);

        for (entries, 0..) |*entry, index| {
            const tile_part = try self.tilePartSlice(index);
            if (tile_part.len < 14) return PacketScaffoldError.InvalidPacket;
            const sod_offset = try tilePartSodOffset(tile_part);
            const packet_spans = try self.parseTilePartPacketSpans(allocator, index);
            defer allocator.free(packet_spans);

            var framed_packet_bytes: usize = 0;
            var raw_packet_bytes: usize = 0;
            for (packet_spans) |span| {
                framed_packet_bytes = try std.math.add(usize, framed_packet_bytes, @as(usize, @intCast(span.length)));
                raw_packet_bytes = try std.math.add(
                    usize,
                    raw_packet_bytes,
                    try rawPacketLengthFromFramed(span.length, options),
                );
            }

            entry.* = .{
                .tile_index = readU16Be(tile_part, 4),
                .tile_part_index = tile_part[10],
                .tile_part_count = tile_part[11],
                .psot = readU32Be(tile_part, 6),
                .plt_bytes = sod_offset - 12,
                .packet_count = packet_spans.len,
                .framed_packet_bytes = framed_packet_bytes,
                .raw_packet_bytes = raw_packet_bytes,
            };
        }

        return entries;
    }

    pub fn validateSinglePartTileOrder(self: TilePartCodestreamFragment, allocator: std.mem.Allocator, options: TilePartLayoutOptions, grid: tile_grid.Grid) !void {
        const entries = try self.parseTilePartAudit(allocator, options);
        defer allocator.free(entries);
        try validateSinglePartTileAuditOrder(entries, grid);
    }

    pub fn validate(self: TilePartCodestreamFragment) !void {
        if (self.bytes.len < 4) return PacketScaffoldError.InvalidPacket;
        if (readU16Be(self.bytes, 0) != @backingInt(TilePartMarker.soc)) return PacketScaffoldError.InvalidPacket;
        if (readU16Be(self.bytes, self.bytes.len - 2) != @backingInt(TilePartMarker.eoc)) {
            return PacketScaffoldError.InvalidPacket;
        }
        if (self.tile_part_sequence_offset != 2) return PacketScaffoldError.InvalidPacket;
        _ = try self.tlmSlice();

        var previous_offset = self.tile_part_sequence_offset + self.tlm_bytes;
        for (self.tile_part_offsets, 0..) |offset, index| {
            if (offset != previous_offset) return PacketScaffoldError.InvalidPacket;
            const tile_part = try self.tilePartSlice(index);
            if (tile_part.len < 12) return PacketScaffoldError.InvalidPacket;
            if (readU16Be(tile_part, 0) != @backingInt(TilePartMarker.sot)) {
                return PacketScaffoldError.InvalidPacket;
            }
            if (readU16Be(tile_part, 2) != 10) return PacketScaffoldError.InvalidPacket;
            const psot = readU32Be(tile_part, 6);
            if (@as(usize, @intCast(psot)) != tile_part.len) return PacketScaffoldError.InvalidPacket;
            try validateTilePartContainsSod(tile_part);
            previous_offset += tile_part.len;
        }
        if (previous_offset != self.bytes.len - 2) return PacketScaffoldError.InvalidPacket;
    }
};

pub const TilePartLayoutEntry = struct {
    tile_index: u16,
    tile_part_index: u8,
    tile_part_count: u8,
    packet_count: usize,
    packet_bytes: usize,
    framed_packet_bytes: usize,
    plt_bytes: usize,
    psot: u32,
};

pub const TilePartLayout = struct {
    allocator: std.mem.Allocator,
    entries: []TilePartLayoutEntry,

    pub fn deinit(self: *TilePartLayout) void {
        self.allocator.free(self.entries);
        self.* = undefined;
    }

    pub fn totalPackets(self: TilePartLayout) !usize {
        var total: usize = 0;
        for (self.entries) |entry| {
            total = try std.math.add(usize, total, entry.packet_count);
        }
        return total;
    }

    pub fn totalPacketBytes(self: TilePartLayout) !usize {
        var total: usize = 0;
        for (self.entries) |entry| {
            total = try std.math.add(usize, total, entry.packet_bytes);
        }
        return total;
    }

    pub fn totalFramedPacketBytes(self: TilePartLayout) !usize {
        var total: usize = 0;
        for (self.entries) |entry| {
            total = try std.math.add(usize, total, entry.framed_packet_bytes);
        }
        return total;
    }

    pub fn totalPltBytes(self: TilePartLayout) !usize {
        var total: usize = 0;
        for (self.entries) |entry| {
            total = try std.math.add(usize, total, entry.plt_bytes);
        }
        return total;
    }

    pub fn totalPsotBytes(self: TilePartLayout) !usize {
        var total: usize = 0;
        for (self.entries) |entry| {
            total = try std.math.add(usize, total, entry.psot);
        }
        return total;
    }
};

pub const TilePartTlmEntry = struct {
    tile_index: u16,
    psot: u32,
};

pub const ParsedTilePartTlmEntry = struct {
    tile_index: u16,
    psot: u32,
};

pub const ParsedTilePartPacketSpan = struct {
    payload_offset: usize,
    length: u32,
};

pub const ParsedTilePartAuditEntry = struct {
    tile_index: u16,
    tile_part_index: u8,
    tile_part_count: u8,
    psot: u32,
    plt_bytes: usize,
    packet_count: usize,
    framed_packet_bytes: usize,
    raw_packet_bytes: usize,
};

pub fn validateSinglePartTileAuditOrder(entries: []const ParsedTilePartAuditEntry, grid: tile_grid.Grid) !void {
    const tile_count = std.math.cast(usize, grid.tileCount()) orelse return PacketScaffoldError.InvalidPacket;
    if (entries.len != tile_count) return PacketScaffoldError.InvalidPacket;
    for (entries, 0..) |entry, index| {
        if (index > std.math.maxInt(u16)) return PacketScaffoldError.InvalidPacket;
        if (entry.tile_index != @as(u16, @intCast(index))) return PacketScaffoldError.InvalidPacket;
        if (entry.tile_part_index != 0 or entry.tile_part_count != 1) return PacketScaffoldError.InvalidPacket;
    }
}

const tile_part_tlm_entries_per_segment: usize = (std.math.maxInt(u16) - 4) / tile_part_tlm_entry_bytes;

fn tlmSegmentCount(entries: usize) !usize {
    const segments = std.math.divCeil(usize, entries, tile_part_tlm_entries_per_segment) catch unreachable;
    if (segments > 256) return PacketScaffoldError.InvalidPacket;
    return segments;
}

pub const TilePartTlmPlan = struct {
    allocator: std.mem.Allocator,
    entries: []TilePartTlmEntry,

    pub fn deinit(self: *TilePartTlmPlan) void {
        self.allocator.free(self.entries);
        self.* = undefined;
    }

    pub fn payloadBytes(self: TilePartTlmPlan) !usize {
        return std.math.mul(usize, self.entries.len, tile_part_tlm_entry_bytes);
    }

    /// Bytes of every TLM marker segment the plan needs. One segment holds at
    /// most `tile_part_tlm_entries_per_segment` entries and Ztlm numbers up to
    /// 256 segments (ISO A.7.1).
    pub fn markerBytes(self: TilePartTlmPlan) !usize {
        if (self.entries.len == 0) return PacketScaffoldError.InvalidPacket;
        const segments = try tlmSegmentCount(self.entries.len);
        const payload_bytes = try self.payloadBytes();
        return std.math.add(usize, payload_bytes, try std.math.mul(usize, segments, 6));
    }
};

pub const TilePartMarker = enum(u16) {
    soc = 0xff4f,
    sot = 0xff90,
    sop = 0xff91,
    eph = 0xff92,
    sod = 0xff93,
    tlm = 0xff55,
    plt = 0xff58,
    eoc = 0xffd9,
};

pub const TilePartPltEntry = struct {
    tile_index: u16,
    tile_part_index: u8,
    first_packet: usize,
    packet_count: usize,
    marker_bytes: usize,
};

pub const TilePartPltPlan = struct {
    allocator: std.mem.Allocator,
    entries: []TilePartPltEntry,
    packet_lengths: []u32,

    pub fn deinit(self: *TilePartPltPlan) void {
        self.allocator.free(self.packet_lengths);
        self.allocator.free(self.entries);
        self.* = undefined;
    }

    pub fn packetLengthsForEntry(self: TilePartPltPlan, entry_index: usize) ![]const u32 {
        if (entry_index >= self.entries.len) return PacketScaffoldError.InvalidPacket;
        const entry = self.entries[entry_index];
        const end = try std.math.add(usize, entry.first_packet, entry.packet_count);
        if (end > self.packet_lengths.len) return PacketScaffoldError.InvalidPacket;
        return self.packet_lengths[entry.first_packet..end];
    }

    pub fn totalPackets(self: TilePartPltPlan) !usize {
        var total: usize = 0;
        for (self.entries) |entry| {
            total = try std.math.add(usize, total, entry.packet_count);
        }
        return total;
    }

    pub fn totalMarkerBytes(self: TilePartPltPlan) !usize {
        var total: usize = 0;
        for (self.entries) |entry| {
            total = try std.math.add(usize, total, entry.marker_bytes);
        }
        return total;
    }
};

const TileGridEncodeJob = struct {
    allocator: std.mem.Allocator,
    source: image.RgbImage,
    grid: tile_grid.Grid,
    tile_order: []const usize,
    requested_levels: u8,
    options: PacketScaffoldOptions,
    style: ebcot.CodeBlockStyle,
    tiles: []TileRpclEncodeArtifacts,
    initialized: []bool,
    next_tile: *std.atomic.Value(usize),
    failed: *std.atomic.Value(bool),
    err: ?anyerror = null,
};

const TileWorkItem = struct {
    index: usize,
    cost: u64,
};

pub const RpclPacketBandGroups = struct {
    allocator: std.mem.Allocator,
    packet: packet_plan.Packet,
    groups: []RpclPacketBandGroupEntry,
    local_block_indexes: []usize,

    pub fn deinit(self: *RpclPacketBandGroups) void {
        self.allocator.free(self.local_block_indexes);
        self.allocator.free(self.groups);
        self.* = undefined;
    }

    pub fn groupLocalBlockIndexes(self: RpclPacketBandGroups, group_index: usize) ![]const usize {
        if (group_index >= self.groups.len) return PacketScaffoldError.InvalidPacket;
        const group = self.groups[group_index];
        const end = try std.math.add(usize, group.first_index, group.index_count);
        if (end > self.local_block_indexes.len) return PacketScaffoldError.InvalidPacket;
        return self.local_block_indexes[group.first_index..end];
    }

    pub fn encodedLayerBlocksForGroup(
        self: RpclPacketBandGroups,
        allocator: std.mem.Allocator,
        scaffold: PacketScaffold,
        catalog: EncodedBlockCatalog,
        group_index: usize,
        bit_depth: u8,
    ) ![]t2.EncodedLayerBlock {
        if (self.packet.component >= scaffold.components) return PacketScaffoldError.InvalidPacket;
        if (catalog.component_block_count != scaffold.blocks.len) return PacketScaffoldError.InvalidComponentBlock;
        const group = if (group_index < self.groups.len) self.groups[group_index] else return PacketScaffoldError.InvalidPacket;
        const local_indexes = try self.groupLocalBlockIndexes(group_index);
        const blocks = try allocator.alloc(t2.EncodedLayerBlock, local_indexes.len);
        errdefer allocator.free(blocks);

        const component_offset = @as(usize, self.packet.component) * catalog.component_block_count;
        for (local_indexes, blocks) |local_index, *out_block| {
            if (local_index >= scaffold.blocks.len) return PacketScaffoldError.InvalidPacket;
            if (scaffold.blocks[local_index].band_index != group.band_index) return PacketScaffoldError.InvalidPacket;
            const catalog_index = component_offset + local_index;
            if (catalog_index >= catalog.blocks.len) return PacketScaffoldError.InvalidPacket;
            const encoded = catalog.blocks[catalog_index];
            // Irreversible tiles carry their signalled per-band Mb table;
            // the reversible path derives Mb from the bit depth and gain.
            const component_bit_depth = try scaffold.componentBitDepth(self.packet.component, bit_depth);
            const nominal_bitplanes = if (scaffold.nominal_bitplanes) |table|
                table[encoded.job.band.level][@backingInt(encoded.job.band.kind)]
            else
                try reversible53NominalBitplanes(component_bit_depth, encoded.job.band.kind);
            out_block.* = try encoded.asEncodedLayerBlock(scaffold, nominal_bitplanes);
        }

        try normalizePacketGroupLocations(blocks);
        return blocks;
    }
};

pub const RpclPacketIndex = struct {
    allocator: std.mem.Allocator,
    entries: []RpclPacketIndexEntry,
    block_indexes: []usize,

    pub fn deinit(self: *RpclPacketIndex) void {
        self.allocator.free(self.block_indexes);
        self.allocator.free(self.entries);
        self.* = undefined;
    }

    pub fn entry(self: RpclPacketIndex, packet_sequence: u64) !RpclPacketIndexEntry {
        const index = std.math.cast(usize, packet_sequence) orelse return PacketScaffoldError.InvalidPacket;
        if (index >= self.entries.len) return PacketScaffoldError.InvalidPacket;
        const result = self.entries[index];
        if (result.packet.sequence != packet_sequence) return PacketScaffoldError.InvalidPacket;
        return result;
    }

    pub fn blockIndexes(self: RpclPacketIndex, packet_sequence: u64) ![]const usize {
        const packet_entry = try self.entry(packet_sequence);
        const end = try std.math.add(usize, packet_entry.first_index, packet_entry.index_count);
        if (end > self.block_indexes.len) return PacketScaffoldError.InvalidPacket;
        return self.block_indexes[packet_entry.first_index..end];
    }

    pub fn catalogIndexesForPacket(
        self: RpclPacketIndex,
        allocator: std.mem.Allocator,
        catalog: EncodedBlockCatalog,
        packet_sequence: u64,
    ) ![]usize {
        const packet_entry = try self.entry(packet_sequence);
        if (packet_entry.packet.component >= catalog.components) return PacketScaffoldError.InvalidPacket;
        const local_indexes = try self.blockIndexes(packet_sequence);
        const indexes = try allocator.alloc(usize, local_indexes.len);
        errdefer allocator.free(indexes);

        const component_offset = @as(usize, packet_entry.packet.component) * catalog.component_block_count;
        for (local_indexes, indexes) |local_index, *out_index| {
            if (local_index >= catalog.component_block_count) return PacketScaffoldError.InvalidPacket;
            out_index.* = component_offset + local_index;
        }
        return indexes;
    }

    pub fn bandGroupsForPacket(
        self: RpclPacketIndex,
        allocator: std.mem.Allocator,
        scaffold: PacketScaffold,
        packet_sequence: u64,
    ) !RpclPacketBandGroups {
        const packet_entry = try self.entry(packet_sequence);
        const local_indexes = try self.blockIndexes(packet_sequence);

        var summaries: [max_rpcl_packet_band_groups]struct {
            band_index: usize = 0,
            count: usize = 0,
            active: bool = false,
        } = undefined;
        for (&summaries) |*summary| summary.* = .{};

        var group_count: usize = 0;
        for (local_indexes) |local_index| {
            if (local_index >= scaffold.blocks.len) return PacketScaffoldError.InvalidPacket;
            const band_index = scaffold.blocks[local_index].band_index;
            var found: ?usize = null;
            for (summaries[0..group_count], 0..) |summary, index| {
                if (summary.active and summary.band_index == band_index) {
                    found = index;
                    break;
                }
            }
            const summary_index = found orelse blk: {
                if (group_count >= summaries.len) return PacketScaffoldError.InvalidPacket;
                summaries[group_count] = .{ .band_index = band_index, .count = 0, .active = true };
                group_count += 1;
                break :blk group_count - 1;
            };
            summaries[summary_index].count += 1;
        }

        const groups = try allocator.alloc(RpclPacketBandGroupEntry, group_count);
        errdefer allocator.free(groups);
        var first_index: usize = 0;
        for (summaries[0..group_count], groups) |summary, *group| {
            group.* = .{
                .band_index = summary.band_index,
                .first_index = first_index,
                .index_count = summary.count,
            };
            first_index += summary.count;
        }

        const grouped_indexes = try allocator.alloc(usize, local_indexes.len);
        errdefer allocator.free(grouped_indexes);
        const fill_counts = try allocator.alloc(usize, group_count);
        defer allocator.free(fill_counts);
        @memset(fill_counts, 0);

        for (local_indexes) |local_index| {
            const band_index = scaffold.blocks[local_index].band_index;
            for (groups, 0..) |group, group_index| {
                if (group.band_index != band_index) continue;
                const out_index = group.first_index + fill_counts[group_index];
                grouped_indexes[out_index] = local_index;
                fill_counts[group_index] += 1;
                break;
            }
        }
        for (groups, fill_counts) |group, filled| {
            if (filled != group.index_count) return PacketScaffoldError.InvalidPacket;
        }

        return .{
            .allocator = allocator,
            .packet = packet_entry.packet,
            .groups = groups,
            .local_block_indexes = grouped_indexes,
        };
    }
};

pub const ComponentBlockIterator = struct {
    scaffold: PacketScaffold,
    next_index: usize = 0,

    pub fn next(self: *ComponentBlockIterator) !?ComponentBlock {
        const count = try self.scaffold.componentBlockCount();
        if (self.next_index >= count) return null;
        const block = try self.scaffold.componentBlock(self.next_index);
        self.next_index += 1;
        return block;
    }
};

const max_rpcl_packet_band_groups: usize = 3;
const tile_part_tlm_entry_bytes: usize = 6;
const tile_part_tlm_stlm_u16_u32: u8 = 0x60;

fn componentPlane(rct_tile: RctTile, component: u8) ?[]i32 {
    if (component >= rct_tile.planes.planes.len) return null;
    return rct_tile.planes.planes[component];
}

fn validateRectInPlane(rect: subband.Rect, width: usize, height: usize) !void {
    if (rect.width == 0 or rect.height == 0) return PacketScaffoldError.InvalidComponentBlock;
    const end_x = std.math.add(usize, rect.x, rect.width) catch return PacketScaffoldError.InvalidComponentBlock;
    const end_y = std.math.add(usize, rect.y, rect.height) catch return PacketScaffoldError.InvalidComponentBlock;
    if (end_x > width or end_y > height) return PacketScaffoldError.InvalidPlane;
}

pub fn reversible53NominalBitplanes(bit_depth: u8, kind: subband.Kind) !u8 {
    const gain: u8 = switch (kind) {
        .ll => 0,
        .hl, .lh => 1,
        .hh => 2,
    };
    if (bit_depth == 0 or bit_depth > 31 - gain - 1) return PacketScaffoldError.InvalidLayer;
    return bit_depth + gain + 1;
}

const dwt53_norms = [4][10]f64{
    .{ 1.000, 1.500, 2.750, 5.375, 10.68, 21.34, 42.67, 85.33, 170.7, 341.3 },
    .{ 1.038, 1.592, 2.919, 5.703, 11.33, 22.64, 45.25, 90.48, 180.9, 362.0 },
    .{ 1.038, 1.592, 2.919, 5.703, 11.33, 22.64, 45.25, 90.48, 180.9, 362.0 },
    .{ 0.7186, 0.9218, 1.586, 3.043, 6.019, 12.01, 24.00, 47.97, 95.93, 191.9 },
};

fn dwt53Norm(level: usize, orient: usize) f64 {
    const clamped = if (orient == 0) @min(level, 9) else @min(level, 8);
    return dwt53_norms[orient][clamped];
}

fn pcrdBandWeight(band: subband.Band) f64 {
    const opj_level: usize = if (band.kind == .ll) band.level else @as(usize, band.level) - 1;
    const orient: usize = switch (band.kind) {
        .ll => 0,
        .hl => 1,
        .lh => 2,
        .hh => 3,
    };
    const norm = dwt53Norm(opj_level, orient);
    return norm * norm;
}

fn markCoveredBlock(covered: []bool, stride: usize, rect: subband.Rect) !void {
    try validateRectInPlane(rect, stride, covered.len / stride);
    for (0..rect.height) |row| {
        const start = (rect.y + row) * stride + rect.x;
        for (covered[start..][0..rect.width]) |*slot| {
            if (slot.*) return PacketScaffoldError.InvalidComponentBlock;
            slot.* = true;
        }
    }
}

fn copyDecodedBlockIntoPlane(rct_tile: RctTile, job: ComponentBlock, decoded: []const i32) !void {
    const plane = componentPlane(rct_tile, job.component) orelse return PacketScaffoldError.InvalidComponentBlock;
    try validateRectInPlane(job.rect, rct_tile.planes.width, rct_tile.planes.height);
    if (decoded.len != try std.math.mul(usize, job.rect.width, job.rect.height)) {
        return PacketScaffoldError.InvalidComponentBlock;
    }

    for (0..job.rect.height) |row| {
        const dst_start = (job.rect.y + row) * rct_tile.planes.width + job.rect.x;
        const src_start = row * job.rect.width;
        @memcpy(plane[dst_start..][0..job.rect.width], decoded[src_start..][0..job.rect.width]);
    }
}

fn normalizePacketGroupLocations(blocks: []t2.EncodedLayerBlock) !void {
    if (blocks.len == 0) return;
    var min_x: usize = std.math.maxInt(usize);
    var min_y: usize = std.math.maxInt(usize);
    for (blocks) |block| {
        min_x = @min(min_x, block.location.leaf_x);
        min_y = @min(min_y, block.location.leaf_y);
    }
    var max_x: usize = 0;
    var max_y: usize = 0;
    for (blocks) |*block| {
        block.location.leaf_x -= min_x;
        block.location.leaf_y -= min_y;
        max_x = @max(max_x, block.location.leaf_x);
        max_y = @max(max_y, block.location.leaf_y);
    }

    std.mem.sort(t2.EncodedLayerBlock, blocks, {}, encodedLayerBlockLocationLessThan);
    const leaves_x = try std.math.add(usize, max_x, 1);
    const leaves_y = try std.math.add(usize, max_y, 1);
    const expected_count = try std.math.mul(usize, leaves_x, leaves_y);
    if (expected_count != blocks.len) return PacketScaffoldError.InvalidPacket;
    for (blocks, 0..) |block, index| {
        if (block.location.leaf_x != index % leaves_x or block.location.leaf_y != index / leaves_x) {
            return PacketScaffoldError.InvalidPacket;
        }
    }
}

fn encodedLayerBlockLocationLessThan(_: void, lhs: t2.EncodedLayerBlock, rhs: t2.EncodedLayerBlock) bool {
    if (lhs.location.leaf_y != rhs.location.leaf_y) return lhs.location.leaf_y < rhs.location.leaf_y;
    return lhs.location.leaf_x < rhs.location.leaf_x;
}

fn tileWorkItemGreaterThan(_: void, lhs: TileWorkItem, rhs: TileWorkItem) bool {
    if (lhs.cost != rhs.cost) return lhs.cost > rhs.cost;
    return lhs.index < rhs.index;
}

fn tileWorkCost(tile: tile_grid.Tile) u64 {
    return @as(u64, tile.rect.width()) * @as(u64, tile.rect.height());
}

fn framedPacketByteCount(packet_lengths: []const u32, options: TilePartLayoutOptions) !usize {
    var total: usize = 0;
    for (packet_lengths) |packet_length| {
        total = try std.math.add(usize, total, try framedPacketLength(packet_length, options));
    }
    return total;
}

fn framedPacketLength(packet_length: u32, options: TilePartLayoutOptions) !usize {
    var result: usize = packet_length;
    if (options.sop) result = try std.math.add(usize, result, 6);
    if (options.eph) result = try std.math.add(usize, result, 2);
    return result;
}

fn rawPacketLengthFromFramed(framed_length: u32, options: TilePartLayoutOptions) !usize {
    var overhead: usize = 0;
    if (options.sop) overhead += 6;
    if (options.eph) overhead += 2;
    if (framed_length <= overhead) return PacketScaffoldError.InvalidPacket;
    return @as(usize, @intCast(framed_length)) - overhead;
}

fn pltBytesForTilePacketLengths(packet_lengths: []const u32, options: TilePartLayoutOptions) !usize {
    if (packet_lengths.len == 0) return 0;
    var bytes: usize = 5;
    var segment_payload_bytes: usize = 0;
    var marker_count: usize = 1;

    for (packet_lengths) |packet_length| {
        const encoded_len = pltLengthByteCount(try framedPacketLength(packet_length, options));
        if (segment_payload_bytes + encoded_len > 65532) {
            marker_count += 1;
            if (marker_count > 256) return PacketScaffoldError.InvalidPacket;
            bytes = try std.math.add(usize, bytes, 5);
            segment_payload_bytes = 0;
        }
        segment_payload_bytes += encoded_len;
        bytes = try std.math.add(usize, bytes, encoded_len);
    }

    return bytes;
}

fn pltBytesForFramedPacketLengths(packet_lengths: []const u32) !usize {
    if (packet_lengths.len == 0) return 0;
    var bytes: usize = 5;
    var segment_payload_bytes: usize = 0;
    var marker_count: usize = 1;

    for (packet_lengths) |packet_length| {
        const encoded_len = pltLengthByteCount(packet_length);
        if (segment_payload_bytes + encoded_len > 65532) {
            marker_count += 1;
            if (marker_count > 256) return PacketScaffoldError.InvalidPacket;
            bytes = try std.math.add(usize, bytes, 5);
            segment_payload_bytes = 0;
        }
        segment_payload_bytes += encoded_len;
        bytes = try std.math.add(usize, bytes, encoded_len);
    }

    return bytes;
}

fn sumPacketLengths(packet_lengths: []const u32) !usize {
    var total: usize = 0;
    for (packet_lengths) |packet_length| {
        total = try std.math.add(usize, total, packet_length);
    }
    return total;
}

fn appendTilePartSodPayload(
    allocator: std.mem.Allocator,
    out: *std.ArrayList(u8),
    stream: TileRpclPacketStream,
    options: TilePartLayoutOptions,
) !void {
    if (stream.bytes.len != try stream.totalPacketBytes()) return PacketScaffoldError.InvalidPacket;
    if (stream.packet_header_lengths.len != stream.packet_lengths.len) return PacketScaffoldError.InvalidPacket;

    var packet_offset: usize = 0;
    for (stream.packet_lengths, stream.packet_header_lengths, 0..) |packet_length_u32, header_length_u32, packet_index| {
        const packet_length = std.math.cast(usize, packet_length_u32) orelse return PacketScaffoldError.InvalidPacket;
        const header_length = std.math.cast(usize, header_length_u32) orelse return PacketScaffoldError.InvalidPacket;
        if (header_length == 0 or header_length > packet_length) return PacketScaffoldError.InvalidPacket;
        const packet_end = try std.math.add(usize, packet_offset, packet_length);
        if (packet_end > stream.bytes.len) return PacketScaffoldError.InvalidPacket;

        if (options.sop) {
            try appendU16Be(allocator, out, @backingInt(TilePartMarker.sop));
            try appendU16Be(allocator, out, 4);
            try appendU16Be(allocator, out, @as(u16, @intCast(packet_index & 0xffff)));
        }
        // EPH ends the packet header and precedes the body (ISO A.8.2); it
        // used to be written after the body, which every other decoder
        // rejected.
        const header_end = packet_offset + header_length;
        try out.appendSlice(allocator, stream.bytes[packet_offset..header_end]);
        if (options.eph) {
            try appendU16Be(allocator, out, @backingInt(TilePartMarker.eph));
        }
        try out.appendSlice(allocator, stream.bytes[header_end..packet_end]);
        packet_offset = packet_end;
    }

    if (packet_offset != stream.bytes.len) return PacketScaffoldError.InvalidPacket;
}

fn flushPltMarkerSegment(
    allocator: std.mem.Allocator,
    out: *std.ArrayList(u8),
    marker_index: u8,
    lengths: []const u8,
) !void {
    if (lengths.len == 0 or lengths.len > 65532) return PacketScaffoldError.InvalidPacket;
    try appendU16Be(allocator, out, @backingInt(TilePartMarker.plt));
    const lplt = try std.math.add(u16, 3, @as(u16, @intCast(lengths.len)));
    try appendU16Be(allocator, out, lplt);
    try out.append(allocator, marker_index);
    try out.appendSlice(allocator, lengths);
}

fn appendPltLength(allocator: std.mem.Allocator, out: *std.ArrayList(u8), length: u32) !void {
    var bytes: [5]u8 = undefined;
    var count: usize = 0;
    var value = length;
    bytes[count] = @as(u8, @intCast(value & 0x7f));
    count += 1;
    value >>= 7;
    while (value > 0) {
        bytes[count] = @as(u8, @intCast(value & 0x7f)) | 0x80;
        count += 1;
        value >>= 7;
    }

    while (count > 0) {
        count -= 1;
        try out.append(allocator, bytes[count]);
    }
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

fn readU16Be(bytes: []const u8, offset: usize) u16 {
    return (@as(u16, bytes[offset]) << 8) | @as(u16, bytes[offset + 1]);
}

fn readU32Be(bytes: []const u8, offset: usize) u32 {
    return (@as(u32, bytes[offset]) << 24) |
        (@as(u32, bytes[offset + 1]) << 16) |
        (@as(u32, bytes[offset + 2]) << 8) |
        bytes[offset + 3];
}

fn tilePartSodOffset(tile_part: []const u8) !usize {
    if (tile_part.len < 14) return PacketScaffoldError.InvalidPacket;
    var cursor: usize = 12;
    while (cursor < tile_part.len) {
        if (tile_part.len - cursor < 2) return PacketScaffoldError.InvalidPacket;
        const marker = readU16Be(tile_part, cursor);
        if (marker == @backingInt(TilePartMarker.sod)) {
            if (cursor + 2 > tile_part.len) return PacketScaffoldError.InvalidPacket;
            return cursor;
        }
        if (marker != @backingInt(TilePartMarker.plt)) return PacketScaffoldError.InvalidPacket;
        if (tile_part.len - cursor < 4) return PacketScaffoldError.InvalidPacket;
        const length = readU16Be(tile_part, cursor + 2);
        if (length < 3) return PacketScaffoldError.InvalidPacket;
        const total = try std.math.add(usize, 2, @as(usize, length));
        if (tile_part.len - cursor < total) return PacketScaffoldError.InvalidPacket;
        cursor += total;
    }
    return PacketScaffoldError.InvalidPacket;
}

fn validateTilePartContainsSod(tile_part: []const u8) !void {
    _ = try tilePartSodOffset(tile_part);
}

fn pltLengthByteCount(length: usize) usize {
    var value = length >> 7;
    var count: usize = 1;
    while (value > 0) : (value >>= 7) count += 1;
    return count;
}

pub fn forwardRctTile(
    allocator: std.mem.Allocator,
    source: image.RgbImage,
    tile: tile_grid.Tile,
) !RctTile {
    var rgb_tile = try tile_grid.extractRgbTile(allocator, source, tile.rect);
    defer rgb_tile.deinit();

    const planes = try color.forwardRct(allocator, rgb_tile);
    return .{
        .tile = tile,
        .planes = planes,
    };
}

/// RGB tile stage without an inter-component transform: each component gets
/// only its DC level shift (ISO B.1.1).
pub fn forwardLevelShiftedTile(
    allocator: std.mem.Allocator,
    source: image.RgbImage,
    tile: tile_grid.Tile,
) !RctTile {
    var rgb_tile = try tile_grid.extractRgbTile(allocator, source, tile.rect);
    defer rgb_tile.deinit();

    const planes = try color.forwardNoTransform(allocator, rgb_tile);
    return .{
        .tile = tile,
        .planes = planes,
    };
}

pub fn inverseRctTileInto(
    allocator: std.mem.Allocator,
    destination: image.RgbImage,
    rct_tile: RctTile,
) !void {
    var rgb_tile = try color.inverseRct(allocator, rct_tile.planes);
    defer rgb_tile.deinit();
    try tile_grid.copyRgbTileInto(destination, rct_tile.tile.rect, rgb_tile);
}

pub fn forward53TileInPlace(allocator: std.mem.Allocator, rct_tile: *RctTile, requested_levels: u8) !u8 {
    const width = rct_tile.planes.width;
    const height = rct_tile.planes.height;
    var workspace = try wavelet_int.Workspace.init(allocator, @max(width, height));
    defer workspace.deinit();

    const x0 = rct_tile.tile.rect.x0;
    const y0 = rct_tile.tile.rect.y0;
    const y_levels = try wavelet_int.forward53WithWorkspaceOrigin(&workspace, rct_tile.planes.planes[0], width, height, requested_levels, x0, y0);
    const cb_levels = try wavelet_int.forward53WithWorkspaceOrigin(&workspace, rct_tile.planes.planes[1], width, height, requested_levels, x0, y0);
    const cr_levels = try wavelet_int.forward53WithWorkspaceOrigin(&workspace, rct_tile.planes.planes[2], width, height, requested_levels, x0, y0);
    if (cb_levels != y_levels or cr_levels != y_levels) return wavelet_int.TransformError.InvalidDimensions;
    return y_levels;
}

pub fn inverse53TileInPlace(allocator: std.mem.Allocator, rct_tile: *RctTile, levels: u8) !void {
    const width = rct_tile.planes.width;
    const height = rct_tile.planes.height;
    var workspace = try wavelet_int.Workspace.init(allocator, @max(width, height));
    defer workspace.deinit();

    const x0 = rct_tile.tile.rect.x0;
    const y0 = rct_tile.tile.rect.y0;
    try wavelet_int.inverse53WithWorkspaceOrigin(&workspace, rct_tile.planes.planes[0], width, height, levels, x0, y0);
    try wavelet_int.inverse53WithWorkspaceOrigin(&workspace, rct_tile.planes.planes[1], width, height, levels, x0, y0);
    try wavelet_int.inverse53WithWorkspaceOrigin(&workspace, rct_tile.planes.planes[2], width, height, levels, x0, y0);
}

pub fn buildPacketScaffold(
    allocator: std.mem.Allocator,
    rct_tile: RctTile,
    levels: u8,
    options: PacketScaffoldOptions,
) !PacketScaffold {
    return buildPacketScaffoldForTile(
        allocator,
        rct_tile.tile,
        rct_tile.planes.width,
        rct_tile.planes.height,
        levels,
        options,
    );
}

/// The packet scaffold of one tile whose transformed planes are
/// `width` x `height`; independent of the coefficient carrier.
pub fn buildPacketScaffoldForTile(
    allocator: std.mem.Allocator,
    tile: tile_grid.Tile,
    width: usize,
    height: usize,
    levels: u8,
    options: PacketScaffoldOptions,
) !PacketScaffold {
    if (options.layers == 0 or options.precincts.len == 0) return packet_plan.PacketPlanError.InvalidDimensions;
    if (options.components < 1 or options.components > color.max_components) return packet_plan.PacketPlanError.InvalidDimensions;
    if (width != tile.rect.width() or height != tile.rect.height()) {
        return packet_plan.PacketPlanError.InvalidDimensions;
    }

    const plan = try packet_plan.rpclTileRegion(
        tile.rect.x0,
        tile.rect.y0,
        tile.rect.x1,
        tile.rect.y1,
        levels,
        options.components,
        options.layers,
        options.precincts,
    );
    const bands = try subband.makeBandsForRegion(
        allocator,
        tile.rect.x0,
        tile.rect.y0,
        tile.rect.x1,
        tile.rect.y1,
        levels,
    );
    errdefer allocator.free(bands);
    const block_widths = try allocator.alloc(usize, bands.len);
    defer allocator.free(block_widths);
    const block_heights = try allocator.alloc(usize, bands.len);
    defer allocator.free(block_heights);
    for (bands, 0..) |band, index| {
        const effective = try t2.effectiveCodeBlockDimensions(
            plan,
            band,
            levels,
            options.block_width,
            options.block_height,
        );
        block_widths[index] = effective.width;
        block_heights[index] = effective.height;
    }
    const blocks = try subband.makeCodeBlocksForBandDimensions(
        allocator,
        bands,
        block_widths,
        block_heights,
    );
    errdefer allocator.free(blocks);

    return .{
        .allocator = allocator,
        .tile = tile,
        .levels = levels,
        .components = options.components,
        .component_bit_depths = options.component_bit_depths,
        .layers = options.layers,
        .block_width = options.block_width,
        .block_height = options.block_height,
        .plan = plan,
        .bands = bands,
        .blocks = blocks,
        .nominal_bitplanes = options.nominal_bitplanes,
        .band_weights = options.band_weights,
    };
}

pub fn encodeComponentBlockIsoMq(
    allocator: std.mem.Allocator,
    view: ComponentBlockView,
    style: ebcot.CodeBlockStyle,
) !EncodedComponentBlock {
    var scratch = ebcot.DirectBlockScratch.init(allocator);
    defer scratch.deinit();
    return encodeComponentBlockIsoMqInternal(allocator, view, style, false, &scratch);
}

/// `scratch` is reused from block to block.
fn encodeComponentBlockIsoMqInternal(
    allocator: std.mem.Allocator,
    view: ComponentBlockView,
    style: ebcot.CodeBlockStyle,
    capture_distortions: bool,
    scratch: *ebcot.DirectBlockScratch,
) !EncodedComponentBlock {
    var actual_style = style;
    actual_style.band_kind = view.job.band.kind;
    var distortion_scratch: [164]f64 = undefined;
    const segment = if (actual_style.terminate_all)
        try ebcot.encodeCodeBlockSegmentIsoMqTerminatedWithStyle(
            allocator,
            view.plane,
            view.stride,
            view.rect,
            actual_style,
        )
    else blk: {
        break :blk if (capture_distortions)
            try ebcot.encodeCodeBlockSegmentDirectIsoScratchWithStyleAndDistortions(
                scratch,
                view.plane,
                view.stride,
                view.rect,
                actual_style,
                distortion_scratch[0..],
            )
        else
            try ebcot.encodeCodeBlockSegmentDirectIsoScratchWithStyle(
                scratch,
                view.plane,
                view.stride,
                view.rect,
                actual_style,
            );
    };
    errdefer {
        var owned_segment = segment;
        owned_segment.deinit(allocator);
    }
    var pass_distortions: []f64 = &.{};
    // HT candidate sets carry their own distortions.
    if (capture_distortions and !actual_style.terminate_all and segment.ht_sets == null) {
        pass_distortions = try allocator.dupe(f64, distortion_scratch[0..segment.pass_count]);
    }
    return .{
        .job = view.job,
        .segment = segment,
        .bypass = actual_style.bypass,
        .pass_distortions = pass_distortions,
    };
}

pub fn buildEncodedBlockCatalogIsoMq(
    allocator: std.mem.Allocator,
    scaffold: PacketScaffold,
    rct_tile: RctTile,
    style: ebcot.CodeBlockStyle,
) !EncodedBlockCatalog {
    return buildEncodedBlockCatalogIsoMqInternal(allocator, scaffold, rct_tile, style, false, 1);
}

/// One worker of a tile's code-blocks coded on several threads: blocks
/// taken by index, each stored at its own, so the catalog never depends on
/// the order.
const TileBlockWorker = struct {
    allocator: std.mem.Allocator,
    jobs: []const ComponentBlock,
    rct_tile: RctTile,
    style: ebcot.CodeBlockStyle,
    capture_distortions: bool,
    layers: u16,
    blocks: []EncodedComponentBlock,
    coded: []bool,
    next_block: *std.atomic.Value(usize),
    result: anyerror!void = {},

    fn run(self: *TileBlockWorker) void {
        var scratch = ebcot.DirectBlockScratch.init(self.allocator);
        defer scratch.deinit();
        while (true) {
            const index = self.next_block.fetchAdd(1, .monotonic);
            if (index >= self.jobs.len) return;
            self.blocks[index] = self.code(self.jobs[index], &scratch) catch |err| {
                self.result = err;
                // Stop the other workers at their next block.
                self.next_block.store(self.jobs.len, .monotonic);
                return;
            };
            self.coded[index] = true;
        }
    }

    fn code(self: *TileBlockWorker, job: ComponentBlock, scratch: *ebcot.DirectBlockScratch) !EncodedComponentBlock {
        const view = try job.view(self.rct_tile);
        var encoded = try encodeComponentBlockIsoMqInternal(self.allocator, view, self.style, self.capture_distortions, scratch);
        errdefer encoded.deinit(self.allocator);
        encoded.layers = try computeLayerTruncations(self.allocator, encoded.segment, self.layers);
        return encoded;
    }
};

fn buildEncodedBlockCatalogIsoMqParallel(
    allocator: std.mem.Allocator,
    scaffold: PacketScaffold,
    rct_tile: RctTile,
    style: ebcot.CodeBlockStyle,
    capture_distortions: bool,
    worker_count: usize,
) !EncodedBlockCatalog {
    const total_blocks = try scaffold.componentBlockCount();
    const jobs = try allocator.alloc(ComponentBlock, total_blocks);
    defer allocator.free(jobs);
    var iterator = scaffold.componentBlockIterator();
    var job_count: usize = 0;
    while (try iterator.next()) |job| {
        if (job_count == total_blocks) return PacketScaffoldError.InvalidComponentBlock;
        jobs[job_count] = job;
        job_count += 1;
    }
    if (job_count != total_blocks) return PacketScaffoldError.InvalidComponentBlock;

    const blocks = try allocator.alloc(EncodedComponentBlock, total_blocks);
    errdefer allocator.free(blocks);
    const coded = try allocator.alloc(bool, total_blocks);
    defer allocator.free(coded);
    @memset(coded, false);
    errdefer for (blocks, coded) |*block, is_coded| {
        if (is_coded) block.deinit(allocator);
    };

    var next_block = std.atomic.Value(usize).init(0);
    const workers = try allocator.alloc(TileBlockWorker, worker_count);
    defer allocator.free(workers);
    for (workers) |*worker| worker.* = .{
        .allocator = allocator,
        .jobs = jobs,
        .rct_tile = rct_tile,
        .style = style,
        .capture_distortions = capture_distortions,
        .layers = scaffold.layers,
        .blocks = blocks,
        .coded = coded,
        .next_block = &next_block,
    };
    const threads = try allocator.alloc(std.Thread, worker_count - 1);
    defer allocator.free(threads);
    var spawned: usize = 0;
    while (spawned < threads.len) : (spawned += 1) {
        threads[spawned] = std.Thread.spawn(.{}, TileBlockWorker.run, .{&workers[spawned]}) catch break;
    }
    // The calling thread works too, and alone if no thread could start.
    workers[worker_count - 1].run();
    for (threads[0..spawned]) |thread| thread.join();
    for (workers) |worker| try worker.result;
    for (coded) |is_coded| {
        if (!is_coded) return PacketScaffoldError.InvalidComponentBlock;
    }
    return .{
        .allocator = allocator,
        .tile = scaffold.tile,
        .components = scaffold.components,
        .component_block_count = scaffold.blocks.len,
        .blocks = blocks,
    };
}

fn buildEncodedBlockCatalogIsoMqInternal(
    allocator: std.mem.Allocator,
    scaffold: PacketScaffold,
    rct_tile: RctTile,
    style: ebcot.CodeBlockStyle,
    capture_distortions: bool,
    threads: usize,
) !EncodedBlockCatalog {
    const block_count = scaffold.blocks.len;
    const total_blocks = try scaffold.componentBlockCount();
    if (threads > 1 and total_blocks > 1) {
        return buildEncodedBlockCatalogIsoMqParallel(allocator, scaffold, rct_tile, style, capture_distortions, @min(threads, total_blocks));
    }
    const blocks = try allocator.alloc(EncodedComponentBlock, total_blocks);
    errdefer allocator.free(blocks);

    var initialized: usize = 0;
    errdefer {
        for (blocks[0..initialized]) |*block| block.deinit(allocator);
    }

    var scratch = ebcot.DirectBlockScratch.init(allocator);
    defer scratch.deinit();
    var iterator = scaffold.componentBlockIterator();
    while (try iterator.next()) |job| {
        const view = try job.view(rct_tile);
        var encoded = try encodeComponentBlockIsoMqInternal(allocator, view, style, capture_distortions, &scratch);
        var moved = false;
        errdefer if (!moved) encoded.deinit(allocator);
        encoded.layers = try computeLayerTruncations(allocator, encoded.segment, scaffold.layers);
        blocks[initialized] = encoded;
        moved = true;
        initialized += 1;
    }
    if (initialized != total_blocks) return PacketScaffoldError.InvalidComponentBlock;

    return .{
        .allocator = allocator,
        .tile = scaffold.tile,
        .components = scaffold.components,
        .component_block_count = block_count,
        .blocks = blocks,
    };
}

const PcrdSpan = struct { start: usize, count: usize };

/// Whether rate targets weigh the blocks: across several layers, or for HT
/// blocks, whose one layer may keep a coarser HT set; a terminate-all
/// segment keeps its passes.
fn ratesNeedDistortions(rate_count: u8, layers: u16, style: ebcot.CodeBlockStyle) bool {
    return rate_count > 0 and (layers > 1 or style.high_throughput) and !style.terminate_all;
}

/// Rate-targeted HT blocks come coded with their lossless set and an
/// estimate of the cleanup pass at every other plane. One slope threshold
/// over the tile's estimates at the final rate (applied to the tile's own
/// lossless bytes) picks a plane per block, and the sets of that plane and
/// the two beside it are coded exactly while the tile's samples are alive,
/// or the two top planes' where the estimate keeps nothing; the grid-wide
/// allocation then picks among the coded sets. A final layer kept complete
/// needs only the lossless sets.
fn codeEstimatedHighThroughputSets(
    allocator: std.mem.Allocator,
    rct_tile: RctTile,
    catalog: *EncodedBlockCatalog,
    style: ebcot.CodeBlockStyle,
    band_weights: ?[33][4]f64,
    options: PacketScaffoldOptions,
    layers: u16,
) !void {
    if (options.rate_count != layers) return;
    const blocks = catalog.blocks;
    var point_count: usize = 0;
    var lossless_bytes: f64 = 0;
    for (blocks) |encoded| {
        const sets = encoded.segment.ht_sets orelse continue;
        point_count += sets.estimates.len;
        lossless_bytes += @floatFromInt(sets.sets[0].cleanup_length);
    }
    if (point_count == 0) return;

    const points = try allocator.alloc(rate_alloc.RatePoint, point_count);
    defer allocator.free(points);
    const offsets = try allocator.alloc(usize, blocks.len + 1);
    defer allocator.free(offsets);
    var cursor: usize = 0;
    for (blocks, 0..) |encoded, index| {
        offsets[index] = cursor;
        const sets = encoded.segment.ht_sets orelse continue;
        const weight = if (band_weights) |table|
            table[encoded.job.band.level][@backingInt(encoded.job.band.kind)]
        else
            pcrdBandWeight(encoded.job.band);
        const lossless = sets.sets[0];
        for (sets.estimates, 0..) |estimate, plane| {
            // The lossless set is coded: its own bytes and distortion.
            const bytes: f64 = if (plane == 0) @floatFromInt(lossless.cleanup_length) else estimate.bytes;
            const left = if (plane == 0) lossless.distortion[1] else estimate.distortion;
            points[cursor] = .{
                .bytes = @intFromFloat(@max(1, @round(bytes))),
                .gain = weight * (lossless.distortion[0] - left),
                .tag = @intCast(plane),
            };
            cursor += 1;
        }
    }
    offsets[blocks.len] = cursor;
    const picked = try allocator.alloc(?u16, blocks.len);
    defer allocator.free(picked);
    const final_rate = options.rates[options.rate_count - 1];
    const target: u64 = @intFromFloat(@ceil(lossless_bytes / final_rate));
    rate_alloc.selectPointsForTarget(allocator, points[0..cursor], offsets, target, picked) catch
        return PacketScaffoldError.InvalidLayer;
    var next_block = std.atomic.Value(usize).init(0);
    const worker_count = @max(1, @min(@as(usize, options.threads), blocks.len));
    const workers = try allocator.alloc(HighThroughputSetWorker, worker_count);
    defer allocator.free(workers);
    for (workers) |*worker| worker.* = .{
        .allocator = allocator,
        .rct_tile = rct_tile,
        .blocks = blocks,
        .picked = picked,
        .vertical_causal = style.vertical_causal,
        .next_block = &next_block,
    };
    const threads = try allocator.alloc(std.Thread, worker_count - 1);
    defer allocator.free(threads);
    var spawned: usize = 0;
    while (spawned < threads.len) : (spawned += 1) {
        threads[spawned] = std.Thread.spawn(.{}, HighThroughputSetWorker.run, .{&workers[spawned]}) catch break;
    }
    workers[worker_count - 1].run();
    for (threads[0..spawned]) |thread| thread.join();
    for (workers) |worker| try worker.result;
}

/// One worker of `codeEstimatedHighThroughputSets`.
const HighThroughputSetWorker = struct {
    allocator: std.mem.Allocator,
    rct_tile: RctTile,
    blocks: []EncodedComponentBlock,
    picked: []const ?u16,
    vertical_causal: bool,
    next_block: *std.atomic.Value(usize),
    result: anyerror!void = {},

    fn run(self: *HighThroughputSetWorker) void {
        var encoder = ht.Encoder(i32).init(self.allocator);
        defer encoder.deinit();
        while (true) {
            const index = self.next_block.fetchAdd(1, .monotonic);
            if (index >= self.blocks.len) return;
            self.code(&encoder, index) catch |err| {
                self.result = err;
                self.next_block.store(self.blocks.len, .monotonic);
                return;
            };
        }
    }

    fn code(self: *HighThroughputSetWorker, encoder: *ht.Encoder(i32), index: usize) !void {
        const encoded = &self.blocks[index];
        if (encoded.segment.ht_sets == null) return;
        const top = encoded.segment.bitplanes;
        var planes: [3]u8 = undefined;
        var count: usize = 0;
        if (self.picked[index]) |tag| {
            const estimate: u8 = @intCast(tag);
            for ([_]u8{ estimate -| 1, estimate, estimate + 1 }) |plane| {
                if (plane == 0 or plane >= top) continue;
                if (count > 0 and planes[count - 1] == plane) continue;
                planes[count] = plane;
                count += 1;
            }
        } else {
            for ([_]u8{ top -| 1, top -| 2 }) |plane| {
                if (plane == 0 or (count > 0 and planes[count - 1] == plane)) continue;
                planes[count] = plane;
                count += 1;
            }
        }
        if (count == 0) return;
        const plane = componentPlane(self.rct_tile, encoded.job.component) orelse return PacketScaffoldError.InvalidComponentBlock;
        try ebcot.addHighThroughputSets(i32, encoder, plane, self.rct_tile.planes.width, encoded.job.rect, self.vertical_causal, &encoded.segment, planes[0..count]);
    }
};

/// Computes and stores each block's band-weighted per-pass distortion
/// reductions while the tile's RCT planes are still alive; the grid-level
/// global PCRD pass consumes them once every tile has been encoded.
fn storeCatalogPassDistortions(
    allocator: std.mem.Allocator,
    rct_tile: RctTile,
    catalog: *EncodedBlockCatalog,
    style: ebcot.CodeBlockStyle,
    band_weights: ?[33][4]f64,
) !void {
    var scratch = ebcot.BlockScratch.init(allocator);
    defer scratch.deinit();
    var distortion_scratch: [164]f64 = undefined;
    for (catalog.blocks) |*encoded| {
        const pass_count: usize = encoded.segment.pass_count;
        if (pass_count == 0) continue;
        // Irreversible tiles carry a per-band weight table (squared
        // reconstruction step x 9/7 norm), converting quantized-domain
        // squared error into the reconstruction domain; the reversible
        // path uses the squared 5/3 norm (unit step).
        const weight = if (band_weights) |table|
            table[encoded.job.band.level][@backingInt(encoded.job.band.kind)]
        else
            pcrdBandWeight(encoded.job.band);
        if (encoded.segment.ht_sets) |sets| {
            for (sets.sets) |*set| {
                for (&set.distortion) |*value| value.* *= weight;
            }
            for (sets.estimates) |*estimate| estimate.distortion *= weight;
        } else if (encoded.pass_distortions.len == pass_count) {
            for (encoded.pass_distortions) |*value| value.* *= weight;
        } else {
            const plane = componentPlane(rct_tile, encoded.job.component) orelse return PacketScaffoldError.InvalidComponentBlock;
            var actual_style = style;
            actual_style.band_kind = encoded.job.band.kind;
            const distortion_passes = ebcot.passDistortions(
                &scratch,
                plane,
                rct_tile.planes.width,
                encoded.job.rect,
                actual_style,
                distortion_scratch[0..],
            ) catch return PacketScaffoldError.InvalidLayer;
            if (distortion_passes != pass_count) return PacketScaffoldError.InvalidLayer;
            const stored = try allocator.alloc(f64, pass_count);
            for (stored, distortion_scratch[0..pass_count]) |*out, value| out.* = value * weight;
            encoded.pass_distortions = stored;
        }
    }
}

/// Global cross-tile PCRD (ISO 15444-1 J.14): one slope threshold over every
/// code-block of every tile, with layer byte targets referenced to the whole
/// image's compressed payload. Runs after all tiles are encoded, then
/// rebuilds each tile's packet stream from the updated truncations. A
/// single-tile grid reduces exactly to the former tile-local allocation.
pub fn applyGridPcrdTargets(
    allocator: std.mem.Allocator,
    tiles: []TileRpclEncodeArtifacts,
    options: PacketScaffoldOptions,
) !void {
    if (options.rate_count == 0 or tiles.len == 0) return;
    const layer_count: usize = @intCast(tiles[0].scaffold.layers);
    if (options.rate_count > layer_count or layer_count > rate_alloc.max_layers) return PacketScaffoldError.InvalidLayer;
    if (catalogsHoldHighThroughputSets(tiles)) return applyGridHighThroughputTargets(allocator, tiles, options);
    if (layer_count <= 1) return;

    var block_count: usize = 0;
    var total_passes: usize = 0;
    var total_bytes: u64 = 0;
    for (tiles) |tile| {
        if (@as(usize, @intCast(tile.scaffold.layers)) != layer_count) return PacketScaffoldError.InvalidLayer;
        for (tile.catalog.blocks) |encoded| {
            block_count += 1;
            total_passes += encoded.segment.pass_count;
            total_bytes = std.math.add(u64, total_bytes, encoded.segment.byte_length) catch
                return PacketScaffoldError.InvalidLayer;
        }
    }
    if (block_count == 0) return;

    const pcrd_blocks = try allocator.alloc(rate_alloc.PcrdBlock, block_count);
    defer allocator.free(pcrd_blocks);
    const pass_bytes = try allocator.alloc(u64, total_passes);
    defer allocator.free(pass_bytes);

    var slot: usize = 0;
    var pass_cursor: usize = 0;
    for (tiles) |tile| {
        for (tile.catalog.blocks) |encoded| {
            const count: usize = encoded.segment.pass_count;
            for (0..count) |pass_index| {
                pass_bytes[pass_cursor + pass_index] = encoded.segment.passes[pass_index].cumulative_bytes;
            }
            if (encoded.pass_distortions.len != count) return PacketScaffoldError.InvalidLayer;
            pcrd_blocks[slot] = .{
                .pass_bytes = pass_bytes[pass_cursor..][0..count],
                .pass_distortion = encoded.pass_distortions,
            };
            pass_cursor += count;
            slot += 1;
        }
    }

    var targets: [rate_alloc.max_layers]u64 = undefined;
    rate_alloc.layerTargetsFromRates(
        targets[0..layer_count],
        total_bytes,
        options.rates[0..options.rate_count],
    ) catch return PacketScaffoldError.InvalidLayer;

    const out_passes = try allocator.alloc(u16, block_count * layer_count);
    defer allocator.free(out_passes);
    rate_alloc.allocatePcrdPasses(allocator, pcrd_blocks, targets[0..layer_count], out_passes) catch
        return PacketScaffoldError.InvalidLayer;

    slot = 0;
    for (tiles) |*tile| {
        for (tile.catalog.blocks) |*encoded| {
            if (encoded.layers.len != layer_count) return PacketScaffoldError.InvalidLayer;
            var previous = t2.LayerTruncation{ .cumulative_passes = 0, .cumulative_bytes = 0 };
            for (encoded.layers, 0..) |*layer, layer_index| {
                const is_final = layer_index == layer_count - 1;
                layer.* = try normalizedLayerTruncation(
                    encoded.segment,
                    out_passes[slot * layer_count + layer_index],
                    previous,
                    is_final,
                );
                previous = layer.*;
            }
            if (encoded.pass_distortions.len > 0) {
                allocator.free(encoded.pass_distortions);
                encoded.pass_distortions = &.{};
            }
            slot += 1;
        }

        // The packet stream was built from the proportional pre-allocation;
        // rebuild it from the global truncations.
        var stream = try buildTileRpclPacketStream(allocator, tile.scaffold, tile.catalog, tile.index, tile.bit_depth);
        errdefer stream.deinit();
        try reorderTilePacketStreamFromRpcl(
            allocator,
            &stream,
            tile.scaffold.plan,
            tile.scaffold.components,
            tile.scaffold.layers,
            options.packet_order,
        );
        try validateTilePacketStream(allocator, tile.scaffold, tile.catalog, tile.index, stream, tile.bit_depth, options.packet_order);
        tile.stream.deinit();
        tile.stream = stream;
    }
}

fn catalogsHoldHighThroughputSets(tiles: []const TileRpclEncodeArtifacts) bool {
    for (tiles) |tile| {
        for (tile.catalog.blocks) |encoded| {
            if (encoded.segment.high_throughput) return true;
        }
    }
    return false;
}

/// `applyGridPcrdTargets` for HT code-blocks, which keep one HT set each
/// (SINGLEHT). The rates are compression ratios of the lossless HT
/// payload, every set's cleanup pass at plane 0, as for Part 1; unlike
/// Part 1, the final layer meets its rate too, so that an HT stream has a
/// size to aim for. One slope threshold picks, of every block, the set and
/// the passes of it the final layer keeps, among all its candidate sets;
/// the earlier layers then take passes of that set as Part 1 layers do.
fn applyGridHighThroughputTargets(
    allocator: std.mem.Allocator,
    tiles: []TileRpclEncodeArtifacts,
    options: PacketScaffoldOptions,
) !void {
    const layer_count: usize = @intCast(tiles[0].scaffold.layers);
    var block_count: usize = 0;
    var point_count: usize = 0;
    var lossless_bytes: u64 = 0;
    for (tiles) |tile| {
        if (@as(usize, @intCast(tile.scaffold.layers)) != layer_count) return PacketScaffoldError.InvalidLayer;
        for (tile.catalog.blocks) |encoded| {
            block_count += 1;
            if (encoded.segment.pass_count == 0) continue;
            const sets = encoded.segment.ht_sets orelse return PacketScaffoldError.InvalidLayer;
            lossless_bytes = std.math.add(u64, lossless_bytes, sets.sets[0].cleanup_length) catch
                return PacketScaffoldError.InvalidLayer;
            for (sets.sets) |set| point_count += set.pass_count;
        }
    }
    if (block_count == 0) return;

    var targets: [rate_alloc.max_layers]u64 = undefined;
    rate_alloc.layerTargetsFromRates(
        targets[0..layer_count],
        lossless_bytes,
        options.rates[0..options.rate_count],
    ) catch return PacketScaffoldError.InvalidLayer;
    if (options.rate_count == layer_count) {
        targets[layer_count - 1] = @min(lossless_bytes, @as(u64, @intFromFloat(@ceil(@as(f64, @floatFromInt(lossless_bytes)) / options.rates[layer_count - 1]))));
        for (targets[0 .. layer_count - 1]) |*target| target.* = @min(target.*, targets[layer_count - 1]);
    }

    // The final layer: a set and pass count per block, tagged 4 * set +
    // passes.
    const points = try allocator.alloc(rate_alloc.RatePoint, point_count);
    defer allocator.free(points);
    const offsets = try allocator.alloc(usize, block_count + 1);
    defer allocator.free(offsets);
    var cursor: usize = 0;
    var slot: usize = 0;
    for (tiles) |tile| {
        for (tile.catalog.blocks) |encoded| {
            offsets[slot] = cursor;
            slot += 1;
            const sets = encoded.segment.ht_sets orelse continue;
            for (sets.sets, 0..) |set, set_index| {
                if (set_index > std.math.maxInt(u16) / 4) return PacketScaffoldError.InvalidLayer;
                for (1..@as(usize, set.pass_count) + 1) |passes| {
                    points[cursor] = .{
                        .bytes = set.cumulativeBytes(@intCast(passes)),
                        .gain = set.distortion[0] - set.distortion[passes],
                        .tag = @intCast(4 * set_index + passes),
                    };
                    cursor += 1;
                }
            }
        }
    }
    offsets[block_count] = cursor;
    const picked = try allocator.alloc(?u16, block_count);
    defer allocator.free(picked);
    rate_alloc.selectPointsForTarget(allocator, points[0..cursor], offsets, targets[layer_count - 1], picked) catch
        return PacketScaffoldError.InvalidLayer;

    // Keep each block's pick, then split it over the layers.
    const pcrd_blocks = try allocator.alloc(rate_alloc.PcrdBlock, block_count);
    defer allocator.free(pcrd_blocks);
    const pass_values = try allocator.alloc(u64, 3 * block_count);
    defer allocator.free(pass_values);
    const pass_gains = try allocator.alloc(f64, 3 * block_count);
    defer allocator.free(pass_gains);
    slot = 0;
    for (tiles) |tile| {
        for (tile.catalog.blocks) |*encoded| {
            const segment = &encoded.segment;
            var passes: u2 = 0;
            if (segment.ht_sets) |sets| {
                const tag = picked[slot] orelse 0;
                const set_index: usize = tag / 4;
                passes = @intCast(tag % 4);
                try ebcot.selectHighThroughputSet(allocator, segment, set_index, passes);
                const set = sets.sets[set_index];
                for (0..passes) |pass| {
                    pass_values[3 * slot + pass] = set.cumulativeBytes(@intCast(pass + 1));
                    pass_gains[3 * slot + pass] = set.distortion[pass] - set.distortion[pass + 1];
                }
                segment.ht_sets.?.deinit(allocator);
                segment.ht_sets = null;
            }
            pcrd_blocks[slot] = .{
                .pass_bytes = pass_values[3 * slot ..][0..passes],
                .pass_distortion = pass_gains[3 * slot ..][0..passes],
            };
            slot += 1;
        }
    }
    const out_passes = try allocator.alloc(u16, block_count * layer_count);
    defer allocator.free(out_passes);
    rate_alloc.allocatePcrdPasses(allocator, pcrd_blocks, targets[0..layer_count], out_passes) catch
        return PacketScaffoldError.InvalidLayer;

    slot = 0;
    for (tiles) |*tile| {
        for (tile.catalog.blocks) |*encoded| {
            if (encoded.layers.len != layer_count) return PacketScaffoldError.InvalidLayer;
            var previous = t2.LayerTruncation{ .cumulative_passes = 0, .cumulative_bytes = 0 };
            for (encoded.layers, 0..) |*layer, layer_index| {
                // Layers end where codeword segments do: after the cleanup
                // pass or the whole refinement segment.
                layer.* = try normalizedLayerTruncation(
                    encoded.segment,
                    out_passes[slot * layer_count + layer_index],
                    previous,
                    layer_index == layer_count - 1,
                );
                previous = layer.*;
            }
            slot += 1;
        }
        var stream = try buildTileRpclPacketStream(allocator, tile.scaffold, tile.catalog, tile.index, tile.bit_depth);
        errdefer stream.deinit();
        try reorderTilePacketStreamFromRpcl(
            allocator,
            &stream,
            tile.scaffold.plan,
            tile.scaffold.components,
            tile.scaffold.layers,
            options.packet_order,
        );
        try validateTilePacketStream(allocator, tile.scaffold, tile.catalog, tile.index, stream, tile.bit_depth, options.packet_order);
        tile.stream.deinit();
        tile.stream = stream;
    }
}

pub fn validateEncodedBlockCatalogCoversTile(
    allocator: std.mem.Allocator,
    scaffold: PacketScaffold,
    catalog: EncodedBlockCatalog,
) !void {
    if (catalog.tile.index != scaffold.tile.index) return PacketScaffoldError.InvalidComponentBlock;
    if (catalog.components != scaffold.components) return PacketScaffoldError.InvalidComponentBlock;
    if (catalog.component_block_count != scaffold.blocks.len) return PacketScaffoldError.InvalidComponentBlock;
    if (catalog.blocks.len != try scaffold.componentBlockCount()) return PacketScaffoldError.InvalidComponentBlock;

    const pixels = try std.math.mul(usize, scaffold.tile.rect.width(), scaffold.tile.rect.height());
    for (0..scaffold.components) |component| {
        const covered = try allocator.alloc(bool, pixels);
        defer allocator.free(covered);
        @memset(covered, false);

        var block_count: usize = 0;
        for (catalog.blocks) |encoded| {
            if (encoded.job.component != component) continue;
            if (encoded.job.tile.index != scaffold.tile.index) return PacketScaffoldError.InvalidComponentBlock;
            const expected_job = try scaffold.componentBlockAt(encoded.job.component, encoded.job.block_index);
            if (expected_job.band_index != encoded.job.band_index or
                expected_job.rect.x != encoded.job.rect.x or
                expected_job.rect.y != encoded.job.rect.y or
                expected_job.rect.width != encoded.job.rect.width or
                expected_job.rect.height != encoded.job.rect.height)
            {
                return PacketScaffoldError.InvalidComponentBlock;
            }
            try markCoveredBlock(covered, scaffold.tile.rect.width(), encoded.job.rect);
            block_count += 1;
        }
        if (block_count != scaffold.blocks.len) return PacketScaffoldError.InvalidComponentBlock;
        for (covered) |is_covered| {
            if (!is_covered) return PacketScaffoldError.InvalidComponentBlock;
        }
    }
}

pub fn decodeEncodedBlockCatalogIsoMqToRctTile(
    allocator: std.mem.Allocator,
    scaffold: PacketScaffold,
    catalog: EncodedBlockCatalog,
    bit_depth: u8,
    style: ebcot.CodeBlockStyle,
) !RctTile {
    try validateEncodedBlockCatalogCoversTile(allocator, scaffold, catalog);
    if (style.bypass) return PacketScaffoldError.InvalidPacket;

    var planes_carrier = try color.RctPlanes.init(
        allocator,
        scaffold.tile.rect.width(),
        scaffold.tile.rect.height(),
        bit_depth,
        scaffold.components,
    );
    var planes_moved = false;
    errdefer if (!planes_moved) planes_carrier.deinit();
    for (planes_carrier.planes) |plane_slice| @memset(plane_slice, 0);

    var rct_tile = RctTile{
        .tile = scaffold.tile,
        .planes = planes_carrier,
    };
    planes_moved = true;
    errdefer rct_tile.deinit();

    var scratch = ebcot.DecodeBlockScratch.init(allocator);
    defer scratch.deinit();
    for (catalog.blocks) |encoded| {
        var actual_style = style;
        actual_style.band_kind = encoded.job.band.kind;
        const decoded = try ebcot.decodeCodeBlockPayloadContinuousInferredIsoMqScratchWithStyle(
            &scratch,
            encoded.segment.bitplanes,
            encoded.segment.pass_count,
            encoded.segment.bytes,
            encoded.job.rect.width,
            encoded.job.rect.height,
            actual_style,
        );
        defer allocator.free(decoded);
        try copyDecodedBlockIntoPlane(rct_tile, encoded.job, decoded);
    }

    return rct_tile;
}

pub fn reconstructTileRpclEncodeArtifactsIsoMqInto(
    allocator: std.mem.Allocator,
    destination: image.RgbImage,
    artifacts: TileRpclEncodeArtifacts,
    style: ebcot.CodeBlockStyle,
) !void {
    var rct_tile = try decodeEncodedBlockCatalogIsoMqToRctTile(allocator, artifacts.scaffold, artifacts.catalog, artifacts.bit_depth, style);
    defer rct_tile.deinit();
    try inverse53TileInPlace(allocator, &rct_tile, artifacts.levels);
    try inverseRctTileInto(allocator, destination, rct_tile);
}

/// Local byte-exact oracle for the one-component artifact path. Wire-level
/// strict grayscale decode is layered separately in codestream.zig.
pub fn reconstructGrayRpclEncodeArtifactsIsoMq(
    allocator: std.mem.Allocator,
    artifacts: TileRpclEncodeArtifacts,
    style: ebcot.CodeBlockStyle,
) !image.GrayImage {
    if (artifacts.scaffold.components != 1 or artifacts.catalog.components != 1) {
        return PacketScaffoldError.InvalidPlane;
    }
    var tile = try decodeEncodedBlockCatalogIsoMqToRctTile(
        allocator,
        artifacts.scaffold,
        artifacts.catalog,
        artifacts.bit_depth,
        style,
    );
    defer tile.deinit();

    var workspace = try wavelet_int.Workspace.init(allocator, @max(tile.planes.width, tile.planes.height));
    defer workspace.deinit();
    try wavelet_int.inverse53WithWorkspace(
        &workspace,
        tile.planes.planes[0],
        tile.planes.width,
        tile.planes.height,
        artifacts.levels,
    );

    const samples = try allocator.alloc(u16, tile.planes.planes[0].len);
    errdefer allocator.free(samples);
    const max_sample: i32 = (@as(i32, 1) << @as(u5, @intCast(artifacts.bit_depth))) - 1;
    const level_shift = @as(i32, 1) << @as(u5, @intCast(artifacts.bit_depth - 1));
    for (tile.planes.planes[0], samples) |coefficient, *sample| {
        const value = coefficient + level_shift;
        if (value < 0 or value > max_sample) return PacketScaffoldError.InvalidPlane;
        sample.* = @intCast(value);
    }
    return .{
        .allocator = allocator,
        .width = tile.planes.width,
        .height = tile.planes.height,
        .bit_depth = artifacts.bit_depth,
        .samples = samples,
    };
}

pub fn reconstructTileGridRpclEncodeArtifactsIsoMqInto(
    allocator: std.mem.Allocator,
    destination: image.RgbImage,
    artifacts: TileRpclEncodeGridArtifacts,
    style: ebcot.CodeBlockStyle,
) !void {
    if (destination.width != artifacts.grid.params.xsiz or destination.height != artifacts.grid.params.ysiz) {
        return tile_grid.TileGridError.InvalidImage;
    }
    for (artifacts.tiles) |tile_artifacts| {
        try reconstructTileRpclEncodeArtifactsIsoMqInto(allocator, destination, tile_artifacts, style);
    }
}

pub fn buildTileRpclEncodeArtifactsIsoMq(
    allocator: std.mem.Allocator,
    source: image.RgbImage,
    tile: tile_grid.Tile,
    requested_levels: u8,
    options: PacketScaffoldOptions,
    style: ebcot.CodeBlockStyle,
) !TileRpclEncodeArtifacts {
    var artifact = try buildTileRpclEncodeArtifactsIsoMqDeferredRates(allocator, source, tile, requested_levels, options, style);
    errdefer artifact.deinit();
    // A standalone tile is its own grid: apply the (then tile-local) rate
    // targets immediately.
    try applyGridPcrdTargets(allocator, @as([*]TileRpclEncodeArtifacts, @ptrCast(&artifact))[0..1], options);
    return artifact;
}

/// Tile encode with rate-target application deferred to the grid-level
/// global PCRD pass: layer truncations hold the proportional pre-allocation
/// and, when rates are requested, every block carries its stored per-pass
/// distortions for applyGridPcrdTargets.
fn buildTileRpclEncodeArtifactsIsoMqDeferredRates(
    allocator: std.mem.Allocator,
    source: image.RgbImage,
    tile: tile_grid.Tile,
    requested_levels: u8,
    options: PacketScaffoldOptions,
    style: ebcot.CodeBlockStyle,
) !TileRpclEncodeArtifacts {
    // One tile over the whole image, on several threads: the RCT and the
    // 5/3 levels run on all of them, as the single-tile encoder's do.
    const whole_image = tile.rect.x0 == 0 and tile.rect.y0 == 0 and
        tile.rect.width() == source.width and tile.rect.height() == source.height;
    const parallel_front = options.front_end == null and options.rgb_transform == .rct and
        options.threads > 1 and whole_image;
    var rct_tile = if (options.front_end) |front_end|
        try front_end.build(front_end.context, allocator, source, tile, requested_levels)
    else if (parallel_front)
        RctTile{ .tile = tile, .planes = try color.forwardRctThreaded(allocator, source, options.threads) }
    else switch (options.rgb_transform) {
        .rct => try forwardRctTile(allocator, source, tile),
        .none => try forwardLevelShiftedTile(allocator, source, tile),
    };
    defer rct_tile.deinit();

    // A front end returns already-transformed planes at the requested depth.
    const levels = if (options.front_end != null)
        requested_levels
    else if (parallel_front)
        try wavelet_int.forward53Parallel(
            allocator,
            .{ rct_tile.planes.planes[0], rct_tile.planes.planes[1], rct_tile.planes.planes[2] },
            rct_tile.planes.width,
            rct_tile.planes.height,
            requested_levels,
            options.threads,
        )
    else
        try forward53TileInPlace(allocator, &rct_tile, requested_levels);

    return buildTileRpclEncodeArtifactsFromTransformedTile(
        allocator,
        rct_tile,
        levels,
        options,
        style,
    );
}

/// Encode artifacts for one tile of wide (i64) reversible coefficients that
/// are already level shifted and transformed (`wavelet_int.forward53WideOrigin`),
/// for components of more bits than the i32 planes carry. T1 runs through the
/// i64 symbol generator; scaffold, layers, and packets are those of the i32
/// path. `options.nominal_bitplanes` must hold the signalled Mb table, and a
/// code block that needs more bitplanes fails as `InvalidLayer`.
pub fn buildWideTileRpclEncodeArtifacts(
    allocator: std.mem.Allocator,
    tile: tile_grid.Tile,
    width: usize,
    height: usize,
    planes: []const []const i64,
    levels: u8,
    options: PacketScaffoldOptions,
    style: ebcot.CodeBlockStyle,
) !TileRpclEncodeArtifacts {
    if (options.nominal_bitplanes == null) return PacketScaffoldError.InvalidLayer;
    if (planes.len != options.components) return PacketScaffoldError.InvalidPlane;
    for (planes) |plane| {
        if (plane.len != try std.math.mul(usize, width, height)) return PacketScaffoldError.InvalidPlane;
    }
    const bit_depth = options.component_bit_depths[0];

    var scaffold = try buildPacketScaffoldForTile(allocator, tile, width, height, levels, options);
    var scaffold_moved = false;
    errdefer if (!scaffold_moved) scaffold.deinit();

    const total_blocks = try scaffold.componentBlockCount();
    const jobs = try allocator.alloc(ComponentBlock, total_blocks);
    defer allocator.free(jobs);
    var listed: usize = 0;
    var iterator = scaffold.componentBlockIterator();
    while (try iterator.next()) |job| {
        if (listed >= jobs.len) return PacketScaffoldError.InvalidComponentBlock;
        try validateRectInPlane(job.rect, width, height);
        jobs[listed] = job;
        listed += 1;
    }
    if (listed != total_blocks) return PacketScaffoldError.InvalidComponentBlock;

    const blocks = try allocator.alloc(EncodedComponentBlock, total_blocks);
    const coded = try allocator.alloc(bool, total_blocks);
    defer allocator.free(coded);
    @memset(coded, false);
    var blocks_moved = false;
    errdefer if (!blocks_moved) {
        for (blocks, coded) |*block, is_coded| {
            if (is_coded) block.deinit(allocator);
        }
        allocator.free(blocks);
    };
    var next_block = std.atomic.Value(usize).init(0);
    const worker_count = @max(@as(usize, 1), @min(@as(usize, options.threads), total_blocks));
    const workers = try allocator.alloc(WideBlockWorker, worker_count);
    defer allocator.free(workers);
    for (workers) |*worker| worker.* = .{
        .allocator = allocator,
        .planes = planes,
        .width = width,
        .style = style,
        .options = options,
        .layers = scaffold.layers,
        .jobs = jobs,
        .blocks = blocks,
        .coded = coded,
        .next_block = &next_block,
    };
    const threads = try allocator.alloc(std.Thread, worker_count - 1);
    defer allocator.free(threads);
    var spawned: usize = 0;
    while (spawned < threads.len) : (spawned += 1) {
        threads[spawned] = std.Thread.spawn(.{}, WideBlockWorker.run, .{&workers[spawned]}) catch |err| {
            next_block.store(total_blocks, .release);
            for (threads[0..spawned]) |thread| thread.join();
            return err;
        };
    }
    workers[worker_count - 1].run();
    for (threads[0..spawned]) |thread| thread.join();
    for (workers) |worker| try worker.result;
    for (coded) |is_coded| {
        if (!is_coded) return PacketScaffoldError.InvalidComponentBlock;
    }
    var catalog = EncodedBlockCatalog{
        .allocator = allocator,
        .tile = scaffold.tile,
        .components = scaffold.components,
        .component_block_count = scaffold.blocks.len,
        .blocks = blocks,
    };
    blocks_moved = true;
    var catalog_moved = false;
    errdefer if (!catalog_moved) catalog.deinit();
    try validateEncodedBlockCatalogCoversTile(allocator, scaffold, catalog);

    var index = try buildRpclPacketIndex(allocator, scaffold);
    var index_moved = false;
    errdefer if (!index_moved) index.deinit();

    var stream = try buildTileRpclPacketStream(allocator, scaffold, catalog, index, bit_depth);
    var stream_moved = false;
    errdefer if (!stream_moved) stream.deinit();
    try reorderTilePacketStreamFromRpcl(
        allocator,
        &stream,
        scaffold.plan,
        scaffold.components,
        scaffold.layers,
        options.packet_order,
    );
    try validateTilePacketStream(allocator, scaffold, catalog, index, stream, bit_depth, options.packet_order);

    scaffold_moved = true;
    catalog_moved = true;
    index_moved = true;
    stream_moved = true;
    return .{
        .allocator = allocator,
        .tile = tile,
        .bit_depth = bit_depth,
        .levels = levels,
        .scaffold = scaffold,
        .catalog = catalog,
        .index = index,
        .stream = stream,
    };
}

fn buildTileRpclEncodeArtifactsFromTransformedTile(
    allocator: std.mem.Allocator,
    rct_tile: RctTile,
    levels: u8,
    options: PacketScaffoldOptions,
    style: ebcot.CodeBlockStyle,
) !TileRpclEncodeArtifacts {
    const bit_depth = rct_tile.planes.bit_depth;

    var scaffold = try buildPacketScaffold(allocator, rct_tile, levels, options);
    var scaffold_moved = false;
    errdefer if (!scaffold_moved) scaffold.deinit();

    const capture_distortions = ratesNeedDistortions(options.rate_count, scaffold.layers, style);
    var catalog = try buildEncodedBlockCatalogIsoMqInternal(
        allocator,
        scaffold,
        rct_tile,
        style,
        capture_distortions,
        options.threads,
    );
    var catalog_moved = false;
    errdefer if (!catalog_moved) catalog.deinit();
    // Rate targets are applied globally across the whole tile grid after
    // every tile is encoded (applyGridPcrdTargets); store the per-pass
    // distortions now, while the tile's RCT planes are alive.
    if (ratesNeedDistortions(options.rate_count, scaffold.layers, style)) {
        if (style.high_throughput) {
            try codeEstimatedHighThroughputSets(allocator, rct_tile, &catalog, style, scaffold.band_weights, options, scaffold.layers);
        }
        try storeCatalogPassDistortions(allocator, rct_tile, &catalog, style, scaffold.band_weights);
    }
    try validateEncodedBlockCatalogCoversTile(allocator, scaffold, catalog);

    var index = try buildRpclPacketIndex(allocator, scaffold);
    var index_moved = false;
    errdefer if (!index_moved) index.deinit();

    // The grid-wide HT allocation rebuilds every tile's packets from the
    // sets it keeps: none to build from the lossless ones meanwhile.
    const deferred_stream = style.high_throughput and ratesNeedDistortions(options.rate_count, scaffold.layers, style);
    var stream = if (deferred_stream)
        TileRpclPacketStream{ .allocator = allocator, .bytes = &.{}, .packet_lengths = &.{}, .packet_header_lengths = &.{} }
    else
        try buildTileRpclPacketStream(allocator, scaffold, catalog, index, bit_depth);
    var stream_moved = false;
    errdefer if (!stream_moved) stream.deinit();

    if (!deferred_stream) {
        try reorderTilePacketStreamFromRpcl(
            allocator,
            &stream,
            scaffold.plan,
            scaffold.components,
            scaffold.layers,
            options.packet_order,
        );
        try validateTilePacketStream(allocator, scaffold, catalog, index, stream, bit_depth, options.packet_order);
    }

    scaffold_moved = true;
    catalog_moved = true;
    index_moved = true;
    stream_moved = true;
    return .{
        .allocator = allocator,
        .tile = rct_tile.tile,
        .bit_depth = bit_depth,
        .levels = levels,
        .scaffold = scaffold,
        .catalog = catalog,
        .index = index,
        .stream = stream,
    };
}

/// Builds the one-component reversible artifact set used by the grayscale
/// codestream path. The existing RctTile carrier is retained temporarily, but
/// inactive component planes are zero-length allocations and never enter T1.
pub fn buildGrayRpclEncodeArtifactsIsoMq(
    allocator: std.mem.Allocator,
    source: image.GrayImage,
    requested_levels: u8,
    options: PacketScaffoldOptions,
    style: ebcot.CodeBlockStyle,
) !TileRpclEncodeArtifacts {
    if (source.white_is_zero) return PacketScaffoldError.InvalidPlane;
    // Borrowed one-plane carrier: the grayscale front end is the planar
    // builder's single-component special case.
    var plane_slices = [1][]u16{source.samples};
    return buildPlanarRpclEncodeArtifactsIsoMq(allocator, .{
        .allocator = allocator,
        .width = source.width,
        .height = source.height,
        .bit_depth = source.bit_depth,
        .planes = &plane_slices,
    }, requested_levels, options, style);
}

/// Bounded planar front end (F1c): 1..4 unsigned 8/16-bit component planes,
/// no inter-component transform, single tile, RPCL. Each plane gets the ISO
/// B.1.1 DC level shift and an independent reversible 5/3 DWT before the
/// shared scaffold/T1/T2 engine runs with `components = planes.len`.
pub fn buildPlanarRpclEncodeArtifactsIsoMq(
    allocator: std.mem.Allocator,
    source: color.SamplePlanes,
    requested_levels: u8,
    options: PacketScaffoldOptions,
    style: ebcot.CodeBlockStyle,
) !TileRpclEncodeArtifacts {
    return buildPlanarRpclEncodeArtifactsIsoMqInternal(
        allocator,
        source,
        requested_levels,
        options,
        style,
        false,
    );
}

/// Four-component reversible profile: MCT=1 transforms only RGB (planes
/// 0..2); the final alpha plane remains independent apart from DC shifting.
pub fn buildPlanarRctAlphaRpclEncodeArtifactsIsoMq(
    allocator: std.mem.Allocator,
    source: color.SamplePlanes,
    requested_levels: u8,
    options: PacketScaffoldOptions,
    style: ebcot.CodeBlockStyle,
) !TileRpclEncodeArtifacts {
    if (source.planes.len != 4) return PacketScaffoldError.InvalidPlane;
    return buildPlanarRpclEncodeArtifactsIsoMqInternal(
        allocator,
        source,
        requested_levels,
        options,
        style,
        true,
    );
}

fn buildPlanarRpclEncodeArtifactsIsoMqInternal(
    allocator: std.mem.Allocator,
    source: color.SamplePlanes,
    requested_levels: u8,
    options: PacketScaffoldOptions,
    style: ebcot.CodeBlockStyle,
    rct_alpha: bool,
) !TileRpclEncodeArtifacts {
    const width_u32 = std.math.cast(u32, source.width) orelse return PacketScaffoldError.InvalidPlane;
    const height_u32 = std.math.cast(u32, source.height) orelse return PacketScaffoldError.InvalidPlane;
    const grid = tile_grid.Grid.fromImageSize(source.width, source.height, width_u32, height_u32) catch
        return PacketScaffoldError.InvalidPlane;
    return buildPlanarTileRpclEncodeArtifactsIsoMqInternal(
        allocator,
        source,
        try grid.tile(0),
        requested_levels,
        options,
        style,
        rct_alpha,
    );
}

/// Planar reversible tile front end with explicit component-grid coordinates.
/// This is the origin-aware building block used by sampled multi-tile encode.
pub fn buildPlanarTileRpclEncodeArtifactsIsoMq(
    allocator: std.mem.Allocator,
    source: color.SamplePlanes,
    tile: tile_grid.Tile,
    requested_levels: u8,
    options: PacketScaffoldOptions,
    style: ebcot.CodeBlockStyle,
) !TileRpclEncodeArtifacts {
    return buildPlanarTileRpclEncodeArtifactsIsoMqInternal(
        allocator,
        source,
        tile,
        requested_levels,
        options,
        style,
        false,
    );
}

fn buildPlanarTileRpclEncodeArtifactsIsoMqInternal(
    allocator: std.mem.Allocator,
    source: color.SamplePlanes,
    tile: tile_grid.Tile,
    requested_levels: u8,
    options: PacketScaffoldOptions,
    style: ebcot.CodeBlockStyle,
    rct_alpha: bool,
) !TileRpclEncodeArtifacts {
    if (options.front_end != null) return PacketScaffoldError.InvalidPlane;
    var transformed = try forwardPlanarTile(allocator, source, tile, requested_levels, rct_alpha);
    defer transformed.deinit();
    const levels = requested_levels;

    var component_bit_depths: [color.max_components]u8 = @splat(0);
    for (0..source.planes.len) |component| {
        component_bit_depths[component] = source.componentBitDepth(component) orelse return PacketScaffoldError.InvalidPlane;
    }
    var planar_options = options;
    planar_options.components = @intCast(source.planes.len);
    planar_options.component_bit_depths = component_bit_depths;
    var artifact = try buildTileRpclEncodeArtifactsFromTransformedTile(
        allocator,
        transformed,
        levels,
        planar_options,
        style,
    );
    errdefer artifact.deinit();
    try applyGridPcrdTargets(
        allocator,
        @as([*]TileRpclEncodeArtifacts, @ptrCast(&artifact))[0..1],
        planar_options,
    );
    return artifact;
}

/// Reversible planar tile front end: the ISO B.1.1 DC level shift per plane,
/// or RCT over the first three planes of RGBA with an independent alpha, then
/// an origin-aware 5/3 DWT of every plane to the requested depth. `source`
/// holds exactly the tile's samples; the result owns its coefficient planes.
/// Shared by single-tile planar encode and the multi-tile planar front end.
pub fn forwardPlanarTile(
    allocator: std.mem.Allocator,
    source: color.SamplePlanes,
    tile: tile_grid.Tile,
    requested_levels: u8,
    rct_alpha: bool,
) !RctTile {
    if (source.width == 0 or source.height == 0) return PacketScaffoldError.InvalidPlane;
    if (source.bit_depth > 16) return PacketScaffoldError.InvalidPlane;
    if (source.planes.len == 0 or source.planes.len > color.max_components) {
        return PacketScaffoldError.InvalidPlane;
    }
    const pixels = try std.math.mul(usize, source.width, source.height);
    var component_bit_depths: [color.max_components]u8 = @splat(0);
    for (source.planes, 0..) |plane, component| {
        if (plane.len != pixels) return PacketScaffoldError.InvalidPlane;
        const component_depth = source.componentBitDepth(component) orelse return PacketScaffoldError.InvalidPlane;
        if (component_depth == 0 or component_depth > 16) return PacketScaffoldError.InvalidPlane;
        component_bit_depths[component] = component_depth;
    }
    if (rct_alpha and source.bit_depth == 0) return PacketScaffoldError.InvalidPlane;

    if (source.width != tile.rect.width() or source.height != tile.rect.height()) {
        return PacketScaffoldError.InvalidPlane;
    }

    var planes_carrier = if (rct_alpha)
        try color.forwardRctAlpha(allocator, source)
    else
        try color.RctPlanes.initWithComponentBitDepths(
            allocator,
            source.width,
            source.height,
            component_bit_depths[0..source.planes.len],
        );
    var planes_moved = false;
    errdefer if (!planes_moved) planes_carrier.deinit();

    if (!rct_alpha) {
        for (source.planes, planes_carrier.planes, 0..) |samples, coefficients, component| {
            const component_depth = source.componentBitDepth(component) orelse return PacketScaffoldError.InvalidPlane;
            const max_sample = (@as(u32, 1) << @as(u5, @intCast(component_depth))) - 1;
            const level_shift = @as(i32, 1) << @as(u5, @intCast(component_depth - 1));
            for (samples, coefficients) |sample, *coefficient| {
                if (sample > max_sample) return PacketScaffoldError.InvalidPlane;
                coefficient.* = @as(i32, sample) - level_shift;
            }
        }
    }

    var transformed = RctTile{
        .tile = tile,
        .planes = planes_carrier,
    };
    planes_moved = true;
    errdefer transformed.deinit();

    var workspace = try wavelet_int.Workspace.init(allocator, @max(source.width, source.height));
    defer workspace.deinit();
    for (transformed.planes.planes) |plane| {
        // Origin-aware forward transforms apply every requested level.
        const plane_levels = try wavelet_int.forward53WithWorkspaceOrigin(
            &workspace,
            plane,
            source.width,
            source.height,
            requested_levels,
            tile.rect.x0,
            tile.rect.y0,
        );
        if (plane_levels != requested_levels) return wavelet_int.TransformError.InvalidDimensions;
    }
    return transformed;
}

pub fn buildTileGridRpclEncodeArtifactsIsoMq(
    allocator: std.mem.Allocator,
    source: image.RgbImage,
    grid: tile_grid.Grid,
    requested_levels: u8,
    options: PacketScaffoldOptions,
    style: ebcot.CodeBlockStyle,
) !TileRpclEncodeGridArtifacts {
    if (grid.params.xsiz != source.width or grid.params.ysiz != source.height) {
        return tile_grid.TileGridError.InvalidImage;
    }
    const tile_count = std.math.cast(usize, grid.tileCount()) orelse return tile_grid.TileGridError.ImageTooLarge;
    const tiles = try allocator.alloc(TileRpclEncodeArtifacts, tile_count);
    errdefer allocator.free(tiles);

    var initialized: usize = 0;
    errdefer {
        for (tiles[0..initialized]) |*tile| tile.deinit();
    }

    var iterator = grid.iterator();
    while (try iterator.next()) |tile| {
        if (initialized >= tiles.len) return PacketScaffoldError.InvalidPacket;
        tiles[initialized] = try buildTileRpclEncodeArtifactsIsoMqDeferredRates(
            allocator,
            source,
            tile,
            requested_levels,
            options,
            style,
        );
        initialized += 1;
    }
    if (initialized != tiles.len) return PacketScaffoldError.InvalidPacket;

    try applyGridPcrdTargets(allocator, tiles, options);

    return .{
        .allocator = allocator,
        .grid = grid,
        .tiles = tiles,
    };
}

pub fn buildTileGridRpclEncodeArtifactsIsoMqParallel(
    allocator: std.mem.Allocator,
    source: image.RgbImage,
    grid: tile_grid.Grid,
    requested_levels: u8,
    options: PacketScaffoldOptions,
    style: ebcot.CodeBlockStyle,
    worker_count: usize,
) !TileRpclEncodeGridArtifacts {
    if (worker_count <= 1 or grid.tileCount() <= 1) {
        // One tile codes its blocks on the workers.
        var tile_options = options;
        if (grid.tileCount() == 1) tile_options.threads = @intCast(@min(worker_count, std.math.maxInt(u8)));
        return buildTileGridRpclEncodeArtifactsIsoMq(
            allocator,
            source,
            grid,
            requested_levels,
            tile_options,
            style,
        );
    }
    if (grid.params.xsiz != source.width or grid.params.ysiz != source.height) {
        return tile_grid.TileGridError.InvalidImage;
    }

    const tile_count = std.math.cast(usize, grid.tileCount()) orelse return tile_grid.TileGridError.ImageTooLarge;
    const active_workers = @min(worker_count, tile_count);
    const tiles = try allocator.alloc(TileRpclEncodeArtifacts, tile_count);
    errdefer allocator.free(tiles);
    const initialized = try allocator.alloc(bool, tile_count);
    defer allocator.free(initialized);
    @memset(initialized, false);
    errdefer deinitInitializedTileArtifacts(tiles, initialized);

    const tile_order = try buildTileGridWorkOrder(allocator, grid);
    defer allocator.free(tile_order);

    var next_tile = std.atomic.Value(usize).init(0);
    var failed = std.atomic.Value(bool).init(false);

    const jobs = try allocator.alloc(TileGridEncodeJob, active_workers);
    defer allocator.free(jobs);
    for (jobs) |*job| {
        job.* = .{
            .allocator = allocator,
            .source = source,
            .grid = grid,
            .tile_order = tile_order,
            .requested_levels = requested_levels,
            .options = options,
            .style = style,
            .tiles = tiles,
            .initialized = initialized,
            .next_tile = &next_tile,
            .failed = &failed,
        };
    }

    const spawn_count = active_workers - 1;
    const threads = try allocator.alloc(std.Thread, spawn_count);
    defer allocator.free(threads);
    var spawned: usize = 0;
    while (spawned < spawn_count) : (spawned += 1) {
        threads[spawned] = std.Thread.spawn(.{}, tileGridEncodeWorker, .{&jobs[spawned]}) catch |err| {
            failed.store(true, .release);
            for (threads[0..spawned]) |thread| thread.join();
            return err;
        };
    }
    tileGridEncodeWorker(&jobs[spawn_count]);
    for (threads[0..spawned]) |thread| thread.join();

    for (jobs) |job| {
        if (job.err) |err| return err;
    }
    for (initialized) |is_initialized| {
        if (!is_initialized) return PacketScaffoldError.InvalidPacket;
    }

    try applyGridPcrdTargets(allocator, tiles, options);

    return .{
        .allocator = allocator,
        .grid = grid,
        .tiles = tiles,
    };
}

pub fn buildTileGridWorkOrder(
    allocator: std.mem.Allocator,
    grid: tile_grid.Grid,
) ![]usize {
    const tile_count = std.math.cast(usize, grid.tileCount()) orelse return tile_grid.TileGridError.ImageTooLarge;
    const items = try allocator.alloc(TileWorkItem, tile_count);
    defer allocator.free(items);

    for (items, 0..) |*item, index| {
        const tile = try grid.tile(@intCast(index));
        item.* = .{
            .index = index,
            .cost = tileWorkCost(tile),
        };
    }

    std.mem.sort(TileWorkItem, items, {}, tileWorkItemGreaterThan);

    const order = try allocator.alloc(usize, tile_count);
    errdefer allocator.free(order);
    for (items, order) |item, *out_index| out_index.* = item.index;
    return order;
}

pub fn buildTilePartLayoutForGridArtifacts(
    allocator: std.mem.Allocator,
    artifacts: TileRpclEncodeGridArtifacts,
    options: TilePartLayoutOptions,
) !TilePartLayout {
    const entries = try allocator.alloc(TilePartLayoutEntry, artifacts.tiles.len);
    errdefer allocator.free(entries);

    for (artifacts.tiles, entries) |tile_artifacts, *entry| {
        if (tile_artifacts.tile.index > std.math.maxInt(u16)) return PacketScaffoldError.InvalidPacket;
        const packet_count = tile_artifacts.packetCount();
        if (packet_count == 0) return PacketScaffoldError.InvalidPacket;
        const packet_bytes = try tile_artifacts.totalPacketBytes();
        const framed_packet_bytes = try framedPacketByteCount(
            tile_artifacts.stream.packet_lengths,
            options,
        );
        const plt_bytes = if (options.plt)
            try pltBytesForTilePacketLengths(tile_artifacts.stream.packet_lengths, options)
        else
            0;
        const tile_part_payload = try std.math.add(usize, framed_packet_bytes, plt_bytes);
        const psot_usize = try std.math.add(usize, 14, tile_part_payload);
        const psot = std.math.cast(u32, psot_usize) orelse return PacketScaffoldError.InvalidPacket;

        entry.* = .{
            .tile_index = @intCast(tile_artifacts.tile.index),
            .tile_part_index = 0,
            .tile_part_count = 1,
            .packet_count = packet_count,
            .packet_bytes = packet_bytes,
            .framed_packet_bytes = framed_packet_bytes,
            .plt_bytes = plt_bytes,
            .psot = psot,
        };
    }

    return .{
        .allocator = allocator,
        .entries = entries,
    };
}

pub fn buildTilePartTlmPlan(
    allocator: std.mem.Allocator,
    layout: TilePartLayout,
) !TilePartTlmPlan {
    const entries = try allocator.alloc(TilePartTlmEntry, layout.entries.len);
    errdefer allocator.free(entries);

    for (layout.entries, entries) |layout_entry, *tlm_entry| {
        if (layout_entry.tile_part_index != 0 or layout_entry.tile_part_count != 1) {
            return PacketScaffoldError.InvalidPacket;
        }
        tlm_entry.* = .{
            .tile_index = layout_entry.tile_index,
            .psot = layout_entry.psot,
        };
    }

    var plan = TilePartTlmPlan{
        .allocator = allocator,
        .entries = entries,
    };
    _ = try plan.markerBytes();
    return plan;
}

pub fn writeTilePartTlmMarkerSegment(
    allocator: std.mem.Allocator,
    plan: TilePartTlmPlan,
) ![]u8 {
    _ = try plan.markerBytes();
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);

    var start: usize = 0;
    var segment: usize = 0;
    while (start < plan.entries.len) : (segment += 1) {
        const end = @min(plan.entries.len, start + tile_part_tlm_entries_per_segment);
        try appendU16Be(allocator, &out, @backingInt(TilePartMarker.tlm));
        const ltlm: u16 = @intCast(4 + (end - start) * tile_part_tlm_entry_bytes);
        try appendU16Be(allocator, &out, ltlm);
        try out.append(allocator, @intCast(segment));
        try out.append(allocator, tile_part_tlm_stlm_u16_u32);
        for (plan.entries[start..end]) |entry| {
            try appendU16Be(allocator, &out, entry.tile_index);
            try appendU32Be(allocator, &out, entry.psot);
        }
        start = end;
    }

    return out.toOwnedSlice(allocator);
}

pub fn buildTilePartPltPlan(
    allocator: std.mem.Allocator,
    artifacts: TileRpclEncodeGridArtifacts,
    layout: TilePartLayout,
    options: TilePartLayoutOptions,
) !TilePartPltPlan {
    if (artifacts.tiles.len != layout.entries.len) return PacketScaffoldError.InvalidPacket;
    const total_packets = try layout.totalPackets();
    const entries = try allocator.alloc(TilePartPltEntry, layout.entries.len);
    errdefer allocator.free(entries);
    const packet_lengths = try allocator.alloc(u32, total_packets);
    errdefer allocator.free(packet_lengths);

    var first_packet: usize = 0;
    for (artifacts.tiles, layout.entries, entries) |tile_artifacts, layout_entry, *entry| {
        if (layout_entry.tile_index != tile_artifacts.tile.index or
            layout_entry.packet_count != tile_artifacts.packetCount())
        {
            return PacketScaffoldError.InvalidPacket;
        }
        const packet_count = tile_artifacts.stream.packet_lengths.len;
        const end = try std.math.add(usize, first_packet, packet_count);
        if (end > packet_lengths.len) return PacketScaffoldError.InvalidPacket;
        for (tile_artifacts.stream.packet_lengths, packet_lengths[first_packet..end]) |packet_length, *out_length| {
            const framed_length = try framedPacketLength(packet_length, options);
            out_length.* = std.math.cast(u32, framed_length) orelse return PacketScaffoldError.InvalidPacket;
        }

        const marker_bytes = if (options.plt)
            try pltBytesForFramedPacketLengths(packet_lengths[first_packet..end])
        else
            0;
        if (marker_bytes != layout_entry.plt_bytes) return PacketScaffoldError.InvalidPacket;
        if (try sumPacketLengths(packet_lengths[first_packet..end]) != layout_entry.framed_packet_bytes) {
            return PacketScaffoldError.InvalidPacket;
        }

        entry.* = .{
            .tile_index = layout_entry.tile_index,
            .tile_part_index = layout_entry.tile_part_index,
            .first_packet = first_packet,
            .packet_count = packet_count,
            .marker_bytes = marker_bytes,
        };
        first_packet = end;
    }
    if (first_packet != packet_lengths.len) return PacketScaffoldError.InvalidPacket;

    return .{
        .allocator = allocator,
        .entries = entries,
        .packet_lengths = packet_lengths,
    };
}

pub fn writeTilePartPltMarkerSegmentsForEntry(
    allocator: std.mem.Allocator,
    plan: TilePartPltPlan,
    entry_index: usize,
) ![]u8 {
    const packet_lengths = try plan.packetLengthsForEntry(entry_index);
    if (packet_lengths.len == 0) return PacketScaffoldError.InvalidPacket;

    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    var marker_index: u8 = 0;
    var segment: std.ArrayList(u8) = .empty;
    defer segment.deinit(allocator);

    for (packet_lengths) |packet_length| {
        const encoded_len = pltLengthByteCount(packet_length);
        if (segment.items.len + encoded_len > 65532) {
            try flushPltMarkerSegment(allocator, &out, marker_index, segment.items);
            if (marker_index == std.math.maxInt(u8)) return PacketScaffoldError.InvalidPacket;
            marker_index += 1;
            segment.clearRetainingCapacity();
        }
        try appendPltLength(allocator, &segment, packet_length);
    }
    if (segment.items.len > 0) {
        try flushPltMarkerSegment(allocator, &out, marker_index, segment.items);
    }

    return out.toOwnedSlice(allocator);
}

pub fn writeTilePartBytesForEntry(
    allocator: std.mem.Allocator,
    artifacts: TileRpclEncodeGridArtifacts,
    layout: TilePartLayout,
    plt_plan: TilePartPltPlan,
    entry_index: usize,
    options: TilePartLayoutOptions,
) ![]u8 {
    if (artifacts.tiles.len != layout.entries.len or layout.entries.len != plt_plan.entries.len) {
        return PacketScaffoldError.InvalidPacket;
    }
    if (entry_index >= layout.entries.len) return PacketScaffoldError.InvalidPacket;

    const tile_artifacts = artifacts.tiles[entry_index];
    const layout_entry = layout.entries[entry_index];
    const plt_entry = plt_plan.entries[entry_index];
    if (layout_entry.tile_index != tile_artifacts.tile.index or
        layout_entry.tile_index != plt_entry.tile_index or
        layout_entry.tile_part_index != plt_entry.tile_part_index or
        layout_entry.tile_part_count != 1 or
        layout_entry.packet_count != tile_artifacts.packetCount())
    {
        return PacketScaffoldError.InvalidPacket;
    }
    if (layout_entry.psot < 14) return PacketScaffoldError.InvalidPacket;

    var plt_bytes: []u8 = &.{};
    if (options.plt) {
        plt_bytes = try writeTilePartPltMarkerSegmentsForEntry(allocator, plt_plan, entry_index);
        errdefer allocator.free(plt_bytes);
        if (plt_bytes.len != layout_entry.plt_bytes) return PacketScaffoldError.InvalidPacket;
    } else if (layout_entry.plt_bytes != 0) {
        return PacketScaffoldError.InvalidPacket;
    }
    defer if (options.plt) allocator.free(plt_bytes);

    var out = try std.ArrayList(u8).initCapacity(allocator, layout_entry.psot);
    errdefer out.deinit(allocator);

    try appendU16Be(allocator, &out, @backingInt(TilePartMarker.sot));
    try appendU16Be(allocator, &out, 10);
    try appendU16Be(allocator, &out, layout_entry.tile_index);
    try appendU32Be(allocator, &out, layout_entry.psot);
    try out.append(allocator, layout_entry.tile_part_index);
    try out.append(allocator, layout_entry.tile_part_count);
    try out.appendSlice(allocator, plt_bytes);
    try appendU16Be(allocator, &out, @backingInt(TilePartMarker.sod));
    try appendTilePartSodPayload(allocator, &out, tile_artifacts.stream, options);

    if (out.items.len != layout_entry.psot) return PacketScaffoldError.InvalidPacket;
    return out.toOwnedSlice(allocator);
}

pub fn writeTilePartSequenceBytes(
    allocator: std.mem.Allocator,
    artifacts: TileRpclEncodeGridArtifacts,
    layout: TilePartLayout,
    tlm_plan: ?TilePartTlmPlan,
    plt_plan: TilePartPltPlan,
    options: TilePartSequenceOptions,
) ![]u8 {
    const sequence = try buildTilePartSequence(
        allocator,
        artifacts,
        layout,
        tlm_plan,
        plt_plan,
        options,
    );
    allocator.free(sequence.tile_part_offsets);
    return sequence.bytes;
}

pub fn buildTilePartSequence(
    allocator: std.mem.Allocator,
    artifacts: TileRpclEncodeGridArtifacts,
    layout: TilePartLayout,
    tlm_plan: ?TilePartTlmPlan,
    plt_plan: TilePartPltPlan,
    options: TilePartSequenceOptions,
) !TilePartSequence {
    if (artifacts.tiles.len != layout.entries.len or layout.entries.len != plt_plan.entries.len) {
        return PacketScaffoldError.InvalidPacket;
    }
    const tile_part_offsets = try allocator.alloc(usize, layout.entries.len);
    errdefer allocator.free(tile_part_offsets);

    const tile_part_bytes = try layout.totalPsotBytes();
    const tlm_bytes = if (options.tlm) blk: {
        const plan = tlm_plan orelse return PacketScaffoldError.InvalidPacket;
        if (plan.entries.len != layout.entries.len) return PacketScaffoldError.InvalidPacket;
        break :blk try plan.markerBytes();
    } else 0;

    var out = try std.ArrayList(u8).initCapacity(
        allocator,
        try std.math.add(usize, tile_part_bytes, tlm_bytes),
    );
    errdefer out.deinit(allocator);

    if (options.tlm) {
        const plan = tlm_plan.?;
        const tlm_marker = try writeTilePartTlmMarkerSegment(allocator, plan);
        defer allocator.free(tlm_marker);
        if (tlm_marker.len != tlm_bytes) return PacketScaffoldError.InvalidPacket;
        try out.appendSlice(allocator, tlm_marker);
    }

    for (layout.entries, 0..) |entry, entry_index| {
        tile_part_offsets[entry_index] = out.items.len;
        const before = out.items.len;
        const tile_part = try writeTilePartBytesForEntry(
            allocator,
            artifacts,
            layout,
            plt_plan,
            entry_index,
            options.tile_part,
        );
        defer allocator.free(tile_part);
        if (tile_part.len != entry.psot) return PacketScaffoldError.InvalidPacket;
        try out.appendSlice(allocator, tile_part);
        if (out.items.len - before != entry.psot) return PacketScaffoldError.InvalidPacket;
    }

    if (out.items.len != tile_part_bytes + tlm_bytes) return PacketScaffoldError.InvalidPacket;
    const bytes = try out.toOwnedSlice(allocator);
    return .{
        .allocator = allocator,
        .bytes = bytes,
        .tile_part_offsets = tile_part_offsets,
        .tlm_bytes = tlm_bytes,
    };
}

pub fn buildTilePartCodestreamFragment(
    allocator: std.mem.Allocator,
    sequence: TilePartSequence,
) !TilePartCodestreamFragment {
    const bytes = try allocator.alloc(u8, try std.math.add(usize, sequence.bytes.len, 4));
    errdefer allocator.free(bytes);
    bytes[0] = @as(u8, @truncate(@backingInt(TilePartMarker.soc) >> 8));
    bytes[1] = @as(u8, @truncate(@backingInt(TilePartMarker.soc)));
    @memcpy(bytes[2..][0..sequence.bytes.len], sequence.bytes);
    const eoc_offset = bytes.len - 2;
    bytes[eoc_offset] = @as(u8, @truncate(@backingInt(TilePartMarker.eoc) >> 8));
    bytes[eoc_offset + 1] = @as(u8, @truncate(@backingInt(TilePartMarker.eoc)));

    const tile_part_offsets = try allocator.alloc(usize, sequence.tile_part_offsets.len);
    errdefer allocator.free(tile_part_offsets);
    for (sequence.tile_part_offsets, tile_part_offsets) |offset, *out_offset| {
        out_offset.* = try std.math.add(usize, offset, 2);
    }

    const fragment = TilePartCodestreamFragment{
        .allocator = allocator,
        .bytes = bytes,
        .tile_part_offsets = tile_part_offsets,
        .tile_part_sequence_offset = 2,
        .tlm_bytes = sequence.tlm_bytes,
    };
    try fragment.validate();
    try fragment.validatePltMatchesAllTileParts(allocator);
    return fragment;
}

pub fn parseTilePartCodestreamFragment(
    allocator: std.mem.Allocator,
    bytes: []const u8,
) !TilePartCodestreamFragment {
    if (bytes.len < 16) return PacketScaffoldError.InvalidPacket;
    if (readU16Be(bytes, 0) != @backingInt(TilePartMarker.soc)) return PacketScaffoldError.InvalidPacket;
    if (readU16Be(bytes, bytes.len - 2) != @backingInt(TilePartMarker.eoc)) {
        return PacketScaffoldError.InvalidPacket;
    }

    const eoc_offset = bytes.len - 2;
    var cursor: usize = 2;
    var tlm_bytes: usize = 0;
    var expected_tlm_index: u8 = 0;
    while (cursor < eoc_offset) {
        if (eoc_offset - cursor < 2) return PacketScaffoldError.InvalidPacket;
        const marker = readU16Be(bytes, cursor);
        if (marker == @backingInt(TilePartMarker.tlm)) {
            if (eoc_offset - cursor < 4) return PacketScaffoldError.InvalidPacket;
            const length = readU16Be(bytes, cursor + 2);
            if (length < 4) return PacketScaffoldError.InvalidPacket;
            const total = try std.math.add(usize, 2, @as(usize, length));
            if (eoc_offset - cursor < total) return PacketScaffoldError.InvalidPacket;
            const segment_end = cursor + total;
            if (bytes[cursor + 4] != expected_tlm_index) return PacketScaffoldError.InvalidPacket;
            expected_tlm_index +%= 1;
            if (bytes[cursor + 5] != tile_part_tlm_stlm_u16_u32) return PacketScaffoldError.InvalidPacket;
            const payload_len = segment_end - (cursor + 6);
            if (payload_len == 0 or payload_len % tile_part_tlm_entry_bytes != 0) {
                return PacketScaffoldError.InvalidPacket;
            }
            cursor += total;
            tlm_bytes = try std.math.add(usize, tlm_bytes, total);
            continue;
        }
        break;
    }

    var offsets: std.ArrayList(usize) = .empty;
    errdefer offsets.deinit(allocator);
    while (cursor < eoc_offset) {
        if (eoc_offset - cursor < 12) return PacketScaffoldError.InvalidPacket;
        if (readU16Be(bytes, cursor) != @backingInt(TilePartMarker.sot)) {
            return PacketScaffoldError.InvalidPacket;
        }
        if (readU16Be(bytes, cursor + 2) != 10) return PacketScaffoldError.InvalidPacket;
        const psot = readU32Be(bytes, cursor + 6);
        if (psot < 14) return PacketScaffoldError.InvalidPacket;
        const tile_part_end = try std.math.add(usize, cursor, @as(usize, @intCast(psot)));
        if (tile_part_end > eoc_offset) return PacketScaffoldError.InvalidPacket;
        try validateTilePartContainsSod(bytes[cursor..tile_part_end]);
        try offsets.append(allocator, cursor);
        cursor = tile_part_end;
    }
    if (cursor != eoc_offset or offsets.items.len == 0) return PacketScaffoldError.InvalidPacket;

    const owned_offsets = try offsets.toOwnedSlice(allocator);
    errdefer allocator.free(owned_offsets);
    const owned_bytes = try allocator.dupe(u8, bytes);
    errdefer allocator.free(owned_bytes);

    const fragment = TilePartCodestreamFragment{
        .allocator = allocator,
        .bytes = owned_bytes,
        .tile_part_offsets = owned_offsets,
        .tile_part_sequence_offset = 2,
        .tlm_bytes = tlm_bytes,
    };
    try fragment.validate();
    if (fragment.tlm_bytes > 0) try fragment.validateTlmMatchesTileParts(allocator);
    try fragment.validatePltMatchesAllTileParts(allocator);
    return fragment;
}

pub fn parseTilePartTlmEntries(
    allocator: std.mem.Allocator,
    tlm_bytes: []const u8,
) ![]ParsedTilePartTlmEntry {
    var entries: std.ArrayList(ParsedTilePartTlmEntry) = .empty;
    errdefer entries.deinit(allocator);

    var cursor: usize = 0;
    var expected_marker_index: u8 = 0;
    while (cursor < tlm_bytes.len) {
        if (tlm_bytes.len - cursor < 6) return PacketScaffoldError.InvalidPacket;
        if (readU16Be(tlm_bytes, cursor) != @backingInt(TilePartMarker.tlm)) {
            return PacketScaffoldError.InvalidPacket;
        }
        const ltlm = readU16Be(tlm_bytes, cursor + 2);
        if (ltlm < 4) return PacketScaffoldError.InvalidPacket;
        const segment_end = try std.math.add(usize, cursor, try std.math.add(usize, 2, @as(usize, ltlm)));
        if (segment_end > tlm_bytes.len) return PacketScaffoldError.InvalidPacket;
        if (tlm_bytes[cursor + 4] != expected_marker_index) return PacketScaffoldError.InvalidPacket;
        expected_marker_index +%= 1;
        if (tlm_bytes[cursor + 5] != tile_part_tlm_stlm_u16_u32) {
            return PacketScaffoldError.InvalidPacket;
        }

        const payload_start = cursor + 6;
        const payload_len = segment_end - payload_start;
        if (payload_len == 0 or payload_len % tile_part_tlm_entry_bytes != 0) {
            return PacketScaffoldError.InvalidPacket;
        }
        var entry_cursor = payload_start;
        while (entry_cursor < segment_end) : (entry_cursor += tile_part_tlm_entry_bytes) {
            try entries.append(allocator, .{
                .tile_index = readU16Be(tlm_bytes, entry_cursor),
                .psot = readU32Be(tlm_bytes, entry_cursor + 2),
            });
        }

        cursor = segment_end;
    }

    return entries.toOwnedSlice(allocator);
}

pub fn parseTilePartPltLengthsFromBytes(
    allocator: std.mem.Allocator,
    tile_part: []const u8,
) ![]u32 {
    if (tile_part.len < 14) return PacketScaffoldError.InvalidPacket;

    var lengths: std.ArrayList(u32) = .empty;
    errdefer lengths.deinit(allocator);

    var cursor: usize = 12;
    var expected_marker_index: u8 = 0;
    while (cursor < tile_part.len) {
        if (tile_part.len - cursor < 2) return PacketScaffoldError.InvalidPacket;
        const marker = readU16Be(tile_part, cursor);
        if (marker == @backingInt(TilePartMarker.sod)) {
            if (lengths.items.len == 0) return PacketScaffoldError.InvalidPacket;
            return lengths.toOwnedSlice(allocator);
        }
        if (marker != @backingInt(TilePartMarker.plt)) return PacketScaffoldError.InvalidPacket;
        if (tile_part.len - cursor < 5) return PacketScaffoldError.InvalidPacket;

        const lplt = readU16Be(tile_part, cursor + 2);
        if (lplt < 3) return PacketScaffoldError.InvalidPacket;
        const segment_end = try std.math.add(usize, cursor, try std.math.add(usize, 2, @as(usize, lplt)));
        if (segment_end > tile_part.len) return PacketScaffoldError.InvalidPacket;
        if (tile_part[cursor + 4] != expected_marker_index) return PacketScaffoldError.InvalidPacket;
        expected_marker_index +%= 1;

        try appendParsedPltLengths(allocator, &lengths, tile_part[cursor + 5 .. segment_end]);
        cursor = segment_end;
    }

    return PacketScaffoldError.InvalidPacket;
}

fn appendParsedPltLengths(
    allocator: std.mem.Allocator,
    lengths: *std.ArrayList(u32),
    payload: []const u8,
) !void {
    var value: u64 = 0;
    var pending = false;
    for (payload) |byte| {
        value = (value << 7) | @as(u64, byte & 0x7f);
        pending = true;
        if ((byte & 0x80) == 0) {
            if (value == 0 or value > std.math.maxInt(u32)) return PacketScaffoldError.InvalidPacket;
            try lengths.append(allocator, @intCast(value));
            value = 0;
            pending = false;
        }
    }
    if (pending) return PacketScaffoldError.InvalidPacket;
}

pub fn validateTilePartCodestreamFragmentMatchesGridArtifacts(
    allocator: std.mem.Allocator,
    fragment: TilePartCodestreamFragment,
    artifacts: TileRpclEncodeGridArtifacts,
    options: TilePartLayoutOptions,
) !void {
    if (!options.plt) return PacketScaffoldError.InvalidPacket;
    if (fragment.tile_part_offsets.len != artifacts.tiles.len) return PacketScaffoldError.InvalidPacket;

    for (artifacts.tiles, 0..) |tile_artifacts, tile_part_index| {
        const tile_part = try fragment.tilePartSlice(tile_part_index);
        if (tile_part.len < 14) return PacketScaffoldError.InvalidPacket;
        if (readU16Be(tile_part, 4) != tile_artifacts.tile.index) return PacketScaffoldError.InvalidPacket;
        if (tile_part[10] != 0 or tile_part[11] != 1) return PacketScaffoldError.InvalidPacket;

        const packet_spans = try fragment.parseTilePartPacketSpans(allocator, tile_part_index);
        defer allocator.free(packet_spans);
        if (packet_spans.len != tile_artifacts.stream.packet_lengths.len) return PacketScaffoldError.InvalidPacket;

        var stream_cursor: usize = 0;
        if (tile_artifacts.stream.packet_header_lengths.len != packet_spans.len) return PacketScaffoldError.InvalidPacket;
        for (packet_spans, tile_artifacts.stream.packet_lengths, tile_artifacts.stream.packet_header_lengths, 0..) |span, packet_length, header_length, packet_index| {
            if (span.length != try framedPacketLength(packet_length, options)) return PacketScaffoldError.InvalidPacket;
            const framed_packet = try fragment.tilePartPacketPayloadSlice(tile_part_index, span);
            try validateFramedPacketMatchesStreamForTilePart(
                framed_packet,
                tile_artifacts.stream.bytes,
                &stream_cursor,
                packet_length,
                header_length,
                packet_index,
                options,
            );
        }
        if (stream_cursor != tile_artifacts.stream.bytes.len) return PacketScaffoldError.InvalidPacket;
    }
}

pub fn validateTilePartCodestreamFragmentT2Readback(
    allocator: std.mem.Allocator,
    fragment: TilePartCodestreamFragment,
    artifacts: TileRpclEncodeGridArtifacts,
    options: TilePartLayoutOptions,
) !void {
    if (!options.plt) return PacketScaffoldError.InvalidPacket;
    if (fragment.tile_part_offsets.len != artifacts.tiles.len) return PacketScaffoldError.InvalidPacket;

    for (artifacts.tiles, 0..) |tile_artifacts, tile_part_index| {
        const stream = try extractTileRpclPacketStreamFromFragmentTilePart(
            allocator,
            fragment,
            tile_part_index,
            tile_artifacts.stream.packet_header_lengths,
            options,
        );
        var owned_stream = stream;
        defer owned_stream.deinit();

        validateTileRpclPacketStream(
            allocator,
            tile_artifacts.scaffold,
            tile_artifacts.catalog,
            tile_artifacts.index,
            owned_stream,
            tile_artifacts.bit_depth,
        ) catch |err| switch (err) {
            error.OutOfMemory => return err,
            else => return PacketScaffoldError.InvalidPacket,
        };
    }
}

pub fn extractTileRpclPacketStreamFromFragmentTilePart(
    allocator: std.mem.Allocator,
    fragment: TilePartCodestreamFragment,
    tile_part_index: usize,
    expected_header_lengths: []const u32,
    options: TilePartLayoutOptions,
) !TileRpclPacketStream {
    if (!options.plt) return PacketScaffoldError.InvalidPacket;

    const packet_spans = try fragment.parseTilePartPacketSpans(allocator, tile_part_index);
    defer allocator.free(packet_spans);
    if (packet_spans.len != expected_header_lengths.len) return PacketScaffoldError.InvalidPacket;

    var bytes: std.ArrayList(u8) = .empty;
    errdefer bytes.deinit(allocator);
    var packet_lengths: std.ArrayList(u32) = .empty;
    errdefer packet_lengths.deinit(allocator);
    var packet_header_lengths: std.ArrayList(u32) = .empty;
    errdefer packet_header_lengths.deinit(allocator);

    for (packet_spans, expected_header_lengths, 0..) |span, expected_header_length, packet_index| {
        const framed_packet = try fragment.tilePartPacketPayloadSlice(tile_part_index, span);
        const before = bytes.items.len;
        try appendRawPacketFromFramedTilePart(allocator, &bytes, framed_packet, expected_header_length, packet_index, options);
        const raw_length = bytes.items.len - before;
        if (raw_length == 0 or raw_length > std.math.maxInt(u32)) return PacketScaffoldError.InvalidPacket;
        if (expected_header_length == 0 or expected_header_length > raw_length) return PacketScaffoldError.InvalidPacket;
        try packet_lengths.append(allocator, @intCast(raw_length));
        try packet_header_lengths.append(allocator, expected_header_length);
    }

    const owned_bytes = try bytes.toOwnedSlice(allocator);
    errdefer allocator.free(owned_bytes);
    const owned_packet_lengths = try packet_lengths.toOwnedSlice(allocator);
    errdefer allocator.free(owned_packet_lengths);
    const owned_packet_header_lengths = try packet_header_lengths.toOwnedSlice(allocator);
    errdefer allocator.free(owned_packet_header_lengths);

    return .{
        .allocator = allocator,
        .bytes = owned_bytes,
        .packet_lengths = owned_packet_lengths,
        .packet_header_lengths = owned_packet_header_lengths,
    };
}

fn appendRawPacketFromFramedTilePart(
    allocator: std.mem.Allocator,
    out: *std.ArrayList(u8),
    framed_packet: []const u8,
    header_length: usize,
    packet_index: usize,
    options: TilePartLayoutOptions,
) !void {
    var cursor: usize = 0;
    if (options.sop) {
        if (framed_packet.len - cursor < 6) return PacketScaffoldError.InvalidPacket;
        if (readU16Be(framed_packet, cursor) != @backingInt(TilePartMarker.sop)) return PacketScaffoldError.InvalidPacket;
        if (readU16Be(framed_packet, cursor + 2) != 4) return PacketScaffoldError.InvalidPacket;
        if (readU16Be(framed_packet, cursor + 4) != @as(u16, @intCast(packet_index & 0xffff))) {
            return PacketScaffoldError.InvalidPacket;
        }
        cursor += 6;
    }

    if (header_length == 0) return PacketScaffoldError.InvalidPacket;
    const header_end = try std.math.add(usize, cursor, header_length);
    if (header_end > framed_packet.len) return PacketScaffoldError.InvalidPacket;
    try out.appendSlice(allocator, framed_packet[cursor..header_end]);
    cursor = header_end;
    if (options.eph) {
        if (framed_packet.len - cursor < 2) return PacketScaffoldError.InvalidPacket;
        if (readU16Be(framed_packet, cursor) != @backingInt(TilePartMarker.eph)) return PacketScaffoldError.InvalidPacket;
        cursor += 2;
    }
    try out.appendSlice(allocator, framed_packet[cursor..]);
}

fn validateFramedPacketMatchesStreamForTilePart(
    framed_packet: []const u8,
    stream_bytes: []const u8,
    stream_cursor: *usize,
    packet_length: u32,
    header_length: u32,
    packet_index: usize,
    options: TilePartLayoutOptions,
) !void {
    var cursor: usize = 0;
    if (options.sop) {
        if (framed_packet.len - cursor < 6) return PacketScaffoldError.InvalidPacket;
        if (readU16Be(framed_packet, cursor) != @backingInt(TilePartMarker.sop)) return PacketScaffoldError.InvalidPacket;
        if (readU16Be(framed_packet, cursor + 2) != 4) return PacketScaffoldError.InvalidPacket;
        if (readU16Be(framed_packet, cursor + 4) != @as(u16, @intCast(packet_index & 0xffff))) {
            return PacketScaffoldError.InvalidPacket;
        }
        cursor += 6;
    }

    const raw_packet_length = @as(usize, @intCast(packet_length));
    const raw_header_length = @as(usize, @intCast(header_length));
    if (raw_header_length == 0 or raw_header_length > raw_packet_length) return PacketScaffoldError.InvalidPacket;
    const raw_packet_end = try std.math.add(usize, stream_cursor.*, raw_packet_length);
    if (raw_packet_end > stream_bytes.len) return PacketScaffoldError.InvalidPacket;
    const raw_header_end = stream_cursor.* + raw_header_length;

    // Header, then EPH when signalled, then body.
    const framed_header_end = try std.math.add(usize, cursor, raw_header_length);
    if (framed_header_end > framed_packet.len) return PacketScaffoldError.InvalidPacket;
    if (!std.mem.eql(u8, stream_bytes[stream_cursor.*..raw_header_end], framed_packet[cursor..framed_header_end])) {
        return PacketScaffoldError.InvalidPacket;
    }
    cursor = framed_header_end;
    if (options.eph) {
        if (framed_packet.len - cursor < 2) return PacketScaffoldError.InvalidPacket;
        if (readU16Be(framed_packet, cursor) != @backingInt(TilePartMarker.eph)) return PacketScaffoldError.InvalidPacket;
        cursor += 2;
    }
    const body_length = raw_packet_length - raw_header_length;
    const framed_body_end = try std.math.add(usize, cursor, body_length);
    if (framed_body_end != framed_packet.len) return PacketScaffoldError.InvalidPacket;
    if (!std.mem.eql(u8, stream_bytes[raw_header_end..raw_packet_end], framed_packet[cursor..framed_body_end])) {
        return PacketScaffoldError.InvalidPacket;
    }
    stream_cursor.* = raw_packet_end;
}

pub fn buildRpclPacketIndex(
    allocator: std.mem.Allocator,
    scaffold: PacketScaffold,
) !RpclPacketIndex {
    const packet_count = std.math.cast(usize, scaffold.plan.packets) orelse return PacketScaffoldError.InvalidPacket;
    const entries = try allocator.alloc(RpclPacketIndexEntry, packet_count);
    errdefer allocator.free(entries);

    var block_indexes: std.ArrayList(usize) = .empty;
    errdefer block_indexes.deinit(allocator);

    var initialized: usize = 0;
    var iterator = try packet_plan.RpclIterator.init(scaffold.plan, scaffold.components, scaffold.layers);
    while (iterator.next()) |packet| {
        if (initialized >= entries.len or packet.sequence != initialized) return PacketScaffoldError.InvalidPacket;
        const selected = try t2.collectRpclCodeBlockIndexes(
            allocator,
            scaffold.plan,
            packet,
            scaffold.levels,
            scaffold.bands,
            scaffold.blocks,
        );
        defer allocator.free(selected);

        const first_index = block_indexes.items.len;
        try block_indexes.appendSlice(allocator, selected);
        entries[initialized] = .{
            .packet = packet,
            .first_index = first_index,
            .index_count = selected.len,
        };
        initialized += 1;
    }
    if (initialized != entries.len) return PacketScaffoldError.InvalidPacket;

    const owned_indexes = try block_indexes.toOwnedSlice(allocator);
    errdefer allocator.free(owned_indexes);

    return .{
        .allocator = allocator,
        .entries = entries,
        .block_indexes = owned_indexes,
    };
}

pub fn validateTileRpclPacketStream(
    allocator: std.mem.Allocator,
    scaffold: PacketScaffold,
    catalog: EncodedBlockCatalog,
    index: RpclPacketIndex,
    stream: TileRpclPacketStream,
    bit_depth: u8,
) !void {
    try validateTilePacketStream(allocator, scaffold, catalog, index, stream, bit_depth, .rpcl);
}

pub fn validateTilePacketStream(
    allocator: std.mem.Allocator,
    scaffold: PacketScaffold,
    catalog: EncodedBlockCatalog,
    index: RpclPacketIndex,
    stream: TileRpclPacketStream,
    bit_depth: u8,
    packet_order: PacketOrder,
) !void {
    if (catalog.tile.index != scaffold.tile.index) return PacketScaffoldError.InvalidComponentBlock;
    if (catalog.component_block_count != scaffold.blocks.len) return PacketScaffoldError.InvalidComponentBlock;
    const packet_count = std.math.cast(usize, scaffold.plan.packets) orelse return PacketScaffoldError.InvalidPacket;
    if (index.entries.len != packet_count or
        stream.packet_lengths.len != packet_count or
        stream.packet_header_lengths.len != packet_count)
    {
        return PacketScaffoldError.InvalidPacket;
    }
    if (stream.bytes.len != try stream.totalPacketBytes()) return PacketScaffoldError.InvalidPacket;

    var active_storage: [max_rpcl_packet_band_groups]TilePacketReaderBandGroup = undefined;
    var active_count: usize = 0;
    defer deinitTilePacketReaderGroups(active_storage[0..active_count], allocator);

    const sequence = try buildPacketOrderSequence(allocator, packet_order, scaffold.plan, scaffold.components, scaffold.layers);
    defer allocator.free(sequence);
    if (sequence.len != packet_count) return PacketScaffoldError.InvalidPacket;

    if ((packet_order == .lrcp or packet_order == .rlcp) and scaffold.layers > 1) {
        return validateTilePacketStreamStateful(
            allocator,
            scaffold,
            catalog,
            index,
            stream,
            bit_depth,
            sequence,
        );
    }

    var packet_offset: usize = 0;
    for (sequence, 0..) |packet, packet_index| {
        const rpcl_sequence = packet_plan.rpclSequenceForPacket(scaffold.plan, scaffold.components, scaffold.layers, packet) catch
            return PacketScaffoldError.InvalidPacket;
        const rpcl_slot = std.math.cast(usize, rpcl_sequence) orelse return PacketScaffoldError.InvalidPacket;
        if (rpcl_slot >= index.entries.len) return PacketScaffoldError.InvalidPacket;
        const packet_length: usize = stream.packet_lengths[packet_index];
        const packet_end = try std.math.add(usize, packet_offset, packet_length);
        if (packet_end > stream.bytes.len) return PacketScaffoldError.InvalidPacket;

        if (packet.layer == 0) {
            if (active_count != 0) return PacketScaffoldError.InvalidPacket;
            var groups = try index.bandGroupsForPacket(allocator, scaffold, rpcl_sequence);
            defer groups.deinit();
            if (groups.groups.len > active_storage.len) return PacketScaffoldError.InvalidPacket;
            while (active_count < groups.groups.len) : (active_count += 1) {
                active_storage[active_count] = try initTilePacketReaderBandGroup(
                    allocator,
                    groups,
                    scaffold,
                    catalog,
                    active_count,
                    bit_depth,
                );
            }
        }

        try validateTileRpclPacketForGroups(
            active_storage[0..active_count],
            packet,
            stream.bytes[packet_offset..packet_end],
            stream.packet_header_lengths[packet_index],
        );
        packet_offset = packet_end;

        if (packet.layer + 1 == scaffold.layers) {
            deinitTilePacketReaderGroups(active_storage[0..active_count], allocator);
            active_count = 0;
        }
    }
    if (packet_offset != stream.bytes.len or active_count != 0) {
        return PacketScaffoldError.InvalidPacket;
    }
}

fn validateTilePacketStreamStateful(
    allocator: std.mem.Allocator,
    scaffold: PacketScaffold,
    catalog: EncodedBlockCatalog,
    index: RpclPacketIndex,
    stream: TileRpclPacketStream,
    bit_depth: u8,
    sequence: []const packet_plan.Packet,
) !void {
    var states = try TilePacketReaderStateSlots.init(allocator, scaffold, catalog, index, bit_depth);
    defer states.deinit();

    var packet_offset: usize = 0;
    for (sequence, 0..) |packet, packet_index| {
        const packet_length: usize = stream.packet_lengths[packet_index];
        const packet_end = try std.math.add(usize, packet_offset, packet_length);
        if (packet_end > stream.bytes.len) return PacketScaffoldError.InvalidPacket;

        const groups = try states.groupsFor(packet);
        try validateTileRpclPacketForGroups(
            groups,
            packet,
            stream.bytes[packet_offset..packet_end],
            stream.packet_header_lengths[packet_index],
        );
        try states.advance(packet);
        packet_offset = packet_end;
    }
    if (packet_offset != stream.bytes.len) return PacketScaffoldError.InvalidPacket;
    try states.validateComplete();
}

fn buildPacketOrderSequence(
    allocator: std.mem.Allocator,
    packet_order: PacketOrder,
    plan: packet_plan.Plan,
    components: u16,
    layers: u16,
) ![]packet_plan.Packet {
    switch (packet_order) {
        .pcrl => return packet_plan.positionOrderedPackets(allocator, plan, components, layers, .pcrl) catch |err| switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            else => PacketScaffoldError.InvalidPacket,
        },
        .cprl => return packet_plan.positionOrderedPackets(allocator, plan, components, layers, .cprl) catch |err| switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            else => PacketScaffoldError.InvalidPacket,
        },
        .rpcl, .lrcp, .rlcp => {},
    }

    const packet_count = std.math.cast(usize, plan.packets) orelse return PacketScaffoldError.InvalidPacket;
    const sequence = try allocator.alloc(packet_plan.Packet, packet_count);
    errdefer allocator.free(sequence);

    var count: usize = 0;
    switch (packet_order) {
        .rpcl => {
            var iterator = try packet_plan.RpclIterator.init(plan, components, layers);
            while (iterator.next()) |packet| {
                if (count >= sequence.len) return PacketScaffoldError.InvalidPacket;
                sequence[count] = packet;
                count += 1;
            }
        },
        .lrcp => {
            var iterator = try packet_plan.LrcpIterator.init(plan, components, layers);
            while (iterator.next()) |packet| {
                if (count >= sequence.len) return PacketScaffoldError.InvalidPacket;
                sequence[count] = packet;
                count += 1;
            }
        },
        .rlcp => {
            var iterator = try packet_plan.RlcpIterator.init(plan, components, layers);
            while (iterator.next()) |packet| {
                if (count >= sequence.len) return PacketScaffoldError.InvalidPacket;
                sequence[count] = packet;
                count += 1;
            }
        },
        .pcrl, .cprl => unreachable,
    }
    if (count != sequence.len) return PacketScaffoldError.InvalidPacket;
    return sequence;
}

fn reorderTilePacketStreamFromRpcl(
    allocator: std.mem.Allocator,
    stream: *TileRpclPacketStream,
    plan: packet_plan.Plan,
    components: u16,
    layers: u16,
    packet_order: PacketOrder,
) !void {
    if (packet_order == .rpcl) return;
    const packet_count = std.math.cast(usize, plan.packets) orelse return PacketScaffoldError.InvalidPacket;
    if (stream.packet_lengths.len != packet_count or
        stream.packet_header_lengths.len != packet_count)
    {
        return PacketScaffoldError.InvalidPacket;
    }

    const offsets = try allocator.alloc(usize, packet_count + 1);
    defer allocator.free(offsets);
    offsets[0] = 0;
    for (stream.packet_lengths, 0..) |packet_length, index| {
        offsets[index + 1] = try std.math.add(usize, offsets[index], packet_length);
    }
    if (offsets[packet_count] != stream.bytes.len) return PacketScaffoldError.InvalidPacket;

    const lengths = try allocator.alloc(u32, packet_count);
    errdefer allocator.free(lengths);
    const header_lengths = try allocator.alloc(u32, packet_count);
    errdefer allocator.free(header_lengths);
    const bytes = try allocator.alloc(u8, stream.bytes.len);
    errdefer allocator.free(bytes);

    const sequence = try buildPacketOrderSequence(allocator, packet_order, plan, components, layers);
    defer allocator.free(sequence);

    var out_offset: usize = 0;
    for (sequence, 0..) |packet, out_index| {
        const source_sequence = packet_plan.rpclSequenceForPacket(plan, components, layers, packet) catch
            return PacketScaffoldError.InvalidPacket;
        const source = std.math.cast(usize, source_sequence) orelse return PacketScaffoldError.InvalidPacket;
        if (source >= packet_count) return PacketScaffoldError.InvalidPacket;
        const source_length: usize = stream.packet_lengths[source];
        const source_end = try std.math.add(usize, offsets[source], source_length);
        if (source_end > stream.bytes.len) return PacketScaffoldError.InvalidPacket;
        lengths[out_index] = stream.packet_lengths[source];
        header_lengths[out_index] = stream.packet_header_lengths[source];
        @memcpy(bytes[out_offset..][0..source_length], stream.bytes[offsets[source]..source_end]);
        out_offset += source_length;
    }
    if (out_offset != bytes.len) return PacketScaffoldError.InvalidPacket;

    stream.deinit();
    stream.* = .{
        .allocator = allocator,
        .bytes = bytes,
        .packet_lengths = lengths,
        .packet_header_lengths = header_lengths,
    };
}

pub fn buildTileRpclPacketStream(
    allocator: std.mem.Allocator,
    scaffold: PacketScaffold,
    catalog: EncodedBlockCatalog,
    index: RpclPacketIndex,
    bit_depth: u8,
) !TileRpclPacketStream {
    if (catalog.tile.index != scaffold.tile.index) return PacketScaffoldError.InvalidComponentBlock;
    if (catalog.component_block_count != scaffold.blocks.len) return PacketScaffoldError.InvalidComponentBlock;
    const packet_count = std.math.cast(usize, scaffold.plan.packets) orelse return PacketScaffoldError.InvalidPacket;
    if (index.entries.len != packet_count) return PacketScaffoldError.InvalidPacket;

    var bytes: std.ArrayList(u8) = .empty;
    errdefer bytes.deinit(allocator);
    var packet_lengths: std.ArrayList(u32) = .empty;
    errdefer packet_lengths.deinit(allocator);
    var packet_header_lengths: std.ArrayList(u32) = .empty;
    errdefer packet_header_lengths.deinit(allocator);

    var active_storage: [max_rpcl_packet_band_groups]TilePacketWriterBandGroup = undefined;
    var active_count: usize = 0;
    defer deinitTilePacketWriterGroups(active_storage[0..active_count], allocator);

    var iterator = try packet_plan.RpclIterator.init(scaffold.plan, scaffold.components, scaffold.layers);
    var emitted_packets: usize = 0;
    while (iterator.next()) |packet| {
        if (packet.layer == 0) {
            if (active_count != 0) return PacketScaffoldError.InvalidPacket;
            var groups = try index.bandGroupsForPacket(allocator, scaffold, packet.sequence);
            defer groups.deinit();
            if (groups.groups.len > active_storage.len) return PacketScaffoldError.InvalidPacket;
            while (active_count < groups.groups.len) : (active_count += 1) {
                const encoded = try groups.encodedLayerBlocksForGroup(
                    allocator,
                    scaffold,
                    catalog,
                    active_count,
                    bit_depth,
                );
                var encoded_moved = false;
                errdefer if (!encoded_moved) allocator.free(encoded);

                var writer_state = try t2.PrecinctPacketWriterState.initForEncodedBlocks(allocator, encoded);
                var writer_moved = false;
                errdefer if (!writer_moved) writer_state.deinit();

                active_storage[active_count] = .{
                    .encoded = encoded,
                    .writer_state = writer_state,
                };
                encoded_moved = true;
                writer_moved = true;
            }
        }

        const written = try appendTileRpclPacketForGroups(
            allocator,
            &bytes,
            active_storage[0..active_count],
            packet,
        );
        try appendPacketLength(allocator, &packet_lengths, written.packet_length());
        try appendPacketLength(allocator, &packet_header_lengths, written.header_length);
        emitted_packets += 1;

        if (packet.layer + 1 == scaffold.layers) {
            deinitTilePacketWriterGroups(active_storage[0..active_count], allocator);
            active_count = 0;
        }
    }
    if (emitted_packets != index.entries.len or active_count != 0) return PacketScaffoldError.InvalidPacket;

    const owned_bytes = try bytes.toOwnedSlice(allocator);
    errdefer allocator.free(owned_bytes);
    const owned_lengths = try packet_lengths.toOwnedSlice(allocator);
    errdefer allocator.free(owned_lengths);
    const owned_header_lengths = try packet_header_lengths.toOwnedSlice(allocator);
    errdefer allocator.free(owned_header_lengths);

    return .{
        .allocator = allocator,
        .bytes = owned_bytes,
        .packet_lengths = owned_lengths,
        .packet_header_lengths = owned_header_lengths,
    };
}

fn initTilePacketReaderBandGroup(
    allocator: std.mem.Allocator,
    groups: RpclPacketBandGroups,
    scaffold: PacketScaffold,
    catalog: EncodedBlockCatalog,
    group_index: usize,
    bit_depth: u8,
) !TilePacketReaderBandGroup {
    const encoded = try groups.encodedLayerBlocksForGroup(
        allocator,
        scaffold,
        catalog,
        group_index,
        bit_depth,
    );
    var encoded_moved = false;
    errdefer if (!encoded_moved) allocator.free(encoded);

    const locations = try allocator.alloc(t2.PacketBlockLocation, encoded.len);
    var locations_moved = false;
    errdefer if (!locations_moved) allocator.free(locations);

    const decoded = try allocator.alloc(t2.DecodedPacketBlock, encoded.len);
    var decoded_moved = false;
    errdefer if (!decoded_moved) allocator.free(decoded);
    const segment_storage = try allocator.alloc(u64, try std.math.mul(usize, encoded.len, t2.max_block_segments));
    errdefer if (!decoded_moved) allocator.free(segment_storage);
    t2.bindSegmentLengths(decoded, segment_storage);

    const payloads = try allocator.alloc(?[]const u8, encoded.len);
    var payloads_moved = false;
    errdefer if (!payloads_moved) allocator.free(payloads);

    var max_zero_bitplanes: u8 = 0;
    var leaves_x: usize = 0;
    var leaves_y: usize = 0;
    for (encoded, locations) |block, *location| {
        location.* = block.location;
        leaves_x = @max(leaves_x, block.location.leaf_x + 1);
        leaves_y = @max(leaves_y, block.location.leaf_y + 1);
        max_zero_bitplanes = @max(max_zero_bitplanes, try t2.zeroBitPlaneCount(block.nominal_bitplanes, block.encoded_bitplanes));
    }
    const leaf_count = try std.math.mul(usize, leaves_x, leaves_y);
    if (leaf_count != encoded.len) return PacketScaffoldError.InvalidPacket;

    var reader_state = try t2.PrecinctPacketReaderState.initWithLayerCount(
        allocator,
        leaves_x,
        leaves_y,
        encoded.len,
        scaffold.layers,
    );
    var reader_moved = false;
    errdefer if (!reader_moved) reader_state.deinit();
    if (encoded.len != 0 and encoded[0].high_throughput) {
        // HT blocks segment their contributions by HT segments.
        for (reader_state.states) |*state| state.length_state.high_throughput = true;
    } else {
        reader_state.terminate_all = try encodedLayerBlocksUseTerminateAll(encoded);
        reader_state.bypass = try encodedLayerBlocksUseBypass(encoded);
    }

    encoded_moved = true;
    locations_moved = true;
    decoded_moved = true;
    payloads_moved = true;
    reader_moved = true;
    return .{
        .encoded = encoded,
        .reader_state = reader_state,
        .locations = locations,
        .decoded = decoded,
        .segment_storage = segment_storage,
        .payloads = payloads,
        .max_zero_bitplanes = max_zero_bitplanes,
    };
}

/// Blocks carry explicit codeword segments under TERMALL (one pass each) and
/// under BYPASS without TERMALL (a leading MQ run, then two-pass raw and
/// one-pass MQ segments, ISO D.6). A block of several single-pass segments
/// can only be TERMALL, and a multi-pass segment can only be BYPASS; a block
/// holding one single-pass segment segments the same way under both and says
/// nothing. Blocks that disagree are malformed.
fn encodedLayerBlocksUseTerminateAll(encoded: []const t2.EncodedLayerBlock) !bool {
    var terminate_all: ?bool = null;
    for (encoded) |block| {
        if (block.segments.len == 0) continue;
        var multi_pass_segment = false;
        for (block.segments) |segment| {
            if (segment.pass_count == 0) return PacketScaffoldError.InvalidPacket;
            if (segment.pass_count != 1) multi_pass_segment = true;
        }
        const vote: ?bool = if (multi_pass_segment)
            false
        else if (block.segments.len > 1)
            true
        else
            null;
        if (vote) |value| {
            if (multi_pass_segment and !block.bypass) return PacketScaffoldError.InvalidPacket;
            if (terminate_all) |expected| {
                if (expected != value) return PacketScaffoldError.InvalidPacket;
            } else {
                terminate_all = value;
            }
        } else if (terminate_all == null and !block.bypass) {
            // A lone single-pass segment without BYPASS is TERMALL.
            terminate_all = true;
        }
    }
    return terminate_all orelse false;
}

fn encodedLayerBlocksUseBypass(encoded: []const t2.EncodedLayerBlock) !bool {
    var bypass: ?bool = null;
    for (encoded) |block| {
        if (block.segments.len == 0) continue;
        if (bypass) |expected| {
            if (block.bypass != expected) return PacketScaffoldError.InvalidPacket;
        } else {
            bypass = block.bypass;
        }
    }
    return bypass orelse false;
}

fn validateTileRpclPacketForGroups(
    groups: []TilePacketReaderBandGroup,
    packet: packet_plan.Packet,
    packet_bytes: []const u8,
    expected_header_length: u32,
) !void {
    var reader = t2.PacketHeaderReader.init(packet_bytes);
    const packet_included = try reader.readBit();
    var expected_included = false;
    for (groups) |*group| {
        for (group.encoded) |encoded| {
            const contribution = try encodedLayerContribution(encoded, @intCast(packet.layer));
            expected_included = expected_included or contribution.included;
        }
    }
    if (packet_included != expected_included) return PacketScaffoldError.InvalidPacket;

    if (packet_included) {
        for (groups) |*group| {
            try t2.readPrecinctPacketHeaderBody(
                &reader,
                &group.reader_state.inclusion,
                &group.reader_state.zero_bitplanes,
                group.reader_state.states,
                packet.layer,
                group.locations,
                group.max_zero_bitplanes,
                group.reader_state.bypass,
                group.reader_state.terminate_all,
                group.decoded,
            );
        }
    }
    try reader.byteAlign();

    const header_length = reader.bytesConsumed();
    if (header_length != expected_header_length or header_length > packet_bytes.len) {
        return PacketScaffoldError.InvalidPacket;
    }

    var payload_cursor = header_length;
    var included_blocks: usize = 0;
    const layer_index: usize = @intCast(packet.layer);
    if (packet_included) {
        for (groups) |*group| {
            for (group.decoded, group.payloads, group.encoded) |decoded, *payload_slot, encoded| {
                payload_slot.* = null;
                const expected = try encodedLayerContribution(encoded, layer_index);
                if (decoded.included != expected.included) return PacketScaffoldError.InvalidPacket;
                if (!decoded.included) continue;

                if (decoded.pass_count != expected.pass_count or
                    decoded.byte_length != expected.byte_length)
                {
                    return PacketScaffoldError.InvalidPacket;
                }

                const payload_length = std.math.cast(usize, decoded.byte_length) orelse return PacketScaffoldError.InvalidPacket;
                const payload_end = try std.math.add(usize, payload_cursor, payload_length);
                if (payload_end > packet_bytes.len) return PacketScaffoldError.InvalidPacket;
                const actual_payload = packet_bytes[payload_cursor..payload_end];
                const expected_payload = try encodedLayerPayload(encoded, layer_index);
                if (!std.mem.eql(u8, actual_payload, expected_payload)) return PacketScaffoldError.InvalidPacket;
                payload_slot.* = actual_payload;
                payload_cursor = payload_end;
                included_blocks += 1;
            }
        }
    }
    if ((included_blocks > 0) != packet_included) return PacketScaffoldError.InvalidPacket;
    if (payload_cursor != packet_bytes.len) return PacketScaffoldError.InvalidPacket;
}

fn appendTileRpclPacketForGroups(
    allocator: std.mem.Allocator,
    out: *std.ArrayList(u8),
    groups: []TilePacketWriterBandGroup,
    packet: packet_plan.Packet,
) !t2.WrittenPacket {
    var prepared_storage: [max_rpcl_packet_band_groups]PreparedTilePacketGroup = undefined;
    const prepared = prepared_storage[0..groups.len];
    var initialized: usize = 0;
    defer {
        for (prepared[0..initialized]) |*group| group.deinit(allocator);
    }

    var packet_included = false;
    var payload_length: usize = 0;
    var included_blocks: usize = 0;
    for (groups, 0..) |*group, group_index| {
        prepared[group_index] = try prepareTileRpclPacketGroup(allocator, group, packet.layer);
        initialized += 1;
        packet_included = packet_included or t2.packetBlocksIncluded(prepared[group_index].packet_blocks);
        for (prepared[group_index].packet_blocks) |packet_block| {
            if (!packet_block.included) continue;
            payload_length = try std.math.add(usize, payload_length, packet_block.byte_length);
            included_blocks += 1;
        }
    }

    const header_offset = out.items.len;
    var writer = t2.PacketHeaderWriter.init(allocator, out);
    try writer.writeBit(packet_included);
    if (packet_included) {
        for (groups, prepared[0..initialized]) |*group, prepared_group| {
            try t2.writePrecinctPacketHeaderBody(
                &writer,
                &group.writer_state.inclusion,
                &group.writer_state.zero_bitplanes,
                group.writer_state.states,
                packet.layer,
                prepared_group.packet_blocks,
            );
        }
    }
    try writer.finish();

    const header_length = out.items.len - header_offset;
    const payload_offset = out.items.len;
    if (packet_included) {
        const layer_index: usize = @intCast(packet.layer);
        for (groups, prepared[0..initialized]) |group, prepared_group| {
            for (prepared_group.packet_blocks, group.encoded) |packet_block, encoded| {
                if (!packet_block.included) continue;
                const payload = try encodedLayerPayload(encoded, layer_index);
                if (payload.len != packet_block.byte_length) return PacketScaffoldError.InvalidPacket;
                try out.appendSlice(allocator, payload);
            }
        }
    }

    return .{
        .header_offset = header_offset,
        .header_length = header_length,
        .payload_offset = payload_offset,
        .payload_length = payload_length,
        .included_blocks = included_blocks,
    };
}

fn prepareTileRpclPacketGroup(
    allocator: std.mem.Allocator,
    group: *TilePacketWriterBandGroup,
    layer: u16,
) !PreparedTilePacketGroup {
    const layer_index: usize = @intCast(layer);
    const packet_blocks = try allocator.alloc(t2.PacketBlock, group.encoded.len);
    errdefer allocator.free(packet_blocks);

    for (group.encoded, 0..) |encoded, block_index| {
        const layer_block = try t2.layerPacketBlockFor(encoded, layer_index);
        if (layer_block.previous.cumulative_passes != group.writer_state.states[block_index].cumulative_passes or
            layer_block.previous.cumulative_bytes != group.writer_state.states[block_index].cumulative_bytes)
        {
            return PacketScaffoldError.InvalidPacket;
        }

        packet_blocks[block_index] = try t2.packetBlockForLayer(
            layer_block.location,
            layer_block.nominal_bitplanes,
            layer_block.encoded_bitplanes,
            layer_block.previous,
            layer_block.current,
        );
        if (layer_block.segments.len > 0 and packet_blocks[block_index].included) {
            var segment_passes: u16 = 0;
            var segment_bytes: u64 = 0;
            for (layer_block.segments) |segment| {
                segment_passes = std.math.add(u16, segment_passes, segment.pass_count) catch
                    return PacketScaffoldError.InvalidPacket;
                segment_bytes = std.math.add(u64, segment_bytes, segment.byte_length) catch
                    return PacketScaffoldError.InvalidPacket;
            }
            if (segment_passes != packet_blocks[block_index].pass_count or
                segment_bytes != packet_blocks[block_index].byte_length)
            {
                return PacketScaffoldError.InvalidPacket;
            }
            packet_blocks[block_index].segments = layer_block.segments;
        }

        const payload = try t2.layerPayloadSlice(layer_block.payload, layer_block.previous, layer_block.current);
        if (packet_blocks[block_index].included) {
            if (payload.len != packet_blocks[block_index].byte_length) return PacketScaffoldError.InvalidPacket;
        } else if (payload.len != 0) {
            return PacketScaffoldError.InvalidPacket;
        }
    }

    return .{ .packet_blocks = packet_blocks };
}

fn encodedLayerPayload(encoded: t2.EncodedLayerBlock, layer_index: usize) ![]const u8 {
    const previous = try encodedLayerPreviousTruncation(encoded, layer_index);
    if (layer_index >= encoded.layers.len) return PacketScaffoldError.InvalidPacket;
    return t2.layerPayloadSlice(encoded.payload, previous, encoded.layers[layer_index]);
}

fn encodedLayerContribution(encoded: t2.EncodedLayerBlock, layer_index: usize) !t2.LayerContribution {
    const previous = try encodedLayerPreviousTruncation(encoded, layer_index);
    if (layer_index >= encoded.layers.len) return PacketScaffoldError.InvalidPacket;
    return t2.layerContribution(previous, encoded.layers[layer_index]);
}

fn encodedLayerPreviousTruncation(encoded: t2.EncodedLayerBlock, layer_index: usize) !t2.LayerTruncation {
    if (layer_index >= encoded.layers.len) return PacketScaffoldError.InvalidPacket;
    return if (layer_index == 0)
        .{ .cumulative_passes = 0, .cumulative_bytes = 0 }
    else
        encoded.layers[layer_index - 1];
}

fn appendPacketLength(
    allocator: std.mem.Allocator,
    out: *std.ArrayList(u32),
    length: usize,
) !void {
    const value = std.math.cast(u32, length) orelse return PacketScaffoldError.InvalidPacket;
    try out.append(allocator, value);
}

fn deinitTilePacketWriterGroups(groups: []TilePacketWriterBandGroup, allocator: std.mem.Allocator) void {
    for (groups) |*group| group.deinit(allocator);
}

fn deinitTilePacketReaderGroups(groups: []TilePacketReaderBandGroup, allocator: std.mem.Allocator) void {
    for (groups) |*group| group.deinit(allocator);
}

fn tileGridEncodeWorker(job: *TileGridEncodeJob) void {
    while (!job.failed.load(.acquire)) {
        const order_index = job.next_tile.fetchAdd(1, .monotonic);
        if (order_index >= job.tile_order.len) return;
        const tile_index = job.tile_order[order_index];

        const tile = job.grid.tile(tile_index) catch |err| {
            recordTileGridEncodeError(job, err);
            return;
        };
        const artifacts = buildTileRpclEncodeArtifactsIsoMqDeferredRates(
            job.allocator,
            job.source,
            tile,
            job.requested_levels,
            job.options,
            job.style,
        ) catch |err| {
            recordTileGridEncodeError(job, err);
            return;
        };
        job.tiles[tile_index] = artifacts;
        job.initialized[tile_index] = true;
    }
}

fn recordTileGridEncodeError(job: *TileGridEncodeJob, err: anyerror) void {
    job.err = err;
    job.failed.store(true, .release);
}

fn deinitInitializedTileArtifacts(tiles: []TileRpclEncodeArtifacts, initialized: []const bool) void {
    for (tiles, initialized) |*tile, is_initialized| {
        if (is_initialized) tile.deinit();
    }
}

fn computeLayerTruncations(
    allocator: std.mem.Allocator,
    segment: ebcot.CodeBlockSegment,
    layer_count: u16,
) ![]t2.LayerTruncation {
    if (layer_count == 0 or layer_count > rate_alloc.max_layers) return PacketScaffoldError.InvalidLayer;

    const count: usize = @intCast(layer_count);
    var requested: [rate_alloc.max_layers]rate_alloc.Truncation = undefined;
    try rate_alloc.allocateEven(requested[0..count], .{
        .pass_count = segment.pass_count,
        .byte_length = segment.byte_length,
    });

    const layers = try allocator.alloc(t2.LayerTruncation, count);
    errdefer allocator.free(layers);

    var previous = t2.LayerTruncation{ .cumulative_passes = 0, .cumulative_bytes = 0 };
    for (requested[0..count], 0..) |layer, index| {
        const is_final = index == count - 1;
        layers[index] = try normalizedLayerTruncation(segment, layer.cumulative_passes, previous, is_final);
        previous = layers[index];
    }
    return layers;
}

/// One code-block worker of `buildWideTileRpclEncodeArtifacts`: codes blocks
/// by index from a shared counter and keeps, when rate targets are set, each
/// block's band-weighted per-pass distortion reductions for the global PCRD
/// (`applyGridPcrdTargets`), which then replaces the provisional layers.
const WideBlockWorker = struct {
    allocator: std.mem.Allocator,
    planes: []const []const i64,
    width: usize,
    style: ebcot.CodeBlockStyle,
    options: PacketScaffoldOptions,
    layers: u16,
    jobs: []const ComponentBlock,
    blocks: []EncodedComponentBlock,
    coded: []bool,
    next_block: *std.atomic.Value(usize),
    result: anyerror!void = {},

    fn run(self: *WideBlockWorker) void {
        // One symbol scratch per worker, reused for every block it codes.
        var scratch = ebcot.BlockScratch.init(self.allocator);
        defer scratch.deinit();
        while (true) {
            const index = self.next_block.fetchAdd(1, .monotonic);
            if (index >= self.jobs.len) return;
            self.blocks[index] = self.code(self.jobs[index], &scratch) catch |err| {
                self.result = err;
                // Stop the other workers at their next block.
                self.next_block.store(self.jobs.len, .monotonic);
                return;
            };
            self.coded[index] = true;
        }
    }

    fn code(self: *WideBlockWorker, job: ComponentBlock, scratch: *ebcot.BlockScratch) !EncodedComponentBlock {
        const allocator = self.allocator;
        const options = self.options;
        var actual_style = self.style;
        actual_style.band_kind = job.band.kind;
        if (actual_style.high_throughput) {
            const segment = if (ratesNeedDistortions(options.rate_count, self.layers, actual_style)) blk: {
                const sets_segment = try ebcot.encodeCodeBlockSegmentHighThroughputWideSets(scratch, self.planes[job.component], self.width, job.rect, actual_style.vertical_causal);
                if (sets_segment.ht_sets) |sets| {
                    const weight = pcrdBandWeight(job.band);
                    for (sets.sets) |*set| {
                        for (&set.distortion) |*value| value.* *= weight;
                    }
                }
                break :blk sets_segment;
            } else try ebcot.encodeCodeBlockSegmentHighThroughputWide(scratch, self.planes[job.component], self.width, job.rect);
            var encoded = EncodedComponentBlock{ .job = job, .segment = segment };
            errdefer encoded.deinit(allocator);
            encoded.layers = try computeLayerTruncations(allocator, encoded.segment, self.layers);
            return encoded;
        }
        const view = ebcot.encodeBlockScratchWideWithStyle(
            scratch,
            self.planes[job.component],
            self.width,
            job.rect,
            actual_style,
        ) catch |err| switch (err) {
            // More bitplanes than Part 1 can signal.
            ebcot.EbcotError.InvalidBlock => return PacketScaffoldError.InvalidLayer,
            else => return err,
        };
        const segment = try ebcot.encodeBlockViewSegmentIsoMq(allocator, view, actual_style);
        var encoded = EncodedComponentBlock{ .job = job, .segment = segment, .bypass = actual_style.bypass };
        errdefer encoded.deinit(allocator);
        const capture_distortions = ratesNeedDistortions(options.rate_count, options.layers, self.style);
        if (capture_distortions and segment.pass_count > 0) {
            // From the symbols just coded, not a second generation.
            var distortions: [164]f64 = undefined;
            const pass_count = ebcot.passDistortionsFromView(
                view,
                self.planes[job.component],
                self.width,
                job.rect,
                distortions[0..],
            ) catch return PacketScaffoldError.InvalidLayer;
            if (pass_count != segment.pass_count) return PacketScaffoldError.InvalidLayer;
            const weight = pcrdBandWeight(job.band);
            const stored = try allocator.alloc(f64, pass_count);
            for (stored, distortions[0..pass_count]) |*out, value| out.* = value * weight;
            encoded.pass_distortions = stored;
        }
        encoded.layers = if (options.roi_shift != 0 and self.layers > 1 and options.rate_count == 0)
            try computeRoiLayerTruncations(allocator, encoded.segment, self.layers, options.roi_shift)
        else
            try computeLayerTruncations(allocator, encoded.segment, self.layers);
        return encoded;
    }
};

/// Layers for a Maxshift ROI block: the first ends after the passes of the
/// bitplanes at or above `roi_shift` (3k - 2 passes for k such bitplanes,
/// none for a background-only block), the others split the remaining passes
/// evenly.
fn computeRoiLayerTruncations(
    allocator: std.mem.Allocator,
    segment: ebcot.CodeBlockSegment,
    layer_count: u16,
    roi_shift: u8,
) ![]t2.LayerTruncation {
    if (layer_count < 2 or layer_count > rate_alloc.max_layers) return PacketScaffoldError.InvalidLayer;
    const roi_bitplanes: u16 = if (segment.bitplanes > roi_shift) segment.bitplanes - roi_shift else 0;
    const roi_passes: u16 = if (roi_bitplanes == 0) 0 else @min(segment.pass_count, 3 * roi_bitplanes - 2);
    const later_layers: u32 = layer_count - 1;

    const layers = try allocator.alloc(t2.LayerTruncation, layer_count);
    errdefer allocator.free(layers);
    // The first layer must hold every ROI pass, so its end rounds up to the
    // next truncation point, and to the whole block when that is where it
    // falls.
    layers[0] = try roiFirstLayerTruncation(segment, roi_passes);
    var previous = layers[0];
    for (layers[1..], 1..) |*layer, index| {
        const requested: u16 = previous.cumulative_passes + @as(u16, @intCast(std.math.divCeil(
            u32,
            @as(u32, segment.pass_count - layers[0].cumulative_passes) * @as(u32, @intCast(index)),
            later_layers,
        ) catch unreachable));
        layer.* = if (previous.cumulative_passes == segment.pass_count)
            previous
        else
            try normalizedLayerTruncation(segment, @max(requested, layers[0].cumulative_passes), previous, index + 1 == layers.len);
        previous = layer.*;
    }
    return layers;
}

/// The shortest truncation of `segment` that holds its first `passes`
/// passes: a pass boundary of a continuous codeword, the end of the
/// terminated segment containing that pass, or the whole block.
fn roiFirstLayerTruncation(segment: ebcot.CodeBlockSegment, passes: u16) !t2.LayerTruncation {
    const whole = t2.LayerTruncation{ .cumulative_passes = segment.pass_count, .cumulative_bytes = segment.byte_length };
    if (passes == 0) return .{ .cumulative_passes = 0, .cumulative_bytes = 0 };
    if (passes >= segment.pass_count) return whole;
    if (segment.segments) |spans| {
        var cumulative_passes: u16 = 0;
        var cumulative_bytes: u64 = 0;
        for (spans) |span| {
            cumulative_passes += span.pass_count;
            cumulative_bytes += span.byte_length;
            if (cumulative_passes >= passes) {
                if (cumulative_bytes >= segment.byte_length) return whole;
                return .{ .cumulative_passes = cumulative_passes, .cumulative_bytes = cumulative_bytes };
            }
        }
        return whole;
    }
    // A continuous codeword's pass boundary is its truncation length, the
    // shortest prefix that decodes the passes before it (never ending on
    // 0xFF).
    const point = try segment.truncationPointForPasses(passes);
    if (point.cumulative_bytes >= segment.byte_length) return whole;
    return .{ .cumulative_passes = point.cumulative_passes, .cumulative_bytes = point.cumulative_bytes };
}

fn normalizedLayerTruncation(
    segment: ebcot.CodeBlockSegment,
    requested_passes: u16,
    previous: t2.LayerTruncation,
    is_final: bool,
) !t2.LayerTruncation {
    if (is_final) {
        return .{
            .cumulative_passes = segment.pass_count,
            .cumulative_bytes = segment.byte_length,
        };
    }

    if (segment.segments) |segments| {
        var cumulative_passes: u16 = 0;
        var cumulative_bytes: u64 = 0;
        var best = previous;
        for (segments) |span| {
            cumulative_passes = std.math.add(u16, cumulative_passes, span.pass_count) catch
                return PacketScaffoldError.InvalidLayer;
            cumulative_bytes = std.math.add(u64, cumulative_bytes, span.byte_length) catch
                return PacketScaffoldError.InvalidLayer;
            if (cumulative_passes > requested_passes) break;
            if (cumulative_passes > previous.cumulative_passes and
                cumulative_bytes > previous.cumulative_bytes and
                cumulative_bytes < segment.byte_length)
            {
                best = .{
                    .cumulative_passes = cumulative_passes,
                    .cumulative_bytes = cumulative_bytes,
                };
            }
        }
        return best;
    }

    var passes = @min(requested_passes, segment.pass_count);
    while (passes > previous.cumulative_passes) {
        const truncation = try segment.truncationPointForPasses(passes);
        if (truncation.cumulative_bytes > previous.cumulative_bytes and
            truncation.cumulative_bytes < segment.byte_length)
        {
            return .{
                .cumulative_passes = truncation.cumulative_passes,
                .cumulative_bytes = truncation.cumulative_bytes,
            };
        }
        passes -= 1;
    }

    return previous;
}
