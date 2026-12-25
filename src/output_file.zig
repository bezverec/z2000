const std = @import("std");

/// The file an output is written to. A write can fail part-way: rows reach a
/// streamed image as they are decoded, so a decode that fails later has
/// written by then, and any write can run out of space. To keep that away
/// from the destination, the file is created next to it under a temporary
/// name, `<path>.<8 hex digits>.tmp`, and takes the destination's name only
/// when it is complete. Until then an earlier file of that name is as it was,
/// and after a failure it still is.
///
/// Replacing a name is not the same as rewriting a file, so the destination
/// is written in place, as every destination used to be, where the
/// difference would show: when it is not a regular file (a device such as
/// `NUL` or `/dev/null`, a pipe, a symbolic link), when the file has other
/// hard links, and when no file can be created next to it. A complete file
/// whose temporary name cannot be exchanged for the destination's is copied
/// over the destination. In place there is no earlier content to return to
/// after a failure; a regular file is then removed, so that nothing under the
/// destination's name looks like a result, and anything else is left alone.
pub const OutputFile = struct {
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

    pub fn create(io: std.Io, allocator: std.mem.Allocator, path: []const u8) !OutputFile {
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
            // it in place was refused, and so is replacing it, before the
            // first byte is written and not after the last.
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
    pub fn commit(self: *OutputFile) !void {
        self.file.close(self.io);
        self.open = false;
        if (self.unfinished == .temporary) {
            const cwd = std.Io.Dir.cwd();
            cwd.rename(self.temporary_path, cwd, self.path, self.io) catch {
                // The name cannot be replaced. On Windows that is an
                // earlier file another program holds open, a viewer
                // showing it: such a file can be rewritten and not
                // replaced. Rewriting it is what was done before, and the
                // file to write is complete by now.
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
        // does not get all of the file is removed like one written in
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
    pub fn discard(self: *OutputFile) void {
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

/// Writes `parts`, one after another, as the file `path`, through an
/// `OutputFile`: the destination has all of them or is as it was.
pub fn write(io: std.Io, allocator: std.mem.Allocator, path: []const u8, parts: []const []const u8) !void {
    var output = try OutputFile.create(io, allocator, path);
    errdefer output.discard();
    for (parts) |part| try output.file.writeStreamingAll(io, part);
    try output.commit();
}
