/// The raw topic: heat pump replies published whole, as hex (`PublishRaw`, CE-038).
///
/// Meant for collecting the bytes no topic decodes yet. Only replies to the queries the
/// loop sends anyway are published; nothing extra is asked of the pump.

const std = @import("std");
const telemetry = @import("telemetry.zig");

/// The main data block (`0x10`) or the extra one (`0x21`, CE-033); also the last level
/// of the topic.
pub const Kind = enum { main, extra };

/// `<raw base>/<kind>`. Without `Mqtt_raw_base` the base is `raw` beside a topic base
/// that ends in `/main`, HeishaMon's layout, and `<topic base>/raw` for any other.
pub fn topic(buf: *[telemetry.MAX_TOPIC_LEN]u8, raw_base: []const u8, topic_base: []const u8, kind: Kind) ?[]const u8 {
    if (raw_base.len > 0) return telemetry.join(buf, raw_base, @tagName(kind));
    const root = std.mem.cutSuffix(u8, topic_base, "/main") orelse topic_base;
    return telemetry.join(buf, root, switch (kind) {
        .main => "raw/main",
        .extra => "raw/extra",
    });
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

const testing = std.testing;

test "raw topic base" {
    var buf: [telemetry.MAX_TOPIC_LEN]u8 = undefined;
    try testing.expectEqualStrings("panasonic_heat_pump/raw/main", topic(&buf, "", "panasonic_heat_pump/main", .main).?);
    try testing.expectEqualStrings("hp/raw/extra", topic(&buf, "", "hp", .extra).?);
    try testing.expectEqualStrings("domain/raw/main", topic(&buf, "", "domain", .main).?);
    try testing.expectEqualStrings("x/y/main", topic(&buf, "x/y", "panasonic_heat_pump/main", .main).?);
    try testing.expect(topic(&buf, "x" ** telemetry.MAX_TOPIC_LEN, "hp", .main) == null);
}
