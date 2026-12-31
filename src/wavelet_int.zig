const std = @import("std");
const worker_pool = @import("worker_pool.zig");
const simd = @import("simd.zig");

pub const TransformError = error{
    CoefficientOverflow,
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

/// Columns per vertical strip. A strip four vectors wide streams whole cache
/// lines of each row (8 lanes left half of every line for the next strip
/// to fetch again); narrower strips then cover the remainder.
const vertical_lanes = 4 * simd.i32_lanes;
const narrow_vertical_lanes = simd.i32_lanes;
const horizontal_lanes = simd.i32_lanes;
const horizontal_pair_lanes = horizontal_lanes * 2;
const HorizontalVector = @Vector(horizontal_lanes, i32);
const HorizontalPairVector = @Vector(horizontal_pair_lanes, i32);
const HorizontalShiftVector = @Vector(horizontal_lanes, u5);
const horizontal_even_mask = makeHorizontalEvenMask();
const horizontal_interleave_mask = makeHorizontalInterleaveMask();
const workspace_lanes = @max(vertical_lanes, 2);

pub const Workspace = struct {
    allocator: std.mem.Allocator,
    scratch: []i32,

    pub fn init(allocator: std.mem.Allocator, max_dim: usize) !Workspace {
        if (max_dim == 0) return TransformError.InvalidDimensions;
        const scratch_len = try std.math.mul(usize, max_dim, workspace_lanes);
        const scratch = try allocator.alloc(i32, scratch_len);
        errdefer allocator.free(scratch);
        return .{
            .allocator = allocator,
            .scratch = scratch,
        };
    }

    pub fn deinit(self: *Workspace) void {
        self.allocator.free(self.scratch);
        self.* = undefined;
    }

    fn require(self: Workspace, max_dim: usize) !void {
        const scratch_len = try std.math.mul(usize, max_dim, workspace_lanes);
        if (self.scratch.len < scratch_len) {
            return TransformError.InvalidDimensions;
        }
    }
};

pub fn canDecompose53Region(x0: u32, y0: u32, x1: u32, y1: u32, levels: u8) bool {
    if (x1 <= x0 or y1 <= y0 or levels > 32) return false;
    var cur_x0 = x0;
    var cur_y0 = y0;
    var cur_x1 = x1;
    var cur_y1 = y1;
    var level: u8 = 0;
    while (level < levels) : (level += 1) {
        if (cur_x1 - cur_x0 <= 1 and cur_y1 - cur_y0 <= 1) return false;
        cur_x0 = ceilDiv2(cur_x0);
        cur_y0 = ceilDiv2(cur_y0);
        cur_x1 = ceilDiv2(cur_x1);
        cur_y1 = ceilDiv2(cur_y1);
        if (cur_x1 <= cur_x0 or cur_y1 <= cur_y0) return false;
    }
    return true;
}

pub fn forward53(
    allocator: std.mem.Allocator,
    data: []i32,
    width: usize,
    height: usize,
    requested_levels: u8,
) !u8 {
    if (width == 0 or height == 0 or data.len != width * height) {
        return TransformError.InvalidDimensions;
    }

    const max_dim = @max(width, height);
    var workspace = try Workspace.init(allocator, max_dim);
    defer workspace.deinit();

    return forward53WithWorkspace(&workspace, data, width, height, requested_levels);
}

pub fn forward53WithWorkspace(
    workspace: *Workspace,
    data: []i32,
    width: usize,
    height: usize,
    requested_levels: u8,
) !u8 {
    _ = try forward53WithWorkspaceOrigin(workspace, data, width, height, requested_levels, 0, 0);
    // At the reference-grid origin every level past a one-sample region is the
    // identity, so the transformed samples are the same either way; report the
    // depth that still changed something, which is what origin-free callers
    // have always signalled.
    return levelsBeforeSinglePixel(width, height, requested_levels);
}

/// Decomposition levels applied before an origin-anchored region shrinks to a
/// single sample.
pub fn levelsBeforeSinglePixel(width: usize, height: usize, requested_levels: u8) u8 {
    var cur_width = width;
    var cur_height = height;
    var done: u8 = 0;
    while (done < requested_levels and (cur_width > 1 or cur_height > 1)) : (done += 1) {
        cur_width = lowCount(cur_width);
        cur_height = lowCount(cur_height);
    }
    return done;
}

pub fn forward53WithWorkspaceOrigin(
    workspace: *Workspace,
    data: []i32,
    width: usize,
    height: usize,
    requested_levels: u8,
    x0: u32,
    y0: u32,
) !u8 {
    if (width == 0 or height == 0 or data.len != width * height) {
        return TransformError.InvalidDimensions;
    }

    const max_dim = @max(width, height);
    try workspace.require(max_dim);
    const scratch = workspace.scratch;

    var cur_width = width;
    var cur_height = height;
    var cur_x0 = x0;
    var cur_y0 = y0;
    var done: u8 = 0;
    while (done < requested_levels) : (done += 1) {
        // Mirror of the inverse descent (see `inverse53ReducedWithWorkspaceOrigin`):
        // every requested level is applied, so the result always has the
        // requested depth. Once the low-pass region is empty every remaining
        // level is a no-op (ISO F.4.8). A one-sample region at the
        // reference-grid origin stays at an even origin and is unchanged by
        // every further level. Any other one-sample region still has work to
        // do: its origin turns odd at some level, where the sample becomes
        // high-pass.
        if (cur_width == 0 or cur_height == 0) return requested_levels;
        if (cur_width == 1 and cur_height == 1 and cur_x0 == 0 and cur_y0 == 0) return requested_levels;
        const next_width = lowCountOrigin(cur_width, cur_x0);
        const next_height = lowCountOrigin(cur_height, cur_y0);
        // ISO/IEC 15444-1 F.4.8: the forward 2D transform filters vertically
        // first, then horizontally. The 5/3 lifting steps use floor
        // operations, so the direction order changes coefficients by +-1 and
        // must match independent codecs.
        forward53ColumnsOrigin(data, width, cur_width, cur_height, scratch, cur_y0);

        for (0..cur_height) |row| {
            forward53LineOrigin(rowSlice(data, width, row, cur_width), scratch[0..cur_width], cur_x0);
        }

        cur_width = next_width;
        cur_height = next_height;
        cur_x0 = ceilDiv2(cur_x0);
        cur_y0 = ceilDiv2(cur_y0);
    }

    return done;
}

pub fn inverse53(
    allocator: std.mem.Allocator,
    data: []i32,
    width: usize,
    height: usize,
    levels: u8,
) !void {
    if (width == 0 or height == 0 or data.len != width * height) {
        return TransformError.InvalidDimensions;
    }

    const max_dim = @max(width, height);
    var workspace = try Workspace.init(allocator, max_dim);
    defer workspace.deinit();

    try inverse53WithWorkspace(&workspace, data, width, height, levels);
}

pub fn inverse53WithWorkspace(
    workspace: *Workspace,
    data: []i32,
    width: usize,
    height: usize,
    levels: u8,
) !void {
    return inverse53WithWorkspaceOrigin(workspace, data, width, height, levels, 0, 0);
}

pub fn inverse53WithWorkspaceOrigin(
    workspace: *Workspace,
    data: []i32,
    width: usize,
    height: usize,
    levels: u8,
    x0: u32,
    y0: u32,
) !void {
    _ = try inverse53ReducedWithWorkspaceOrigin(workspace, data, width, height, levels, 0, x0, y0);
}

/// Reconstructs the resolution obtained after discarding `reduction` finest
/// DWT levels. The returned samples occupy the top-left `width` x `height`
/// rectangle of `data` with the original full-resolution row stride; callers
/// may compact that rectangle without ever synthesizing the discarded levels.
pub fn inverse53ReducedWithWorkspaceOrigin(
    workspace: *Workspace,
    data: []i32,
    width: usize,
    height: usize,
    levels: u8,
    reduction: u8,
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
    // collapsed to nothing: ISO F.3.8 makes 2D_SR a no-op on an empty region
    // rather than an error, and the subband list and packet plan already carry
    // those levels, so stopping short here would leave the level indices of the
    // three disagreeing.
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
    try workspace.require(max_dim);
    const scratch = workspace.scratch;

    var level = actual_levels;
    while (level > reduction) {
        level -= 1;
        const shape = shapes[level];
        // An empty region synthesizes to itself (ISO F.3.8).
        if (shape.width == 0 or shape.height == 0) continue;

        // Mirror of the ISO forward order (vertical then horizontal): the
        // inverse runs horizontally first, then vertically (F.3.8 2D_SR).
        for (0..shape.height) |row| {
            inverse53LineOrigin(rowSlice(data, width, row, shape.width), scratch[0..shape.width], shape.x0);
        }

        inverse53ColumnsOrigin(data, width, shape.width, shape.height, scratch, shape.y0);
    }
    return resolutions[reduction];
}

/// Scalar inverse 5/3 synthesis for untrusted high-precision codestreams.
/// Every lifting result is formed in i64 and checked before it is stored back
/// into the i32 coefficient plane, so malformed but syntactically legal T1
/// magnitudes cannot wrap or trap in the native decoder.
pub fn inverse53CheckedWithWorkspaceOrigin(
    workspace: *Workspace,
    data: []i32,
    width: usize,
    height: usize,
    levels: u8,
    x0: u32,
    y0: u32,
) !void {
    _ = try inverse53ReducedCheckedWithWorkspaceOrigin(
        workspace,
        data,
        width,
        height,
        levels,
        0,
        x0,
        y0,
    );
}

pub fn inverse53ReducedCheckedWithWorkspaceOrigin(
    workspace: *Workspace,
    data: []i32,
    width: usize,
    height: usize,
    levels: u8,
    reduction: u8,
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
    // collapsed to nothing: ISO F.3.8 makes 2D_SR a no-op on an empty region
    // rather than an error, and the subband list and packet plan already carry
    // those levels, so stopping short here would leave the level indices of the
    // three disagreeing.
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

    try workspace.require(@max(width, height));
    const scratch = workspace.scratch;
    var level = actual_levels;
    while (level > reduction) {
        level -= 1;
        const shape = shapes[level];
        // An empty region synthesizes to itself (ISO F.3.8).
        if (shape.width == 0 or shape.height == 0) continue;
        for (0..shape.height) |row| {
            try inverse53LineOriginChecked(
                rowSlice(data, width, row, shape.width),
                scratch[0..shape.width],
                shape.x0,
            );
        }
        try inverse53ColumnsOriginChecked(
            data,
            width,
            shape.width,
            shape.height,
            scratch,
            shape.y0,
        );
    }
    return resolutions[reduction];
}

fn rowSlice(data: []i32, stride: usize, row: usize, len: usize) []i32 {
    const start = row * stride;
    return data[start .. start + len];
}

/// Forward 5/3 column pass restricted to columns [`col_begin`, `col_end`).
/// `col_begin` must be a multiple of `vertical_lanes`; the scalar tail is
/// only emitted by the band whose `col_end == width`. Each column transform
/// is independent, so banding is byte-identical to `forward53Columns`.
fn forward53ColumnBand(data: []i32, stride: usize, col_begin: usize, col_end: usize, width: usize, height: usize, scratch: []i32) void {
    if (height < 2) return;
    var col = col_begin;
    while (col + vertical_lanes <= col_end) : (col += vertical_lanes) {
        forward53ColumnVector(vertical_lanes, data, stride, col, height, scratch[0 .. height * vertical_lanes]);
    }
    if (col_end == width) {
        while (col + narrow_vertical_lanes <= width) : (col += narrow_vertical_lanes) {
            forward53ColumnVector(narrow_vertical_lanes, data, stride, col, height, scratch[0 .. height * narrow_vertical_lanes]);
        }
        while (col < width) : (col += 1) {
            forward53ColumnScalar(data, stride, col, height, scratch[0..height]);
        }
    }
}

fn inverse53ColumnBand(data: []i32, stride: usize, col_begin: usize, col_end: usize, width: usize, height: usize, scratch: []i32) void {
    if (height < 2) return;
    var col = col_begin;
    while (col + vertical_lanes <= col_end) : (col += vertical_lanes) {
        inverse53ColumnVector(vertical_lanes, data, stride, col, height, scratch[0 .. height * vertical_lanes]);
    }
    if (col_end == width) {
        while (col + narrow_vertical_lanes <= width) : (col += narrow_vertical_lanes) {
            inverse53ColumnVector(narrow_vertical_lanes, data, stride, col, height, scratch[0 .. height * narrow_vertical_lanes]);
        }
        while (col < width) : (col += 1) {
            inverse53ColumnScalar(data, stride, col, height, scratch[0..height]);
        }
    }
}

// ---------------------------------------------------------------------------
// Parallel multi-component 5/3 DWT.
//
// The per-level cascade is inherently sequential (level n+1 filters level n's
// LL), but within a level the column transforms are mutually independent and
// so are the row transforms. The serial path caps parallelism at three
// component threads; on machines with more cores the DWT phase (up to 30% of
// a threaded encode) then starves. This driver keeps the exact serial
// operation order per column/row but distributes the three components' column
// bands and row bands across `thread_count` workers, each with private
// scratch. Output is byte-identical to running `forward53WithWorkspace` /
// `inverse53WithWorkspace` on each component (covered by a unit test).
// ---------------------------------------------------------------------------

// Matches the 9/7 driver's cap: the 5/3 bands are equally memory-heavy and
// short-lived, so beyond eight workers per-phase spawn and SMT contention make
// the inverse DWT slower at the full 16-thread setting than at eight on the
// maintained x86 benchmark host (t16 regressed to 17.3 ms from 12.8 ms at t8).
// T1 still receives the full caller thread count; only the DWT phase is capped.
const max_inverse_dwt_workers = 8;
// The forward transform of an encode runs on the shared pool's threads (no
// per-phase spawn) over the whole image, and keeps gaining up to sixteen
// workers (2026-10-26: 2048x2048 RGB at t20, 6.8 -> 5.5 ms).
const max_dwt_workers = 16;

const DwtPhase = enum { forward_columns, forward_rows, inverse_columns, inverse_rows };

const DwtBandJob = struct {
    planes: [3][]i32,
    stride: usize,
    cur_width: usize,
    cur_height: usize,
    scratch: []i32,
    begin: usize,
    end: usize,
    phase: DwtPhase,
    /// The reference coordinate of the level's first column (row phases)
    /// or first row (column phases); the inverse phases alone read it.
    origin: u32 = 0,

    fn runMutable(job: *DwtBandJob) void {
        job.run();
    }

    fn run(job: *const DwtBandJob) void {
        switch (job.phase) {
            .forward_columns => for (job.planes) |plane| {
                if (plane.len == 0) continue;
                forward53ColumnBand(plane, job.stride, job.begin, job.end, job.cur_width, job.cur_height, job.scratch);
            },
            .inverse_columns => for (job.planes) |plane| {
                if (plane.len == 0) continue;
                if ((job.origin & 1) == 0) {
                    inverse53ColumnBand(plane, job.stride, job.begin, job.end, job.cur_width, job.cur_height, job.scratch);
                } else {
                    inverse53OddOriginColumns(plane, job.stride, job.begin, job.end, job.cur_height, job.scratch, job.origin);
                }
            },
            .forward_rows => for (job.planes) |plane| {
                if (plane.len == 0) continue;
                var row = job.begin;
                while (row < job.end) : (row += 1) {
                    forward53Line(rowSlice(plane, job.stride, row, job.cur_width), job.scratch[0..job.cur_width]);
                }
            },
            .inverse_rows => for (job.planes) |plane| {
                if (plane.len == 0) continue;
                var row = job.begin;
                while (row < job.end) : (row += 1) {
                    inverse53LineOrigin(rowSlice(plane, job.stride, row, job.cur_width), job.scratch[0..job.cur_width], job.origin);
                }
            },
        }
    }
};

// Worker pool for the 5/3 DWT, mirroring the 9/7 driver's `Dwt97Pool`. The
// per-level cascade issues ten short phases (two per level). Each phase runs
// on the process-wide `worker_pool` when it is free, whose threads already
// exist; only when it is busy does this pool spawn `worker_count - 1` workers
// of its own (once per transform), released per phase by a generation counter
// with a completion counter as the barrier. The caller thread runs the final
// band, so all workers stay busy.
const DwtPoolWorker = struct {
    pool: *DwtPool,
    index: usize,
};

const DwtPool = struct {
    jobs: [max_dwt_workers]DwtBandJob = undefined,
    worker_args: [max_dwt_workers - 1]DwtPoolWorker = undefined,
    threads: [max_dwt_workers - 1]std.Thread = undefined,
    worker_count: usize = 1,
    spawned: usize = 0,
    active_jobs: usize = 0,
    generation: std.atomic.Value(u32) = std.atomic.Value(u32).init(0),
    completed: std.atomic.Value(usize) = std.atomic.Value(usize).init(0),
    stopping: std.atomic.Value(bool) = std.atomic.Value(bool).init(false),
    spawn_failed: bool = false,

    fn start(pool: *DwtPool, requested_workers: usize) void {
        pool.worker_count = @max(1, @min(requested_workers, max_dwt_workers));
    }

    /// Spawns this pool's own workers; false when that failed (the caller
    /// thread then runs every band).
    fn spawnOwnWorkers(pool: *DwtPool) bool {
        if (pool.spawn_failed) return false;
        if (pool.spawned == pool.worker_count - 1) return true;
        while (pool.spawned < pool.worker_count - 1) : (pool.spawned += 1) {
            pool.worker_args[pool.spawned] = .{ .pool = pool, .index = pool.spawned };
            pool.threads[pool.spawned] = std.Thread.spawn(.{}, dwtPoolWorker, .{&pool.worker_args[pool.spawned]}) catch {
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

    fn dispatch(pool: *DwtPool, active_jobs: usize) void {
        if (pool.worker_count == 1) {
            pool.jobs[0].run();
            return;
        }
        if (pool.spawned == 0 and worker_pool.runJobs(DwtBandJob, pool.jobs[0..active_jobs], DwtBandJob.runMutable)) return;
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

    fn stop(pool: *DwtPool) void {
        if (pool.spawned == 0) return;
        pool.stopping.store(true, .release);
        _ = pool.generation.fetchAdd(1, .release);
        for (pool.threads[0..pool.spawned]) |thread| thread.join();
        pool.spawned = 0;
    }
};

fn dwtPoolWorker(worker: *DwtPoolWorker) void {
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

/// Runs one DWT phase across `worker_count` bands. Column phases split the
/// column index at `vertical_lanes` boundaries (the final band absorbs the
/// scalar tail); row phases split the row index evenly. Bands touch disjoint
/// output regions, so no synchronization beyond the barrier is needed.
fn runDwtPhase(
    pool: *DwtPool,
    planes: [3][]i32,
    stride: usize,
    cur_width: usize,
    cur_height: usize,
    scratches: []const []i32,
    phase: DwtPhase,
    origin: u32,
) void {
    const is_columns = phase == .forward_columns or phase == .inverse_columns;
    // Split the driving dimension into `worker_count` bands.
    const span = if (is_columns) cur_width else cur_height;
    if (span == 0) return;

    const jobs = &pool.jobs;
    const worker_count = pool.worker_count;
    var job_count: usize = 0;

    if (is_columns) {
        // Distribute full vector groups; the last populated band runs to
        // `cur_width` so it emits the scalar tail.
        const vec_groups = cur_width / vertical_lanes;
        if (vec_groups == 0) {
            // Only a scalar tail exists — one worker handles it.
            jobs[0] = .{ .planes = planes, .stride = stride, .cur_width = cur_width, .cur_height = cur_height, .scratch = scratches[0], .begin = 0, .end = cur_width, .phase = phase, .origin = origin };
            job_count = 1;
        } else {
            const bands = @min(worker_count, vec_groups);
            const base = vec_groups / bands;
            const extra = vec_groups % bands;
            var group_start: usize = 0;
            var b: usize = 0;
            while (b < bands) : (b += 1) {
                const groups = base + (if (b < extra) @as(usize, 1) else 0);
                const col_begin = group_start * vertical_lanes;
                const is_last = b == bands - 1;
                const col_end = if (is_last) cur_width else (group_start + groups) * vertical_lanes;
                jobs[b] = .{ .planes = planes, .stride = stride, .cur_width = cur_width, .cur_height = cur_height, .scratch = scratches[b], .begin = col_begin, .end = col_end, .phase = phase, .origin = origin };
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
            jobs[b] = .{ .planes = planes, .stride = stride, .cur_width = cur_width, .cur_height = cur_height, .scratch = scratches[b], .begin = row_start, .end = row_start + rows, .phase = phase, .origin = origin };
            row_start += rows;
            job_count += 1;
        }
    }

    pool.dispatch(job_count);
}

fn dwtWorkerCount(thread_count: usize) usize {
    return @max(1, @min(thread_count, max_inverse_dwt_workers));
}

fn forwardDwtWorkerCount(thread_count: usize) usize {
    return @max(1, @min(thread_count, max_dwt_workers));
}

pub fn forward53Parallel(
    allocator: std.mem.Allocator,
    planes: [3][]i32,
    width: usize,
    height: usize,
    requested_levels: u8,
    thread_count: usize,
) !u8 {
    for (planes) |plane| {
        if (width == 0 or height == 0 or plane.len != width * height) return TransformError.InvalidDimensions;
    }
    const workers = forwardDwtWorkerCount(thread_count);
    const max_dim = @max(width, height);
    const scratch_len = try std.math.mul(usize, max_dim, vertical_lanes);

    const scratches = try allocator.alloc([]i32, workers);
    defer allocator.free(scratches);
    var allocated: usize = 0;
    defer for (scratches[0..allocated]) |s| allocator.free(s);
    while (allocated < workers) : (allocated += 1) scratches[allocated] = try allocator.alloc(i32, scratch_len);

    var pool = DwtPool{};
    pool.start(workers);
    defer pool.stop();

    var cur_width = width;
    var cur_height = height;
    var done: u8 = 0;
    while (done < requested_levels and (cur_width > 1 or cur_height > 1)) : (done += 1) {
        runDwtPhase(&pool, planes, width, cur_width, cur_height, scratches, .forward_columns, 0);
        runDwtPhase(&pool, planes, width, cur_width, cur_height, scratches, .forward_rows, 0);
        cur_width = lowCount(cur_width);
        cur_height = lowCount(cur_height);
    }
    return done;
}

/// Forward 5/3 levels from `first_level` (the count `forward53Parallel` did
/// first) up to `requested_levels` of one `width` x `height` plane, on the
/// calling thread: the same columns-then-rows steps per level as that driver,
/// so the result is identical. Returns the level count done in all.
/// `scratch` holds `forward53LevelsScratchLen(width, height)` samples.
pub fn forward53LevelsFrom(plane: []i32, width: usize, height: usize, first_level: u8, requested_levels: u8, scratch: []i32) u8 {
    var cur_width = width;
    var cur_height = height;
    var done: u8 = 0;
    while (done < first_level and (cur_width > 1 or cur_height > 1)) : (done += 1) {
        cur_width = lowCount(cur_width);
        cur_height = lowCount(cur_height);
    }
    while (done < requested_levels and (cur_width > 1 or cur_height > 1)) : (done += 1) {
        forward53Columns(plane, width, cur_width, cur_height, scratch);
        for (0..cur_height) |row| forward53Line(rowSlice(plane, width, row, cur_width), scratch[0..cur_width]);
        cur_width = lowCount(cur_width);
        cur_height = lowCount(cur_height);
    }
    return done;
}

pub fn forward53LevelsScratchLen(width: usize, height: usize) usize {
    return @max(width, height) * vertical_lanes;
}

/// `inverse53Parallel` over one plane.
pub fn inverse53ParallelPlane(
    allocator: std.mem.Allocator,
    plane: []i32,
    width: usize,
    height: usize,
    levels: u8,
    thread_count: usize,
) !void {
    if (plane.len == 0) return TransformError.InvalidDimensions;
    const none: []i32 = &.{};
    return inverse53Parallel(allocator, .{ plane, none, none }, width, height, levels, thread_count);
}

/// Inverse 5/3 of up to three planes; an empty plane is skipped.
pub fn inverse53Parallel(
    allocator: std.mem.Allocator,
    planes: [3][]i32,
    width: usize,
    height: usize,
    levels: u8,
    thread_count: usize,
) !void {
    _ = try inverse53ParallelFrom(allocator, planes, width, height, levels, thread_count, 0);
}

/// `inverse53Parallel` for every level but the finest (full-resolution) one,
/// which `inverse53FinestRows` then produces band by band. Returns whether a
/// finest level remains to be applied.
pub fn inverse53ParallelAllButFinest(
    allocator: std.mem.Allocator,
    planes: [3][]i32,
    width: usize,
    height: usize,
    levels: u8,
    thread_count: usize,
) !bool {
    return inverse53ParallelFrom(allocator, planes, width, height, levels, thread_count, 1);
}

/// Runs the levels from the coarsest down to `last_level` and returns whether
/// the transform has any level at all.
fn inverse53ParallelFrom(
    allocator: std.mem.Allocator,
    planes: [3][]i32,
    width: usize,
    height: usize,
    levels: u8,
    thread_count: usize,
    last_level: u8,
) !bool {
    for (planes) |plane| {
        if (plane.len == 0) continue;
        if (width == 0 or height == 0 or plane.len != width * height) return TransformError.InvalidDimensions;
    }
    if (levels > 32) return TransformError.TooManyLevels;
    const workers = dwtWorkerCount(thread_count);
    const max_dim = @max(width, height);
    const scratch_len = try std.math.mul(usize, max_dim, vertical_lanes);

    const scratches = try allocator.alloc([]i32, workers);
    defer allocator.free(scratches);
    var allocated: usize = 0;
    defer for (scratches[0..allocated]) |s| allocator.free(s);
    while (allocated < workers) : (allocated += 1) scratches[allocated] = try allocator.alloc(i32, scratch_len);

    var shapes: [32]LevelShape = undefined;
    var cur_width = width;
    var cur_height = height;
    var actual_levels: u8 = 0;
    while (actual_levels < levels and (cur_width > 1 or cur_height > 1)) : (actual_levels += 1) {
        shapes[actual_levels] = .{ .width = cur_width, .height = cur_height };
        cur_width = lowCount(cur_width);
        cur_height = lowCount(cur_height);
    }

    if (actual_levels <= last_level) return actual_levels > 0;
    var pool = DwtPool{};
    pool.start(workers);
    defer pool.stop();

    var level = actual_levels;
    while (level > last_level) {
        level -= 1;
        const shape = shapes[level];
        runDwtPhase(&pool, planes, width, shape.width, shape.height, scratches, .inverse_rows, 0);
        runDwtPhase(&pool, planes, width, shape.width, shape.height, scratches, .inverse_columns, 0);
    }
    return actual_levels > 0;
}

/// Samples of a level from which `inverse53ThreadedOrigin` hands its rows
/// and columns to the worker threads: a smaller level is done before the
/// threads would have started on it.
pub const threaded_level_min_samples: usize = 1 << 19;

/// The inverse 5/3 of one plane at a reference origin, every level, as
/// `inverse53WithWorkspaceOrigin` does it: the same steps of each row and
/// each column in the same order, so the same plane. A level of
/// `min_level_samples` samples or more has its rows, and then its columns,
/// in bands on up to `thread_count` threads (`DwtPool`); a smaller one, and
/// every level of a plane whose finest is smaller, runs on this thread.
pub fn inverse53ThreadedOrigin(
    allocator: std.mem.Allocator,
    workspace: *Workspace,
    data: []i32,
    width: usize,
    height: usize,
    levels: u8,
    x0: u32,
    y0: u32,
    thread_count: usize,
    min_level_samples: usize,
) !void {
    const workers = dwtWorkerCount(thread_count);
    if (workers < 2 or levels == 0 or levels > 32 or data.len < min_level_samples or
        width == 0 or height == 0 or data.len != width * height)
    {
        return inverse53WithWorkspaceOrigin(workspace, data, width, height, levels, x0, y0);
    }

    // The levels as `inverse53ReducedWithWorkspaceOrigin` descends them.
    var shapes: [32]LevelShape = undefined;
    var cur_width = width;
    var cur_height = height;
    var cur_x0 = x0;
    var cur_y0 = y0;
    for (0..levels) |level| {
        shapes[level] = .{ .width = cur_width, .height = cur_height, .x0 = cur_x0, .y0 = cur_y0 };
        cur_width = lowCountOrigin(cur_width, cur_x0);
        cur_height = lowCountOrigin(cur_height, cur_y0);
        cur_x0 = ceilDiv2(cur_x0);
        cur_y0 = ceilDiv2(cur_y0);
    }
    const max_dim = @max(width, height);
    try workspace.require(max_dim);
    const scratch_len = try std.math.mul(usize, max_dim, vertical_lanes);
    const scratches = try allocator.alloc([]i32, workers);
    defer allocator.free(scratches);
    var allocated: usize = 0;
    defer for (scratches[0..allocated]) |s| allocator.free(s);
    while (allocated < workers) : (allocated += 1) scratches[allocated] = try allocator.alloc(i32, scratch_len);

    var pool = DwtPool{};
    pool.start(workers);
    defer pool.stop();
    const none: []i32 = &.{};
    const planes = [3][]i32{ data, none, none };
    var level: usize = levels;
    while (level > 0) {
        level -= 1;
        const shape = shapes[level];
        // An empty region synthesizes to itself (ISO F.3.8).
        if (shape.width == 0 or shape.height == 0) continue;
        if (shape.width * shape.height < min_level_samples) {
            const scratch = workspace.scratch;
            for (0..shape.height) |row| {
                inverse53LineOrigin(rowSlice(data, width, row, shape.width), scratch[0..shape.width], shape.x0);
            }
            inverse53ColumnsOrigin(data, width, shape.width, shape.height, scratch, shape.y0);
            continue;
        }
        runDwtPhase(&pool, planes, width, shape.width, shape.height, scratches, .inverse_rows, shape.x0);
        runDwtPhase(&pool, planes, width, shape.width, shape.height, scratches, .inverse_columns, shape.y0);
    }
}

/// Scratch `inverse53FinestRows` needs for bands of up to `band_rows` rows.
pub fn finestRowsScratchLen(width: usize, band_rows: usize) usize {
    // The band's low and high rows (each half the band plus two of
    // context) and one row of line scratch.
    return width * (band_rows + 6);
}

/// Rows `first_row..end_row` of a plane's finest inverse 5/3 level, written
/// to `out` (`width` samples per row), given the plane after
/// `inverse53ParallelAllButFinest` (`has_finest` is what that returned). The
/// plane is only read, so bands can run on several threads; each band
/// repeats the horizontal pass of the rows at its edges. The arithmetic and
/// its order (rows, then columns; the same symmetric extension) are those of
/// the in-place transform, so the result is identical. Reference origin zero.
pub fn inverse53FinestRows(
    plane: []const i32,
    width: usize,
    height: usize,
    has_finest: bool,
    first_row: usize,
    end_row: usize,
    out: []i32,
    scratch: []i32,
) void {
    std.debug.assert(first_row < end_row and end_row <= height);
    std.debug.assert(out.len >= (end_row - first_row) * width);
    const band_rows = end_row - first_row;
    std.debug.assert(scratch.len >= finestRowsScratchLen(width, band_rows));
    if (!has_finest) {
        @memcpy(out[0 .. band_rows * width], plane[first_row * width .. end_row * width]);
        return;
    }
    const line = scratch[0..width];
    if (height < 2) {
        // No column pass: the row is the horizontal inverse alone.
        @memcpy(out[0..width], plane[0..width]);
        inverse53Line(out[0..width], line);
        return;
    }

    const lows = lowCount(height);
    const highs = height - lows;
    // Even output rows `first_even..last_even` (the band's own and the next
    // even row its last odd row needs) come from low rows `low_first..`;
    // their updates and the odd rows read high rows `high_first..high_last`.
    const first_even = first_row & ~@as(usize, 1);
    const last_even = @min(height - 1, end_row) & ~@as(usize, 1);
    const low_first = first_even / 2;
    const low_count = last_even / 2 - low_first + 1;
    const high_first = if (first_even == 0) 0 else first_even / 2 - 1;
    const high_last = @min(highs - 1, last_even / 2);
    const high_count = high_last - high_first + 1;
    const low_rows = scratch[width..][0 .. low_count * width];
    const high_rows = scratch[width + low_count * width ..][0 .. high_count * width];

    for (0..low_count) |index| {
        const row = low_rows[index * width ..][0..width];
        @memcpy(row, plane[(low_first + index) * width ..][0..width]);
        inverse53Line(row, line);
    }
    for (0..high_count) |index| {
        const row = high_rows[index * width ..][0..width];
        @memcpy(row, plane[(lows + high_first + index) * width ..][0..width]);
        inverse53Line(row, line);
    }

    // Update step, in place over the low rows: X[2i] = L[i] - (H[i-1] +
    // H[i] + 2) / 4, mirroring H[-1] to H[0] and a missing last H[i] to
    // H[i-1].
    var even = first_even;
    while (even <= last_even) : (even += 2) {
        const low_index = even / 2;
        const left_index = if (even > 0) low_index - 1 else 0;
        const right_index = if (even + 1 < height) low_index else low_index - 1;
        const target = low_rows[(low_index - low_first) * width ..][0..width];
        const left = high_rows[(left_index - high_first) * width ..][0..width];
        const right = high_rows[(right_index - high_first) * width ..][0..width];
        for (target, left, right) |*value, l, r| value.* -= floorQuarterBiased(l + r);
    }

    // Predict step and output: X[2i+1] = H[i] + (X[2i] + X[2i+2]) / 2, with
    // X[2i+2] mirrored to X[2i] past the last row.
    for (first_row..end_row) |row| {
        const target = out[(row - first_row) * width ..][0..width];
        if (row % 2 == 0) {
            @memcpy(target, low_rows[(row / 2 - low_first) * width ..][0..width]);
            continue;
        }
        const above = low_rows[((row - 1) / 2 - low_first) * width ..][0..width];
        const below_row = if (row + 1 < height) row + 1 else row - 1;
        const below = low_rows[(below_row / 2 - low_first) * width ..][0..width];
        const high = high_rows[((row - 1) / 2 - high_first) * width ..][0..width];
        for (target, high, above, below) |*value, h, a, b| value.* = h + floorHalf(a + b);
    }
}

/// One row: split into its even and odd samples in `scratch`, then the
/// lifting steps on those contiguous halves, writing the high samples
/// after the low ones in `data`. The same steps and extensions as lifting
/// in place, so the same coefficients.
fn forward53Line(data: []i32, scratch: []i32) void {
    const n = data.len;
    if (n < 2) return;
    const low_count = (n + 1) / 2;
    const high_count = n / 2;
    splitEvenOdd(data, scratch);
    const even = scratch[0..low_count];
    const odd = scratch[low_count..n];
    const high = data[low_count..n];

    // High k: odd k less half the even samples on either side, the last
    // mirrored when the row has no even sample after it.
    var k: usize = 0;
    while (k + horizontal_lanes < low_count and k + horizontal_lanes <= high_count) : (k += horizontal_lanes) {
        const left: HorizontalVector = even[k..][0..horizontal_lanes].*;
        const right: HorizontalVector = even[k + 1 ..][0..horizontal_lanes].*;
        const value: HorizontalVector = odd[k..][0..horizontal_lanes].*;
        high[k..][0..horizontal_lanes].* = value - floorHalfHorizontal(left + right);
    }
    while (k < high_count) : (k += 1) {
        const right = if (k + 1 < low_count) even[k + 1] else even[k];
        high[k] = odd[k] - floorHalf(even[k] + right);
    }

    // Low k: even k plus a quarter of the high samples on either side,
    // mirrored at both ends.
    data[0] = even[0] + floorQuarterBiased(high[0] + high[0]);
    k = 1;
    while (k + horizontal_lanes <= low_count and k + horizontal_lanes <= high_count) : (k += horizontal_lanes) {
        const left: HorizontalVector = high[k - 1 ..][0..horizontal_lanes].*;
        const right: HorizontalVector = high[k..][0..horizontal_lanes].*;
        const value: HorizontalVector = even[k..][0..horizontal_lanes].*;
        data[k..][0..horizontal_lanes].* = value + floorQuarterBiasedHorizontal(left + right);
    }
    while (k < low_count) : (k += 1) {
        const right = if (k < high_count) high[k] else high[k - 1];
        data[k] = even[k] + floorQuarterBiased(high[k - 1] + right);
    }
}

/// The even samples of `data`, then its odd ones, into `scratch`.
fn splitEvenOdd(data: []const i32, scratch: []i32) void {
    var out: usize = 0;
    var i: usize = 0;
    while (i + horizontal_pair_lanes <= data.len) : (i += horizontal_pair_lanes) {
        storeHorizontal(scratch, out, evenHorizontalSamples(loadHorizontalPair(data, i)));
        out += horizontal_lanes;
    }
    while (i < data.len) : (i += 2) {
        scratch[out] = data[i];
        out += 1;
    }
    i = 1;
    while (i + horizontal_pair_lanes <= data.len) : (i += horizontal_pair_lanes) {
        storeHorizontal(scratch, out, evenHorizontalSamples(loadHorizontalPair(data, i)));
        out += horizontal_lanes;
    }
    while (i < data.len) : (i += 2) {
        scratch[out] = data[i];
        out += 1;
    }
}

fn forward53Columns(data: []i32, stride: usize, width: usize, height: usize, scratch: []i32) void {
    if (height < 2) return;

    var col: usize = 0;
    while (col + vertical_lanes <= width) : (col += vertical_lanes) {
        forward53ColumnVector(vertical_lanes, data, stride, col, height, scratch[0 .. height * vertical_lanes]);
    }
    while (col + narrow_vertical_lanes <= width) : (col += narrow_vertical_lanes) {
        forward53ColumnVector(narrow_vertical_lanes, data, stride, col, height, scratch[0 .. height * narrow_vertical_lanes]);
    }
    while (col < width) : (col += 1) {
        forward53ColumnScalar(data, stride, col, height, scratch[0..height]);
    }
}

/// One `lanes`-wide column strip in a single pass down the rows: each high
/// row k (odd row 2k + 1) is predicted from the even rows around it and
/// kept in `scratch`, and the even row 2k is updated from the high rows on
/// either side and stored as low row k, which no later step reads; the high
/// rows then follow the low ones. Same lifting steps and extensions as the
/// separate passes, so the same coefficients.
fn forward53ColumnVector(comptime lanes: usize, data: []i32, stride: usize, col: usize, height: usize, scratch: []i32) void {
    const low_count = (height + 1) / 2;
    var previous_high: @Vector(lanes, i32) = undefined;
    var k: usize = 0;
    while (k < low_count) : (k += 1) {
        const row = 2 * k;
        const even = loadVector(lanes, data, stride, row, col);
        const has_high = row + 1 < height;
        var high = previous_high;
        if (has_high) {
            const below = if (row + 2 < height) loadVector(lanes, data, stride, row + 2, col) else even;
            high = loadVector(lanes, data, stride, row + 1, col) - floorHalfVector(even + below);
            storeScratchVector(scratch, k, high);
        }
        const above = if (k == 0) high else previous_high;
        storeVector(data, stride, k, col, even + floorQuarterBiasedVector(above + high));
        previous_high = high;
    }
    for (0..height / 2) |high_row| {
        storeVector(data, stride, low_count + high_row, col, loadScratchVector(lanes, scratch, high_row));
    }
}

fn forward53ColumnScalar(data: []i32, stride: usize, col: usize, height: usize, scratch: []i32) void {
    var row: usize = 1;
    while (row < height) : (row += 2) {
        const right = if (row + 1 < height) data[(row + 1) * stride + col] else data[(row - 1) * stride + col];
        data[row * stride + col] -= floorHalf(data[(row - 1) * stride + col] + right);
    }

    row = 0;
    while (row < height) : (row += 2) {
        const left = if (row > 0) data[(row - 1) * stride + col] else data[stride + col];
        const right = if (row + 1 < height) data[(row + 1) * stride + col] else data[(row - 1) * stride + col];
        data[row * stride + col] += floorQuarterBiased(left + right);
    }

    var out: usize = 0;
    row = 0;
    while (row < height) : (row += 2) {
        scratch[out] = data[row * stride + col];
        out += 1;
    }

    row = 1;
    while (row < height) : (row += 2) {
        scratch[out] = data[row * stride + col];
        out += 1;
    }

    row = 0;
    while (row < height) : (row += 1) {
        data[row * stride + col] = scratch[row];
    }
}

fn inverse53Columns(data: []i32, stride: usize, width: usize, height: usize, scratch: []i32) void {
    if (height < 2) return;

    var col: usize = 0;
    while (col + vertical_lanes <= width) : (col += vertical_lanes) {
        inverse53ColumnVector(vertical_lanes, data, stride, col, height, scratch[0 .. height * vertical_lanes]);
    }
    while (col + narrow_vertical_lanes <= width) : (col += narrow_vertical_lanes) {
        inverse53ColumnVector(narrow_vertical_lanes, data, stride, col, height, scratch[0 .. height * narrow_vertical_lanes]);
    }
    while (col < width) : (col += 1) {
        inverse53ColumnScalar(data, stride, col, height, scratch[0..height]);
    }
}

/// 5/3 synthesis of `lanes` columns (F.3.7) straight from their halves:
/// the even rows into `scratch`, then the odd ones, each pair of rows
/// written into place. Rows 2k and 2k + 1 never hold a high-pass row still
/// to be read.
fn inverse53ColumnVector(comptime lanes: usize, data: []i32, stride: usize, col: usize, height: usize, scratch: []i32) void {
    const Vector = @Vector(lanes, i32);
    const lows = lowCount(height);
    const highs = height / 2;

    var k: usize = 0;
    while (k < lows) : (k += 1) {
        const left = loadVector(lanes, data, stride, lows + (if (k > 0) k - 1 else 0), col);
        const right = loadVector(lanes, data, stride, lows + (if (k < highs) k else k - 1), col);
        const value: Vector = loadVector(lanes, data, stride, k, col) - floorQuarterBiasedVector(left + right);
        storeScratchVector(scratch, k, value);
    }

    k = 0;
    while (k < highs) : (k += 1) {
        const left = loadScratchVector(lanes, scratch, k);
        const right = loadScratchVector(lanes, scratch, if (k + 1 < lows) k + 1 else k);
        const value = loadVector(lanes, data, stride, lows + k, col);
        storeVector(data, stride, 2 * k, col, left);
        storeVector(data, stride, 2 * k + 1, col, value + floorHalfVector(left + right));
    }
    if (height > 2 * highs) storeVector(data, stride, height - 1, col, loadScratchVector(lanes, scratch, lows - 1));
}

fn inverse53ColumnScalar(data: []i32, stride: usize, col: usize, height: usize, scratch: []i32) void {
    const lows = lowCount(height);
    var row: usize = 0;
    var packed_row: usize = 0;
    while (row < height) : (row += 2) {
        scratch[row] = data[packed_row * stride + col];
        packed_row += 1;
    }

    row = 1;
    packed_row = lows;
    while (row < height) : (row += 2) {
        scratch[row] = data[packed_row * stride + col];
        packed_row += 1;
    }

    row = 0;
    while (row < height) : (row += 2) {
        const left = if (row > 0) scratch[row - 1] else scratch[1];
        const right = if (row + 1 < height) scratch[row + 1] else scratch[row - 1];
        scratch[row] -= floorQuarterBiased(left + right);
    }

    row = 1;
    while (row < height) : (row += 2) {
        const right = if (row + 1 < height) scratch[row + 1] else scratch[row - 1];
        scratch[row] += floorHalf(scratch[row - 1] + right);
    }

    row = 0;
    while (row < height) : (row += 1) {
        data[row * stride + col] = scratch[row];
    }
}

fn forward53ColumnsOrigin(data: []i32, stride: usize, width: usize, height: usize, scratch: []i32, y0: u32) void {
    if ((y0 & 1) == 0) return forward53Columns(data, stride, width, height, scratch);
    const line = scratch[0..height];
    const temp = scratch[height .. height * 2];
    for (0..width) |col| {
        for (0..height) |row| line[row] = data[row * stride + col];
        forward53LineOrigin(line, temp, y0);
        for (0..height) |row| data[row * stride + col] = line[row];
    }
}

fn inverse53ColumnsOrigin(data: []i32, stride: usize, width: usize, height: usize, scratch: []i32, y0: u32) void {
    if ((y0 & 1) == 0) return inverse53Columns(data, stride, width, height, scratch);
    inverse53OddOriginColumns(data, stride, 0, width, height, scratch, y0);
}

/// Columns `col_begin..col_end` of a level whose first row is at an odd
/// reference coordinate, each as a line of its own.
fn inverse53OddOriginColumns(data: []i32, stride: usize, col_begin: usize, col_end: usize, height: usize, scratch: []i32, y0: u32) void {
    const line = scratch[0..height];
    const temp = scratch[height .. height * 2];
    for (col_begin..col_end) |col| {
        for (0..height) |row| line[row] = data[row * stride + col];
        inverse53LineOrigin(line, temp, y0);
        for (0..height) |row| data[row * stride + col] = line[row];
    }
}

fn forward53LineOrigin(data: []i32, scratch: []i32, origin: u32) void {
    if ((origin & 1) == 0) return forward53Line(data, scratch);
    if (data.len == 1) {
        data[0] *= 2;
        return;
    }

    // Odd reference origin: local even indexes are high-pass samples and
    // local odd indexes are low-pass samples.
    var i: usize = 0;
    while (i < data.len) : (i += 2) {
        const left = if (i > 0) data[i - 1] else data[i + 1];
        const right = if (i + 1 < data.len) data[i + 1] else data[i - 1];
        data[i] -= floorHalf(left + right);
    }
    i = 1;
    while (i < data.len) : (i += 2) {
        const left = data[i - 1];
        const right = if (i + 1 < data.len) data[i + 1] else data[i - 1];
        data[i] += floorQuarterBiased(left + right);
    }
    packOddEven(data, scratch);
}

fn inverse53LineOrigin(data: []i32, scratch: []i32, origin: u32) void {
    if ((origin & 1) == 0) return inverse53Line(data, scratch);
    if (data.len == 1) {
        // A lone high-pass coefficient: X = Y/2 (ISO F.3.7). Only complete
        // streams guarantee an even Y; a quality-layer prefix does not. Floor,
        // as Kakadu does (OpenJPEG truncates toward zero).
        data[0] = @divFloor(data[0], 2);
        return;
    }

    unpackOddEven(data, scratch);
    var i: usize = 1;
    while (i < data.len) : (i += 2) {
        const left = data[i - 1];
        const right = if (i + 1 < data.len) data[i + 1] else data[i - 1];
        data[i] -= floorQuarterBiased(left + right);
    }
    i = 0;
    while (i < data.len) : (i += 2) {
        const left = if (i > 0) data[i - 1] else data[i + 1];
        const right = if (i + 1 < data.len) data[i + 1] else data[i - 1];
        data[i] += floorHalf(left + right);
    }
}

/// One 5/3 synthesis line (F.3.7) straight from its halves: the even
/// samples into `scratch`, then the odd ones, each pair written into place.
/// A pair's writes never reach high-pass samples still to be read.
fn inverse53Line(data: []i32, scratch: []i32) void {
    const n = data.len;
    if (n < 2) return;
    const lows = lowCount(n);
    const highs = n / 2;
    const low = data[0..lows];
    const high = data[lows..n];
    const even = scratch[0..lows];

    even[0] = low[0] - floorQuarterBiased(high[0] + high[0]);
    var k: usize = 1;
    while (k + horizontal_lanes <= highs) : (k += horizontal_lanes) {
        const left: HorizontalVector = high[k - 1 ..][0..horizontal_lanes].*;
        const right: HorizontalVector = high[k..][0..horizontal_lanes].*;
        const value: HorizontalVector = low[k..][0..horizontal_lanes].*;
        even[k..][0..horizontal_lanes].* = value - floorQuarterBiasedHorizontal(left + right);
    }
    while (k < lows) : (k += 1) {
        const right = if (k < highs) high[k] else high[k - 1];
        even[k] = low[k] - floorQuarterBiased(high[k - 1] + right);
    }

    k = 0;
    while (k + horizontal_lanes + 1 <= lows and k + horizontal_lanes <= highs) : (k += horizontal_lanes) {
        const left: HorizontalVector = even[k..][0..horizontal_lanes].*;
        const right: HorizontalVector = even[k + 1 ..][0..horizontal_lanes].*;
        const value: HorizontalVector = high[k..][0..horizontal_lanes].*;
        storeHorizontalPair(data, 2 * k, interleaveHorizontal(left, value + floorHalfHorizontal(left + right)));
    }
    while (k < highs) : (k += 1) {
        const right = if (k + 1 < lows) even[k + 1] else even[k];
        const value = high[k];
        data[2 * k] = even[k];
        data[2 * k + 1] = value + floorHalf(even[k] + right);
    }
    if (n > 2 * highs) data[n - 1] = even[lows - 1];
}

fn inverse53ColumnsOriginChecked(
    data: []i32,
    stride: usize,
    width: usize,
    height: usize,
    scratch: []i32,
    y0: u32,
) !void {
    const line = scratch[0..height];
    const temp = scratch[height .. height * 2];
    for (0..width) |col| {
        for (0..height) |row| line[row] = data[row * stride + col];
        try inverse53LineOriginChecked(line, temp, y0);
        for (0..height) |row| data[row * stride + col] = line[row];
    }
}

fn inverse53LineOriginChecked(data: []i32, scratch: []i32, origin: u32) !void {
    if ((origin & 1) == 0) return inverse53LineChecked(data, scratch);
    if (data.len == 1) {
        // A lone high-pass coefficient: X = Y/2 (ISO F.3.7). Only complete
        // streams guarantee an even Y; a quality-layer prefix does not. Floor,
        // as Kakadu does (OpenJPEG truncates toward zero).
        data[0] = @divFloor(data[0], 2);
        return;
    }

    unpackOddEven(data, scratch);
    var i: usize = 1;
    while (i < data.len) : (i += 2) {
        const left = @as(i64, data[i - 1]);
        const right = @as(i64, if (i + 1 < data.len) data[i + 1] else data[i - 1]);
        data[i] = try checkedI32(@as(i64, data[i]) - floorQuarterBiasedWide(left + right));
    }
    i = 0;
    while (i < data.len) : (i += 2) {
        const left = @as(i64, if (i > 0) data[i - 1] else data[i + 1]);
        const right = @as(i64, if (i + 1 < data.len) data[i + 1] else data[i - 1]);
        data[i] = try checkedI32(@as(i64, data[i]) + floorHalfWide(left + right));
    }
}

fn inverse53LineChecked(data: []i32, scratch: []i32) !void {
    if (data.len < 2) return;
    unpackEvenOdd(data, scratch);

    data[0] = try checkedI32(
        @as(i64, data[0]) - floorQuarterBiasedWide(@as(i64, data[1]) * 2),
    );
    var i: usize = 2;
    while (i < data.len) : (i += 2) {
        const left = @as(i64, data[i - 1]);
        const right = @as(i64, if (i + 1 < data.len) data[i + 1] else data[i - 1]);
        data[i] = try checkedI32(@as(i64, data[i]) - floorQuarterBiasedWide(left + right));
    }

    i = 1;
    while (i < data.len) : (i += 2) {
        const right = @as(i64, if (i + 1 < data.len) data[i + 1] else data[i - 1]);
        data[i] = try checkedI32(@as(i64, data[i]) + floorHalfWide(@as(i64, data[i - 1]) + right));
    }
}

fn checkedI32(value: i64) TransformError!i32 {
    return std.math.cast(i32, value) orelse TransformError.CoefficientOverflow;
}

fn floorHalfWide(value: i64) i64 {
    return value >> 1;
}

fn floorQuarterBiasedWide(value: i64) i64 {
    return (value + 2) >> 2;
}

fn floorHalf(value: i32) i32 {
    return value >> 1;
}

fn floorQuarterBiased(value: i32) i32 {
    return (value + 2) >> 2;
}

fn VerticalShift(comptime Vector: type) type {
    return @Vector(@typeInfo(Vector).vector.len, u5);
}

fn floorHalfVector(value: anytype) @TypeOf(value) {
    return value >> @as(VerticalShift(@TypeOf(value)), @splat(1));
}

fn floorQuarterBiasedVector(value: anytype) @TypeOf(value) {
    const Vector = @TypeOf(value);
    return (value + @as(Vector, @splat(2))) >> @as(VerticalShift(Vector), @splat(2));
}

fn floorHalfHorizontal(value: HorizontalVector) HorizontalVector {
    return value >> @as(HorizontalShiftVector, @splat(1));
}

fn floorQuarterBiasedHorizontal(value: HorizontalVector) HorizontalVector {
    return (value + @as(HorizontalVector, @splat(2))) >> @as(HorizontalShiftVector, @splat(2));
}

fn loadVector(comptime lanes: usize, data: []const i32, stride: usize, row: usize, col: usize) @Vector(lanes, i32) {
    return data[row * stride + col ..][0..lanes].*;
}

fn storeVector(data: []i32, stride: usize, row: usize, col: usize, value: anytype) void {
    const lanes = @typeInfo(@TypeOf(value)).vector.len;
    data[row * stride + col ..][0..lanes].* = value;
}

fn loadScratchVector(comptime lanes: usize, scratch: []const i32, row: usize) @Vector(lanes, i32) {
    return scratch[row * lanes ..][0..lanes].*;
}

fn storeScratchVector(scratch: []i32, row: usize, value: anytype) void {
    const lanes = @typeInfo(@TypeOf(value)).vector.len;
    scratch[row * lanes ..][0..lanes].* = value;
}

fn unpackEvenOdd(data: []i32, scratch: []i32) void {
    if (data.len <= 2) return;

    const lows = lowCount(data.len);
    const highs = data.len / 2;
    var pair: usize = 0;
    while (pair + horizontal_lanes <= highs) : (pair += horizontal_lanes) {
        const low = loadHorizontal(data, pair);
        const high = loadHorizontal(data, lows + pair);
        storeHorizontalPair(scratch, pair * 2, interleaveHorizontal(low, high));
    }

    var i = pair * 2;
    var packed_index = pair;
    while (i < data.len) : (i += 2) {
        scratch[i] = data[packed_index];
        packed_index += 1;
    }

    i = pair * 2 + 1;
    packed_index = lows + pair;
    while (i < data.len) : (i += 2) {
        scratch[i] = data[packed_index];
        packed_index += 1;
    }

    @memcpy(data, scratch[0..data.len]);
}

fn packOddEven(data: []i32, scratch: []i32) void {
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

fn unpackOddEven(data: []i32, scratch: []i32) void {
    const lows = data.len / 2;
    var local: usize = 1;
    var packed_index: usize = 0;
    while (local < data.len) : (local += 2) {
        scratch[local] = data[packed_index];
        packed_index += 1;
    }
    local = 0;
    packed_index = lows;
    while (local < data.len) : (local += 2) {
        scratch[local] = data[packed_index];
        packed_index += 1;
    }
    @memcpy(data, scratch[0..data.len]);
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

fn makeHorizontalEvenMask() [horizontal_lanes]i32 {
    var mask: [horizontal_lanes]i32 = undefined;
    for (&mask, 0..) |*entry, index| {
        entry.* = @intCast(index * 2);
    }
    return mask;
}

fn makeHorizontalInterleaveMask() [horizontal_pair_lanes]i32 {
    var mask: [horizontal_pair_lanes]i32 = undefined;
    for (0..horizontal_lanes) |index| {
        mask[index * 2] = @intCast(index);
        mask[index * 2 + 1] = -@as(i32, @intCast(index + 1));
    }
    return mask;
}

inline fn loadHorizontal(data: []const i32, index: usize) HorizontalVector {
    return data[index..][0..horizontal_lanes].*;
}

inline fn storeHorizontal(data: []i32, index: usize, value: HorizontalVector) void {
    data[index..][0..horizontal_lanes].* = value;
}

inline fn loadHorizontalPair(data: []const i32, index: usize) HorizontalPairVector {
    return data[index..][0..horizontal_pair_lanes].*;
}

inline fn storeHorizontalPair(data: []i32, index: usize, value: HorizontalPairVector) void {
    data[index..][0..horizontal_pair_lanes].* = value;
}

inline fn evenHorizontalSamples(value: HorizontalPairVector) HorizontalVector {
    return @shuffle(i32, value, undefined, horizontal_even_mask);
}

inline fn interleaveHorizontal(low: HorizontalVector, high: HorizontalVector) HorizontalPairVector {
    return @shuffle(i32, low, high, horizontal_interleave_mask);
}

inline fn forward53PredictHorizontalGroup(data: []i32, odd_index: usize) void {
    const left = evenHorizontalSamples(loadHorizontalPair(data, odd_index - 1));
    const odd = evenHorizontalSamples(loadHorizontalPair(data, odd_index));
    const right = evenHorizontalSamples(loadHorizontalPair(data, odd_index + 1));
    const updated = odd - floorHalfHorizontal(left + right);
    storeHorizontalPair(data, odd_index - 1, interleaveHorizontal(left, updated));
}

inline fn forward53UpdateHorizontalGroup(data: []i32, even_index: usize) void {
    const even = evenHorizontalSamples(loadHorizontalPair(data, even_index));
    const left = evenHorizontalSamples(loadHorizontalPair(data, even_index - 1));
    const right = evenHorizontalSamples(loadHorizontalPair(data, even_index + 1));
    const updated = even + floorQuarterBiasedHorizontal(left + right);
    storeHorizontalPair(data, even_index, interleaveHorizontal(updated, right));
}

inline fn inverse53UpdateHorizontalGroup(data: []i32, even_index: usize) void {
    const even = evenHorizontalSamples(loadHorizontalPair(data, even_index));
    const left = evenHorizontalSamples(loadHorizontalPair(data, even_index - 1));
    const right = evenHorizontalSamples(loadHorizontalPair(data, even_index + 1));
    const updated = even - floorQuarterBiasedHorizontal(left + right);
    storeHorizontalPair(data, even_index, interleaveHorizontal(updated, right));
}

inline fn inverse53PredictHorizontalGroup(data: []i32, odd_index: usize) void {
    const left = evenHorizontalSamples(loadHorizontalPair(data, odd_index - 1));
    const odd = evenHorizontalSamples(loadHorizontalPair(data, odd_index));
    const right = evenHorizontalSamples(loadHorizontalPair(data, odd_index + 1));
    const updated = odd + floorHalfHorizontal(left + right);
    storeHorizontalPair(data, odd_index - 1, interleaveHorizontal(left, updated));
}

// Wide reversible 5/3 -------------------------------------------------------
//
// Components of 30 to 38 bits need coefficients beyond the i32 planes above.
// These scalar i64 transforms follow the same lifting steps, origin rules, and
// level descent as `forward53WithWorkspaceOrigin` and
// `inverse53ReducedCheckedWithWorkspaceOrigin`, so samples that both carry
// transform to identical coefficients.

/// Forward reversible 5/3 over an i64 plane, vertically then horizontally per
/// level (ISO F.4.8). Returns the number of levels applied.
pub fn forward53WideOrigin(
    allocator: std.mem.Allocator,
    data: []i64,
    width: usize,
    height: usize,
    requested_levels: u8,
    x0: u32,
    y0: u32,
) !u8 {
    return forward53WideOriginThreaded(allocator, data, width, height, requested_levels, x0, y0, 1);
}

/// `forward53WideOrigin` with every row and column pass split over up to
/// `threads` workers; integer lifting, so the result never depends on them.
pub fn forward53WideOriginThreaded(
    allocator: std.mem.Allocator,
    data: []i64,
    width: usize,
    height: usize,
    requested_levels: u8,
    x0: u32,
    y0: u32,
    threads: usize,
) !u8 {
    if (width == 0 or height == 0 or data.len != width * height) {
        return TransformError.InvalidDimensions;
    }
    var workers = try WidePassWorkers.init(allocator, data, width, height, threads);
    defer workers.deinit();

    var cur_width = width;
    var cur_height = height;
    var cur_x0 = x0;
    var cur_y0 = y0;
    var done: u8 = 0;
    while (done < requested_levels) : (done += 1) {
        if (cur_width == 0 or cur_height == 0) return requested_levels;
        if (cur_width == 1 and cur_height == 1 and cur_x0 == 0 and cur_y0 == 0) return requested_levels;
        const next_width = lowCountOrigin(cur_width, cur_x0);
        const next_height = lowCountOrigin(cur_height, cur_y0);
        try workers.pass(data, width, cur_width, cur_height, cur_y0, .forward_columns);
        try workers.pass(data, width, cur_width, cur_height, cur_x0, .forward_rows);
        cur_width = next_width;
        cur_height = next_height;
        cur_x0 = ceilDiv2(cur_x0);
        cur_y0 = ceilDiv2(cur_y0);
    }
    return done;
}

/// Inverse reversible 5/3 over an i64 plane down to `reduction` levels below
/// full resolution; returns the reconstructed top-left shape. Every lifting
/// result is checked, so malformed coefficients fail instead of wrapping.
pub fn inverse53WideReducedOrigin(
    allocator: std.mem.Allocator,
    data: []i64,
    width: usize,
    height: usize,
    levels: u8,
    reduction: u8,
    x0: u32,
    y0: u32,
) !ResolutionShape {
    return inverse53WideReducedOriginThreaded(allocator, data, width, height, levels, reduction, x0, y0, 1);
}

/// `inverse53WideReducedOrigin` with every row and column pass split over up
/// to `threads` workers; each lifting result is still checked.
pub fn inverse53WideReducedOriginThreaded(
    allocator: std.mem.Allocator,
    data: []i64,
    width: usize,
    height: usize,
    levels: u8,
    reduction: u8,
    x0: u32,
    y0: u32,
    threads: usize,
) !ResolutionShape {
    if (width == 0 or height == 0 or data.len != width * height) {
        return TransformError.InvalidDimensions;
    }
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

    var workers = try WidePassWorkers.init(allocator, data, width, height, threads);
    defer workers.deinit();
    var level = levels;
    while (level > reduction) {
        level -= 1;
        const shape = shapes[level];
        if (shape.width == 0 or shape.height == 0) continue;
        try workers.pass(data, width, shape.width, shape.height, shape.x0, .inverse_rows);
        try workers.pass(data, width, shape.width, shape.height, shape.y0, .inverse_columns);
    }
    return resolutions[reduction];
}

/// Columns lifted together per vertical batch: their samples of one row are
/// contiguous, so a batch reads each row once instead of once per column.
const wide_column_batch = 8;

/// Below this many samples per pass the workers cost more than they save.
const wide_parallel_min_samples = 1 << 16;

const WidePassKind = enum { forward_rows, forward_columns, inverse_rows, inverse_columns };

/// One worker's share of one horizontal or vertical 5/3 pass over a region of
/// an i64 plane: rows or columns `start..end`, with its own scratch.
const WidePassJob = struct {
    data: []i64,
    width: usize,
    span_width: usize,
    span_height: usize,
    origin: u32,
    kind: WidePassKind,
    start: usize = 0,
    end: usize = 0,
    scratch: []i64,
    result: anyerror!void = {},

    fn run(job: *WidePassJob) void {
        job.result = job.work();
    }

    fn work(job: *WidePassJob) !void {
        switch (job.kind) {
            .forward_rows, .inverse_rows => for (job.start..job.end) |row| {
                const line = job.data[row * job.width ..][0..job.span_width];
                if (job.kind == .forward_rows) {
                    forward53WideLine(line, job.scratch[0..job.span_width], job.origin);
                } else {
                    try inverse53WideLine(line, job.scratch[0..job.span_width], job.origin);
                }
            },
            .forward_columns, .inverse_columns => {
                const height = job.span_height;
                var col = job.start;
                while (col < job.end) {
                    const count = @min(wide_column_batch, job.end - col);
                    // Gather `count` columns into separate lines, row by row.
                    for (0..height) |row| {
                        const source = job.data[row * job.width + col ..][0..count];
                        for (source, 0..) |value, lane| job.scratch[lane * height + row] = value;
                    }
                    const temp = job.scratch[wide_column_batch * height ..][0..height];
                    for (0..count) |lane| {
                        const line = job.scratch[lane * height ..][0..height];
                        if (job.kind == .forward_columns) {
                            forward53WideLine(line, temp, job.origin);
                        } else {
                            try inverse53WideLine(line, temp, job.origin);
                        }
                    }
                    for (0..height) |row| {
                        const destination = job.data[row * job.width + col ..][0..count];
                        for (destination, 0..) |*value, lane| value.* = job.scratch[lane * height + row];
                    }
                    col += count;
                }
            },
        }
    }
};

/// Runs one pass over `items` rows or columns on up to `jobs.len` workers.
fn runWidePass(jobs: []WidePassJob, threads: []std.Thread, template: WidePassJob, items: usize) !void {
    if (items == 0) return;
    const samples = template.span_width * template.span_height;
    const workers = if (samples < wide_parallel_min_samples) 1 else @max(1, @min(jobs.len, items));
    const share = (items + workers - 1) / workers;
    var used: usize = 0;
    var start: usize = 0;
    while (start < items) : (start += share) {
        // Each worker keeps the scratch it was given once.
        const scratch = jobs[used].scratch;
        jobs[used] = template;
        jobs[used].scratch = scratch;
        jobs[used].start = start;
        jobs[used].end = @min(items, start + share);
        used += 1;
    }
    var spawned: usize = 0;
    errdefer for (threads[0..spawned]) |thread| thread.join();
    while (spawned + 1 < used) : (spawned += 1) {
        threads[spawned] = try std.Thread.spawn(.{}, WidePassJob.run, .{&jobs[spawned]});
    }
    jobs[used - 1].run();
    for (threads[0..spawned]) |thread| thread.join();
    spawned = 0;
    for (jobs[0..used]) |job| try job.result;
}

/// Per-worker scratch and job slots for the threaded wide 5/3.
const WidePassWorkers = struct {
    allocator: std.mem.Allocator,
    scratch: []i64,
    jobs: []WidePassJob,
    threads: []std.Thread,

    fn init(allocator: std.mem.Allocator, data: []i64, width: usize, height: usize, threads: usize) !WidePassWorkers {
        const count = @max(1, threads);
        const scratch_len = (wide_column_batch + 1) * @max(width, height);
        const scratch = try allocator.alloc(i64, try std.math.mul(usize, count, scratch_len));
        errdefer allocator.free(scratch);
        const jobs = try allocator.alloc(WidePassJob, count);
        errdefer allocator.free(jobs);
        const thread_slots = try allocator.alloc(std.Thread, count);
        for (jobs, 0..) |*job, index| job.* = .{
            .data = data,
            .width = width,
            .span_width = 0,
            .span_height = 0,
            .origin = 0,
            .kind = .forward_rows,
            .scratch = scratch[index * scratch_len ..][0..scratch_len],
        };
        return .{ .allocator = allocator, .scratch = scratch, .jobs = jobs, .threads = thread_slots };
    }

    fn deinit(self: *WidePassWorkers) void {
        self.allocator.free(self.threads);
        self.allocator.free(self.jobs);
        self.allocator.free(self.scratch);
    }

    fn pass(self: *WidePassWorkers, data: []i64, width: usize, span_width: usize, span_height: usize, origin: u32, kind: WidePassKind) !void {
        const items = switch (kind) {
            .forward_rows, .inverse_rows => span_height,
            .forward_columns, .inverse_columns => span_width,
        };
        try runWidePass(self.jobs, self.threads, .{
            .data = data,
            .width = width,
            .span_width = span_width,
            .span_height = span_height,
            .origin = origin,
            .kind = kind,
            .scratch = &.{},
        }, items);
    }
};

fn forward53WideLine(data: []i64, scratch: []i64, origin: u32) void {
    if ((origin & 1) == 0) {
        if (data.len < 2) return;
        var i: usize = 1;
        while (i < data.len) : (i += 2) {
            const right = if (i + 1 < data.len) data[i + 1] else data[i - 1];
            data[i] -= floorHalfWide(data[i - 1] + right);
        }
        i = 0;
        while (i < data.len) : (i += 2) {
            const left = if (i > 0) data[i - 1] else data[i + 1];
            const right = if (i + 1 < data.len) data[i + 1] else data[i - 1];
            data[i] += floorQuarterBiasedWide(left + right);
        }
        packWide(data, scratch, 0);
        return;
    }
    if (data.len == 1) {
        data[0] *= 2;
        return;
    }
    // Odd reference origin: local even indexes are high-pass samples.
    var i: usize = 0;
    while (i < data.len) : (i += 2) {
        const left = if (i > 0) data[i - 1] else data[i + 1];
        const right = if (i + 1 < data.len) data[i + 1] else data[i - 1];
        data[i] -= floorHalfWide(left + right);
    }
    i = 1;
    while (i < data.len) : (i += 2) {
        const left = data[i - 1];
        const right = if (i + 1 < data.len) data[i + 1] else data[i - 1];
        data[i] += floorQuarterBiasedWide(left + right);
    }
    packWide(data, scratch, 1);
}

fn inverse53WideLine(data: []i64, scratch: []i64, origin: u32) !void {
    if ((origin & 1) == 0) {
        if (data.len < 2) return;
        unpackWide(data, scratch, 0);
        var i: usize = 0;
        while (i < data.len) : (i += 2) {
            const left = if (i > 0) data[i - 1] else data[i + 1];
            const right = if (i + 1 < data.len) data[i + 1] else data[i - 1];
            data[i] = try checkedSubWide(data[i], floorQuarterBiasedWide(try checkedAddWide(left, right)));
        }
        i = 1;
        while (i < data.len) : (i += 2) {
            const right = if (i + 1 < data.len) data[i + 1] else data[i - 1];
            data[i] = try checkedAddWide(data[i], floorHalfWide(try checkedAddWide(data[i - 1], right)));
        }
        return;
    }
    if (data.len == 1) {
        data[0] = @divFloor(data[0], 2);
        return;
    }
    unpackWide(data, scratch, 1);
    var i: usize = 1;
    while (i < data.len) : (i += 2) {
        const left = data[i - 1];
        const right = if (i + 1 < data.len) data[i + 1] else data[i - 1];
        data[i] = try checkedSubWide(data[i], floorQuarterBiasedWide(try checkedAddWide(left, right)));
    }
    i = 0;
    while (i < data.len) : (i += 2) {
        const left = if (i > 0) data[i - 1] else data[i + 1];
        const right = if (i + 1 < data.len) data[i + 1] else data[i - 1];
        data[i] = try checkedAddWide(data[i], floorHalfWide(try checkedAddWide(left, right)));
    }
}

/// Moves the low-pass samples (local index parity `low_parity`) ahead of the
/// high-pass samples.
fn packWide(data: []i64, scratch: []i64, low_parity: usize) void {
    var out: usize = 0;
    var i: usize = low_parity;
    while (i < data.len) : (i += 2) {
        scratch[out] = data[i];
        out += 1;
    }
    i = 1 - low_parity;
    while (i < data.len) : (i += 2) {
        scratch[out] = data[i];
        out += 1;
    }
    @memcpy(data, scratch[0..data.len]);
}

fn unpackWide(data: []i64, scratch: []i64, low_parity: usize) void {
    const lows = if (low_parity == 0) lowCount(data.len) else data.len / 2;
    var packed_index: usize = 0;
    var i: usize = low_parity;
    while (i < data.len) : (i += 2) {
        scratch[i] = data[packed_index];
        packed_index += 1;
    }
    packed_index = lows;
    i = 1 - low_parity;
    while (i < data.len) : (i += 2) {
        scratch[i] = data[packed_index];
        packed_index += 1;
    }
    @memcpy(data, scratch[0..data.len]);
}

fn checkedAddWide(a: i64, b: i64) TransformError!i64 {
    return std.math.add(i64, a, b) catch TransformError.CoefficientOverflow;
}

fn checkedSubWide(a: i64, b: i64) TransformError!i64 {
    return std.math.sub(i64, a, b) catch TransformError.CoefficientOverflow;
}

test "wide 5/3 matches the i32 transform and round-trips 38-bit samples" {
    const allocator = std.testing.allocator;
    var prng = std.Random.DefaultPrng.init(0x5eed_0053);
    const random = prng.random();
    // The wider shapes cross every column-strip width of the i32 path
    // (four vectors, one vector, scalar tail).
    const shapes = [_][4]u32{
        .{ 17, 13, 0, 0 }, .{ 9, 11, 3, 5 },  .{ 1, 7, 1, 0 },   .{ 32, 1, 0, 3 },
        .{ 2, 2, 1, 1 },   .{ 77, 45, 0, 0 }, .{ 45, 70, 2, 0 }, .{ 103, 38, 1, 2 },
    };
    for (shapes) |shape| {
        const width: usize = shape[0];
        const height: usize = shape[1];
        const narrow = try allocator.alloc(i32, width * height);
        defer allocator.free(narrow);
        const wide = try allocator.alloc(i64, width * height);
        defer allocator.free(wide);
        for (narrow, wide) |*n, *w| {
            n.* = random.intRangeAtMost(i32, -(1 << 15), (1 << 15) - 1);
            w.* = n.*;
        }
        var workspace = try Workspace.init(allocator, @max(width, height));
        defer workspace.deinit();
        const levels = try forward53WithWorkspaceOrigin(&workspace, narrow, width, height, 4, shape[2], shape[3]);
        try std.testing.expectEqual(levels, try forward53WideOrigin(allocator, wide, width, height, 4, shape[2], shape[3]));
        for (narrow, wide) |n, w| try std.testing.expectEqual(@as(i64, n), w);
        _ = try inverse53ReducedWithWorkspaceOrigin(&workspace, narrow, width, height, levels, 0, shape[2], shape[3]);
        _ = try inverse53WideReducedOrigin(allocator, wide, width, height, levels, 0, shape[2], shape[3]);
        for (narrow, wide) |n, w| try std.testing.expectEqual(@as(i64, n), w);

        // 38-bit signed samples round-trip exactly.
        const original = try allocator.alloc(i64, width * height);
        defer allocator.free(original);
        for (original) |*value| value.* = random.intRangeAtMost(i64, -(1 << 37), (1 << 37) - 1);
        @memcpy(wide, original);
        const applied = try forward53WideOrigin(allocator, wide, width, height, 4, shape[2], shape[3]);
        _ = try inverse53WideReducedOrigin(allocator, wide, width, height, applied, 0, shape[2], shape[3]);
        try std.testing.expectEqualSlices(i64, original, wide);
    }
}
