const std = @import("std");
const beam = @import("beam");
const e = @import("erl_nif");
pub const zvec = @import("zvec");

pub fn error_code_to_atom(code: zvec.zvec_error_code_t) beam.term {
    return switch (code) {
        zvec.ZVEC_ERROR_INVALID_ARGUMENT => beam.make(.invalid_argument, .{}),
        zvec.ZVEC_ERROR_NOT_FOUND => beam.make(.not_found, .{}),
        zvec.ZVEC_ERROR_ALREADY_EXISTS => beam.make(.already_exists, .{}),
        zvec.ZVEC_ERROR_PERMISSION_DENIED => beam.make(.permission_denied, .{}),
        zvec.ZVEC_ERROR_FAILED_PRECONDITION => beam.make(.failed_precondition, .{}),
        zvec.ZVEC_ERROR_RESOURCE_EXHAUSTED => beam.make(.resource_exhausted, .{}),
        zvec.ZVEC_ERROR_UNAVAILABLE => beam.make(.unavailable, .{}),
        zvec.ZVEC_ERROR_NOT_SUPPORTED => beam.make(.not_supported, .{}),
        zvec.ZVEC_ERROR_INTERNAL_ERROR => beam.make(.internal_error, .{}),
        zvec.ZVEC_ERROR_UNKNOWN => beam.make(.unknown, .{}),
        else => beam.make(.unknown, .{}),
    };
}

pub fn make_error_result(code: zvec.zvec_error_code_t) beam.term {
    var msg_ptr: [*c]u8 = null;
    _ = zvec.zvec_get_last_error(&msg_ptr);

    const code_atom = error_code_to_atom(code);

    if (msg_ptr) |ptr| {
        const len = std.mem.len(@as([*:0]const u8, @ptrCast(ptr)));
        const msg_slice = @as([*]const u8, @ptrCast(ptr))[0..len];
        const result = beam.make(.{ .@"error", .{ code_atom, msg_slice } }, .{});
        zvec.zvec_free(@ptrCast(ptr));
        return result;
    }

    return beam.make(.{ .@"error", .{ code_atom, "" } }, .{});
}

pub fn get_map_value(map: beam.term, key: []const u8) ?beam.term {
    const key_atom = beam.make_into_atom(key, .{});
    var value: e.ErlNifTerm = undefined;
    if (e.enif_get_map_value(beam.context.env, map.v, key_atom.v, &value) == 1) {
        return beam.term{ .v = value };
    }
    return null;
}

pub fn invalid_arg(msg: []const u8) beam.term {
    return beam.make(.{ .@"error", .{ beam.make(.invalid_argument, .{}), msg } }, .{});
}

/// Turns a zvec return code into an error term, or null on `ZVEC_OK`.
pub fn check(rc: zvec.zvec_error_code_t) ?beam.term {
    return if (rc != zvec.ZVEC_OK) make_error_result(rc) else null;
}

pub fn OptResult(comptime T: type) type {
    return union(enum) { ok: T, err: beam.term };
}

/// Reads the optional `key` of `map` as `T` (`c_int`, `u32`, `f32` or `bool`).
/// An absent key yields `current`; a value of the wrong type yields an
/// invalid-argument error naming the key. `f32` accepts integers and floats;
/// `bool` accepts only the atoms `true` and `false`.
pub fn opt(comptime T: type, map: beam.term, comptime key: []const u8, current: T) OptResult(T) {
    const term = get_map_value(map, key) orelse return .{ .ok = current };
    switch (T) {
        c_int => return if (get_int_from_term(c_int, term)) |v| .{ .ok = v } else .{ .err = invalid_arg(key ++ " must be an integer") },
        u32 => return if (get_int_from_term(u32, term)) |v| .{ .ok = v } else .{ .err = invalid_arg(key ++ " must be a non-negative integer") },
        f32 => {
            if (get_int_from_term(i64, term)) |v| return .{ .ok = @floatFromInt(v) };
            var d: f64 = undefined;
            if (e.enif_get_double(beam.context.env, term.v, &d) == 1) {
                const f: f32 = @floatCast(d);
                if (std.math.isFinite(f)) return .{ .ok = f };
            }
            return .{ .err = invalid_arg(key ++ " must be a number") };
        },
        bool => {
            if (atom_eql(term, "true")) return .{ .ok = true };
            if (atom_eql(term, "false")) return .{ .ok = false };
            return .{ .err = invalid_arg(key ++ " must be a boolean") };
        },
        else => @compileError("opt does not support " ++ @typeName(T)),
    }
}

pub fn alloc_error(msg: []const u8) beam.term {
    return beam.make(.{ .@"error", .{ beam.make(.resource_exhausted, .{}), msg } }, .{});
}

pub fn get_int_from_term(comptime T: type, term_val: beam.term) ?T {
    return beam.get(T, term_val, .{}) catch null;
}

pub fn get_float_from_term(term_val: beam.term) ?f32 {
    const f = beam.get(f64, term_val, .{}) catch return null;
    return @floatCast(f);
}

pub fn atom_eql(term_val: beam.term, expected: []const u8) bool {
    var buf: [256]u8 = undefined;
    const len = @as(usize, @intCast(e.enif_get_atom(beam.context.env, term_val.v, &buf, 256, e.ERL_NIF_LATIN1)));
    if (len == 0) return false;
    return std.mem.eql(u8, buf[0 .. len - 1], expected);
}

pub fn get_binary_as_cstr(term_val: beam.term, out_buf: []u8) ?[*:0]const u8 {
    var bin: e.ErlNifBinary = undefined;
    if (e.enif_inspect_binary(beam.context.env, term_val.v, &bin) == 0) return null;
    if (bin.size >= out_buf.len) return null;
    const data_ptr: [*]const u8 = @ptrCast(bin.data);
    if (std.mem.indexOfScalar(u8, data_ptr[0..bin.size], 0) != null) return null;
    @memcpy(out_buf[0..bin.size], data_ptr[0..bin.size]);
    out_buf[bin.size] = 0;
    return @ptrCast(out_buf[0..bin.size :0]);
}

pub const CstrError = error{ NotBinary, ContainsNul, TooLong };

pub fn copy_binary_as_cstr(term_val: beam.term, out_buf: []u8) CstrError![*:0]const u8 {
    var bin: e.ErlNifBinary = undefined;
    if (e.enif_inspect_binary(beam.context.env, term_val.v, &bin) == 0) return CstrError.NotBinary;
    if (bin.size >= out_buf.len) return CstrError.TooLong;
    const data_ptr: [*]const u8 = @ptrCast(bin.data);
    if (std.mem.indexOfScalar(u8, data_ptr[0..bin.size], 0) != null) return CstrError.ContainsNul;
    @memcpy(out_buf[0..bin.size], data_ptr[0..bin.size]);
    out_buf[bin.size] = 0;
    return @ptrCast(out_buf[0..bin.size :0]);
}

pub fn cstr_error_term(err: CstrError, what: []const u8) beam.term {
    return switch (err) {
        CstrError.NotBinary => beam.make(.{ .@"error", .{ beam.make(.invalid_argument, .{}), beam.make(what, .{}) } }, .{}),
        CstrError.ContainsNul => beam.make(.{ .@"error", .{ beam.make(.invalid_argument, .{}), beam.make(what, .{}) } }, .{}),
        CstrError.TooLong => beam.make(.{ .@"error", .{ beam.make(.invalid_argument, .{}), beam.make(what, .{}) } }, .{}),
    };
}

