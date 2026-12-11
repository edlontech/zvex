const std = @import("std");
const beam = @import("beam");
const e = @import("erl_nif");
const common = @import("common.zig");
const zvec = common.zvec;
const types = @import("types.zig");
const document = @import("document.zig");
const resource = @import("resource.zig");

pub fn collection_query(resource_term: beam.term, query_map: beam.term) beam.term {
    var guard = switch (resource.open_collection(resource_term)) {
        .err => |err| return err,
        .ok => |g| g,
    };
    defer guard.release();
    const coll_ptr = guard.ptr;

    const query = zvec.zvec_vector_query_create() orelse
        return beam.make(.{ .@"error", .{ beam.make(.resource_exhausted, .{}), "failed to allocate query" } }, .{});

    const field_term = common.get_map_value(query_map, "field") orelse {
        zvec.zvec_vector_query_destroy(query);
        return beam.make(.{ .@"error", .{ beam.make(.invalid_argument, .{}), "missing field" } }, .{});
    };
    var field_buf: [4096]u8 = undefined;
    const field_cstr = common.get_binary_as_cstr(field_term, &field_buf) orelse {
        zvec.zvec_vector_query_destroy(query);
        return beam.make(.{ .@"error", .{ beam.make(.invalid_argument, .{}), "invalid field name" } }, .{});
    };
    zvec.zvec_clear_error();
    {
        const rc = zvec.zvec_vector_query_set_field_name(query, field_cstr);
        if (rc != zvec.ZVEC_OK) {
            zvec.zvec_vector_query_destroy(query);
            return common.make_error_result(rc);
        }
    }

    if (has_fts(query_map)) {
        if (apply_fts(query, zvec.zvec_vector_query_set_fts, query_map)) |err| {
            zvec.zvec_vector_query_destroy(query);
            return err;
        }
    } else {
        const vector_term = common.get_map_value(query_map, "vector") orelse {
            zvec.zvec_vector_query_destroy(query);
            return beam.make(.{ .@"error", .{ beam.make(.invalid_argument, .{}), "missing vector" } }, .{});
        };
        var vec_bin: e.ErlNifBinary = undefined;
        if (e.enif_inspect_binary(beam.context.env, vector_term.v, &vec_bin) == 0) {
            zvec.zvec_vector_query_destroy(query);
            return beam.make(.{ .@"error", .{ beam.make(.invalid_argument, .{}), "invalid vector binary" } }, .{});
        }
        zvec.zvec_clear_error();
        const rc = zvec.zvec_vector_query_set_query_vector(query, vec_bin.data, vec_bin.size);
        if (rc != zvec.ZVEC_OK) {
            zvec.zvec_vector_query_destroy(query);
            return common.make_error_result(rc);
        }
    }

    if (common.get_map_value(query_map, "top_k")) |topk_term| {
        if (common.get_int_from_term(c_int, topk_term)) |topk| {
            _ = zvec.zvec_vector_query_set_topk(query, topk);
        }
    }

    if (apply_filter(query, zvec.zvec_vector_query_set_filter, query_map)) |err| {
        zvec.zvec_vector_query_destroy(query);
        return err;
    }
    if (apply_output_fields(query, zvec.zvec_vector_query_set_output_fields, query_map)) |err| {
        zvec.zvec_vector_query_destroy(query);
        return err;
    }

    if (apply_bool(query, zvec.zvec_vector_query_set_include_vector, query_map, "include_vector") orelse
        apply_bool(query, zvec.zvec_vector_query_set_include_doc_id, query_map, "include_doc_id")) |err|
    {
        zvec.zvec_vector_query_destroy(query);
        return err;
    }

    if (apply_params(query, .{
        .hnsw = zvec.zvec_vector_query_set_hnsw_params,
        .ivf = zvec.zvec_vector_query_set_ivf_params,
        .flat = zvec.zvec_vector_query_set_flat_params,
        .fts = zvec.zvec_vector_query_set_fts_params,
        .ivf_rabitq = zvec.zvec_vector_query_set_ivf_rabitq_params,
        .vamana = zvec.zvec_vector_query_set_vamana_params,
        .diskann = zvec.zvec_vector_query_set_diskann_params,
    }, query_map)) |err| {
        zvec.zvec_vector_query_destroy(query);
        return err;
    }

    zvec.zvec_clear_error();
    var result_docs: [*c]?*zvec.zvec_doc_t = undefined;
    var result_count: usize = 0;
    const rc = zvec.zvec_collection_query(coll_ptr, query, @ptrCast(&result_docs), &result_count);

    if (rc != zvec.ZVEC_OK) {
        zvec.zvec_vector_query_destroy(query);
        return common.make_error_result(rc);
    }

    const results = results_to_term(coll_ptr, result_docs, result_count);
    zvec.zvec_vector_query_destroy(query);
    return results;
}

/// Runs a multi-vector query: two or more sub-queries fused by RRF or
/// weighted rerank. Every native object is created and freed within the call.
pub fn collection_multi_query(resource_term: beam.term, query_map: beam.term) beam.term {
    var guard = switch (resource.open_collection(resource_term)) {
        .err => |err| return err,
        .ok => |g| g,
    };
    defer guard.release();

    const mq = zvec.zvec_multi_query_create() orelse return alloc_error("failed to allocate multi-query");
    defer zvec.zvec_multi_query_destroy(mq);

    const subs_term = common.get_map_value(query_map, "sub_queries") orelse return invalid_arg("missing sub_queries");
    var list = subs_term.v;
    var head: e.ErlNifTerm = undefined;
    var tail: e.ErlNifTerm = undefined;
    while (e.enif_get_list_cell(beam.context.env, list, &head, &tail) == 1) : (list = tail) {
        if (add_sub_query(mq, beam.term{ .v = head })) |err| return err;
    }
    if (e.enif_is_empty_list(beam.context.env, list) == 0) return invalid_arg("sub_queries must be a list");

    if (common.get_map_value(query_map, "top_k")) |topk_term| {
        if (common.get_int_from_term(c_int, topk_term)) |topk| {
            _ = zvec.zvec_multi_query_set_topk(mq, topk);
        }
    }
    if (apply_filter(mq, zvec.zvec_multi_query_set_filter, query_map)) |err| return err;
    if (apply_output_fields(mq, zvec.zvec_multi_query_set_output_fields, query_map)) |err| return err;
    if (apply_bool(mq, zvec.zvec_multi_query_set_include_vector, query_map, "include_vector")) |err| return err;
    if (apply_rerank(mq, query_map)) |err| return err;

    zvec.zvec_clear_error();
    var result_docs: [*c]?*zvec.zvec_doc_t = undefined;
    var result_count: usize = 0;
    const rc = zvec.zvec_collection_multi_query(guard.ptr, mq, @ptrCast(&result_docs), &result_count);
    if (rc != zvec.ZVEC_OK) return common.make_error_result(rc);

    return results_to_term(guard.ptr, result_docs, result_count);
}

/// Runs a vector query grouped by a scalar field. Returns
/// `{:ok, [{group_value, [result_map]}]}` in zvec's group order. Every native
/// object is created and freed within the call.
pub fn collection_group_by_query(resource_term: beam.term, query_map: beam.term) beam.term {
    var guard = switch (resource.open_collection(resource_term)) {
        .err => |err| return err,
        .ok => |g| g,
    };
    defer guard.release();

    const q = zvec.zvec_group_by_vector_query_create() orelse return alloc_error("failed to allocate group-by query");
    defer zvec.zvec_group_by_vector_query_destroy(q);

    if (set_name(q, zvec.zvec_group_by_vector_query_set_field_name, query_map, "field")) |err| return err;
    if (set_name(q, zvec.zvec_group_by_vector_query_set_group_by_field_name, query_map, "group_by")) |err| return err;

    const vector_term = common.get_map_value(query_map, "vector") orelse return invalid_arg("missing vector");
    var vec_bin: e.ErlNifBinary = undefined;
    if (e.enif_inspect_binary(beam.context.env, vector_term.v, &vec_bin) == 0) return invalid_arg("invalid vector binary");
    zvec.zvec_clear_error();
    if (check(zvec.zvec_group_by_vector_query_set_query_vector(q, vec_bin.data, vec_bin.size))) |err| return err;

    const groups_term = common.get_map_value(query_map, "groups") orelse return invalid_arg("invalid groups");
    const group_count = common.get_int_from_term(u32, groups_term) orelse return invalid_arg("invalid groups");
    const per_group_term = common.get_map_value(query_map, "per_group") orelse return invalid_arg("invalid per_group");
    const per_group = common.get_int_from_term(u32, per_group_term) orelse return invalid_arg("invalid per_group");
    zvec.zvec_clear_error();
    if (check(zvec.zvec_group_by_vector_query_set_group_count(q, group_count))) |err| return err;
    zvec.zvec_clear_error();
    if (check(zvec.zvec_group_by_vector_query_set_topk_per_group(q, per_group))) |err| return err;

    if (apply_filter(q, zvec.zvec_group_by_vector_query_set_filter, query_map)) |err| return err;
    if (apply_output_fields(q, zvec.zvec_group_by_vector_query_set_output_fields, query_map)) |err| return err;
    if (apply_bool(q, zvec.zvec_group_by_vector_query_set_include_vector, query_map, "include_vector")) |err| return err;
    if (apply_params(q, .{
        .hnsw = zvec.zvec_group_by_vector_query_set_hnsw_params,
        .ivf = null,
        .flat = zvec.zvec_group_by_vector_query_set_flat_params,
        .fts = null,
        .ivf_rabitq = zvec.zvec_group_by_vector_query_set_ivf_rabitq_params,
        .vamana = null,
        .diskann = null,
    }, query_map)) |err| return err;

    zvec.zvec_clear_error();
    var groups: [*c]zvec.zvec_group_result_t = null;
    var count: usize = 0;
    const rc = zvec.zvec_collection_group_by_query(guard.ptr, q, &groups, &count);
    if (rc != zvec.ZVEC_OK) return common.make_error_result(rc);
    // Group docs are owned by the group array: never pass them to zvec_docs_free.
    defer zvec.zvec_group_results_free(groups, count);
    const schema = document.load_schema(guard.ptr) orelse return common.make_error_result(zvec.ZVEC_ERROR_INTERNAL_ERROR);
    defer zvec.zvec_collection_schema_destroy(schema);

    var list = beam.make_empty_list(.{});
    var i: usize = count;
    while (i > 0) {
        i -= 1;
        const g = groups[i];
        const value: []const u8 = if (g.group_by_value) |v| std.mem.span(@as([*:0]const u8, @ptrCast(v))) else "";
        const pair = beam.make(.{ value, docs_to_list(@ptrCast(g.docs), g.doc_count, schema) orelse return common.make_error_result(zvec.ZVEC_ERROR_INTERNAL_ERROR) }, .{});
        list = beam.make_list_cell(pair, list, .{});
    }
    return beam.make(.{ .ok, list }, .{});
}

/// Sets a field name read from `key` of `map` via `setter`.
fn set_name(target: anytype, comptime setter: anytype, map: beam.term, comptime key: []const u8) ?beam.term {
    const term = common.get_map_value(map, key) orelse return invalid_arg("missing " ++ key);
    var buf: [4096]u8 = undefined;
    const cstr = common.get_binary_as_cstr(term, &buf) orelse return invalid_arg("invalid " ++ key ++ " name");
    zvec.zvec_clear_error();
    return check(setter(target, cstr));
}

/// Converts a zvec result array to `{:ok, [result_map]}` and frees it.
fn results_to_term(coll_ptr: *zvec.zvec_collection_t, result_docs: [*c]?*zvec.zvec_doc_t, result_count: usize) beam.term {
    defer zvec.zvec_docs_free(@ptrCast(result_docs), result_count);
    const schema = document.load_schema(coll_ptr) orelse return common.make_error_result(zvec.ZVEC_ERROR_INTERNAL_ERROR);
    defer zvec.zvec_collection_schema_destroy(schema);
    const list = docs_to_list(result_docs, result_count, schema) orelse return common.make_error_result(zvec.ZVEC_ERROR_INTERNAL_ERROR);
    return beam.make(.{ .ok, list }, .{});
}

/// Converts a zvec doc array to a list of result maps, skipping null
/// entries; null if any doc cannot be read. Frees nothing; the caller owns
/// the array.
fn docs_to_list(docs: [*c]?*zvec.zvec_doc_t, count: usize, schema: *const zvec.zvec_collection_schema_t) ?beam.term {
    var list = beam.make_empty_list(.{});
    var i: usize = count;
    while (i > 0) {
        i -= 1;
        if (docs[i]) |doc_ptr| {
            const term = document.extract_query_result_to_term(doc_ptr, schema) orelse return null;
            list = beam.make_list_cell(term, list, .{});
        }
    }
    return list;
}

const invalid_arg = common.invalid_arg;
const check = common.check;

/// Builds one sub-query from its native map and copies it into `mq`. The
/// local sub-query is always destroyed: `zvec_multi_query_add_sub_query` copies it.
fn add_sub_query(mq: *zvec.zvec_multi_query_t, sub_map: beam.term) ?beam.term {
    const sub = zvec.zvec_sub_query_create() orelse return alloc_error("failed to allocate sub-query");
    defer zvec.zvec_sub_query_destroy(sub);

    const field_term = common.get_map_value(sub_map, "field") orelse return invalid_arg("missing field");
    var field_buf: [4096]u8 = undefined;
    const field_cstr = common.get_binary_as_cstr(field_term, &field_buf) orelse return invalid_arg("invalid field name");
    zvec.zvec_clear_error();
    if (check(zvec.zvec_sub_query_set_field_name(sub, field_cstr))) |err| return err;

    if (has_fts(sub_map)) {
        if (apply_fts(sub, zvec.zvec_sub_query_set_fts, sub_map)) |err| return err;
    } else {
        if (set_sub_vector(sub, sub_map)) |err| return err;
    }

    if (common.get_map_value(sub_map, "num_candidates")) |n_term| {
        if (common.get_int_from_term(c_int, n_term)) |n| {
            zvec.zvec_clear_error();
            if (check(zvec.zvec_sub_query_set_num_candidates(sub, n))) |err| return err;
        }
    }

    if (apply_params(sub, .{
        .hnsw = zvec.zvec_sub_query_set_hnsw_params,
        .ivf = zvec.zvec_sub_query_set_ivf_params,
        .flat = zvec.zvec_sub_query_set_flat_params,
        .fts = zvec.zvec_sub_query_set_fts_params,
        .ivf_rabitq = zvec.zvec_sub_query_set_ivf_rabitq_params,
        .vamana = zvec.zvec_sub_query_set_vamana_params,
        .diskann = zvec.zvec_sub_query_set_diskann_params,
    }, sub_map)) |err| return err;

    zvec.zvec_clear_error();
    return check(zvec.zvec_multi_query_add_sub_query(mq, sub));
}

/// Sets the sub-query vector from `{:dense, bin}` or `{:sparse, indices, values}`.
/// Sparse data is copied into aligned buffers because BEAM binaries carry no
/// alignment guarantee for u32/f32 reads.
fn set_sub_vector(sub: *zvec.zvec_sub_query_t, sub_map: beam.term) ?beam.term {
    const env = beam.context.env;
    const vec_term = common.get_map_value(sub_map, "vector") orelse return invalid_arg("invalid sub-query vector");
    var arity: c_int = undefined;
    var tuple: [*c]const e.ErlNifTerm = undefined;
    if (e.enif_get_tuple(env, vec_term.v, &arity, &tuple) != 1 or arity < 2) return invalid_arg("invalid sub-query vector");
    const kind = beam.term{ .v = tuple[0] };

    if (arity == 2 and common.atom_eql(kind, "dense")) {
        var bin: e.ErlNifBinary = undefined;
        if (e.enif_inspect_binary(env, tuple[1], &bin) == 0) return invalid_arg("invalid sub-query vector");
        zvec.zvec_clear_error();
        return check(zvec.zvec_sub_query_set_query_vector(sub, bin.data, bin.size));
    }

    if (arity == 3 and common.atom_eql(kind, "sparse")) {
        var idx_bin: e.ErlNifBinary = undefined;
        var val_bin: e.ErlNifBinary = undefined;
        if (e.enif_inspect_binary(env, tuple[1], &idx_bin) == 0 or e.enif_inspect_binary(env, tuple[2], &val_bin) == 0)
            return invalid_arg("invalid sub-query vector");
        if (idx_bin.size != val_bin.size or idx_bin.size % 4 != 0)
            return invalid_arg("sparse indices and values must have the same number of entries");

        const count = idx_bin.size / 4;
        const indices = std.heap.c_allocator.alloc(u32, count) catch return alloc_error("failed to allocate sparse indices");
        defer std.heap.c_allocator.free(indices);
        const values = std.heap.c_allocator.alloc(f32, count) catch return alloc_error("failed to allocate sparse values");
        defer std.heap.c_allocator.free(values);
        @memcpy(std.mem.sliceAsBytes(indices), idx_bin.data[0..idx_bin.size]);
        @memcpy(std.mem.sliceAsBytes(values), val_bin.data[0..val_bin.size]);

        zvec.zvec_clear_error();
        return check(zvec.zvec_sub_query_set_sparse_vector(sub, indices.ptr, values.ptr, count));
    }

    return invalid_arg("invalid sub-query vector");
}

/// Applies the optional `"rerank"` key: `{:rrf, k}` or `{:weighted, [float]}`.
/// Absent or `nil` keeps zvec's default (RRF, rank constant 60).
fn apply_rerank(mq: *zvec.zvec_multi_query_t, map: beam.term) ?beam.term {
    const env = beam.context.env;
    const rerank_term = common.get_map_value(map, "rerank") orelse return null;
    if (common.atom_eql(rerank_term, "nil")) return null;

    var arity: c_int = undefined;
    var tuple: [*c]const e.ErlNifTerm = undefined;
    if (e.enif_get_tuple(env, rerank_term.v, &arity, &tuple) != 1 or arity != 2) return invalid_arg("invalid rerank");
    const kind = beam.term{ .v = tuple[0] };
    const arg = beam.term{ .v = tuple[1] };

    if (common.atom_eql(kind, "rrf")) {
        const k = common.get_int_from_term(c_int, arg) orelse return invalid_arg("invalid rerank");
        zvec.zvec_clear_error();
        return check(zvec.zvec_multi_query_set_rerank_rrf(mq, k));
    }

    if (common.atom_eql(kind, "weighted")) {
        var len: c_uint = 0;
        if (e.enif_get_list_length(env, arg.v, &len) == 0) return invalid_arg("invalid rerank");
        const weights = std.heap.c_allocator.alloc(f64, len) catch return alloc_error("failed to allocate weights");
        defer std.heap.c_allocator.free(weights);

        var list = arg.v;
        var head: e.ErlNifTerm = undefined;
        var tail: e.ErlNifTerm = undefined;
        var i: usize = 0;
        while (e.enif_get_list_cell(env, list, &head, &tail) == 1) : (list = tail) {
            weights[i] = beam.get(f64, beam.term{ .v = head }, .{}) catch return invalid_arg("invalid rerank");
            i += 1;
        }

        zvec.zvec_clear_error();
        return check(zvec.zvec_multi_query_set_rerank_weighted(mq, if (len == 0) null else weights.ptr, len));
    }

    return invalid_arg("invalid rerank");
}

const alloc_error = common.alloc_error;

/// Applies the optional `"filter"` key of `map` to `target` via `set_filter`.
/// Returns an error term on failure, `null` on success. Never destroys `target`.
fn apply_filter(target: anytype, comptime set_filter: anytype, map: beam.term) ?beam.term {
    const filter_term = common.get_map_value(map, "filter") orelse return null;
    if (common.atom_eql(filter_term, "nil")) return null;

    var filter_buf: [65536]u8 = undefined;
    const filter_cstr = common.copy_binary_as_cstr(filter_term, &filter_buf) catch |err| {
        return common.cstr_error_term(err, switch (err) {
            common.CstrError.NotBinary => "filter must be a binary or :nil",
            common.CstrError.ContainsNul => "filter contains a NUL byte",
            common.CstrError.TooLong => "filter expression exceeds 65535 bytes",
        });
    };
    zvec.zvec_clear_error();
    const rc = set_filter(target, filter_cstr);
    if (rc != zvec.ZVEC_OK) return common.make_error_result(rc);
    return null;
}

/// Applies the optional `"output_fields"` list of `map` to `target` via
/// `set_output_fields`. An empty list leaves zvec's default (all fields).
pub fn apply_output_fields(target: anytype, comptime set_output_fields: anytype, map: beam.term) ?beam.term {
    const fields_list_term = common.get_map_value(map, "output_fields") orelse return null;
    var fields_arr = document.build_pk_array(fields_list_term) orelse
        return invalid_arg("output_fields must be a list of strings");
    defer fields_arr.deinit();
    if (fields_arr.count == 0) return null;

    zvec.zvec_clear_error();
    const rc = set_output_fields(target, @ptrCast(fields_arr.ptrs), fields_arr.count);
    if (rc != zvec.ZVEC_OK) return common.make_error_result(rc);
    return null;
}

/// True when the `"fts"` key of `map` holds text (anything but absent or `nil`).
fn has_fts(map: beam.term) bool {
    const term = common.get_map_value(map, "fts") orelse return false;
    return !common.atom_eql(term, "nil");
}

/// Applies the `"fts"` tuple (`{:match | :query_string, text}`) of `map` to
/// `target` via `set_fts`. The setter copies the payload, so the local one is
/// always destroyed here.
fn apply_fts(target: anytype, comptime set_fts: anytype, map: beam.term) ?beam.term {
    const term = common.get_map_value(map, "fts") orelse return invalid_arg("invalid fts");
    var arity: c_int = undefined;
    var tuple: [*c]const e.ErlNifTerm = undefined;
    if (e.enif_get_tuple(beam.context.env, term.v, &arity, &tuple) != 1 or arity != 2) return invalid_arg("invalid fts");
    const kind = beam.term{ .v = tuple[0] };
    const is_match = common.atom_eql(kind, "match");
    if (!is_match and !common.atom_eql(kind, "query_string")) return invalid_arg("invalid fts");

    var buf: [65536]u8 = undefined;
    const text = common.copy_binary_as_cstr(beam.term{ .v = tuple[1] }, &buf) catch |err| {
        return common.cstr_error_term(err, switch (err) {
            common.CstrError.NotBinary => "fts text must be a binary",
            common.CstrError.ContainsNul => "fts text contains a NUL byte",
            common.CstrError.TooLong => "fts text exceeds 65535 bytes",
        });
    };

    const fts = zvec.zvec_fts_create() orelse return alloc_error("failed to allocate fts");
    defer zvec.zvec_fts_destroy(fts);
    zvec.zvec_clear_error();
    const rc = if (is_match) zvec.zvec_fts_set_match_string(fts, text) else zvec.zvec_fts_set_query_string(fts, text);
    if (check(rc)) |err| return err;
    zvec.zvec_clear_error();
    return check(set_fts(target, fts));
}

/// Applies the optional `"params"` tuple (`{type, map}`) of `map` to `target`.
/// `set` has one field per params type (`hnsw`, `ivf`, `flat`, `fts`,
/// `ivf_rabitq`, `vamana`, `diskann`) holding its setter, or `null` to reject
/// that type with an invalid-argument error. The setters take ownership of the
/// params on success; on any failure the params are freed here.
fn apply_params(target: anytype, comptime set: anytype, map: beam.term) ?beam.term {
    const params_term = common.get_map_value(map, "params") orelse return null;
    if (common.atom_eql(params_term, "nil")) return null;

    var arity: c_int = undefined;
    var tuple_ptr: [*c]const e.ErlNifTerm = undefined;
    if (e.enif_get_tuple(beam.context.env, params_term.v, &arity, &tuple_ptr) != 1 or arity != 2) return invalid_arg("invalid params");
    const type_term = beam.term{ .v = tuple_ptr[0] };
    const opts = beam.term{ .v = tuple_ptr[1] };

    inline for (.{ "hnsw", "ivf", "flat", "fts", "ivf_rabitq", "vamana", "diskann" }) |name| {
        if (common.atom_eql(type_term, name)) {
            const setter = @field(set, name);
            return if (@TypeOf(setter) == @TypeOf(null))
                invalid_arg(name ++ " params are not supported for this query")
            else
                @field(params_builders, name)(target, setter, opts);
        }
    }
    return invalid_arg("invalid params");
}

/// One builder per params type for `apply_params`: reads the options from
/// `opts`, creates the params and hands them to `target` via `setter`.
const params_builders = struct {
    fn hnsw(target: anytype, comptime setter: anytype, opts: beam.term) ?beam.term {
        // 300 is zvec's kDefaultHnswEfSearch; an optimized HNSW index rejects ef 0.
        const ef = switch (common.opt(c_int, opts, "ef", 300)) {
            .ok => |v| v,
            .err => |err| return err,
        };
        const radius = switch (common.opt(f32, opts, "radius", 0.0)) {
            .ok => |v| v,
            .err => |err| return err,
        };
        const linear = switch (common.opt(bool, opts, "is_linear", false)) {
            .ok => |v| v,
            .err => |err| return err,
        };
        const refiner = switch (common.opt(bool, opts, "use_refiner", false)) {
            .ok => |v| v,
            .err => |err| return err,
        };
        const p = zvec.zvec_query_params_hnsw_create(ef, radius, linear, refiner) orelse
            return alloc_error("failed to allocate hnsw params");
        return hand_over(target, setter, p, zvec.zvec_query_params_hnsw_destroy, null);
    }

    fn ivf(target: anytype, comptime setter: anytype, opts: beam.term) ?beam.term {
        const nprobe = switch (common.opt(c_int, opts, "nprobe", 0)) {
            .ok => |v| v,
            .err => |err| return err,
        };
        const refiner = switch (common.opt(bool, opts, "use_refiner", false)) {
            .ok => |v| v,
            .err => |err| return err,
        };
        const scale = switch (common.opt(f32, opts, "scale_factor", 1.0)) {
            .ok => |v| v,
            .err => |err| return err,
        };
        const p = zvec.zvec_query_params_ivf_create(nprobe, refiner, scale) orelse
            return alloc_error("failed to allocate ivf params");
        const err = set_opt(f32, p, zvec.zvec_query_params_ivf_set_radius, opts, "radius") orelse
            set_opt(bool, p, zvec.zvec_query_params_ivf_set_is_linear, opts, "is_linear");
        return hand_over(target, setter, p, zvec.zvec_query_params_ivf_destroy, err);
    }

    fn flat(target: anytype, comptime setter: anytype, opts: beam.term) ?beam.term {
        const refiner = switch (common.opt(bool, opts, "use_refiner", false)) {
            .ok => |v| v,
            .err => |err| return err,
        };
        // 10.0 is zvec's kDefaultFlatRefineScaleFactor.
        const scale = switch (common.opt(f32, opts, "scale_factor", 10.0)) {
            .ok => |v| v,
            .err => |err| return err,
        };
        const p = zvec.zvec_query_params_flat_create(refiner, scale) orelse
            return alloc_error("failed to allocate flat params");
        const err = set_opt(f32, p, zvec.zvec_query_params_flat_set_radius, opts, "radius");
        return hand_over(target, setter, p, zvec.zvec_query_params_flat_destroy, err);
    }

    fn fts(target: anytype, comptime setter: anytype, opts: beam.term) ?beam.term {
        var op: ?[*:0]const u8 = null;
        if (common.get_map_value(opts, "default_operator")) |t| {
            op = if (common.atom_eql(t, "and")) "and" else if (common.atom_eql(t, "or")) "or" else return invalid_arg("default_operator must be :and or :or");
        }
        const p = zvec.zvec_query_params_fts_create(op) orelse return alloc_error("failed to allocate fts params");
        return hand_over(target, setter, p, zvec.zvec_query_params_fts_destroy, null);
    }

    fn ivf_rabitq(target: anytype, comptime setter: anytype, opts: beam.term) ?beam.term {
        // 10 is zvec's kDefaultIvfRabitqNumProbes; an optimized IVF_RABITQ index rejects nprobe 0.
        const nprobe = switch (common.opt(c_int, opts, "nprobe", 10)) {
            .ok => |v| v,
            .err => |err| return err,
        };
        // 0.0 and false are zvec's kDefaultQueryRadius and kDefaultQueryIsLinear.
        const radius = switch (common.opt(f32, opts, "radius", 0.0)) {
            .ok => |v| v,
            .err => |err| return err,
        };
        const linear = switch (common.opt(bool, opts, "is_linear", false)) {
            .ok => |v| v,
            .err => |err| return err,
        };
        const refiner = switch (common.opt(bool, opts, "use_refiner", false)) {
            .ok => |v| v,
            .err => |err| return err,
        };
        const p = zvec.zvec_query_params_ivf_rabitq_create(nprobe, radius, linear, refiner) orelse
            return alloc_error("failed to allocate ivf_rabitq params");
        // Without the option zvec keeps kDefaultIvfRabitqRefineScaleFactor (10.0).
        const err = set_opt(f32, p, zvec.zvec_query_params_ivf_rabitq_set_scale_factor, opts, "scale_factor");
        return hand_over(target, setter, p, zvec.zvec_query_params_ivf_rabitq_destroy, err);
    }

    fn vamana(target: anytype, comptime setter: anytype, opts: beam.term) ?beam.term {
        // 200 is zvec's kDefaultVamanaEfSearch; an optimized Vamana index rejects ef_search 0.
        const ef_search = switch (common.opt(c_int, opts, "ef_search", 200)) {
            .ok => |v| v,
            .err => |err| return err,
        };
        // 0.0 and false are zvec's kDefaultQueryRadius and kDefaultQueryIsLinear.
        const radius = switch (common.opt(f32, opts, "radius", 0.0)) {
            .ok => |v| v,
            .err => |err| return err,
        };
        const linear = switch (common.opt(bool, opts, "is_linear", false)) {
            .ok => |v| v,
            .err => |err| return err,
        };
        const refiner = switch (common.opt(bool, opts, "use_refiner", false)) {
            .ok => |v| v,
            .err => |err| return err,
        };
        const p = zvec.zvec_query_params_vamana_create(ef_search, radius, linear, refiner) orelse
            return alloc_error("failed to allocate vamana params");
        return hand_over(target, setter, p, zvec.zvec_query_params_vamana_destroy, null);
    }

    fn diskann(target: anytype, comptime setter: anytype, opts: beam.term) ?beam.term {
        // 300 is zvec's kDefaultDiskAnnSearchListSize.
        const list_size = switch (common.opt(c_int, opts, "list_size", 300)) {
            .ok => |v| v,
            .err => |err| return err,
        };
        const p = zvec.zvec_query_params_diskann_create(list_size) orelse
            return alloc_error("failed to allocate diskann params");
        const err = set_opt(f32, p, zvec.zvec_query_params_diskann_set_radius, opts, "radius") orelse
            set_opt(bool, p, zvec.zvec_query_params_diskann_set_is_linear, opts, "is_linear") orelse
            set_opt(bool, p, zvec.zvec_query_params_diskann_set_is_using_refiner, opts, "use_refiner");
        return hand_over(target, setter, p, zvec.zvec_query_params_diskann_destroy, err);
    }
};

/// Hands `params` to `target` via `setter` unless an optional setter already
/// failed with `err`. On any failure `params` is freed via `destroy` and the
/// error returned.
fn hand_over(target: anytype, comptime setter: anytype, params: anytype, comptime destroy: anytype, err: ?beam.term) ?beam.term {
    const result = err orelse blk: {
        zvec.zvec_clear_error();
        break :blk check(setter(target, params));
    };
    if (result != null) destroy(params);
    return result;
}

/// Applies the optional `key` of `opts`, read as `T`, to `params` via
/// `setter`. Absent keeps the params' value; a wrong type is rejected.
fn set_opt(comptime T: type, params: anytype, comptime setter: anytype, opts: beam.term, comptime key: []const u8) ?beam.term {
    if (common.get_map_value(opts, key) == null) return null;
    const value = switch (common.opt(T, opts, key, undefined)) {
        .ok => |v| v,
        .err => |err| return err,
    };
    zvec.zvec_clear_error();
    return check(setter(params, value));
}

/// Applies the optional boolean `key` of `map` to `target` via `setter`.
/// Absent keeps zvec's default; anything but `true`/`false` is rejected.
pub fn apply_bool(target: anytype, comptime setter: anytype, map: beam.term, comptime key: []const u8) ?beam.term {
    const term = common.get_map_value(map, key) orelse return null;
    const value = if (common.atom_eql(term, "true")) true else if (common.atom_eql(term, "false")) false else return invalid_arg(key ++ " must be a boolean");
    zvec.zvec_clear_error();
    return check(setter(target, value));
}
