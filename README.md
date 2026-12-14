# Zvex

Elixir bindings for [zvec](https://github.com/alibaba/zvec), an in-process vector database. Zvex provides type-safe, idiomatic Elixir access to zvec's vector indexing and similarity search through Zig-based NIF bindings.

## Features

- **Vector similarity search** with HNSW, IVF, IVF-RaBitQ, Vamana, DiskANN, and flat index types
- **Multiple vector types** -- fp16, fp32, fp64, int4, int8, int16, binary32, binary64, and sparse vectors
- **Distance metrics** -- L2, inner product, cosine, and MIPS-L2
- **Quantization** -- fp16, int8, int4, and PQ (IVF only) for reduced memory usage
- **Schema-based collections** with typed fields and index configuration
- **Document CRUD** -- insert, update, upsert, delete, and fetch operations
- **Filtered search** with scalar field predicates
- **Full-text search** (BM25) on string fields, with match and boolean query syntax
- **Hybrid search** fusing vector and full-text sub-queries with RRF or weighted rerank
- **Grouped vector search** (top N results per field value)
- **Streaming scans** over a whole collection from a snapshot
- **Telemetry integration** for observability
- **Structured errors** via Splode

## Installation

Add `zvex` to your dependencies in `mix.exs`:

<!-- x-release-please-start-version -->
```elixir
def deps do
  [
    {:zvex, "~> 0.5.0-rc.1"}
  ]
end
```
<!-- x-release-please-end -->

`zvex` ships precompiled NIFs for the targets listed below. On `mix deps.compile`, the matching artifact is downloaded from the GitHub Releases for this repo and verified via SHA-256 against the checksum file packaged with Hex. **No Zig, CMake, or C/C++ toolchain is required** when a precompiled artifact matches the host.

### Supported precompiled targets

- `x86_64-linux-gnu` (glibc >= 2.35 / Ubuntu 22.04+)
- `aarch64-linux-gnu`
- `aarch64-macos-none` (Apple Silicon)

### Building from source

Other targets (x86_64-macOS, Alpine/musl) require a source build. Force it on a supported target with `ZVEX_BUILD=1 mix compile`. The source build downloads zvec's prebuilt C SDK from the upstream release and verifies its SHA-256, so it only works where upstream ships an SDK: Linux glibc and musl, and macOS, each on x86_64 and arm64. Source builds need:

- The Zig toolchain (0.17.0)
- `make`, `curl`, `tar`, and `sha256sum` or `shasum`

FreeBSD and Windows are not supported.

### Environment variables

| Variable          | Effect                                                                                |
|-------------------|---------------------------------------------------------------------------------------|
| `ZVEX_BUILD=1`    | Skip the precompiled download and build the NIF locally via Zigler.                   |

## Quick Start

```elixir
# Initialize the library
Zvex.initialize!()

# Define a collection schema
schema =
  Zvex.Collection.Schema.new("my_collection")
  |> Zvex.Collection.Schema.add_field("embedding", :vector_fp32, dimension: 128, index: :hnsw)
  |> Zvex.Collection.Schema.add_field("title", :string, index: :invert)

# Create and open a collection
{:ok, collection} = Zvex.Collection.create("/tmp/my_collection", schema)

# Build and insert a document
doc =
  Zvex.Document.new()
  |> Zvex.Document.put_pk(1)
  |> Zvex.Document.put("embedding", Zvex.Vector.from_list(:fp32, List.duplicate(0.5, 128)))
  |> Zvex.Document.put("title", "Hello world")

:ok = Zvex.Collection.insert(collection, [doc])

# Query nearest neighbors
results =
  Zvex.Query.new()
  |> Zvex.Query.field("embedding")
  |> Zvex.Query.vector(Zvex.Vector.from_list(:fp32, List.duplicate(0.5, 128)))
  |> Zvex.Query.top_k(10)
  |> Zvex.Query.hnsw(ef: 100)
  |> Zvex.Query.output_fields(["title"])
  |> Zvex.Query.execute!(collection)

# Clean up
Zvex.Collection.close!(collection)
Zvex.Collection.drop!("/tmp/my_collection")
Zvex.shutdown!()
```

## API Overview

### Initialization

```elixir
# Default configuration
Zvex.initialize!()

# Or initialize with a custom configuration instead
config =
  Zvex.Config.new()
  |> Zvex.Config.memory_limit(1_073_741_824)
  |> Zvex.Config.query_threads(4)
  |> Zvex.Config.optimize_threads(2)
  |> Zvex.Config.log(:console, level: :info)

Zvex.initialize!(config)
```

For file logging, replace the `:console` step with:

```elixir
|> Zvex.Config.log(:file, dir: "./logs", basename: "zvec.log", level: :warn,
  file_size: 2048, overdue_days: 7)
```

These are the defaults for `:file`. File size is in MB and must exceed 128.
Retention must be at least one day. Choose the logger on the first initialization
of the BEAM instance. `Zvex.shutdown/0` does not reset zvec's configuration.

### Schema Definition

Schemas define the structure and indexing of a collection.

```elixir
schema =
  Zvex.Collection.Schema.new("products")
  |> Zvex.Collection.Schema.add_field("id", :string, primary_key: true)
  |> Zvex.Collection.Schema.add_field("embedding", :vector_fp32,
    dimension: 768,
    index: [type: :hnsw, metric: :cosine, m: 16, ef_construction: 200]
  )
  |> Zvex.Collection.Schema.add_field("name", :string, index: [type: :invert])
  |> Zvex.Collection.Schema.add_field("price", :double)
  |> Zvex.Collection.Schema.add_field("tags", :array_string)
```

Schema edits return a new definition. They do not modify an open collection.
Use `validate/1` for local checks or `validate_native/1` to also run zvec's checks before creating a collection.

```elixir
alias Zvex.Collection.Schema

edited =
  schema
  |> Schema.rename("catalog")
  |> Schema.alter_field("price", nullable: true)
  |> Schema.add_index("price", type: :invert)
  |> Schema.drop_index("name")

:ok = Schema.validate_native(edited)
indexed = Schema.fields(edited, :indexed) # indexed non-vector fields
{:ok, info} = Schema.field_info(Schema.field(edited, "tags"))
```

#### Data Types

| Category | Types |
|----------|-------|
| Dense vectors | `vector_fp32`, `vector_fp16`, `vector_fp64`, `vector_int4`, `vector_int8`, `vector_int16`, `vector_binary32`, `vector_binary64` |
| Sparse vectors | `sparse_vector_fp16`, `sparse_vector_fp32` |
| Scalars | `string`, `int32`, `int64`, `uint32`, `uint64`, `float`, `double`, `bool`, `binary` |
| Arrays | `array_string`, `array_int32`, `array_int64`, `array_uint32`, `array_uint64`, `array_float`, `array_double`, `array_bool`, `array_binary` |

#### Index Types

| Index | Use Case | Key Options |
|-------|----------|-------------|
| `:hnsw` | Approximate nearest neighbor search | `:metric`, `:m`, `:ef_construction`, `:quantize`, `:enable_rotate` |
| `:ivf` | Large-scale partitioned search | `:metric`, `:n_list`, `:n_iters`, `:use_soar`, `:quantize` (`:fp16`, `:int8`, `:int4`, or `:pq`), `:pq`, `:enable_rotate` |
| `:ivf_rabitq` | Partitioned search with RaBitQ compression | `:metric`, `:n_list`, `:total_bits`, `:sample_count` |
| `:vamana` | In-memory graph search | `:metric`, `:max_degree`, `:search_list_size`, `:alpha`, `:saturate_graph`, `:use_contiguous_memory`, `:two_pass_build`, `:quantize`, `:enable_rotate` |
| `:diskann` | Disk-based graph search | `:metric`, `:max_degree`, `:list_size`, `:pq_chunk_num`, `:quantize`, `:enable_rotate` |
| `:flat` | Exact brute-force search | `:metric`, `:quantize`, `:enable_rotate` |
| `:invert` | Scalar field filtering | `:enable_range_opt`, `:enable_wildcard` |
| `:fts` | Full-text search on `:string` fields (BM25) | `:tokenizer`, `:filters`, `:extra_params` |

Omitted vector options take zvec's defaults, which `Zvex.Collection.schema/1` reads back. Existing collections keep the options stored on disk.

An `:ivf_rabitq` index requires a `:vector_fp32` field with a dimension of 64 to 4095 and an `:l2`, `:ip` or `:cosine` metric. `quantize: :pq` requires an `:ivf` index on a `:vector_fp32` field with one of those metrics. The `:pq` keyword list requires `quantize: :pq` and accepts `:num_chunk`, `:num_bits` (4 or 8), `:fast_scan` (requires `num_bits: 4`), `:opq_iter`, and `:opq_pq_iter`. With `num_bits: 4` the dimension must be divisible by `:num_chunk`. `quantize: :rabitq` is accepted only on an `:ivf_rabitq` index, which accepts no other `:quantize`.

`:enable_rotate` uses random rotation for `:int8`/`:int4` and learned OPQ with `:pq`. zvec ignores it on IVF_RABITQ. See `Zvex.Collection.Schema.IndexParams` for all defaults and platform requirements.

### Collections

```elixir
# Create
{:ok, collection} = Zvex.Collection.create("/path/to/data", schema)

# Open existing
{:ok, collection} = Zvex.Collection.open("/path/to/data", schema)

# Open options
{:ok, collection} = Zvex.Collection.open("/path/to/data", schema,
  mmap: true,
  read_only: true,
  max_buffer_size: 67_108_864
)

# Maintenance
Zvex.Collection.flush(collection)
Zvex.Collection.optimize(collection)

# Introspection
{:ok, stats} = Zvex.Collection.stats(collection)
# => %Zvex.Collection.Stats{doc_count: 1000, indexes: [%{name: "embedding", completeness: 1.0}]}

# DDL operations
Zvex.Collection.create_index(collection, "new_field", index_params)
Zvex.Collection.drop_index(collection, "old_field")
Zvex.Collection.add_column(collection, "metadata", :string, "default_value")
Zvex.Collection.drop_column(collection, "metadata")
```

### Documents

String and numeric arrays accept lists. Numeric element types are `:array_int32`,
`:array_int64`, `:array_uint32`, `:array_uint64`, `:array_float` and `:array_double`.
Collection reads use the stored schema. For standalone binaries, pass a schema to
`deserialize/2` to distinguish unsigned and floating-point arrays from vectors.

```elixir
alias Zvex.{Collection.Schema, Document}

schema = Schema.new("samples") |> Schema.add_field("values", :array_float)
doc = %Document{pk: "one", operator: :update, doc_id: 42, score: 0.75}
doc = Document.put(doc, "values", [1.5, 2.5], :array_float)
{:ok, binary} = Document.serialize(doc)
{:ok, ^doc} = Document.deserialize(binary, schema)
```

`operator`, `doc_id` and `score` are serialization metadata, not collection write
options. The score uses native 32-bit floating-point precision.

```elixir
# Build documents
doc =
  Zvex.Document.new()
  |> Zvex.Document.put_pk(42)
  |> Zvex.Document.put("embedding", Zvex.Vector.from_list(:fp32, embedding_data))
  |> Zvex.Document.put("name", "Product A")
  |> Zvex.Document.put("price", 29.99)

# Build from a map (requires schema for type resolution)
doc = Zvex.Document.from_map(%{"pk" => 42, "name" => "Product A", "price" => 29.99}, schema)

# CRUD
Zvex.Collection.insert(collection, [doc1, doc2])
Zvex.Collection.update(collection, [updated_doc])
Zvex.Collection.upsert(collection, [doc])
Zvex.Collection.delete(collection, [42, 43])
Zvex.Collection.delete_by_filter(collection, "name = 'Product A'")

{:ok, docs} = Zvex.Collection.fetch(collection, [42])
```

### Vectors

```elixir
# Dense vectors
vec = Zvex.Vector.from_list(:fp32, [1.0, 2.0, 3.0])
vec = Zvex.Vector.from_binary(:fp16, binary_data)
list = Zvex.Vector.to_list(vec)
dim = Zvex.Vector.dimension(vec)

# Sparse vectors
vec = Zvex.Vector.from_sparse(:sparse_fp32, [0, 5, 10], [1.0, 0.5, 0.3])
{indices, values} = Zvex.Vector.to_sparse(vec)
nnz = Zvex.Vector.nnz(vec)
```

### Queries

```elixir
results =
  Zvex.Query.new()
  |> Zvex.Query.field("embedding")
  |> Zvex.Query.vector(query_vector)
  |> Zvex.Query.top_k(10)
  |> Zvex.Query.filter("price < 50.0")
  |> Zvex.Query.output_fields(["name", "price"])
  |> Zvex.Query.include_vector(true)
  |> Zvex.Query.hnsw(ef: 200)
  |> Zvex.Query.execute!(collection)

for result <- results do
  IO.puts("pk=#{result.pk} score=#{result.score} name=#{result.fields["name"]}")
end
```

Search algorithm options (match the field's index type):

```elixir
# HNSW - approximate, fast
|> Zvex.Query.hnsw(ef: 200)

# IVF - partitioned search
|> Zvex.Query.ivf(nprobe: 16)

# IVF-RaBitQ - clusters to probe
|> Zvex.Query.ivf_rabitq(nprobe: 10)

# Vamana - search-time candidate list size
|> Zvex.Query.vamana(ef_search: 200)

# DiskANN - search frontier size
|> Zvex.Query.diskann(list_size: 300)

# Exact linear scan on an HNSW field
|> Zvex.Query.hnsw(is_linear: true)

# Flat - params for a :flat index field
|> Zvex.Query.flat()
```

`Zvex.MultiQuery.SubQuery` also supports `ivf_rabitq/2`, `vamana/2`, and `diskann/2`. `Zvex.GroupByQuery.ivf_rabitq/2` supports grouped IVF-RaBitQ search; Vamana and DiskANN do not support group-by. Group-by does not support a refiner on any index type.

Full-text search on an `:fts` field (BM25, higher scores first):

```elixir
Zvex.Query.new()
|> Zvex.Query.field("content")
|> Zvex.Query.match("machine learning")
|> Zvex.Query.fts(default_operator: :and)
|> Zvex.Query.execute!(collection)

# Boolean expression: required, excluded and phrase terms
Zvex.Query.new()
|> Zvex.Query.field("content")
|> Zvex.Query.query_string(~s(+learning -neural "vector search"))
|> Zvex.Query.execute!(collection)
```

## Error Handling

All fallible functions come in two forms: `fun/n` returns `{:ok, result}` or `{:error, error}`, and `fun!/n` raises on failure.

Errors are structured via Splode into classes:

| Class | Errors |
|-------|--------|
| `Invalid` | `Argument`, `FailedPrecondition` |
| `NotFound` | `NotFound` |
| `Conflict` | `AlreadyExists` |
| `Unavailable` | `PermissionDenied`, `ResourceExhausted`, `Unavailable`, `NotSupported` |
| `Internal` | `InternalError` |
| `Unknown` | `Unknown` |

## Benchmarks

Run benchmarks with mix aliases:

```shell
mix bench.vector       # Vector packing/unpacking
mix bench.document     # Document creation and serialization
mix bench.collection   # Insert, upsert, delete, fetch
mix bench.query        # Vector search performance
mix bench.all          # Everything
```

## Development

```shell
# Run tests
mix test

# Run quality checks
mix check

# Generate docs
mix docs
```

## License

See [LICENSE](LICENSE) for details.
