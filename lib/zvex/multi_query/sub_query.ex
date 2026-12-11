defmodule Zvex.MultiQuery.SubQuery do
  @moduledoc """
  One similarity search inside a `Zvex.MultiQuery`.

  A sub-query targets one vector field with a dense or sparse query vector,
  or one `:fts` field with text (`match/2`, `query_string/2`), and
  contributes up to `num_candidates` hits to the reranker. Mixing vector and
  text sub-queries gives hybrid search.

  ## Example

      alias Zvex.MultiQuery.SubQuery

      SubQuery.new("dense", Zvex.Vector.from_list([0.1, 0.2, 0.3, 0.4], :fp32))
      |> SubQuery.num_candidates(50)
      |> SubQuery.hnsw(ef: 100)

      SubQuery.new("sparse", Zvex.Vector.from_sparse([3, 17], [0.8, 0.4], :sparse_fp32))

      SubQuery.match("content", "machine learning")
      |> SubQuery.fts(default_operator: :and)
      |> SubQuery.num_candidates(50)
  """

  alias Zvex.Vector

  @enforce_keys [:field]
  defstruct [:field, vector: nil, fts: nil, num_candidates: 10, params: nil]

  @typedoc """
  The query vector in the form the NIF consumes: dense data as-is, or sparse
  data as little-endian u32 indices and f32 values.
  """
  @type vector :: {:dense, binary()} | {:sparse, indices :: binary(), values :: binary()}

  @typedoc "A sub-query built with the fluent API."
  @type t :: %__MODULE__{
          field: String.t(),
          vector: vector() | nil,
          fts: Zvex.Query.fts(),
          num_candidates: pos_integer(),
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

  @doc """
  Creates a sub-query against `field` with the given query vector.

  Accepts a dense or sparse `Zvex.Vector`, or a plain list of numbers
  (converted to `:fp32`). Sparse fp16 values are converted to f32, the only
  sparse value type the zvec C API accepts for queries. As a consequence,
  sparse sub-queries can target `:sparse_vector_fp32` fields only: zvec
  rejects them on `:sparse_vector_fp16` fields with `Zvex.Error.Invalid.Argument`.
  """
  @spec new(String.t(), Vector.t() | [number()]) :: t()
  def new(field, vector) when is_binary(field) do
    %__MODULE__{field: field, vector: to_query_vector(vector)}
  end

  @doc "Creates a text sub-query matching natural-language `text` against an `:fts` field."
  @spec match(String.t(), String.t()) :: t()
  def match(field, text) when is_binary(field) and is_binary(text) do
    %__MODULE__{field: field, fts: {:match, text}}
  end

  @doc """
  Creates a text sub-query with a query expression (`+required`, `-excluded`,
  `"phrase"`, `AND`/`OR`/`NOT`) against an `:fts` field.
  """
  @spec query_string(String.t(), String.t()) :: t()
  def query_string(field, expr) when is_binary(field) and is_binary(expr) do
    %__MODULE__{field: field, fts: {:query_string, expr}}
  end

  @doc """
  Sets full-text search params for a text sub-query.

  ## Options

  - `:default_operator` - how adjacent bare terms combine: `:or` (zvec default) or `:and`.
  """
  @spec fts(t(), keyword()) :: t()
  def fts(%__MODULE__{} = sub, opts \\ []), do: %{sub | params: {:fts, opts}}

  @doc "Sets how many hits this sub-query contributes to reranking (default `10`)."
  @spec num_candidates(t(), pos_integer()) :: t()
  def num_candidates(%__MODULE__{} = sub, n) when is_integer(n) and n > 0 do
    %{sub | num_candidates: n}
  end

  @doc """
  Selects HNSW search params.

  ## Options

  - `:ef` (search-time expansion factor, 1 to 2048, default `300`), `:radius`, `:is_linear`, `:use_refiner`.
  """
  @spec hnsw(t(), keyword()) :: t()
  def hnsw(%__MODULE__{} = sub, opts \\ []), do: %{sub | params: {:hnsw, opts}}

  @doc """
  Selects IVF search params.

  ## Options

  - `:nprobe` (partitions to scan), `:radius`, `:is_linear`, `:use_refiner`, `:scale_factor`.
  """
  @spec ivf(t(), keyword()) :: t()
  def ivf(%__MODULE__{} = sub, opts \\ []), do: %{sub | params: {:ivf, opts}}

  @doc """
  Selects FLAT search params, for a field with a `:flat` index.

  zvec rejects these params on other index types. For an exact linear scan on
  an HNSW field, use `hnsw(sub, is_linear: true)`.

  ## Options

  - `:radius`, `:use_refiner`, `:scale_factor` (default `10.0`).
  """
  @spec flat(t(), keyword()) :: t()
  def flat(%__MODULE__{} = sub, opts \\ []), do: %{sub | params: {:flat, opts}}

  @doc """
  Selects IVF-RaBitQ search params, only valid on a field with an `:ivf_rabitq` index.

  ## Options

  - `:nprobe` (clusters to probe, greater than 0, default `10`), `:scale_factor` (default `10.0`),
    `:radius` (default `0.0`), `:is_linear` (default `false`), `:use_refiner` (default `false`).
  """
  @spec ivf_rabitq(t(), keyword()) :: t()
  def ivf_rabitq(%__MODULE__{} = sub, opts \\ []), do: %{sub | params: {:ivf_rabitq, opts}}

  @doc """
  Selects Vamana search params, only valid on a field with a `:vamana` index.

  ## Options

  - `:ef_search` (search-time candidate list size, 1 to 2048, default `200`), `:radius`
    (default `0.0`), `:is_linear` (default `false`), `:use_refiner` (default `false`).
  """
  @spec vamana(t(), keyword()) :: t()
  def vamana(%__MODULE__{} = sub, opts \\ []), do: %{sub | params: {:vamana, opts}}

  @doc """
  Selects DiskANN search params, only valid on a field with a `:diskann` index.

  ## Options

  - `:list_size` (search frontier size, default `300`), `:radius` (default `0.0`),
    `:is_linear` (default `false`), `:use_refiner` (default `false`).
  """
  @spec diskann(t(), keyword()) :: t()
  def diskann(%__MODULE__{} = sub, opts \\ []), do: %{sub | params: {:diskann, opts}}

  defp to_query_vector(%Vector{type: :sparse_vector_fp32, data: data}) do
    <<nnz::unsigned-little-64, indices::binary-size(nnz * 4), values::binary-size(nnz * 4)>> =
      data

    {:sparse, indices, values}
  end

  defp to_query_vector(%Vector{type: :sparse_vector_fp16} = vector) do
    {indices, values} = Vector.to_sparse(vector)

    unless Enum.all?(values, &is_float/1) do
      raise ArgumentError, "sparse fp16 query vector contains non-finite values"
    end

    {:sparse, for(i <- indices, into: <<>>, do: <<i::unsigned-little-32>>),
     for(v <- values, into: <<>>, do: <<v::little-float-32>>)}
  end

  defp to_query_vector(%Vector{data: data}), do: {:dense, data}
  defp to_query_vector(list) when is_list(list), do: {:dense, Vector.from_list(list, :fp32).data}
end

defimpl Inspect, for: Zvex.MultiQuery.SubQuery do
  import Inspect.Algebra

  def inspect(%Zvex.MultiQuery.SubQuery{} = sub, opts) do
    body =
      [
        concat(["field: ", to_doc(sub.field, opts)]),
        target_doc(sub, opts),
        concat(["num_candidates: ", to_doc(sub.num_candidates, opts)]),
        if(sub.params, do: concat(["params: ", to_doc(sub.params, opts)]))
      ]
      |> Enum.reject(&is_nil/1)
      |> Enum.intersperse(", ")
      |> concat()

    concat(["#Zvex.MultiQuery.SubQuery<", body, ">"])
  end

  defp target_doc(%{fts: nil, vector: vector}, _opts),
    do: concat(["vector: ", vector_doc(vector)])

  defp target_doc(%{fts: fts}, opts), do: concat(["fts: ", to_doc(fts, opts)])

  defp vector_doc({:dense, bin}), do: "<#{byte_size(bin)} bytes>"
  defp vector_doc({:sparse, idx, _}), do: "<sparse, #{div(byte_size(idx), 4)} entries>"
end
