/// Differential tests for topic table and full packet decode.
/// Loads testdata/heishamon/topic_table.json and testdata/heishamon/packet.json,
/// which hold HeishaMon's table and its values for a captured packet (CE-035).

const std = @import("std");
const protocol = @import("protocol");
const topics = protocol.topics;
const fixture_reader = @import("fixture_reader.zig");

test "topic table metadata from fixture" {
    const content = try fixture_reader.readFixture(std.testing.allocator, "testdata/heishamon/topic_table.json");
    defer std.testing.allocator.free(content);

    var parsed = try std.json.parseFromSlice(std.json.Value, std.testing.allocator, content, .{});
    defer parsed.deinit();

    const fixture_topics = parsed.value.object.get("topics").?.array;
    try std.testing.expectEqual(@as(usize, topics.NUMBER_OF_TOPICS), fixture_topics.items.len);

    for (fixture_topics.items) |ft| {
        const idx: usize = @intCast(ft.object.get("index").?.integer);
        const expected_name = ft.object.get("topic_name").?.string;
        const expected_bit: u8 = @intCast(ft.object.get("topic_bit").?.integer);
        const expected_func = ft.object.get("topic_function").?.string;
        const expected_unit = ft.object.get("topic_unit").?.string;
        const expected_a2m = ft.object.get("topic_a2m").?.string;
        const expected_type = ft.object.get("topic_type").?.string;
        const expected_display_unit = ft.object.get("topic_display_unit").?.string;

        const expected_template = ft.object.get("topic_value_template").?.string;

        const topic = topics.AllTopics[idx];
        try std.testing.expectEqual(idx, topic.index);
        try std.testing.expectEqualStrings(expected_name, topic.topic_name);
        try std.testing.expectEqual(expected_bit, topic.topic_bit);
        try std.testing.expectEqualStrings(expected_func, topic.topic_function);
        try std.testing.expectEqualStrings(expected_unit, topic.topic_unit);
        try std.testing.expectEqualStrings(expected_a2m, topic.topic_a2m);
        try std.testing.expectEqualStrings(expected_type, topic.topic_type);
        try std.testing.expectEqualStrings(expected_display_unit, topic.topic_display_unit);
        try std.testing.expectEqualStrings(expected_template, topic.topic_value_template);
    }
}

/// A reply captured from a heat pump, and the value of every topic in it.
const Packet = struct {
    parsed: std.json.Parsed(std.json.Value),
    content: []const u8,
    data: [203]u8,

    fn load() !Packet {
        const content = try fixture_reader.readFixture(std.testing.allocator, "testdata/heishamon/packet.json");
        errdefer std.testing.allocator.free(content);
        var parsed = try std.json.parseFromSlice(std.json.Value, std.testing.allocator, content, .{});
        errdefer parsed.deinit();
        var data: [203]u8 = undefined;
        const bytes = try std.fmt.hexToBytes(&data, parsed.value.object.get("hex").?.string);
        try std.testing.expectEqual(data.len, bytes.len);
        return .{ .parsed = parsed, .content = content, .data = data };
    }

    fn deinit(self: *Packet) void {
        self.parsed.deinit();
        std.testing.allocator.free(self.content);
    }
};

test "every value of the captured packet matches the Go build" {
    var packet = try Packet.load();
    defer packet.deinit();

    const results = packet.parsed.value.object.get("topics").?.array;
    try std.testing.expectEqual(@as(usize, topics.NUMBER_OF_TOPICS), results.items.len);
    for (results.items, 0..) |result, idx| {
        try std.testing.expectEqual(@as(i64, @intCast(idx)), result.object.get("index").?.integer);
        const name = result.object.get("name").?.string;
        const want = result.object.get("value").?.string;
        try std.testing.expectEqualStrings(name, topics.AllTopics[idx].topic_name);

        var buf: [32]u8 = undefined;
        const got = topics.decodeTopic(&topics.AllTopics[idx], &packet.data, &buf);
        std.testing.expectEqualStrings(want, got) catch |err| {
            std.debug.print("FAIL: TOP{d} {s}: expected '{s}', got '{s}'\n", .{ idx, name, want, got });
            return err;
        };
    }
}

test "the topics after TOP94 are HeishaMon's TOP95 to TOP143" {
    try std.testing.expectEqual(@as(usize, 144), topics.NUMBER_OF_TOPICS);
    var packet = try Packet.load();
    defer packet.deinit();
    const Want = struct { index: usize, name: []const u8, value: []const u8 };
    const wants = [_]Want{
        .{ .index = 95, .name = "Max_Pump_Duty", .value = "119" },
        .{ .index = 107, .name = "Liquid_Type", .value = "0" },
        .{ .index = 111, .name = "Z1_Sensor_Settings", .value = "1" },
        .{ .index = 112, .name = "Z2_Sensor_Settings", .value = "2" },
        .{ .index = 115, .name = "Water_Pressure", .value = "-0.02" },
        .{ .index = 123, .name = "Z2_Pump_State", .value = "1" },
        .{ .index = 124, .name = "Z1_Pump_State", .value = "1" },
        .{ .index = 125, .name = "TwoWay_Valve_State", .value = "1" },
        .{ .index = 127, .name = "Z1_Valve_PID", .value = "30.0" },
        .{ .index = 128, .name = "Z2_Valve_PID", .value = "0.0" },
        .{ .index = 143, .name = "DHW_Sensor_Selection", .value = "1" },
    };
    for (wants) |w| {
        var buf: [32]u8 = undefined;
        try std.testing.expectEqualStrings(w.name, topics.AllTopics[w.index].topic_name);
        try std.testing.expectEqualStrings(w.value, topics.decodeTopic(&topics.AllTopics[w.index], &packet.data, &buf));
    }
}

test "values that used to differ from HeishaMon" {
    var packet = try Packet.load();
    defer packet.deinit();
    const Want = struct { index: usize, value: []const u8 };
    const wants = [_]Want{
        .{ .index = 5, .value = "31.50" },
        .{ .index = 6, .value = "35.75" },
        .{ .index = 64, .value = "22.8" },
        .{ .index = 66, .value = "0" },
        .{ .index = 74, .value = "30" },
        .{ .index = 75, .value = "20" },
        .{ .index = 84, .value = "7" },
        .{ .index = 85, .value = "-20" },
        .{ .index = 88, .value = "30" },
        .{ .index = 89, .value = "20" },
        .{ .index = 92, .value = "62 D2 0B 47 54 42 D2 0B 72 66" },
    };
    for (wants) |w| {
        var buf: [32]u8 = undefined;
        try std.testing.expectEqualStrings(w.value, topics.decodeTopic(&topics.AllTopics[w.index], &packet.data, &buf));
    }
}

test "the room temperature has a fraction only when zone 2 uses the remote's sensor" {
    var packet = try Packet.load();
    defer packet.deinit();
    const Case = struct { sensor: u8, room: u8, z2: u8, field: u8, want_room: []const u8, want_z2: []const u8 };
    const cases = [_]Case{
        .{ .sensor = 3, .room = 25, .z2 = 25, .field = 1, .want_room = "25", .want_z2 = "25" },
        .{ .sensor = 3, .room = 25, .z2 = 25, .field = 2, .want_room = "25.25", .want_z2 = "25.25" },
        .{ .sensor = 3, .room = 25, .z2 = 25, .field = 3, .want_room = "25.50", .want_z2 = "25.50" },
        .{ .sensor = 3, .room = 25, .z2 = 25, .field = 4, .want_room = "25.75", .want_z2 = "25.75" },
        .{ .sensor = 3, .room = 25, .z2 = 25, .field = 0, .want_room = "25", .want_z2 = "25" },
        .{ .sensor = 3, .room = 25, .z2 = 25, .field = 7, .want_room = "25", .want_z2 = "25" },
        // Water temperature, external thermostat, thermistor: equal only by chance.
        .{ .sensor = 1, .room = 25, .z2 = 25, .field = 3, .want_room = "25", .want_z2 = "25" },
        .{ .sensor = 2, .room = 25, .z2 = 25, .field = 3, .want_room = "25", .want_z2 = "25" },
        .{ .sensor = 4, .room = 25, .z2 = 25, .field = 3, .want_room = "25", .want_z2 = "25" },
        .{ .sensor = 3, .room = 25, .z2 = 31, .field = 3, .want_room = "25", .want_z2 = "31" },
    };
    for (cases) |c| {
        var data = packet.data;
        data[22] = c.sensor << 4 | (data[22] & 0x0f);
        data[156] = c.room + 128;
        data[140] = c.z2 + 128;
        data[119] = c.field << 3 | (data[119] & 0b1100_0111);
        var buf: [32]u8 = undefined;
        try std.testing.expectEqualStrings(c.want_room, topics.decodeTopic(&topics.AllTopics[33], &data, &buf));
        try std.testing.expectEqualStrings(c.want_z2, topics.decodeTopic(&topics.AllTopics[57], &data, &buf));
    }
}
