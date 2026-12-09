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

    const vector_term = common.get_map_value(query_map, "vector") orelse {
        zvec.zvec_vector_query_destroy(query);
        return beam.make(.{ .@"error", .{ beam.make(.invalid_argument, .{}), "missing vector" } }, .{});
    };
    {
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

    if (common.get_map_value(query_map, "include_vector")) |iv_term| {
        _ = zvec.zvec_vector_query_set_include_vector(query, common.atom_eql(iv_term, "true"));
    }
    if (common.get_map_value(query_map, "include_doc_id")) |id_term| {
        _ = zvec.zvec_vector_query_set_include_doc_id(query, common.atom_eql(id_term, "true"));
    }

    if (apply_params(query, zvec.zvec_vector_query_set_hnsw_params, zvec.zvec_vector_query_set_ivf_params, query_map)) |err| {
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

    var results_list = beam.make_empty_list(.{});
    var ri: usize = result_count;
    while (ri > 0) {
        ri -= 1;
        if (result_docs[ri]) |doc_ptr| {
            const result_term = document.extract_query_result_to_term(doc_ptr);
            results_list = beam.make_list_cell(result_term, results_list, .{});
        }
    }

    zvec.zvec_docs_free(@ptrCast(result_docs), result_count);
    zvec.zvec_vector_query_destroy(query);

    return beam.make(.{ .ok, results_list }, .{});
}

fn alloc_error(msg: []const u8) beam.term {
    return beam.make(.{ .@"error", .{ beam.make(.resource_exhausted, .{}), msg } }, .{});
}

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
fn apply_output_fields(target: anytype, comptime set_output_fields: anytype, map: beam.term) ?beam.term {
    const fields_list_term = common.get_map_value(map, "output_fields") orelse return null;
    var fields_arr = document.build_pk_array(fields_list_term) orelse
        return alloc_error("failed to build output fields array");
    defer fields_arr.deinit();
    if (fields_arr.count == 0) return null;

    zvec.zvec_clear_error();
    const rc = set_output_fields(target, @ptrCast(fields_arr.ptrs), fields_arr.count);
    if (rc != zvec.ZVEC_OK) return common.make_error_result(rc);
    return null;
}

/// Applies the optional `"params"` tuple (`{:hnsw | :ivf | :flat, map}`) of
/// `map` to `target`. The setters take ownership of the params on success; on
/// failure the params are freed here.
fn apply_params(target: anytype, comptime set_hnsw: anytype, comptime set_ivf: anytype, map: beam.term) ?beam.term {
    const params_term = common.get_map_value(map, "params") orelse return null;
    if (common.atom_eql(params_term, "nil")) return null;

    var arity: c_int = undefined;
    var tuple_ptr: [*c]const e.ErlNifTerm = undefined;
    if (e.enif_get_tuple(beam.context.env, params_term.v, &arity, &tuple_ptr) != 1 or arity != 2) return null;
    const type_term = beam.term{ .v = tuple_ptr[0] };
    const opts_map = beam.term{ .v = tuple_ptr[1] };

    const is_flat = common.atom_eql(type_term, "flat");
    if (is_flat or common.atom_eql(type_term, "hnsw")) {
        // Flat (brute-force) search is implemented via HNSW params
        // with is_linear=true, which forces a linear scan. Using the
        // flat params API directly segfaults because the C library
        // dispatches on the *index* type (e.g. HNSW) and then
        // dynamic_casts the query params to the matching C++ class
        // without a null-check.
        const ef: c_int = if (is_flat) 0 else if (common.get_map_value(opts_map, "ef")) |t| (common.get_int_from_term(c_int, t) orelse 0) else 0;
        const radius: f32 = if (common.get_map_value(opts_map, "radius")) |t| (common.get_float_from_term(t) orelse 0.0) else 0.0;
        const linear: bool = is_flat or if (common.get_map_value(opts_map, "is_linear")) |t| common.atom_eql(t, "true") else false;
        const refiner: bool = if (common.get_map_value(opts_map, "use_refiner")) |t| common.atom_eql(t, "true") else false;
        const hnsw = zvec.zvec_query_params_hnsw_create(ef, radius, linear, refiner) orelse
            return alloc_error(if (is_flat) "failed to allocate flat params" else "failed to allocate hnsw params");
        zvec.zvec_clear_error();
        const rc = set_hnsw(target, hnsw);
        if (rc != zvec.ZVEC_OK) {
            zvec.zvec_query_params_hnsw_destroy(hnsw);
            return common.make_error_result(rc);
        }
    } else if (common.atom_eql(type_term, "ivf")) {
        const ivf_nprobe: c_int = if (common.get_map_value(opts_map, "nprobe")) |t| (common.get_int_from_term(c_int, t) orelse 0) else 0;
        const ivf_refiner: bool = if (common.get_map_value(opts_map, "use_refiner")) |t| common.atom_eql(t, "true") else false;
        const ivf_scale: f32 = if (common.get_map_value(opts_map, "scale_factor")) |t| (common.get_float_from_term(t) orelse 1.0) else 1.0;
        const ivf = zvec.zvec_query_params_ivf_create(ivf_nprobe, ivf_refiner, ivf_scale) orelse
            return alloc_error("failed to allocate ivf params");
        if (common.get_map_value(opts_map, "radius")) |r_term| {
            if (common.get_float_from_term(r_term)) |r| {
                zvec.zvec_clear_error();
                const rc = zvec.zvec_query_params_ivf_set_radius(ivf, r);
                if (rc != zvec.ZVEC_OK) {
                    zvec.zvec_query_params_ivf_destroy(ivf);
                    return common.make_error_result(rc);
                }
            }
        }
        if (common.get_map_value(opts_map, "is_linear")) |il_term| {
            zvec.zvec_clear_error();
            const rc = zvec.zvec_query_params_ivf_set_is_linear(ivf, common.atom_eql(il_term, "true"));
            if (rc != zvec.ZVEC_OK) {
                zvec.zvec_query_params_ivf_destroy(ivf);
                return common.make_error_result(rc);
            }
        }
        zvec.zvec_clear_error();
        const rc = set_ivf(target, ivf);
        if (rc != zvec.ZVEC_OK) {
            zvec.zvec_query_params_ivf_destroy(ivf);
            return common.make_error_result(rc);
        }
    }
    return null;
}
