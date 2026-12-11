const std = @import("std");
const beam = @import("beam");
const root = @import("root");
const common = @import("common.zig");
const zvec = common.zvec;

pub const CollectionData = struct {
    ptr: *zvec.zvec_collection_t,
    closed: bool,
    lock: std.Io.RwLock = .init,
    /// Open document iterators; changed only atomically. `close_collection`
    /// refuses to close while this is non-zero, because zvec would block
    /// until they close.
    active_iterators: u32 = 0,
};

pub const CollectionCallbacks = struct {
    pub fn dtor(data: *CollectionData) void {
        if (@cmpxchgStrong(bool, &data.closed, false, true, .seq_cst, .seq_cst) == null) {
            _ = zvec.zvec_collection_close(data.ptr);
        }
    }
};

pub const CollectionResource = beam.Resource(CollectionData, root, .{ .Callbacks = CollectionCallbacks });

pub const IteratorData = struct {
    ptr: *zvec.zvec_doc_iterator_t,
    /// Used to decode fields by declared type. Schema DDL is rejected while
    /// an iterator is open, so it stays valid for the iterator's lifetime.
    schema: *zvec.zvec_collection_schema_t,
    /// Kept (`enif_keep_resource`) for the iterator's lifetime so the
    /// collection is never released while zvec still reads from it.
    collection: CollectionResource,
    closed: bool = false,
    /// Serializes `next` and explicit `close` on one iterator.
    lock: std.Io.Mutex = .init,
};

pub const IteratorCallbacks = struct {
    pub fn dtor(data: *IteratorData) void {
        close_iterator(data);
    }
};

pub const IteratorResource = beam.Resource(IteratorData, root, .{ .Callbacks = IteratorCallbacks });

/// Closes the zvec iterator once, then gives up the iterator's slot and its
/// reference to the collection. The engine iterator must close while the
/// collection is still alive, so the collection reference goes last.
pub fn close_iterator(data: *IteratorData) void {
    if (@cmpxchgStrong(bool, &data.closed, false, true, .seq_cst, .seq_cst) != null) return;
    zvec.zvec_doc_iterator_close(data.ptr);
    zvec.zvec_collection_schema_destroy(data.schema);
    _ = @atomicRmw(u32, &data.collection.__payload.active_iterators, .Sub, 1, .seq_cst);
    data.collection.release();
}

pub const CollectionGuard = struct {
    ptr: *zvec.zvec_collection_t,
    data: *CollectionData,

    pub fn release(self: *CollectionGuard) void {
        self.data.lock.unlockShared(beam.context.io);
    }
};

pub const OpenCollection = union(enum) {
    ok: CollectionGuard,
    err: beam.term,
};

pub fn open_collection(resource_term: beam.term) OpenCollection {
    var res: CollectionResource = undefined;
    res.get(resource_term, .{ .released = false }) catch
        return .{ .err = beam.make(.{ .@"error", .{ beam.make(.invalid_argument, .{}), "invalid collection resource" } }, .{}) };

    const data: *CollectionData = res.__payload;
    data.lock.lockSharedUncancelable(beam.context.io);

    if (@atomicLoad(bool, &data.closed, .seq_cst)) {
        data.lock.unlockShared(beam.context.io);
        return .{ .err = beam.make(.{ .@"error", .{ beam.make(.failed_precondition, .{}), "collection is closed" } }, .{}) };
    }

    return .{ .ok = .{ .ptr = data.ptr, .data = data } };
}

pub fn close_collection(resource_term: beam.term) beam.term {
    var res: CollectionResource = undefined;
    res.get(resource_term, .{ .released = false }) catch
        return beam.make(.{ .@"error", .{ beam.make(.invalid_argument, .{}), "invalid collection resource" } }, .{});

    const data: *CollectionData = res.__payload;
    data.lock.lockUncancelable(beam.context.io);
    defer data.lock.unlock(beam.context.io);

    if (data.closed) {
        return beam.make(.ok, .{});
    }

    if (@atomicLoad(u32, &data.active_iterators, .seq_cst) > 0) {
        return beam.make(.{ .@"error", .{ beam.make(.failed_precondition, .{}), "collection has open iterators; finish or halt their streams first" } }, .{});
    }

    data.closed = true;

    zvec.zvec_clear_error();
    const rc = zvec.zvec_collection_close(data.ptr);

    if (rc != zvec.ZVEC_OK) {
        return common.make_error_result(rc);
    }

    return beam.make(.ok, .{});
}
