//! Decoded code-blocks kept between the requests on an opened codestream.
//!
//! A request that decodes a window of an image decodes whole code-blocks:
//! those under the window and around it, and at every coarser resolution the
//! ones a much larger area shares. The next request nearby needs most of
//! them again, and Tier-1 is most of what such a request costs. This keeps
//! the samples Tier-1 produced, by the code-block and the passes it decoded,
//! in memory of a fixed size taken once.
//!
//! The memory is cut into shards, each a ring of bytes written in order and
//! a table of what lies where. A block's samples stay until the writer
//! comes round to them: nothing is freed and nothing moves, and whether an
//! entry still stands is read off its position. A block is kept in the
//! narrowest of one, two and four bytes a sample that holds all its
//! samples, which for most blocks of an 8-bit image is one or two: memory
//! not written before costs a page fault for every 4 KiB of it, and that is
//! most of what keeping a block costs. Every shard has a lock held for one
//! copy of a block, so requests on several threads share the cache.

const std = @import("std");

/// The largest code-block (ISO/IEC 15444-1 Table A.18: xcb + ycb <= 12).
pub const max_block_samples = 4096;

/// What a decoded block is the decode of. Two decodes with equal keys read
/// the same bytes with the same decoder and give the same samples.
pub const Key = struct {
    tile: u32,
    /// The code-block's index among those of its tile-component.
    block: u32,
    /// The length of the block's payload: the bytes of the passes below.
    bytes: u32,
    component: u16,
    /// The coding passes decoded.
    passes: u16,
    /// The size Tier-1 decodes.
    width: u16,
    height: u16,
    /// The decoder, where one differs from another in what it may give.
    kind: u8,

    pub fn samples(self: Key) usize {
        return @as(usize, self.width) * self.height;
    }

    fn hash(self: Key) u64 {
        var h: u64 = (@as(u64, self.tile) << 32) | self.block;
        h ^= (@as(u64, self.component) << 48) | (@as(u64, self.passes) << 32) | (@as(u64, self.kind) << 24);
        h ^= @as(u64, self.bytes) *% 0x9e37_79b9_7f4a_7c15;
        // The finalizer of MurmurHash3: every input bit reaches every output bit.
        h ^= h >> 33;
        h *%= 0xff51_afd7_ed55_8ccd;
        h ^= h >> 33;
        h *%= 0xc4ce_b9fe_1a85_ec53;
        h ^= h >> 33;
        return h;
    }
};

pub const Counts = struct {
    /// Blocks asked for and found.
    hits: u64 = 0,
    /// Blocks asked for and not found.
    misses: u64 = 0,
    /// Blocks kept.
    stores: u64 = 0,
    /// The bytes the kept blocks took, those since written over too.
    stored_bytes: u64 = 0,
};

pub const Cache = struct {
    allocator: std.mem.Allocator,
    bytes: []u8,
    entries: []align(std.heap.page_size_min) Entry,
    cleared: []bool,
    shards: []Shard,

    const ways = 4;
    const most_shards = 16;
    /// The fewest bytes a shard's ring holds: a few of the largest blocks.
    const least_ring_bytes = 4 * max_block_samples * @sizeOf(i32);
    /// An entry of the table per this many bytes of the ring.
    const bytes_per_entry = 512;
    /// The entries of the table cleared together: a page of memory.
    const page_entries = std.heap.page_size_min / @sizeOf(Entry);
    /// The sample types a block is kept in, by `Entry.shift`.
    const Stored = [_]type{ i8, i16, i32 };

    const Entry = struct {
        /// Where the block starts, counted in bytes the shard has written
        /// since it was made.
        position: u64 = 0,
        tile: u32 = 0,
        block: u32 = 0,
        bytes: u32 = 0,
        component: u16 = 0,
        passes: u16 = 0,
        width: u16 = 0,
        height: u16 = 0,
        kind: u8 = 0,
        /// A sample takes `1 << shift` bytes. `empty`: no block.
        shift: u8 = empty,

        const empty = 0xff;

        fn of(key: Key, position: u64, shift: u8) Entry {
            return .{
                .position = position,
                .tile = key.tile,
                .block = key.block,
                .bytes = key.bytes,
                .component = key.component,
                .passes = key.passes,
                .width = key.width,
                .height = key.height,
                .kind = key.kind,
                .shift = shift,
            };
        }

        fn names(self: Entry, key: Key) bool {
            return self.tile == key.tile and self.block == key.block and self.bytes == key.bytes and
                self.component == key.component and self.passes == key.passes and
                self.width == key.width and self.height == key.height and self.kind == key.kind;
        }

        fn len(self: Entry) usize {
            return (@as(usize, self.width) * self.height) << @intCast(self.shift);
        }
    };

    const Shard = struct {
        locked: std.atomic.Value(bool) align(std.atomic.cache_line) = std.atomic.Value(bool).init(false),
        ring: []u8,
        /// `ways` entries a set; a key's set is its hash's. Undefined
        /// where `cleared` does not say otherwise.
        table: []Entry,
        /// Per `page_entries` of the table, whether they were cleared: the
        /// first block kept among them clears them. A table cleared whole
        /// when the cache is made would cost as much as a small request
        /// takes, in page faults, before anything is kept.
        cleared: []bool,
        written: u64 = 0,
        counts: Counts = .{},

        fn lock(self: *Shard) void {
            var spins: u32 = 0;
            while (self.locked.swap(true, .acquire)) {
                spins += 1;
                if (spins < 64) std.atomic.spinLoopHint() else std.Thread.yield() catch {};
            }
        }

        fn unlock(self: *Shard) void {
            self.locked.store(false, .release);
        }

        /// Whether the writer has not come round to the entry's bytes.
        fn stands(self: *const Shard, entry: Entry) bool {
            return entry.shift != Entry.empty and self.written - entry.position <= self.ring.len;
        }

        /// Where the key's set starts in the table.
        fn setStart(self: *const Shard, hash: u64) usize {
            const sets = self.table.len / ways;
            return @as(usize, @intCast((hash >> 20) % sets)) * ways;
        }

        fn find(self: *Shard, key: Key, hash: u64) ?Entry {
            const start = self.setStart(hash);
            if (!self.cleared[start / page_entries]) return null;
            for (self.table[start..][0..ways]) |entry| {
                if (self.stands(entry) and entry.names(key)) return entry;
            }
            return null;
        }

        /// Room for `len` bytes at the writer, which no block wraps.
        fn take(self: *Shard, len: usize) u64 {
            const offset: usize = @intCast(self.written % self.ring.len);
            if (offset + len > self.ring.len) self.written += self.ring.len - offset;
            const position = self.written;
            self.written += len;
            return position;
        }

        /// Records the block just written: over an entry that no longer
        /// stands, else over the set's oldest.
        fn record(self: *Shard, hash: u64, entry: Entry) void {
            const start = self.setStart(hash);
            const page = start / page_entries;
            if (!self.cleared[page]) {
                const first = page * page_entries;
                @memset(self.table[first..@min(self.table.len, first + page_entries)], .{});
                self.cleared[page] = true;
            }
            const entries = self.table[start..][0..ways];
            var chosen: *Entry = &entries[0];
            for (entries) |*candidate| {
                if (!self.stands(candidate.*)) {
                    chosen = candidate;
                    break;
                }
                if (candidate.position < chosen.position) chosen = candidate;
            }
            chosen.* = entry;
            self.counts.stores += 1;
            self.counts.stored_bytes += entry.len();
        }
    };

    /// A cache in `budget` bytes of memory, or null when that holds too
    /// little to be one. All of it is taken here, and none of it written;
    /// reads and writes allocate nothing.
    pub fn create(allocator: std.mem.Allocator, budget: usize) !?*Cache {
        // The table and the shards are paid for out of the same budget.
        // A flag for a page of entries is less than a byte in 60 KiB.
        const fixed = @sizeOf(Cache) + most_shards * (@sizeOf(Shard) + 1) + budget / (60 << 10);
        if (budget <= fixed) return null;
        const entry_budget = (budget - fixed) / (bytes_per_entry + @sizeOf(Entry));
        const ring_total = entry_budget * bytes_per_entry;
        if (ring_total < least_ring_bytes) return null;
        const shard_count = @min(most_shards, ring_total / least_ring_bytes);
        const ring_bytes = ring_total / shard_count;
        // Whole pages of entries where there are that many, so that the
        // entries cleared together lie in one page of memory.
        const wanted_entries = ring_bytes / bytes_per_entry;
        const shard_entries = if (wanted_entries >= page_entries)
            wanted_entries / page_entries * page_entries
        else
            @max(ways, wanted_entries / ways * ways);
        const shard_pages = (shard_entries + page_entries - 1) / page_entries;

        const self = try allocator.create(Cache);
        errdefer allocator.destroy(self);
        const bytes = try allocator.alloc(u8, ring_bytes * shard_count);
        errdefer allocator.free(bytes);
        const entries = try allocator.alignedAlloc(Entry, .fromByteUnits(std.heap.page_size_min), shard_entries * shard_count);
        errdefer allocator.free(entries);
        const cleared = try allocator.alloc(bool, shard_pages * shard_count);
        errdefer allocator.free(cleared);
        @memset(cleared, false);
        const shards = try allocator.alloc(Shard, shard_count);
        for (shards, 0..) |*shard, index| {
            shard.* = .{
                .ring = bytes[index * ring_bytes ..][0..ring_bytes],
                .table = entries[index * shard_entries ..][0..shard_entries],
                .cleared = cleared[index * shard_pages ..][0..shard_pages],
            };
        }
        self.* = .{ .allocator = allocator, .bytes = bytes, .entries = entries, .cleared = cleared, .shards = shards };
        return self;
    }

    pub fn destroy(self: *Cache) void {
        const allocator = self.allocator;
        allocator.free(self.shards);
        allocator.free(self.cleared);
        allocator.free(self.entries);
        allocator.free(self.bytes);
        allocator.destroy(self);
    }

    /// The memory the cache holds.
    pub fn heldBytes(self: *const Cache) usize {
        return @sizeOf(Cache) + self.bytes.len + self.entries.len * @sizeOf(Entry) + self.cleared.len +
            self.shards.len * @sizeOf(Shard);
    }

    /// The bytes of samples the cache has room for.
    pub fn capacity(self: *const Cache) usize {
        return self.bytes.len;
    }

    pub fn counts(self: *Cache) Counts {
        var total = Counts{};
        for (self.shards) |*shard| {
            shard.lock();
            defer shard.unlock();
            total.hits += shard.counts.hits;
            total.misses += shard.counts.misses;
            total.stores += shard.counts.stores;
            total.stored_bytes += shard.counts.stored_bytes;
        }
        return total;
    }

    /// Forgets every block. The counts stay.
    pub fn clear(self: *Cache) void {
        for (self.shards) |*shard| {
            shard.lock();
            defer shard.unlock();
            @memset(shard.cleared, false);
        }
    }

    fn shardOf(self: *Cache, hash: u64) *Shard {
        return &self.shards[@intCast(hash % self.shards.len)];
    }

    /// Copies, of the block `key` names, the `width` by `height` samples
    /// from (`x`, `y`) of it into `dest`, rows `stride` apart. False, with
    /// `dest` untouched, when the cache does not hold the block.
    pub fn read(
        self: *Cache,
        key: Key,
        comptime Sample: type,
        dest: []Sample,
        stride: usize,
        x: usize,
        y: usize,
        width: usize,
        height: usize,
    ) bool {
        std.debug.assert(x + width <= key.width and y + height <= key.height);
        std.debug.assert(height == 0 or dest.len >= (height - 1) * stride + width);
        const hash = key.hash();
        const shard = self.shardOf(hash);
        shard.lock();
        defer shard.unlock();
        const entry = shard.find(key, hash) orelse {
            shard.counts.misses += 1;
            return false;
        };
        shard.counts.hits += 1;
        const held = shard.ring[@intCast(entry.position % shard.ring.len)..][0..entry.len()];
        inline for (Stored, 0..) |Kept, shift| {
            if (entry.shift == shift) {
                const block = std.mem.bytesAsSlice(Kept, held);
                for (0..height) |row| {
                    widen(Sample, Kept, dest[row * stride ..][0..width], block[(y + row) * key.width + x ..][0..width]);
                }
            }
        }
        return true;
    }

    /// Keeps the block `key` names: its `key.width` by `key.height` samples,
    /// in `source` rows `stride` apart. A block already held, one a ring has
    /// no room for, and one with a sample that does not fit in 32 bits are
    /// left out.
    pub fn write(self: *Cache, key: Key, comptime Sample: type, source: []const Sample, stride: usize) void {
        const count = key.samples();
        if (count == 0) return;
        std.debug.assert(source.len >= (@as(usize, key.height) - 1) * stride + key.width);
        var used: UsedBits(Sample) = 0;
        for (0..key.height) |row| used |= usedBits(Sample, source[row * stride ..][0..key.width]);
        const shift: u8 = inline for (Stored, 0..) |Kept, shift| {
            if (used <= std.math.maxInt(Kept)) break shift;
        } else return;
        const len = count << @intCast(shift);
        const hash = key.hash();
        const shard = self.shardOf(hash);
        if (len > shard.ring.len) return;
        shard.lock();
        defer shard.unlock();
        if (shard.find(key, hash) != null) return;
        const position = shard.take(len);
        const held = shard.ring[@intCast(position % shard.ring.len)..][0..len];
        inline for (Stored, 0..) |Kept, kept_shift| {
            if (shift == kept_shift) {
                const block = std.mem.bytesAsSlice(Kept, held);
                for (0..key.height) |row| {
                    narrow(Kept, Sample, block[row * key.width ..][0..key.width], source[row * stride ..][0..key.width]);
                }
            }
        }
        shard.record(hash, Entry.of(key, position, shift));
    }
};

/// The samples at a time the loops below take.
const lanes = 16;

fn UsedBits(comptime Sample: type) type {
    return @Int(.unsigned, @bitSizeOf(Sample));
}

/// Every sample's bits below its sign, with the bits that repeat the sign
/// cleared: the samples fit in a type that has a bit more than these.
fn usedBits(comptime Sample: type, row: []const Sample) UsedBits(Sample) {
    const Bits = UsedBits(Sample);
    const sign = @bitSizeOf(Sample) - 1;
    var gathered: @Vector(lanes, Bits) = @splat(0);
    var at: usize = 0;
    while (at + lanes <= row.len) : (at += lanes) {
        const samples: @Vector(lanes, Sample) = row[at..][0..lanes].*;
        gathered |= @bitCast(samples ^ (samples >> @splat(sign)));
    }
    var used = @reduce(.Or, gathered);
    for (row[at..]) |sample| used |= @bitCast(sample ^ (sample >> sign));
    return used;
}

/// `row` into `kept`, whose type its samples fit in.
fn narrow(comptime Kept: type, comptime Sample: type, kept: []align(1) Kept, row: []const Sample) void {
    var at: usize = 0;
    while (at + lanes <= row.len) : (at += lanes) {
        const samples: @Vector(lanes, Sample) = row[at..][0..lanes].*;
        kept[at..][0..lanes].* = @as(@Vector(lanes, Kept), @truncate(samples));
    }
    for (kept[at..], row[at..]) |*sample, value| sample.* = @truncate(value);
}

fn widen(comptime Sample: type, comptime Kept: type, row: []Sample, kept: []align(1) const Kept) void {
    var at: usize = 0;
    while (at + lanes <= row.len) : (at += lanes) {
        const samples: @Vector(lanes, Kept) = kept[at..][0..lanes].*;
        row[at..][0..lanes].* = @as(@Vector(lanes, Sample), samples);
    }
    for (row[at..], kept[at..]) |*sample, value| sample.* = value;
}

fn testKey(tile: u32, block: u32, width: u16, height: u16) Key {
    return .{ .tile = tile, .block = block, .bytes = 100 + block, .component = 0, .passes = 7, .width = width, .height = height, .kind = 0 };
}

/// Samples for the block `key` names, of a width its number chooses: ones
/// that fit in one byte, in two, or in four only.
fn testFill(key: Key, out: []i32) void {
    var state: u64 = key.hash();
    const drop: u5 = switch (key.block % 3) {
        0 => 25,
        1 => 17,
        else => 0,
    };
    for (out) |*sample| {
        state = state *% 6364136223846793005 +% 1442695040888963407;
        sample.* = @as(i32, @bitCast(@as(u32, @truncate(state >> 32)))) >> drop;
    }
}

test "a block cache gives back what it was given, whole or in part" {
    const allocator = std.testing.allocator;
    try std.testing.expectEqual(@as(?*Cache, null), try Cache.create(allocator, 1000));
    const cache = (try Cache.create(allocator, 4 << 20)).?;
    defer cache.destroy();
    try std.testing.expect(cache.heldBytes() <= 4 << 20);
    try std.testing.expect(cache.capacity() > (7 << 20) / 2);

    var given: [max_block_samples]i32 = undefined;
    var got: [max_block_samples]i32 = undefined;
    const sizes = [_][2]u16{ .{ 64, 64 }, .{ 1, 1 }, .{ 3, 17 }, .{ 1024, 4 }, .{ 4, 1024 }, .{ 32, 32 }, .{ 64, 64 }, .{ 5, 64 }, .{ 64, 7 } };
    for (sizes, 0..) |size, index| {
        const key = testKey(3, @intCast(index), size[0], size[1]);
        const len = key.samples();
        try std.testing.expect(!cache.read(key, i32, got[0..len], size[0], 0, 0, size[0], size[1]));
        testFill(key, given[0..len]);
        cache.write(key, i32, given[0..len], size[0]);
        try std.testing.expect(cache.read(key, i32, got[0..len], size[0], 0, 0, size[0], size[1]));
        try std.testing.expectEqualSlices(i32, given[0..len], got[0..len]);
        // A part of it, into rows wider than the part.
        const part_w = @max(1, size[0] / 2);
        const part_h = @max(1, size[1] / 3);
        const x = size[0] - part_w;
        const y = size[1] - part_h;
        var wide: [max_block_samples * 2]i64 = undefined;
        @memset(&wide, -1);
        const stride = part_w + 5;
        try std.testing.expect(cache.read(key, i64, wide[0 .. (part_h - 1) * stride + part_w], stride, x, y, part_w, part_h));
        for (0..part_h) |row| {
            for (0..part_w) |column| {
                try std.testing.expectEqual(@as(i64, given[(y + row) * size[0] + x + column]), wide[row * stride + column]);
            }
            // The samples between the rows stay.
            if (row + 1 < part_h) try std.testing.expectEqual(@as(i64, -1), wide[row * stride + part_w]);
        }
        // Another key of the same block is another block.
        var other = key;
        other.passes += 1;
        try std.testing.expect(!cache.read(other, i32, got[0..len], size[0], 0, 0, size[0], size[1]));
        other = key;
        other.bytes += 1;
        try std.testing.expect(!cache.read(other, i32, got[0..len], size[0], 0, 0, size[0], size[1]));
        other = key;
        other.kind = 1;
        try std.testing.expect(!cache.read(other, i32, got[0..len], size[0], 0, 0, size[0], size[1]));
    }
    const counts = cache.counts();
    try std.testing.expectEqual(@as(u64, sizes.len), counts.stores);
    try std.testing.expectEqual(@as(u64, 2 * sizes.len), counts.hits);
    try std.testing.expectEqual(@as(u64, 4 * sizes.len), counts.misses);

    // A block takes the fewest bytes a sample that all its samples fit in.
    const edges = [_]struct { value: i64, bytes: u64 }{
        .{ .value = 0, .bytes = 1 },
        .{ .value = 127, .bytes = 1 },
        .{ .value = -128, .bytes = 1 },
        .{ .value = 128, .bytes = 2 },
        .{ .value = -129, .bytes = 2 },
        .{ .value = 32767, .bytes = 2 },
        .{ .value = -32768, .bytes = 2 },
        .{ .value = 32768, .bytes = 4 },
        .{ .value = -32769, .bytes = 4 },
        .{ .value = std.math.maxInt(i32), .bytes = 4 },
        .{ .value = std.math.minInt(i32), .bytes = 4 },
        .{ .value = @as(i64, std.math.maxInt(i32)) + 1, .bytes = 0 },
        .{ .value = @as(i64, std.math.minInt(i32)) - 1, .bytes = 0 },
    };
    for (edges, 0..) |edge, index| {
        const key = testKey(11, @intCast(index), 9, 7);
        var block: [63]i64 = undefined;
        for (&block, 0..) |*sample, at| sample.* = @as(i64, @intCast(at % 5)) - 2;
        block[(index * 13) % block.len] = edge.value;
        const before = cache.counts();
        cache.write(key, i64, &block, 9);
        const after = cache.counts();
        try std.testing.expectEqual(edge.bytes * block.len, after.stored_bytes - before.stored_bytes);
        var back: [63]i64 = undefined;
        try std.testing.expectEqual(edge.bytes != 0, cache.read(key, i64, &back, 9, 0, 0, 9, 7));
        if (edge.bytes != 0) try std.testing.expectEqualSlices(i64, &block, &back);
        // Kept once: a second write adds nothing.
        cache.write(key, i64, &block, 9);
        try std.testing.expectEqual(after.stores, cache.counts().stores);
    }

    // Forgotten, nothing is found.
    cache.clear();
    for (sizes, 0..) |size, index| {
        const key = testKey(3, @intCast(index), size[0], size[1]);
        try std.testing.expect(!cache.read(key, i32, got[0..key.samples()], size[0], 0, 0, size[0], size[1]));
    }

    // Wider samples are kept when they fit, from rows apart.
    var wide_given: [40]i64 = undefined;
    for (&wide_given, 0..) |*sample, index| sample.* = @as(i64, @intCast(index)) - 20;
    const wide_key = testKey(9, 1, 6, 5);
    cache.write(wide_key, i64, &wide_given, 8);
    try std.testing.expect(cache.read(wide_key, i32, got[0..30], 6, 0, 0, 6, 5));
    for (0..5) |row| {
        for (0..6) |column| try std.testing.expectEqual(@as(i32, @intCast(wide_given[row * 8 + column])), got[row * 6 + column]);
    }
    wide_given[9] = @as(i64, std.math.maxInt(i32)) + 1;
    const too_wide = testKey(9, 2, 6, 5);
    cache.write(too_wide, i64, &wide_given, 8);
    try std.testing.expect(!cache.read(too_wide, i32, got[0..30], 6, 0, 0, 6, 5));
}

test "a block cache holds the latest blocks and never another's samples" {
    const allocator = std.testing.allocator;
    // Small enough that the writer comes round many times.
    const cache = (try Cache.create(allocator, 300 << 10)).?;
    defer cache.destroy();
    var prng = std.Random.DefaultPrng.init(0x626c_6f63);
    const random = prng.random();
    var given: [max_block_samples]i32 = undefined;
    var got: [max_block_samples]i32 = undefined;
    var hits: usize = 0;
    var misses: usize = 0;
    var fresh_hits: usize = 0;
    const blocks = 400;
    for (0..40_000) |step| {
        const block = random.uintLessThan(u32, blocks);
        // Each block has one size, by its number.
        const width: u16 = @intCast(1 + (block * 37) % 64);
        const height: u16 = @intCast(1 + (block * 11) % 64);
        const key = testKey(block % 3, block, width, height);
        const len = key.samples();
        testFill(key, given[0..len]);
        if (cache.read(key, i32, got[0..len], width, 0, 0, width, height)) {
            try std.testing.expectEqualSlices(i32, given[0..len], got[0..len]);
            hits += 1;
        } else {
            misses += 1;
            cache.write(key, i32, given[0..len], width);
            // Just written, it is there.
            try std.testing.expect(cache.read(key, i32, got[0..len], width, 0, 0, width, height));
            try std.testing.expectEqualSlices(i32, given[0..len], got[0..len]);
            fresh_hits += 1;
        }
        _ = step;
    }
    // The cache holds a part of the blocks: both happen often.
    try std.testing.expect(hits > 2_000 and misses > 2_000);
    const counts = cache.counts();
    try std.testing.expectEqual(@as(u64, hits + fresh_hits), counts.hits);
    try std.testing.expectEqual(@as(u64, misses), counts.misses);
    try std.testing.expectEqual(@as(u64, misses), counts.stores);
}

test "threads share a block cache" {
    const cache = (try Cache.create(std.testing.allocator, 600 << 10)).?;
    defer cache.destroy();
    const Worker = struct {
        cache: *Cache,
        seed: u64,
        failed: bool = false,
        hits: usize = 0,

        fn run(self: *@This()) void {
            var prng = std.Random.DefaultPrng.init(self.seed);
            const random = prng.random();
            var given: [max_block_samples]i32 = undefined;
            var got: [max_block_samples]i32 = undefined;
            for (0..20_000) |_| {
                const block = random.uintLessThan(u32, 300);
                const width: u16 = @intCast(1 + (block * 37) % 64);
                const height: u16 = @intCast(1 + (block * 11) % 64);
                const key = testKey(block % 5, block, width, height);
                const len = key.samples();
                testFill(key, given[0..len]);
                if (self.cache.read(key, i32, got[0..len], width, 0, 0, width, height)) {
                    if (!std.mem.eql(i32, given[0..len], got[0..len])) self.failed = true;
                    self.hits += 1;
                } else {
                    self.cache.write(key, i32, given[0..len], width);
                }
            }
        }
    };
    var workers: [4]Worker = undefined;
    for (&workers, 0..) |*worker, index| worker.* = .{ .cache = cache, .seed = 0x7468_7200 + index };
    var threads: [workers.len]std.Thread = undefined;
    var started: usize = 0;
    defer for (threads[0..started]) |thread| thread.join();
    for (&workers, &threads) |*worker, *thread| {
        thread.* = try std.Thread.spawn(.{}, Worker.run, .{worker});
        started += 1;
    }
    for (threads[0..started]) |thread| thread.join();
    started = 0;
    var hits: usize = 0;
    for (workers) |worker| {
        try std.testing.expect(!worker.failed);
        hits += worker.hits;
    }
    try std.testing.expect(hits > 4_000);
}
