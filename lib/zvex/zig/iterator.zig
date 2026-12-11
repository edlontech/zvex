const std = @import("std");
const beam = @import("beam");
const e = @import("erl_nif");
const common = @import("common.zig");
const zvec = common.zvec;
const document = @import("document.zig");
const query = @import("query.zig");
const resource = @import("resource.zig");

/// Opens a snapshot iterator over the collection. `opts_map` carries
/// `output_fields` (empty list: all scalar fields) and `include_vector`.
pub fn collection_iterator_open(resource_term: beam.term, opts_map: beam.term) beam.term {
    var coll_res: resource.CollectionResource = undefined;
    coll_res.get(resource_term, .{ .released = false }) catch return invalid_arg("invalid collection resource");
    var guard = switch (resource.open_collection(resource_term)) {
        .err => |err| return err,
        .ok => |g| g,
    };
    defer guard.release();

    const opts = zvec.zvec_iterator_options_create() orelse return alloc_error("failed to allocate iterator options");
    defer zvec.zvec_iterator_options_destroy(opts);
    if (query.apply_output_fields(opts, zvec.zvec_iterator_options_set_output_fields, opts_map)) |err| return err;
    if (query.apply_bool(opts, zvec.zvec_iterator_options_set_include_vector, opts_map, "include_vector")) |err| return err;

    const schema = document.load_schema(guard.ptr) orelse return common.make_error_result(zvec.ZVEC_ERROR_INTERNAL_ERROR);

    var iter: ?*zvec.zvec_doc_iterator_t = null;
    zvec.zvec_clear_error();
    const rc = zvec.zvec_collection_create_iterator(guard.ptr, opts, &iter);
    if (rc != zvec.ZVEC_OK) {
        zvec.zvec_collection_schema_destroy(schema);
        return common.make_error_result(rc);
    }
    const iter_ptr = iter orelse {
        zvec.zvec_collection_schema_destroy(schema);
        return beam.make(.{ .@"error", .{ beam.make(.internal_error, .{}), "iterator pointer is null after create" } }, .{});
    };

    // Counted while the shared lock is held, so close_collection (exclusive)
    // cannot slip in between the check and the increment.
    _ = @atomicRmw(u32, &guard.data.active_iterators, .Add, 1, .seq_cst);
    coll_res.keep();
    const data = resource.IteratorData{ .ptr = iter_ptr, .schema = schema, .collection = coll_res };
    const res = resource.IteratorResource.create(data, .{}) catch {
        var orphan = data;
        resource.close_iterator(&orphan);
        return alloc_error("failed to allocate iterator resource");
    };
    return beam.make(.{ .ok, res.make(.{}) }, .{});
}

/// Returns up to `max_term` documents in engine order; an empty list means
/// the iterator is exhausted.
pub fn iterator_next(iterator_term: beam.term, max_term: beam.term) beam.term {
    var res: resource.IteratorResource = undefined;
    res.get(iterator_term, .{ .released = false }) catch return invalid_arg("invalid iterator resource");
    const max = common.get_int_from_term(u32, max_term) orelse 0;
    if (max == 0) return invalid_arg("invalid batch size");

    const data: *resource.IteratorData = res.__payload;
    data.lock.lockUncancelable(beam.context.io);
    defer data.lock.unlock(beam.context.io);
    if (@atomicLoad(bool, &data.closed, .seq_cst)) {
        return beam.make(.{ .@"error", .{ beam.make(.failed_precondition, .{}), "iterator is closed" } }, .{});
    }

    var reversed = beam.make_empty_list(.{});
    var n: u32 = 0;
    while (n < max) : (n += 1) {
        var doc: ?*zvec.zvec_doc_t = null;
        zvec.zvec_clear_error();
        const rc = zvec.zvec_doc_iterator_next(data.ptr, &doc);
        if (rc != zvec.ZVEC_OK) return common.make_error_result(rc);
        const d = doc orelse break;
        const term = document.extract_doc_to_term(d, data.schema);
        zvec.zvec_doc_destroy(d);
        reversed = beam.make_list_cell(term, reversed, .{});
    }

    var list: e.ErlNifTerm = undefined;
    _ = e.enif_make_reverse_list(beam.context.env, reversed.v, &list);
    return beam.make(.{ .ok, beam.term{ .v = list } }, .{});
}

/// Closes the iterator. Idempotent; the resource destructor closes it too.
pub fn iterator_close(iterator_term: beam.term) beam.term {
    var res: resource.IteratorResource = undefined;
    res.get(iterator_term, .{ .released = false }) catch return invalid_arg("invalid iterator resource");

    const data: *resource.IteratorData = res.__payload;
    data.lock.lockUncancelable(beam.context.io);
    defer data.lock.unlock(beam.context.io);
    resource.close_iterator(data);
    return beam.make(.ok, .{});
}

fn invalid_arg(msg: []const u8) beam.term {
    return beam.make(.{ .@"error", .{ beam.make(.invalid_argument, .{}), msg } }, .{});
}

fn alloc_error(msg: []const u8) beam.term {
    return beam.make(.{ .@"error", .{ beam.make(.resource_exhausted, .{}), msg } }, .{});
}
