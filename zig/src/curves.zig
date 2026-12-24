/// Heat and cool curves: the `SetCurves` command and the `Curves` state topic.
///
/// Both use HeishaMon's JSON:
///
///     {"zone1":{"heat":{"target":{"high":35,"low":25},"outside":{"high":15,"low":-15}},
///               "cool":{...}},"zone2":{...}}
///
/// A command may name any subset. Every value left out stays 0x00 in the frame,
/// which the pump reads as "keep the current setting". The pump reports the curves at
/// the same bytes it takes them at, so the state topic can be sent back as a command.

const std = @import("std");
const frame = @import("frame.zig");

/// Room for the state JSON with every value at its longest, "-128".
pub const MAX_STATE_LEN: usize = 400;

/// One temperature of a command, or nothing. A type of its own because `std.json`
/// also reads a number from a string, and "35" in quotes is not what HeishaMon takes.
const Value = struct {
    v: ?i32 = null,

    pub fn jsonParse(allocator: std.mem.Allocator, source: anytype, options: std.json.ParseOptions) !Value {
        return switch (try source.peekNextTokenType()) {
            .number => .{ .v = try std.json.innerParse(i32, allocator, source, options) },
            .null => blk: {
                _ = try source.next();
                break :blk .{};
            },
            else => error.UnexpectedToken,
        };
    }
};
const Limits = struct { high: Value = .{}, low: Value = .{} };
const Curve = struct { target: Limits = .{}, outside: Limits = .{} };
const Zone = struct { heat: Curve = .{}, cool: Curve = .{} };
const Zones = struct { zone1: Zone = .{}, zone2: Zone = .{} };

/// First frame byte of each curve. Its four bytes are target high, target low,
/// outside low, outside high, each a temperature plus 128.
const Z1_HEAT = 75;
const Z2_HEAT = 79;
const Z1_COOL = 86;
const Z2_COOL = 90;

/// Writes the values of a `SetCurves` payload into `out`, a zeroed frame whose header
/// is already set. An unknown or repeated key, anything after the object, a value
/// outside -127..127 (-128 would encode as "keep") or no value at all refuses the
/// whole command: half an update to a heating curve is worse than none.
pub fn encodeSetCurves(input: []const u8, out: []u8) error{InvalidPayload}!void {
    // Only the scanner's nesting stack and an occasional number land here.
    var memory: [1024]u8 = undefined;
    var fba = std.heap.FixedBufferAllocator.init(&memory);
    const zones = std.json.parseFromSliceLeaky(Zones, fba.allocator(), input, .{}) catch
        return error.InvalidPayload;

    var set: usize = 0;
    set += try encodeCurve(zones.zone1.heat, out[Z1_HEAT..][0..4]);
    set += try encodeCurve(zones.zone2.heat, out[Z2_HEAT..][0..4]);
    set += try encodeCurve(zones.zone1.cool, out[Z1_COOL..][0..4]);
    set += try encodeCurve(zones.zone2.cool, out[Z2_COOL..][0..4]);
    if (set == 0) return error.InvalidPayload;
}

fn encodeCurve(curve: Curve, out: *[4]u8) error{InvalidPayload}!usize {
    var set: usize = 0;
    const values = [4]Value{ curve.target.high, curve.target.low, curve.outside.low, curve.outside.high };
    for (values, out) |value, *byte| {
        const v = value.v orelse continue;
        if (v < -127 or v > 127) return error.InvalidPayload;
        byte.* = @intCast(v + 128);
        set += 1;
    }
    return set;
}

/// The curves in a data frame, as a complete `SetCurves` payload.
pub fn state(data: []const u8, buf: *[MAX_STATE_LEN]u8) []const u8 {
    std.debug.assert(data.len >= frame.DATA_MESSAGE_LENGTH);
    var w = std.Io.Writer.fixed(buf);
    writeZone(&w, "{\"zone1\":", data, Z1_HEAT, Z1_COOL) catch unreachable;
    writeZone(&w, ",\"zone2\":", data, Z2_HEAT, Z2_COOL) catch unreachable;
    w.writeAll("}") catch unreachable;
    return w.buffered();
}

fn writeZone(w: *std.Io.Writer, key: []const u8, data: []const u8, heat: usize, cool: usize) !void {
    try w.writeAll(key);
    try writeCurve(w, "{\"heat\":", data[heat..][0..4]);
    try writeCurve(w, ",\"cool\":", data[cool..][0..4]);
    try w.writeAll("}");
}

fn writeCurve(w: *std.Io.Writer, key: []const u8, b: *const [4]u8) !void {
    try w.print("{s}{{\"target\":{{\"high\":{d},\"low\":{d}}},\"outside\":{{\"high\":{d},\"low\":{d}}}}}", .{
        key,
        @as(i32, b[0]) - 128,
        @as(i32, b[1]) - 128,
        @as(i32, b[3]) - 128,
        @as(i32, b[2]) - 128,
    });
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

const testing = std.testing;

fn encodeForTest(input: []const u8) ![110]u8 {
    var out = [_]u8{0} ** 110;
    try encodeSetCurves(input, &out);
    return out;
}

test "a partial SetCurves changes only the bytes named" {
    const out = try encodeForTest(
        \\{"zone2":{"heat":{"target":{"low":32}}}}
    );
    for (out, 0..) |b, i| try testing.expectEqual(@as(u8, if (i == 80) 160 else 0), b);
}

test "a full SetCurves maps all 16 values" {
    const out = try encodeForTest(
        \\{"zone1":{"heat":{"target":{"high":45,"low":35},"outside":{"high":7,"low":-20}},
        \\ "cool":{"target":{"high":15,"low":10},"outside":{"high":30,"low":20}}},
        \\ "zone2":{"heat":{"target":{"high":44,"low":32},"outside":{"high":8,"low":-19}},
        \\ "cool":{"target":{"high":16,"low":11},"outside":{"high":31,"low":21}}}}
    );
    // Within a curve: target high, target low, outside low, outside high.
    try testing.expectEqualSlices(u8, &.{ 173, 163, 108, 135, 172, 160, 109, 136 }, out[75..83]);
    try testing.expectEqualSlices(u8, &.{ 0, 0, 0 }, out[83..86]);
    try testing.expectEqualSlices(u8, &.{ 143, 138, 148, 158, 144, 139, 149, 159 }, out[86..94]);
    for (out[0..75]) |b| try testing.expectEqual(@as(u8, 0), b);
    for (out[94..]) |b| try testing.expectEqual(@as(u8, 0), b);
}

test "the ends of the SetCurves range" {
    const out = try encodeForTest(
        \\{"zone1":{"heat":{"outside":{"high":127,"low":-127}}}}
    );
    try testing.expectEqual(@as(u8, 1), out[77]);
    try testing.expectEqual(@as(u8, 255), out[78]);
}

test "bad SetCurves payloads are refused" {
    const bad = [_][]const u8{
        "",
        "{}",
        "null",
        "45",
        "[]",
        "not json",
        \\{"zone1":
        ,
        \\{"zone1":{"heat":{"target":{}}}}
        ,
        \\{"zone1":{"heat":{"target":{"high":null}}}}
        ,
        \\{"zone3":{"heat":{"target":{"high":35}}}}
        ,
        \\{"zone1":{"heat":{"target":{"hihg":35}}}}
        ,
        \\{"zone1":{"heat":{"target":{"high":"35"}}}}
        ,
        \\{"zone1":{"heat":{"target":{"high":35.5}}}}
        ,
        \\{"zone1":{"heat":{"target":{"high":35,"high":36}}}}
        ,
        \\{"zone2":{"heat":{"target":{"low":32}}}} x
        ,
        \\{"zone2":{"heat":{"target":{"low":128}}}}
        ,
        \\{"zone2":{"heat":{"target":{"low":-128}}}}
        ,
        \\{"zone2":{"heat":{"target":{"low":99999999999}}}}
        ,
        // One good value does not carry a bad one along.
        \\{"zone1":{"heat":{"target":{"high":35}}},"zone2":{"heat":{"target":{"low":200}}}}
        ,
        "[" ** 512,
    };
    for (bad) |payload| {
        testing.expectError(error.InvalidPayload, encodeForTest(payload)) catch |err| {
            std.debug.print("accepted: {s}\n", .{payload});
            return err;
        };
    }
}

test "Curves state is one line of the SetCurves JSON, and encodes back to the same bytes" {
    var data = [_]u8{0} ** frame.DATA_MESSAGE_LENGTH;
    @memcpy(data[75..83], &[_]u8{ 173, 163, 108, 135, 173, 160, 108, 135 });
    @memcpy(data[86..94], &[_]u8{ 143, 138, 148, 158, 143, 138, 148, 158 });
    var buf: [MAX_STATE_LEN]u8 = undefined;
    const json = state(&data, &buf);
    try testing.expectEqualStrings(
        "{\"zone1\":{\"heat\":{\"target\":{\"high\":45,\"low\":35},\"outside\":{\"high\":7,\"low\":-20}}," ++
            "\"cool\":{\"target\":{\"high\":15,\"low\":10},\"outside\":{\"high\":30,\"low\":20}}}," ++
            "\"zone2\":{\"heat\":{\"target\":{\"high\":45,\"low\":32},\"outside\":{\"high\":7,\"low\":-20}}," ++
            "\"cool\":{\"target\":{\"high\":15,\"low\":10},\"outside\":{\"high\":30,\"low\":20}}}}",
        json,
    );
    const back = try encodeForTest(json);
    try testing.expectEqualSlices(u8, data[75..83], back[75..83]);
    try testing.expectEqualSlices(u8, data[86..94], back[86..94]);

    // The longest state there is: every value "-128".
    @memset(&data, 0);
    try testing.expect(state(&data, &buf).len <= MAX_STATE_LEN);
}
