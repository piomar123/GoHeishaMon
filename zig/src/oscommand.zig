/// Runs one external command without blocking the poll loop (`OSCommand`, CE-023).
///
/// The loop is a single thread that also serves the heat pump, so nothing here waits:
/// `start` forks and returns, and `service` takes what the command has written, notices
/// that it has ended, and enforces the time limit. No shell is involved: the line is
/// split on spaces and executed directly, as the Go collector does.

const std = @import("std");
const builtin = @import("builtin");
const c = std.c;

/// How long a command may run before it and its children are killed.
pub const TIMEOUT_MS: i64 = 30_000;
/// How often a running command is looked at.
pub const POLL_MS: i64 = 100;
/// The result fits one MQTT message of the session (`mqtt.MAX_PAYLOAD`).
pub const MAX_RESULT: usize = 512;
/// Longest command line, and most words in it, the program included.
pub const MAX_LINE: usize = 512;
pub const MAX_ARGS: usize = 32;

const TRUNCATED = "...(truncated)";
/// Longest thing after the output: " - exit status 255", " - signal 127", " - timeout".
const MAX_OUTCOME = " - exit status 255".len;
/// Output kept; what a command writes beyond it is read and dropped.
const MAX_OUTPUT = MAX_RESULT - TRUNCATED.len - MAX_OUTCOME;
/// Output taken per call at most, so a command that writes without end cannot keep the
/// loop here.
const MAX_READ_PER_CALL = 64 * 1024;

extern "c" fn execvp(file: [*:0]const u8, argv: [*:null]const ?[*:0]const u8) c_int;

pub const Error = error{ Busy, Empty, TooLong, TooManyArgs, SpawnFailed };

pub const Runner = struct {
    /// The command, which is also its process group; 0 when idle.
    pid: c.pid_t = 0,
    /// Reading end of its output.
    fd: c.fd_t = -1,
    kill_at_ms: i64 = 0,
    timed_out: bool = false,
    truncated: bool = false,
    out: [MAX_RESULT]u8 = undefined,
    out_len: usize = 0,

    /// Starts `line`, split on single spaces. The result of the previous command, if the
    /// caller still holds it, is overwritten.
    pub fn start(self: *Runner, line: []const u8, now_ms: i64) Error!void {
        if (self.pid != 0) return error.Busy;
        if (line.len > MAX_LINE) return error.TooLong;
        if (std.mem.trim(u8, line, " ").len == 0) return error.Empty;

        // Everything the child needs is prepared here: after the fork it may only make
        // system calls.
        var text: [MAX_LINE + 1]u8 = undefined;
        @memcpy(text[0..line.len], line);
        text[line.len] = 0;
        var argv = [_:null]?[*:0]const u8{null} ** MAX_ARGS;
        var argc: usize = 0;
        var at: usize = 0;
        while (true) {
            if (argc == MAX_ARGS) return error.TooManyArgs;
            const end = std.mem.indexOfScalarPos(u8, text[0..line.len], at, ' ') orelse line.len;
            text[end] = 0;
            argv[argc] = text[at..end :0].ptr;
            argc += 1;
            if (end == line.len) break;
            at = end + 1;
        }

        var pipe: [2]c.fd_t = undefined;
        if (c.pipe2(&pipe, .{ .CLOEXEC = true, .NONBLOCK = true }) != 0) return error.SpawnFailed;
        const pid = c.fork();
        if (pid < 0) {
            _ = c.close(pipe[0]);
            _ = c.close(pipe[1]);
            return error.SpawnFailed;
        }
        if (pid == 0) runChild(&argv, pipe[1]);

        _ = c.close(pipe[1]);
        // In the child as well; whichever comes first, the group exists before a kill.
        _ = c.setpgid(pid, pid);
        self.* = .{ .pid = pid, .fd = pipe[0], .kill_at_ms = now_ms +| TIMEOUT_MS };
    }

    /// Null while running or idle; otherwise the finished command's result, once:
    /// `<output> - <error>`, as the Go collector writes it. The slice is valid until the
    /// next `start`.
    pub fn service(self: *Runner, now_ms: i64) ?[]const u8 {
        if (self.pid == 0) return null;
        self.drain();
        // The process ending is what ends the command, not its output closing: a daemon
        // it started may hold that open for good.
        var status: c_int = 0;
        const got = c.waitpid(self.pid, &status, c.W.NOHANG);
        if (got == 0) {
            if (!self.timed_out and now_ms >= self.kill_at_ms) {
                self.timed_out = true;
                _ = c.kill(-self.pid, .KILL);
            }
            return null;
        }
        if (got < 0 and c.errno(got) == .INTR) return null;

        // What it wrote between the read above and its end.
        self.drain();
        _ = c.close(self.fd);
        self.pid = 0;
        self.fd = -1;
        if (self.truncated) self.append(TRUNCATED);
        var buf: [MAX_OUTCOME]u8 = undefined;
        self.append(self.outcome(@bitCast(status), &buf));
        return self.out[0..self.out_len];
    }

    /// When `service` next wants to run: `maxInt` when idle.
    pub fn deadline(self: *const Runner, now_ms: i64) i64 {
        return if (self.pid == 0) std.math.maxInt(i64) else now_ms +| POLL_MS;
    }

    fn drain(self: *Runner) void {
        var chunk: [4096]u8 = undefined;
        var total: usize = 0;
        while (total < MAX_READ_PER_CALL) {
            const n = c.read(self.fd, &chunk, chunk.len);
            if (n <= 0) return; // nothing now, the end, or an interruption: next call
            const got: usize = @intCast(n);
            total += got;
            const kept = @min(got, MAX_OUTPUT - self.out_len);
            self.append(chunk[0..kept]);
            if (kept < got) self.truncated = true;
        }
    }

    fn append(self: *Runner, text: []const u8) void {
        @memcpy(self.out[self.out_len..][0..text.len], text);
        self.out_len += text.len;
    }

    fn outcome(self: *const Runner, status: u32, buf: *[MAX_OUTCOME]u8) []const u8 {
        if (self.timed_out) return " - timeout";
        if (c.W.IFSIGNALED(status)) {
            return std.fmt.bufPrint(buf, " - signal {d}", .{@intFromEnum(c.W.TERMSIG(status))}) catch unreachable;
        }
        const code = c.W.EXITSTATUS(status);
        if (code == 0) return " - ";
        return std.fmt.bufPrint(buf, " - exit status {d}", .{code}) catch unreachable;
    }
};

/// The child, between fork and exec: system calls only.
fn runChild(argv: [*:null]const ?[*:0]const u8, out: c.fd_t) noreturn {
    // A group of its own, so the time limit reaches what the command starts.
    _ = c.setpgid(0, 0);
    // An ignored SIGPIPE and a blocked signal would both survive the exec.
    const default = c.Sigaction{
        .handler = .{ .handler = c.SIG.DFL },
        .mask = std.posix.sigemptyset(),
        .flags = 0,
    };
    _ = c.sigaction(.PIPE, &default, null);
    _ = c.sigaction(.TERM, &default, null);
    _ = c.sigaction(.INT, &default, null);
    _ = c.sigaction(.HUP, &default, null);
    const none = std.posix.sigemptyset();
    _ = c.sigprocmask(c.SIG.SETMASK, &none, null);

    const null_fd = c.open("/dev/null", .{ .ACCMODE = .RDONLY });
    if (null_fd < 0 or c.dup2(null_fd, 0) < 0 or c.dup2(out, 1) < 0 or c.dup2(out, 2) < 0) c._exit(127);
    // The pipe was made non-blocking for the reader; the command must not see that.
    // `NONBLOCK` belongs to each end's own description, so this leaves the reader alone.
    _ = c.fcntl(1, c.F.SETFL, @as(c_int, 0));
    // The serial port and the broker connection are not the command's to hold: a daemon
    // it starts would keep them open after this process is gone.
    var fd: c.fd_t = 3;
    while (fd < 256) : (fd += 1) _ = c.close(fd);

    _ = execvp(argv[0].?, argv);
    c._exit(127);
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

const testing = std.testing;

fn linuxOnly() !void {
    if (builtin.os.tag != .linux) return error.SkipZigTest;
}

fn sleepMs(ms: isize) void {
    const t = c.timespec{ .sec = 0, .nsec = ms * std.time.ns_per_ms };
    _ = c.nanosleep(&t, null);
}

/// Services the runner at a standing clock until the result is there, for at most two
/// real seconds.
fn finish(r: *Runner, now_ms: i64) ![]const u8 {
    for (0..400) |_| {
        if (r.service(now_ms)) |out| return out;
        sleepMs(5);
    }
    return error.NoResult;
}

fn runLine(r: *Runner, line: []const u8) ![]const u8 {
    try r.start(line, 0);
    return finish(r, 0);
}

/// Writes a script and returns the line that runs it.
fn scriptLine(tmp: *testing.TmpDir, text: []const u8, buf: []u8) ![]const u8 {
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "s", .data = text });
    return std.fmt.bufPrint(buf, "sh .zig-cache/tmp/{s}/s", .{tmp.sub_path});
}

test "output and success" {
    try linuxOnly();
    var r = Runner{};
    try testing.expectEqualStrings("hi\n - ", try runLine(&r, "echo hi"));
    // Once: the next call has nothing to say, and the runner takes another command.
    try testing.expect(r.service(0) == null);
    try testing.expectEqualStrings("again\n - ", try runLine(&r, "echo again"));
}

test "a failing command" {
    try linuxOnly();
    var r = Runner{};
    try testing.expectEqualStrings(" - exit status 1", try runLine(&r, "false"));
}

test "a command that is not there" {
    try linuxOnly();
    var r = Runner{};
    try testing.expectEqualStrings(" - exit status 127", try runLine(&r, "/no/such"));
}

test "a command killed by a signal" {
    try linuxOnly();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var buf: [128]u8 = undefined;
    var r = Runner{};
    try testing.expectEqualStrings(" - signal 15", try runLine(&r, try scriptLine(&tmp, "kill -15 $$\n", &buf)));
}

test "no shell" {
    try linuxOnly();
    var r = Runner{};
    try testing.expectEqualStrings("$HOME ; ls\n - ", try runLine(&r, "echo $HOME ; ls"));
}

test "standard error is part of the output, and standard input is empty" {
    try linuxOnly();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var buf: [128]u8 = undefined;
    var r = Runner{};
    try testing.expectEqualStrings("oops\n - exit status 3", try runLine(&r, try scriptLine(&tmp, "cat\necho oops >&2\nexit 3\n", &buf)));
}

test "long output is cut" {
    try linuxOnly();
    var r = Runner{};
    const out = try runLine(&r, "seq 1 5000");
    try testing.expect(out.len <= MAX_RESULT);
    try testing.expect(std.mem.startsWith(u8, out, "1\n2\n3\n"));
    try testing.expect(std.mem.endsWith(u8, out, "...(truncated) - "));
}

test "the command inherits no other descriptor" {
    try linuxOnly();
    // What the serial port would be if it had been opened without CLOEXEC.
    const leaked = c.dup(0);
    try testing.expect(leaked > 2);
    defer _ = c.close(leaked);
    var r = Runner{};
    // 3 is the directory `ls` itself reads.
    try testing.expectEqualStrings("0\n1\n2\n3\n - ", try runLine(&r, "ls /proc/self/fd"));
}

test "a command that never exits is killed after 30 s, with its children" {
    try linuxOnly();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var buf: [128]u8 = undefined;
    var r = Runner{};
    try r.start(try scriptLine(&tmp, "sleep 1000 &\necho $!\nwait\n", &buf), 1_000);
    for (0..100) |_| {
        try testing.expect(r.service(1_000 + TIMEOUT_MS - 1) == null);
        if (r.out_len > 0) break;
        sleepMs(5);
    }
    const out = try finish(&r, 1_000 + TIMEOUT_MS);
    try testing.expect(std.mem.endsWith(u8, out, "\n - timeout"));
    const child = try std.fmt.parseInt(c.pid_t, out[0 .. out.len - "\n - timeout".len], 10);
    // An orphan's entry stays until init reaps it.
    for (0..200) |_| {
        if (c.kill(child, @enumFromInt(0)) != 0) return;
        sleepMs(5);
    }
    return error.ChildSurvived;
}

test "a command that never stops writing neither holds the loop nor escapes the limit" {
    try linuxOnly();
    var r = Runner{};
    try r.start("yes", 0);
    for (0..20) |_| {
        try testing.expect(r.service(0) == null);
        sleepMs(1);
    }
    const out = try finish(&r, TIMEOUT_MS);
    try testing.expect(std.mem.endsWith(u8, out, "...(truncated) - timeout"));
    try testing.expect(out.len <= MAX_RESULT);
}

test "a background child does not hold the result back, and lives on" {
    try linuxOnly();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var buf: [128]u8 = undefined;
    var r = Runner{};
    // The child keeps the output open for as long as it lives, like a daemon can.
    const out = try runLine(&r, try scriptLine(&tmp, "sleep 3 &\necho $!\n", &buf));
    try testing.expect(std.mem.endsWith(u8, out, "\n - "));
    const child = try std.fmt.parseInt(c.pid_t, out[0 .. out.len - "\n - ".len], 10);
    try testing.expectEqual(@as(c_int, 0), c.kill(child, @enumFromInt(0)));
}

test "a second command while one runs is refused with Busy" {
    try linuxOnly();
    var r = Runner{};
    try testing.expectEqual(@as(i64, std.math.maxInt(i64)), r.deadline(5));
    try r.start("sleep 1000", 0);
    try testing.expectError(error.Busy, r.start("echo hi", 0));
    try testing.expectEqual(@as(i64, 5 + POLL_MS), r.deadline(5));
    try testing.expectEqualStrings(" - timeout", try finish(&r, TIMEOUT_MS));
    try testing.expectEqual(@as(i64, std.math.maxInt(i64)), r.deadline(5));
}

test "lines that cannot be run" {
    var r = Runner{};
    try testing.expectError(error.Empty, r.start("", 0));
    try testing.expectError(error.Empty, r.start("   ", 0));
    try testing.expectError(error.TooManyArgs, r.start("x" ++ " x" ** 32, 0));
    try testing.expectError(error.TooLong, r.start("x" ** 513, 0));
}
