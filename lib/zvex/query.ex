defmodule Zvex.Query do
  @moduledoc """
  Fluent builder for zvec vector and full-text queries.

  ## Example

      alias Zvex.Query
      alias Zvex.Vector

      vec = Vector.from_list([0.1, 0.2, 0.3, 0.4], :fp32)

      Query.new()
      |> Query.field("embedding")
      |> Query.vector(vec)
      |> Query.top_k(5)
      |> Query.hnsw(ef: 100)
      |> Query.execute(collection)
      # {:ok, [%Zvex.Query.Result{pk: _, score: _, doc_id: _, fields: %{}}]}

  ## Full-text search

  Set `match/2` or `query_string/2` instead of `vector/2` to search a field
  with an `:fts` index. Results are ranked by BM25: higher scores are better
  and come back first, unlike L2 distances from vector queries.

      Query.new()
      |> Query.field("content")
      |> Query.match("machine learning")
      |> Query.fts(default_operator: :and)
      |> Query.top_k(5)
      |> Query.execute(collection)
  """

  alias Zvex.Vector

  defstruct field: nil,
            vector: nil,
            fts: nil,
            top_k: 10,
            filter: nil,
            output_fields: [],
            include_vector: false,
            include_doc_id: false,
            params: nil

  @typedoc "Full-text search text: natural language (`:match`) or a query expression (`:query_string`)."
  @type fts :: nil | {:match, String.t()} | {:query_string, String.t()}

  @typedoc "A vector similarity or full-text search query built with the fluent API."
  @type t :: %__MODULE__{
          field: String.t() | nil,
          vector: binary() | nil,
          fts: fts(),
          top_k: pos_integer(),
          filter: String.t() | nil,
          output_fields: [String.t()],
          include_vector: boolean(),
          include_doc_id: boolean(),
          params:
            nil
            | {:hnsw, keyword()}
            | {:ivf, keyword()}
            | {:flat, keyword()}
            | {:fts, keyword()}
            | {:ivf_rabitq, keyword()}
            | {:vamana, keyword()}
            | {:diskann, keyword()}
        }

  @doc "Creates a new query with default values (`top_k: 10`, no filter, no output fields)."
  @spec new() :: t()
  def new, do: %__MODULE__{}

  @doc "Sets the vector field to search against. Required before executing."
  @spec field(t(), String.t()) :: t()
  def field(%__MODULE__{} = query, name) when is_binary(name) do
    %{query | field: name}
  end

  @sparse_types [:sparse_vector_fp16, :sparse_vector_fp32]

  @doc """
  Sets the query vector for similarity search. Required before executing.

  Accepts a `Zvex.Vector` struct or a plain list of numbers (auto-converted
  to `:fp32`). Sparse vectors are not supported as query vectors.
  """
  @spec vector(t(), Vector.t() | [number()]) :: t()
  def vector(%__MODULE__{}, %Vector{type: type}) when type in @sparse_types do
    raise ArgumentError,
          "sparse vector types are not supported as query vectors; use a dense type"
  end

  def vector(%__MODULE__{} = query, %Vector{data: data}) do
    %{query | vector: data}
  end

  def vector(%__MODULE__{} = query, list) when is_list(list) do
    vec = Vector.from_list(list, :fp32)
    %{query | vector: vec.data}
  end

  @doc """
  Searches an `:fts` field with natural-language text instead of a vector.

  The text is tokenized with the field's tokenizer and filters; terms are
  combined with the default operator (`:or` unless `fts/2` sets `:and`).
  Replaces any text set by `query_string/2`. Text that yields no tokens (for
  example `"!!!"`) returns `{:ok, []}`.
  """
  @spec match(t(), String.t()) :: t()
  def match(%__MODULE__{} = query, text) when is_binary(text) do
    %{query | fts: {:match, text}}
  end

  @doc """
  Searches an `:fts` field with a query expression instead of a vector.

  Supports `+required`, `-excluded`, `"exact phrase"`, `AND`, `OR`, `NOT` and
  parentheses. Replaces any text set by `match/2`.
  """
  @spec query_string(t(), String.t()) :: t()
  def query_string(%__MODULE__{} = query, expr) when is_binary(expr) do
    %{query | fts: {:query_string, expr}}
  end

  @doc "Sets the maximum number of nearest neighbors to return (default `10`)."
  @spec top_k(t(), pos_integer()) :: t()
  def top_k(%__MODULE__{} = query, k) when is_integer(k) and k > 0 do
    %{query | top_k: k}
  end

  @doc """
  Applies a filter expression to pre-filter candidates before vector search.

  The expression uses zvec's filter syntax (e.g. `"category == 'books'"`).
  """
  @spec filter(t(), String.t()) :: t()
  def filter(%__MODULE__{} = query, expr) when is_binary(expr) do
    %{query | filter: expr}
  end

  @doc "Specifies which scalar fields to include in the results. Defaults to none."
  @spec output_fields(t(), [String.t()]) :: t()
  def output_fields(%__MODULE__{} = query, fields) when is_list(fields) do
    %{query | output_fields: fields}
  end

  @doc "When `true`, includes the matched vector data in each result (default `false`)."
  @spec include_vector(t(), boolean()) :: t()
  def include_vector(%__MODULE__{} = query, bool) when is_boolean(bool) do
    %{query | include_vector: bool}
  end

  @doc "When `true`, includes the internal document ID in each result (default `false`)."
  @spec include_doc_id(t(), boolean()) :: t()
  def include_doc_id(%__MODULE__{} = query, bool) when is_boolean(bool) do
    %{query | include_doc_id: bool}
  end

  @doc """
  Selects HNSW as the search algorithm.

  ## Options

  - `:ef` — search-time expansion factor, 1 to 2048 (default `300`; higher = better recall, slower search).
  - `:radius`, `:use_refiner`.
  - `:is_linear` — when `true`, scans every vector for exact results.
  """
  @spec hnsw(t(), keyword()) :: t()
  def hnsw(%__MODULE__{} = query, opts \\ []) do
    %{query | params: {:hnsw, opts}}
  end

  @doc """
  Selects IVF as the search algorithm.

  ## Options

  - `:nprobe` — number of partitions to scan (higher = better recall, slower search).
  """
  @spec ivf(t(), keyword()) :: t()
  def ivf(%__MODULE__{} = query, opts \\ []) do
    %{query | params: {:ivf, opts}}
  end

  @doc """
  Sets full-text search params. Replaces `hnsw/2`, `ivf/2` or `flat/2` params.

  ## Options

  - `:default_operator` - how adjacent bare terms combine: `:or` (zvec default) or `:and`.
  """
  @spec fts(t(), keyword()) :: t()
  def fts(%__MODULE__{} = query, opts \\ []) do
    %{query | params: {:fts, opts}}
  end

  @doc """
  Selects FLAT search params, for a field with a `:flat` index.

  zvec rejects these params on other index types. For an exact linear scan on
  an HNSW field, use `hnsw(query, is_linear: true)`.

  ## Options

  - `:radius`, `:use_refiner`, `:scale_factor` (default `10.0`).
  """
  @spec flat(t(), keyword()) :: t()
  def flat(%__MODULE__{} = query, opts \\ []) do
    %{query | params: {:flat, opts}}
  end

  @doc """
  Selects IVF-RaBitQ search params, only valid on a field with an `:ivf_rabitq` index.

  ## Options

  - `:nprobe` - clusters to probe, greater than 0 (default `10`).
  - `:scale_factor` - refiner candidate expansion factor (default `10.0`).
  - `:radius` (default `0.0`), `:is_linear` (default `false`), `:use_refiner` (default `false`).
  """
  @spec ivf_rabitq(t(), keyword()) :: t()
  def ivf_rabitq(%__MODULE__{} = query, opts \\ []) do
    %{query | params: {:ivf_rabitq, opts}}
  end

  @doc """
  Selects Vamana search params, only valid on a field with a `:vamana` index.

  ## Options

  - `:ef_search` - search-time candidate list size, 1 to 2048 (default `200`).
  - `:radius` (default `0.0`), `:is_linear` (default `false`).
  - `:use_refiner` (default `false`) - requires a quantizer on the index.
  """
  @spec vamana(t(), keyword()) :: t()
  def vamana(%__MODULE__{} = query, opts \\ []) do
    %{query | params: {:vamana, opts}}
  end

  @doc """
  Selects DiskANN search params, only valid on a field with a `:diskann` index.

  ## Options

  - `:list_size` - search frontier size (default `300`).
  - `:radius` (default `0.0`), `:is_linear` (default `false`).
  - `:use_refiner` (default `false`) - requires a quantizer on the index.
  """
  @spec diskann(t(), keyword()) :: t()
  def diskann(%__MODULE__{} = query, opts \\ []) do
    %{query | params: {:diskann, opts}}
  end

  @doc """
  Executes the query against the given collection.

  `field/2` and exactly one of `vector/2` or `match/2`/`query_string/2` must
  be set before calling this function. Returns a list of `Zvex.Query.Result`
  structs sorted by score (closest first for vectors, highest BM25 first for
  text).
  """
  @spec execute(t(), Zvex.Collection.t()) ::
          {:ok, [Zvex.Query.Result.t()]} | {:error, Zvex.Error.t()}
  def execute(%__MODULE__{} = query, %Zvex.Collection{} = collection) do
    with :ok <- validate(query) do
      native_map = to_native_map(query)

      case Zvex.Native.collection_query(collection.ref, native_map) do
        {:ok, results} -> {:ok, Enum.map(results, &Zvex.Query.Result.from_native/1)}
        {:error, _} = err -> Zvex.Error.from_native(err)
      end
    end
  end

  @doc "Like `execute/2` but raises on error."
  @spec execute!(t(), Zvex.Collection.t()) :: [Zvex.Query.Result.t()]
  def execute!(query, collection) do
    execute(query, collection) |> Zvex.Error.unwrap!()
  end

  # -- Private ---------------------------------------------------------------

  defp validate(%__MODULE__{field: nil}) do
    {:error, Zvex.Error.Invalid.Argument.exception(message: "query field must be set")}
  end

  defp validate(%__MODULE__{vector: nil, fts: nil}) do
    {:error,
     Zvex.Error.Invalid.Argument.exception(message: "query vector or fts text must be set")}
  end

  defp validate(%__MODULE__{vector: vector, fts: fts}) when vector != nil and fts != nil do
    {:error,
     Zvex.Error.Invalid.Argument.exception(message: "query cannot set both a vector and fts text")}
  end

  defp validate(%__MODULE__{}), do: :ok

  defp to_native_map(%__MODULE__{} = query) do
    %{
      field: query.field,
      vector: query.vector,
      fts: query.fts,
      top_k: query.top_k,
      filter: query.filter,
      output_fields: query.output_fields,
      include_vector: query.include_vector,
      include_doc_id: query.include_doc_id,
      params: convert_params(query.params)
    }
  end

  defp convert_params(nil), do: nil
  defp convert_params({type, opts}), do: {type, Map.new(opts)}
end

defimpl Inspect, for: Zvex.Query do
  import Inspect.Algebra

  def inspect(%Zvex.Query{} = q, opts) do
    body =
      [
        kv("field", q.field, opts),
        kv("top_k", q.top_k, opts),
        vector_kv(q.vector),
        kv("fts", q.fts, opts),
        kv("filter", q.filter, opts),
        kv("params", q.params, opts),
        list_kv("output_fields", q.output_fields, opts),
        bool_kv("include_vector", q.include_vector),
        bool_kv("include_doc_id", q.include_doc_id)
      ]
      |> Enum.reject(&is_nil/1)
      |> Enum.intersperse(", ")
      |> concat()

    concat(["#Zvex.Query<", body, ">"])
  end

  defp kv(_, nil, _), do: nil
  defp kv(label, value, opts), do: concat([label, ": ", to_doc(value, opts)])

  defp list_kv(_, [], _), do: nil
  defp list_kv(label, value, opts), do: concat([label, ": ", to_doc(value, opts)])

  defp bool_kv(_, false), do: nil
  defp bool_kv(label, true), do: concat([label, ": true"])

  defp vector_kv(nil), do: nil
  defp vector_kv(bin), do: concat(["vector: <", to_string(byte_size(bin)), " bytes>"])
end
