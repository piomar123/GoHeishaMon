/// The heartbeat file (`HeartbeatFile`, CE-039): its modification time is when the
/// heat pump last answered, for a script that cannot read MQTT, such as one that blinks
/// an LED.

const std = @import("std");

/// Sets the file's modification time to now, creating it if needed. The content is
/// left alone. False when that did not work.
///
/// `futimens` comes from the C library because musl falls back to the older system call
/// on a kernel without the 64-bit one, such as the CZ-TAW1's 3.14. `NONBLOCK` is for a
/// path that turns out to be a pipe: opening one must not stop the poll loop.
pub fn touch(path: []const u8) bool {
    var buf: [256]u8 = undefined;
    if (path.len == 0 or path.len >= buf.len) return false;
    const z = std.fmt.bufPrintZ(&buf, "{s}", .{path}) catch return false;
    const fd = std.c.open(z, .{ .ACCMODE = .WRONLY, .CREAT = true, .CLOEXEC = true, .NONBLOCK = true }, @as(std.c.mode_t, 0o644));
    if (fd < 0) return false;
    defer _ = std.c.close(fd);
    return std.c.futimens(fd, null) == 0;
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

const testing = std.testing;

fn mtimeOf(path: [:0]const u8) !i64 {
    const file = try std.Io.Dir.cwd().openFile(testing.io, path, .{});
    defer file.close(testing.io);
    return @intCast(@divFloor((try file.stat(testing.io)).mtime.nanoseconds, std.time.ns_per_s));
}

test "touch creates the file, and refreshes the time of one that exists" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var buf: [256]u8 = undefined;
    const path = try std.fmt.bufPrintZ(&buf, ".zig-cache/tmp/{s}/packet", .{tmp.sub_path});

    try testing.expect(touch(path));
    const created = try mtimeOf(path);

    const fd = std.c.open(path, .{ .ACCMODE = .WRONLY });
    try testing.expect(fd >= 0);
    defer _ = std.c.close(fd);
    try testing.expectEqual(@as(isize, 3), std.c.write(fd, "abc", 3));
    const old = [2]std.c.timespec{ .{ .sec = 1_000_000, .nsec = 0 }, .{ .sec = 1_000_000, .nsec = 0 } };
    try testing.expectEqual(@as(c_int, 0), std.c.futimens(fd, &old));
    try testing.expectEqual(@as(i64, 1_000_000), try mtimeOf(path));

    try testing.expect(touch(path));
    try testing.expect(try mtimeOf(path) >= created);
    // The content is somebody else's business.
    const file = try std.Io.Dir.cwd().openFile(testing.io, path, .{});
    defer file.close(testing.io);
    try testing.expectEqual(@as(u64, 3), (try file.stat(testing.io)).size);
}

test "touch says no when the file cannot be written" {
    try testing.expect(!touch("/no/such/directory/packet"));
    try testing.expect(!touch(""));
    try testing.expect(!touch("x" ** 1000));
}
