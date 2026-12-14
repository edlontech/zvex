const std = @import("std");
const beam = @import("beam");
const e = @import("erl_nif");
const common = @import("common.zig");
const zvec = common.zvec;
const types = @import("types.zig");
const resource = @import("resource.zig");
const document = @import("document.zig");

fn create_collection_options(opts_map: beam.term) ?*zvec.zvec_collection_options_t {
    const options = zvec.zvec_collection_options_create();
    if (options == null) return null;

    if (common.get_map_value(opts_map, "mmap")) |mmap_term| {
        const val = beam.get(bool, mmap_term, .{}) catch false;
        _ = zvec.zvec_collection_options_set_enable_mmap(options, val);
    }

    if (common.get_map_value(opts_map, "max_buffer_size")) |mbs_term| {
        if (common.get_int_from_term(u64, mbs_term)) |val| {
            _ = zvec.zvec_collection_options_set_max_buffer_size(options, val);
        }
    }

    if (common.get_map_value(opts_map, "read_only")) |ro_term| {
        const val = beam.get(bool, ro_term, .{}) catch false;
        _ = zvec.zvec_collection_options_set_read_only(options, val);
    }

    return options;
}

pub fn build_index_params(index_map: beam.term, out: *?*zvec.zvec_index_params_t) beam.term {
    const type_term = common.get_map_value(index_map, "type") orelse
        return beam.make(.{ .@"error", .{ beam.make(.invalid_argument, .{}), "index missing :type" } }, .{});

    const idx_type = types.atom_to_index_type(type_term) orelse
        return beam.make(.{ .@"error", .{ beam.make(.invalid_argument, .{}), "unknown index type" } }, .{});

    const params = zvec.zvec_index_params_create(idx_type) orelse
        return beam.make(.{ .@"error", .{ beam.make(.resource_exhausted, .{}), "failed to allocate index params" } }, .{});

    if (apply_index_options(params, idx_type, index_map)) |err| {
        zvec.zvec_index_params_destroy(params);
        return err;
    }

    out.* = params;
    return beam.make(.ok, .{});
}

/// Applies the metric, quantize and type-specific keys of `index_map` to
/// `params`. Returns an error term on failure; never destroys `params`.
fn apply_index_options(params: *zvec.zvec_index_params_t, idx_type: zvec.zvec_index_type_t, index_map: beam.term) ?beam.term {
    if (common.get_map_value(index_map, "metric")) |mt| {
        const metric = types.atom_to_metric_type(mt) orelse return invalid_arg("unknown metric");
        zvec.zvec_clear_error();
        if (common.check(zvec.zvec_index_params_set_metric_type(params, metric))) |err| return err;
    }

    if (common.get_map_value(index_map, "quantize")) |qt| {
        const quantize = types.atom_to_quantize_type(qt) orelse return invalid_arg("unknown quantize type");
        if (idx_type == zvec.ZVEC_INDEX_TYPE_IVF_RABITQ and quantize != zvec.ZVEC_QUANTIZE_TYPE_RABITQ) return invalid_arg("an :ivf_rabitq index only supports quantize :rabitq");
        if (quantize == zvec.ZVEC_QUANTIZE_TYPE_RABITQ and idx_type != zvec.ZVEC_INDEX_TYPE_IVF_RABITQ) return invalid_arg("quantize :rabitq requires an :ivf_rabitq index");
        if (quantize == zvec.ZVEC_QUANTIZE_TYPE_PQ and idx_type != zvec.ZVEC_INDEX_TYPE_IVF) return invalid_arg("quantize :pq requires an :ivf index");
        zvec.zvec_clear_error();
        if (common.check(zvec.zvec_index_params_set_quantize_type(params, quantize))) |err| return err;
    }

    if (switch (idx_type) {
        zvec.ZVEC_INDEX_TYPE_HNSW => apply_hnsw(params, index_map),
        zvec.ZVEC_INDEX_TYPE_IVF => apply_ivf(params, index_map),
        zvec.ZVEC_INDEX_TYPE_IVF_RABITQ => apply_ivf_rabitq(params, index_map),
        zvec.ZVEC_INDEX_TYPE_VAMANA => apply_vamana(params, index_map),
        zvec.ZVEC_INDEX_TYPE_DISKANN => apply_diskann(params, index_map),
        zvec.ZVEC_INDEX_TYPE_INVERT => apply_invert(params, index_map),
        zvec.ZVEC_INDEX_TYPE_FTS => set_fts_params(params, index_map),
        else => null,
    }) |err| return err;

    return apply_quantizer(params, index_map);
}

/// Applies the optional `pq` keyword map and `enable_rotate` key. With `pq`,
/// `enable_rotate` travels inside the PQ settings. `pq` requires
/// `quantize: :pq`, which `apply_index_options` allows only on IVF.
fn apply_quantizer(params: *zvec.zvec_index_params_t, index_map: beam.term) ?beam.term {
    if (common.get_map_value(index_map, "pq")) |pq_map| {
        if (e.enif_is_map(beam.context.env, pq_map.v) == 0) return invalid_arg("pq must be a keyword list");
        var size: usize = 0;
        _ = e.enif_get_map_size(beam.context.env, pq_map.v, &size);
        var known: usize = 0;
        for ([_][]const u8{ "num_chunk", "num_bits", "fast_scan", "opq_iter", "opq_pq_iter" }) |key| {
            if (common.get_map_value(pq_map, key) != null) known += 1;
        }
        if (size != known) return invalid_arg("pq has unknown keys");
        if (zvec.zvec_index_params_get_quantize_type(params) != zvec.ZVEC_QUANTIZE_TYPE_PQ) return invalid_arg("pq requires quantize: :pq");

        var pq: zvec.zvec_pq_quantizer_params_t = undefined;
        zvec.zvec_clear_error();
        if (common.check(zvec.zvec_index_params_get_quantizer_pq(params, &pq))) |err| return err;

        pq.num_chunk = switch (common.opt(c_int, pq_map, "num_chunk", pq.num_chunk)) {
            .ok => |v| v,
            .err => |err| return err,
        };
        pq.num_bits = switch (common.opt(c_int, pq_map, "num_bits", pq.num_bits)) {
            .ok => |v| v,
            .err => |err| return err,
        };
        pq.fast_scan = switch (common.opt(bool, pq_map, "fast_scan", pq.fast_scan)) {
            .ok => |v| v,
            .err => |err| return err,
        };
        pq.opq_iter = switch (common.opt(u32, pq_map, "opq_iter", pq.opq_iter)) {
            .ok => |v| v,
            .err => |err| return err,
        };
        pq.opq_pq_iter = switch (common.opt(u32, pq_map, "opq_pq_iter", pq.opq_pq_iter)) {
            .ok => |v| v,
            .err => |err| return err,
        };
        pq.enable_rotate = switch (common.opt(bool, index_map, "enable_rotate", pq.enable_rotate)) {
            .ok => |v| v,
            .err => |err| return err,
        };
        zvec.zvec_clear_error();
        return common.check(zvec.zvec_index_params_set_quantizer_pq(params, &pq));
    }

    if (common.get_map_value(index_map, "enable_rotate") == null) return null;
    const rotate = switch (common.opt(bool, index_map, "enable_rotate", false)) {
        .ok => |v| v,
        .err => |err| return err,
    };
    zvec.zvec_clear_error();
    return common.check(zvec.zvec_index_params_set_quantizer_enable_rotate(params, rotate));
}

/// Overrides zvec's HNSW build defaults with the optional `m` and
/// `ef_construction` keys.
fn apply_hnsw(params: *zvec.zvec_index_params_t, index_map: beam.term) ?beam.term {
    const m = switch (common.opt(c_int, index_map, "m", zvec.zvec_index_params_get_hnsw_m(params))) {
        .ok => |v| v,
        .err => |err| return err,
    };
    const ef = switch (common.opt(c_int, index_map, "ef_construction", zvec.zvec_index_params_get_hnsw_ef_construction(params))) {
        .ok => |v| v,
        .err => |err| return err,
    };
    zvec.zvec_clear_error();
    return common.check(zvec.zvec_index_params_set_hnsw_params(params, m, ef));
}

/// Overrides zvec's IVF build defaults with the optional `n_list`, `n_iters`
/// and `use_soar` keys.
fn apply_ivf(params: *zvec.zvec_index_params_t, index_map: beam.term) ?beam.term {
    var n_list: c_int = 0;
    var n_iters: c_int = 0;
    var use_soar: bool = false;
    zvec.zvec_clear_error();
    if (common.check(zvec.zvec_index_params_get_ivf_params(params, &n_list, &n_iters, &use_soar))) |err| return err;

    n_list = switch (common.opt(c_int, index_map, "n_list", n_list)) {
        .ok => |v| v,
        .err => |err| return err,
    };
    n_iters = switch (common.opt(c_int, index_map, "n_iters", n_iters)) {
        .ok => |v| v,
        .err => |err| return err,
    };
    use_soar = switch (common.opt(bool, index_map, "use_soar", use_soar)) {
        .ok => |v| v,
        .err => |err| return err,
    };
    zvec.zvec_clear_error();
    return common.check(zvec.zvec_index_params_set_ivf_params(params, n_list, n_iters, use_soar));
}

/// Overrides zvec's IVF_RABITQ build defaults with the optional `n_list`,
/// `total_bits` and `sample_count` keys.
fn apply_ivf_rabitq(params: *zvec.zvec_index_params_t, index_map: beam.term) ?beam.term {
    var n_list: c_int = 0;
    var total_bits: c_int = 0;
    var sample_count: c_int = 0;
    zvec.zvec_clear_error();
    if (common.check(zvec.zvec_index_params_get_ivf_rabitq_params(params, &n_list, &total_bits, &sample_count))) |err| return err;

    n_list = switch (common.opt(c_int, index_map, "n_list", n_list)) {
        .ok => |v| v,
        .err => |err| return err,
    };
    total_bits = switch (common.opt(c_int, index_map, "total_bits", total_bits)) {
        .ok => |v| v,
        .err => |err| return err,
    };
    sample_count = switch (common.opt(c_int, index_map, "sample_count", sample_count)) {
        .ok => |v| v,
        .err => |err| return err,
    };
    zvec.zvec_clear_error();
    return common.check(zvec.zvec_index_params_set_ivf_rabitq_params(params, n_list, total_bits, sample_count));
}

/// Overrides zvec's Vamana build defaults with the optional `max_degree`,
/// `search_list_size`, `alpha`, `saturate_graph`, `use_contiguous_memory`
/// and `two_pass_build` keys.
fn apply_vamana(params: *zvec.zvec_index_params_t, index_map: beam.term) ?beam.term {
    var max_degree: c_int = 0;
    var search_list_size: c_int = 0;
    var alpha: f32 = 0;
    var saturate_graph: bool = false;
    var use_contiguous_memory: bool = false;
    zvec.zvec_clear_error();
    if (common.check(zvec.zvec_index_params_get_vamana_params(params, &max_degree, &search_list_size, &alpha, &saturate_graph, &use_contiguous_memory))) |err| return err;

    max_degree = switch (common.opt(c_int, index_map, "max_degree", max_degree)) {
        .ok => |v| v,
        .err => |err| return err,
    };
    search_list_size = switch (common.opt(c_int, index_map, "search_list_size", search_list_size)) {
        .ok => |v| v,
        .err => |err| return err,
    };
    alpha = switch (common.opt(f32, index_map, "alpha", alpha)) {
        .ok => |v| v,
        .err => |err| return err,
    };
    saturate_graph = switch (common.opt(bool, index_map, "saturate_graph", saturate_graph)) {
        .ok => |v| v,
        .err => |err| return err,
    };
    use_contiguous_memory = switch (common.opt(bool, index_map, "use_contiguous_memory", use_contiguous_memory)) {
        .ok => |v| v,
        .err => |err| return err,
    };
    const two_pass_build = switch (common.opt(bool, index_map, "two_pass_build", zvec.zvec_index_params_get_vamana_two_pass_build(params))) {
        .ok => |v| v,
        .err => |err| return err,
    };
    zvec.zvec_clear_error();
    if (common.check(zvec.zvec_index_params_set_vamana_params(params, max_degree, search_list_size, alpha, saturate_graph, use_contiguous_memory))) |err| return err;
    zvec.zvec_clear_error();
    return common.check(zvec.zvec_index_params_set_vamana_two_pass_build(params, two_pass_build));
}

/// Overrides zvec's DiskANN build defaults with the optional `max_degree`,
/// `list_size` and `pq_chunk_num` keys.
fn apply_diskann(params: *zvec.zvec_index_params_t, index_map: beam.term) ?beam.term {
    const max_degree = switch (common.opt(c_int, index_map, "max_degree", zvec.zvec_index_params_get_diskann_max_degree(params))) {
        .ok => |v| v,
        .err => |err| return err,
    };
    const list_size = switch (common.opt(c_int, index_map, "list_size", zvec.zvec_index_params_get_diskann_list_size(params))) {
        .ok => |v| v,
        .err => |err| return err,
    };
    const pq_chunk_num = switch (common.opt(c_int, index_map, "pq_chunk_num", zvec.zvec_index_params_get_diskann_pq_chunk_num(params))) {
        .ok => |v| v,
        .err => |err| return err,
    };
    zvec.zvec_clear_error();
    return common.check(zvec.zvec_index_params_set_diskann_params(params, max_degree, list_size, pq_chunk_num));
}

/// Applies the optional `enable_range_opt` and `enable_wildcard` keys. Both
/// default to `false`, not zvec's `true` for range optimization.
fn apply_invert(params: *zvec.zvec_index_params_t, index_map: beam.term) ?beam.term {
    const range_opt = switch (common.opt(bool, index_map, "enable_range_opt", false)) {
        .ok => |v| v,
        .err => |err| return err,
    };
    const wildcard = switch (common.opt(bool, index_map, "enable_wildcard", false)) {
        .ok => |v| v,
        .err => |err| return err,
    };
    zvec.zvec_clear_error();
    return common.check(zvec.zvec_index_params_set_invert_params(params, range_opt, wildcard));
}

const invalid_arg = common.invalid_arg;

/// Applies the optional `tokenizer`, `filters` and `extra_params` keys of
/// `index_map` to FTS index params. Absent keys keep zvec's defaults. Returns
/// an error term on failure; never destroys `params`.
fn set_fts_params(params: *zvec.zvec_index_params_t, index_map: beam.term) ?beam.term {
    var tok_buf: [256]u8 = undefined;
    var tokenizer: ?[*:0]const u8 = null;
    if (common.get_map_value(index_map, "tokenizer")) |t| {
        tokenizer = common.get_binary_as_cstr(t, &tok_buf) orelse return invalid_arg("invalid tokenizer");
    }

    var filters: ?*zvec.zvec_string_array_t = null;
    defer if (filters) |f| zvec.zvec_string_array_destroy(f);
    if (common.get_map_value(index_map, "filters")) |list| {
        var arr = document.build_pk_array(list) orelse return invalid_arg("filters must be a list of strings");
        defer arr.deinit();
        // zvec copies each name up to its first NUL, so an embedded NUL would
        // silently truncate it ("lowercase\0x" would become "lowercase").
        var copied: usize = 0;
        for (0..arr.count) |i| copied += std.mem.len(arr.ptrs[i]) + 1;
        if (arr.count > 0 and copied != arr.buf_size) return invalid_arg("filter names must not contain NUL bytes");
        const f = zvec.zvec_string_array_create(arr.count) orelse
            return beam.make(.{ .@"error", .{ beam.make(.resource_exhausted, .{}), "failed to allocate filters" } }, .{});
        filters = f;
        for (0..arr.count) |i| zvec.zvec_string_array_add(f, i, arr.ptrs[i]);
    }

    var extra_buf: [65536]u8 = undefined;
    var extra: ?[*:0]const u8 = null;
    if (common.get_map_value(index_map, "extra_params")) |t| {
        extra = common.copy_binary_as_cstr(t, &extra_buf) catch |err| {
            return common.cstr_error_term(err, switch (err) {
                common.CstrError.NotBinary => "extra_params must be a map or a JSON string",
                common.CstrError.ContainsNul => "extra_params contains a NUL byte",
                common.CstrError.TooLong => "extra_params exceeds 65535 bytes",
            });
        };
    }

    zvec.zvec_clear_error();
    const rc = zvec.zvec_index_params_set_fts_params(params, tokenizer, filters, extra);
    if (rc != zvec.ZVEC_OK) return common.make_error_result(rc);
    return null;
}

const FieldSchemaResult = struct { result: beam.term, field_schema: ?*zvec.zvec_field_schema_t };

/// Builds `%{type: :fts, tokenizer: atom, filters: [atom], extra_params: binary}`
/// from FTS index params. Tokenizer and filter names come from zvec's fixed
/// set, so turning them into atoms cannot grow the atom table without bound.
fn fts_index_to_term(idx_params: ?*const zvec.zvec_index_params_t, type_atom: beam.term) beam.term {
    var tokenizer: [*c]const u8 = null;
    var filters: ?*zvec.zvec_string_array_t = null;
    var extra: [*c]const u8 = null;
    _ = zvec.zvec_index_params_get_fts_params(idx_params, &tokenizer, @ptrCast(&filters), &extra);
    defer if (filters) |f| zvec.zvec_string_array_destroy(f);

    var filter_list = beam.make_empty_list(.{});
    if (filters) |f| {
        var i: usize = f.count;
        while (i > 0) {
            i -= 1;
            const s = f.strings[i];
            const name: []const u8 = if (s.data) |d| @as([*]const u8, @ptrCast(d))[0..s.length] else "";
            filter_list = beam.make_list_cell(beam.make_into_atom(name, .{}), filter_list, .{});
        }
    }

    return beam.make(.{
        .type = type_atom,
        .tokenizer = beam.make_into_atom(cstr_slice(tokenizer), .{}),
        .filters = filter_list,
        .extra_params = cstr_slice(extra),
    }, .{});
}

fn cstr_slice(ptr: [*c]const u8) []const u8 {
    if (ptr == null) return "";
    return std.mem.span(@as([*:0]const u8, @ptrCast(ptr)));
}

/// Widens a stored f32 option to the f64 of its shortest round-trip decimal,
/// so zvec's 1.2f reads back as 1.2 instead of 1.2000000476837158. `{e}`
/// output of any f32 fits in 32 bytes and always parses back.
fn shortest_f64(x: f32) f64 {
    var buf: [32]u8 = undefined;
    const s = std.fmt.bufPrint(&buf, "{e}", .{x}) catch unreachable;
    return std.fmt.parseFloat(f64, s) catch unreachable;
}

/// Builds the `:index` map of a schema field from its index params. Vector
/// types carry `:metric`, `:quantize` and `:enable_rotate` (except
/// IVF_RABITQ, where zvec drops it) plus their build options, and IVF
/// carries `:pq`; scalar types carry only their own options.
fn index_to_term(idx_type: zvec.zvec_index_type_t, idx_params: ?*const zvec.zvec_index_params_t, type_atom: beam.term) beam.term {
    if (idx_params == null) return beam.make(.{ .type = type_atom }, .{});

    if (idx_type == zvec.ZVEC_INDEX_TYPE_FTS) return fts_index_to_term(idx_params, type_atom);

    if (idx_type == zvec.ZVEC_INDEX_TYPE_INVERT) {
        var range_opt: bool = false;
        var wildcard: bool = false;
        _ = zvec.zvec_index_params_get_invert_params(idx_params, &range_opt, &wildcard);
        return beam.make(.{ .type = type_atom, .enable_range_opt = range_opt, .enable_wildcard = wildcard }, .{});
    }

    const metric_atom = types.metric_type_to_atom(zvec.zvec_index_params_get_metric_type(idx_params));
    const quantize_type = zvec.zvec_index_params_get_quantize_type(idx_params);
    const quantize_atom = types.quantize_type_to_atom(quantize_type);
    const rotate = zvec.zvec_index_params_get_quantizer_enable_rotate(idx_params);

    if (idx_type == zvec.ZVEC_INDEX_TYPE_HNSW) {
        return beam.make(.{
            .type = type_atom,
            .metric = metric_atom,
            .quantize = quantize_atom,
            .enable_rotate = rotate,
            .m = @as(c_int, zvec.zvec_index_params_get_hnsw_m(idx_params)),
            .ef_construction = @as(c_int, zvec.zvec_index_params_get_hnsw_ef_construction(idx_params)),
        }, .{});
    }

    if (idx_type == zvec.ZVEC_INDEX_TYPE_IVF) {
        var n_list: c_int = 0;
        var n_iters: c_int = 0;
        var use_soar: bool = false;
        _ = zvec.zvec_index_params_get_ivf_params(idx_params, &n_list, &n_iters, &use_soar);
        var pq_term = beam.make(.nil, .{});
        if (quantize_type == zvec.ZVEC_QUANTIZE_TYPE_PQ) {
            var pq = std.mem.zeroes(zvec.zvec_pq_quantizer_params_t);
            _ = zvec.zvec_index_params_get_quantizer_pq(idx_params, &pq);
            pq_term = beam.make(.{
                .num_chunk = pq.num_chunk,
                .num_bits = pq.num_bits,
                .fast_scan = pq.fast_scan,
                .opq_iter = pq.opq_iter,
                .opq_pq_iter = pq.opq_pq_iter,
            }, .{});
        }
        return beam.make(.{
            .type = type_atom,
            .metric = metric_atom,
            .quantize = quantize_atom,
            .enable_rotate = rotate,
            .pq = pq_term,
            .n_list = n_list,
            .n_iters = n_iters,
            .use_soar = use_soar,
        }, .{});
    }

    if (idx_type == zvec.ZVEC_INDEX_TYPE_IVF_RABITQ) {
        var n_list: c_int = 0;
        var total_bits: c_int = 0;
        var sample_count: c_int = 0;
        _ = zvec.zvec_index_params_get_ivf_rabitq_params(idx_params, &n_list, &total_bits, &sample_count);
        return beam.make(.{
            .type = type_atom,
            .metric = metric_atom,
            .quantize = quantize_atom,
            .n_list = n_list,
            .total_bits = total_bits,
            .sample_count = sample_count,
        }, .{});
    }

    if (idx_type == zvec.ZVEC_INDEX_TYPE_VAMANA) {
        var max_degree: c_int = 0;
        var search_list_size: c_int = 0;
        var alpha: f32 = 0;
        var saturate_graph: bool = false;
        var use_contiguous_memory: bool = false;
        _ = zvec.zvec_index_params_get_vamana_params(idx_params, &max_degree, &search_list_size, &alpha, &saturate_graph, &use_contiguous_memory);
        return beam.make(.{
            .type = type_atom,
            .metric = metric_atom,
            .quantize = quantize_atom,
            .enable_rotate = rotate,
            .max_degree = max_degree,
            .search_list_size = search_list_size,
            .alpha = shortest_f64(alpha),
            .saturate_graph = saturate_graph,
            .use_contiguous_memory = use_contiguous_memory,
            .two_pass_build = zvec.zvec_index_params_get_vamana_two_pass_build(idx_params),
        }, .{});
    }

    if (idx_type == zvec.ZVEC_INDEX_TYPE_DISKANN) {
        return beam.make(.{
            .type = type_atom,
            .metric = metric_atom,
            .quantize = quantize_atom,
            .enable_rotate = rotate,
            .max_degree = @as(c_int, zvec.zvec_index_params_get_diskann_max_degree(idx_params)),
            .list_size = @as(c_int, zvec.zvec_index_params_get_diskann_list_size(idx_params)),
            .pq_chunk_num = @as(c_int, zvec.zvec_index_params_get_diskann_pq_chunk_num(idx_params)),
        }, .{});
    }

    return beam.make(.{ .type = type_atom, .metric = metric_atom, .quantize = quantize_atom, .enable_rotate = rotate }, .{});
}

pub fn build_field_schema(field_map: beam.term) FieldSchemaResult {
    const fname_term = common.get_map_value(field_map, "name") orelse
        return .{ .result = beam.make(.{ .@"error", .{ beam.make(.invalid_argument, .{}), "field missing :name" } }, .{}), .field_schema = null };

    var fname_buf: [1024]u8 = undefined;
    const fname_cstr = common.get_binary_as_cstr(fname_term, &fname_buf) orelse
        return .{ .result = beam.make(.{ .@"error", .{ beam.make(.invalid_argument, .{}), "invalid field name" } }, .{}), .field_schema = null };

    const dtype_term = common.get_map_value(field_map, "data_type") orelse
        return .{ .result = beam.make(.{ .@"error", .{ beam.make(.invalid_argument, .{}), "field missing :data_type" } }, .{}), .field_schema = null };

    const data_type = types.atom_to_data_type(dtype_term) orelse
        return .{ .result = beam.make(.{ .@"error", .{ beam.make(.invalid_argument, .{}), "unknown data type" } }, .{}), .field_schema = null };

    const nullable = switch (common.opt(bool, field_map, "nullable", false)) {
        .ok => |value| value,
        .err => |err| return .{ .result = err, .field_schema = null },
    };
    const dimension = switch (common.opt(u32, field_map, "dimension", 0)) {
        .ok => |value| value,
        .err => |err| return .{ .result = err, .field_schema = null },
    };

    const field_schema = zvec.zvec_field_schema_create(fname_cstr, data_type, nullable, dimension) orelse
        return .{ .result = beam.make(.{ .@"error", .{ beam.make(.resource_exhausted, .{}), "failed to allocate field schema" } }, .{}), .field_schema = null };

    if (common.get_map_value(field_map, "index")) |index_map| {
        if (!common.atom_eql(index_map, "nil")) {
            const idx_result = setup_index_params(field_schema, index_map);
            if (!common.atom_eql(idx_result, "ok")) {
                zvec.zvec_field_schema_destroy(field_schema);
                return .{ .result = idx_result, .field_schema = null };
            }
        }
    }

    return .{ .result = beam.make(.ok, .{}), .field_schema = field_schema };
}

fn setup_index_params(field_schema: *zvec.zvec_field_schema_t, index_map: beam.term) beam.term {
    var params: ?*zvec.zvec_index_params_t = null;
    const result = build_index_params(index_map, &params);
    if (!common.atom_eql(result, "ok")) return result;

    const params_ptr = params orelse
        return beam.make(.{ .@"error", .{ beam.make(.internal_error, .{}), "index params unexpectedly null" } }, .{});

    zvec.zvec_clear_error();
    const rc = zvec.zvec_field_schema_set_index_params(field_schema, params_ptr);
    zvec.zvec_index_params_destroy(params_ptr);

    if (rc != zvec.ZVEC_OK) {
        return common.make_error_result(rc);
    }

    return beam.make(.ok, .{});
}

pub fn field_schema_info(field_map: beam.term) beam.term {
    const built = build_field_schema(field_map);
    const field = built.field_schema orelse return built.result;
    defer zvec.zvec_field_schema_destroy(field);

    const info = beam.make(.{
        .element_data_type = types.data_type_to_atom(zvec.zvec_field_schema_get_element_data_type(field)),
        .element_data_size = zvec.zvec_field_schema_get_element_data_size(field),
        .array = zvec.zvec_field_schema_is_array_type(field),
        .vector = zvec.zvec_field_schema_is_vector_field(field),
        .dense_vector = zvec.zvec_field_schema_is_dense_vector(field),
        .sparse_vector = zvec.zvec_field_schema_is_sparse_vector(field),
        .has_invert_index = zvec.zvec_field_schema_has_invert_index(field),
    }, .{});
    return beam.make(.{ .ok, info }, .{});
}

pub fn field_schema_validate(field_map: beam.term) beam.term {
    const built = build_field_schema(field_map);
    const field = built.field_schema orelse return built.result;
    defer zvec.zvec_field_schema_destroy(field);

    zvec.zvec_clear_error();
    return common.check(zvec.zvec_field_schema_validate(field, null)) orelse beam.make(.ok, .{});
}

pub fn schema_validate(schema_map: beam.term) beam.term {
    const schema = switch (build_collection_schema(schema_map)) {
        .ok => |ptr| ptr,
        .err => |err| return err,
    };
    defer zvec.zvec_collection_schema_destroy(schema);

    zvec.zvec_clear_error();
    return common.check(zvec.zvec_collection_schema_validate(schema, null)) orelse beam.make(.ok, .{});
}

fn build_collection_schema(schema_map: beam.term) common.OptResult(*zvec.zvec_collection_schema_t) {
    const name_term = common.get_map_value(schema_map, "name") orelse
        return .{ .err = invalid_arg("schema missing :name") };

    var name_buf: [1024]u8 = undefined;
    const name_cstr = common.get_binary_as_cstr(name_term, &name_buf) orelse
        return .{ .err = invalid_arg("invalid schema name") };
    const fields_term = common.get_map_value(schema_map, "fields") orelse
        return .{ .err = invalid_arg("schema missing :fields") };

    const c_schema = zvec.zvec_collection_schema_create(name_cstr) orelse
        return .{ .err = common.alloc_error("failed to allocate collection schema") };
    if (populate_schema(c_schema, schema_map, fields_term)) |err| {
        zvec.zvec_collection_schema_destroy(c_schema);
        return .{ .err = err };
    }
    return .{ .ok = c_schema };
}

fn populate_schema(c_schema: *zvec.zvec_collection_schema_t, schema_map: beam.term, fields_term: beam.term) ?beam.term {
    if (common.get_map_value(schema_map, "max_doc_count_per_segment")) |term| {
        if (!common.atom_eql(term, "nil")) {
            const count = common.get_int_from_term(u64, term) orelse return invalid_arg("invalid max_doc_count_per_segment");
            if (common.check(zvec.zvec_collection_schema_set_max_doc_count_per_segment(c_schema, count))) |err| return err;
        }
    }

    var list = fields_term.v;
    var head: e.ErlNifTerm = undefined;
    var tail: e.ErlNifTerm = undefined;

    while (e.enif_get_list_cell(beam.context.env, list, &head, &tail) == 1) : (list = tail) {
        const field_map = beam.term{ .v = head };

        const built = build_field_schema(field_map);
        const field = built.field_schema orelse return built.result;
        defer zvec.zvec_field_schema_destroy(field);

        zvec.zvec_clear_error();
        if (common.check(zvec.zvec_collection_schema_add_field(c_schema, field))) |err| return err;
    }
    if (e.enif_is_empty_list(beam.context.env, list) != 1) return invalid_arg("invalid schema fields");
    return null;
}

pub fn collection_create_and_open(path_term: beam.term, schema_map: beam.term, opts_map: beam.term) beam.term {
    var path_buf: [4096]u8 = undefined;
    const path_cstr = common.get_binary_as_cstr(path_term, &path_buf) orelse return invalid_arg("invalid path");
    const c_schema = switch (build_collection_schema(schema_map)) {
        .ok => |ptr| ptr,
        .err => |err| return err,
    };
    defer zvec.zvec_collection_schema_destroy(c_schema);
    const c_options = create_collection_options(opts_map) orelse
        return common.alloc_error("failed to allocate collection options");
    defer zvec.zvec_collection_options_destroy(c_options);

    zvec.zvec_clear_error();
    var collection: ?*zvec.zvec_collection_t = null;
    const rc = zvec.zvec_collection_create_and_open(path_cstr, c_schema, c_options, &collection);

    if (rc != zvec.ZVEC_OK) {
        return common.make_error_result(rc);
    }

    const collection_ptr = collection orelse
        return beam.make(.{ .@"error", .{ beam.make(.internal_error, .{}), "collection pointer is null after create" } }, .{});

    const res = resource.CollectionResource.create(.{
        .ptr = collection_ptr,
        .closed = false,
    }, .{}) catch
        return beam.make(.{ .@"error", .{ beam.make(.resource_exhausted, .{}), "failed to allocate collection resource" } }, .{});

    const resource_term = res.make(.{});
    return beam.make(.{ .ok, resource_term }, .{});
}

pub fn collection_open(path_term: beam.term, opts_map: beam.term) beam.term {
    var path_buf: [4096]u8 = undefined;
    const path_cstr = common.get_binary_as_cstr(path_term, &path_buf) orelse
        return beam.make(.{ .@"error", .{ beam.make(.invalid_argument, .{}), "invalid path" } }, .{});

    const c_options = create_collection_options(opts_map);
    if (c_options == null) {
        return beam.make(.{ .@"error", .{ beam.make(.resource_exhausted, .{}), "failed to allocate collection options" } }, .{});
    }

    zvec.zvec_clear_error();
    var collection: ?*zvec.zvec_collection_t = null;
    const rc = zvec.zvec_collection_open(path_cstr, c_options, &collection);

    zvec.zvec_collection_options_destroy(c_options);

    if (rc != zvec.ZVEC_OK) {
        return common.make_error_result(rc);
    }

    const collection_ptr = collection orelse
        return beam.make(.{ .@"error", .{ beam.make(.internal_error, .{}), "collection pointer is null after open" } }, .{});

    const res = resource.CollectionResource.create(.{
        .ptr = collection_ptr,
        .closed = false,
    }, .{}) catch
        return beam.make(.{ .@"error", .{ beam.make(.resource_exhausted, .{}), "failed to allocate collection resource" } }, .{});

    const resource_term = res.make(.{});
    return beam.make(.{ .ok, resource_term }, .{});
}

pub fn collection_get_schema(resource_term: beam.term) beam.term {
    var guard = switch (resource.open_collection(resource_term)) {
        .err => |err| return err,
        .ok => |g| g,
    };
    defer guard.release();
    const ptr = guard.ptr;

    zvec.zvec_clear_error();
    var c_schema: ?*zvec.zvec_collection_schema_t = null;
    const rc = zvec.zvec_collection_get_schema(ptr, &c_schema);

    if (rc != zvec.ZVEC_OK) {
        return common.make_error_result(rc);
    }

    const schema_ptr = c_schema orelse
        return beam.make(.{ .@"error", .{ beam.make(.internal_error, .{}), "schema returned null" } }, .{});

    const schema_name_ptr = zvec.zvec_collection_schema_get_name(schema_ptr);
    var schema_name_term: beam.term = undefined;
    if (schema_name_ptr) |snp| {
        const sn_len = std.mem.len(@as([*:0]const u8, @ptrCast(snp)));
        schema_name_term = beam.make(@as([*]const u8, @ptrCast(snp))[0..sn_len], .{});
    } else {
        schema_name_term = beam.make("", .{});
    }

    const max_doc_count = zvec.zvec_collection_schema_get_max_doc_count_per_segment(schema_ptr);

    var names: [*c][*c]const u8 = undefined;
    var field_count: usize = 0;
    const names_rc = zvec.zvec_collection_schema_get_all_field_names(schema_ptr, &names, &field_count);

    if (names_rc != zvec.ZVEC_OK) {
        zvec.zvec_collection_schema_destroy(schema_ptr);
        return common.make_error_result(names_rc);
    }

    var fields_list = beam.make_empty_list(.{});

    var fi: usize = field_count;
    while (fi > 0) {
        fi -= 1;

        const field_name_cstr = names[fi];
        const field_ptr = zvec.zvec_collection_schema_get_field(schema_ptr, field_name_cstr);

        if (field_ptr == null) continue;

        const fname_len = std.mem.len(@as([*:0]const u8, @ptrCast(field_name_cstr)));
        const fname_term = beam.make(@as([*]const u8, @ptrCast(field_name_cstr))[0..fname_len], .{});

        const dt = zvec.zvec_field_schema_get_data_type(field_ptr);
        const dt_atom = types.data_type_to_atom(dt);

        const is_nullable = zvec.zvec_field_schema_is_nullable(field_ptr);
        const dim = zvec.zvec_field_schema_get_dimension(field_ptr);

        var field_entry = beam.make(.{
            .name = fname_term,
            .data_type = dt_atom,
            .nullable = is_nullable,
            .dimension = @as(u32, dim),
        }, .{});

        if (zvec.zvec_field_schema_has_index(field_ptr)) {
            const idx_type = zvec.zvec_field_schema_get_index_type(field_ptr);
            const idx_params = zvec.zvec_field_schema_get_index_params(field_ptr);
            const index_term = index_to_term(idx_type, idx_params, types.index_type_to_atom(idx_type));
            var with_index: e.ErlNifTerm = undefined;
            std.debug.assert(e.enif_make_map_put(beam.context.env, field_entry.v, beam.make(.index, .{}).v, index_term.v, &with_index) == 1);
            field_entry = .{ .v = with_index };
        }

        fields_list = beam.make_list_cell(field_entry, fields_list, .{});
    }

    zvec.zvec_free(@ptrCast(names));
    zvec.zvec_collection_schema_destroy(schema_ptr);

    var max_doc_term: beam.term = undefined;
    if (max_doc_count > 0) {
        max_doc_term = beam.make(max_doc_count, .{});
    } else {
        max_doc_term = beam.make(.nil, .{});
    }

    const result_map = beam.make(.{
        .name = schema_name_term,
        .fields = fields_list,
        .max_doc_count_per_segment = max_doc_term,
    }, .{});

    return beam.make(.{ .ok, result_map }, .{});
}
